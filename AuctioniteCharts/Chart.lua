local addonName, ns = ...
local nite = Auctionite
local Braille = ns.Braille

local Enums = {
    ChartStyle = {
        Line    = 0,
        Scatter = 1,
        Bar     = 2,
    },
}
nite:AddEnums(Enums)

local floor = math.floor

local StyleMethods = {
    [Enums.ChartStyle.Line]    = "PlotLine",
    [Enums.ChartStyle.Scatter] = "PlotPoints",
    [Enums.ChartStyle.Bar]     = "PlotBars",
}

local Module = nite:RegisterModule(addonName, { description = "Braille chart widget" })

local Chart = Module:NewComponent("Chart", {
    description = "Braille chart widget (AuctioniteChartTemplate)",
    defaults = { FontSize = 12 },
})
Chart.Braille = Braille
Chart.FontPath = "Interface\\AddOns\\" .. addonName .. "\\Fonts\\DejaVuSansBraille.ttf"
Chart.Palette = { "33CCFF", "FFCC33", "66FF66", "FF6666", "CC66FF", "FFFFFF" }

-- WARN: only used until the font can be measured; DejaVu Sans braille glyphs are 1500/2048 em wide.
local FALLBACK_WIDTH_RATIO = 1500 / 2048

local function ToHex(color)
    if type(color) == "string" then
        return color:sub(-6):upper()
    elseif type(color) == "table" then
        if color.GenerateHexColorNoAlpha then
            return color:GenerateHexColorNoAlpha():upper()
        end
        local r = color.r or color[1] or 1
        local g = color.g or color[2] or 1
        local b = color.b or color[3] or 1
        return string.format("%02X%02X%02X", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
    end
    return nil
end

---------------------------------------------------------------------------
-- Chart mixin (applied to AuctioniteChartTemplate instances)
---------------------------------------------------------------------------

local ChartMixin = {}
Chart.ChartMixin = ChartMixin

function Chart:Attach(frame)
    Mixin(frame, ChartMixin)
    frame:Init()
end

function Chart:Create(parent, style)
    local chart = CreateFrame("Frame", nite.Util.NextFrameName("Chart"), parent, "AuctioniteChartTemplate")
    if style then chart:SetStyle(style) end
    return chart
end

function ChartMixin:Init()
    self.Series   = {}
    self.Style    = Enums.ChartStyle.Line
    -- WARN: charts can be created before the module is initialized (from XML), so config may not exist yet.
    self.FontSize = Chart.config and Chart.config.FontSize or 12
    self.Canvas   = Braille.NewCanvas(0, 0)

    self:ApplyFont()
    self:SetScript("OnSizeChanged", self.Layout)
    self:SetScript("OnShow", self.Layout)
end

function ChartMixin:ApplyFont()
    local size = self.FontSize
    if not self.Text:SetFont(Chart.FontPath, size, "") then
        nite:Error("AuctioniteCharts: could not load font", Chart.FontPath)
    end
    self.Measure:SetFont(Chart.FontPath, size, "")
    self.Text:SetSpacing(0)
    self.Measure:SetSpacing(0)
end

-- WARN: measured on every layout because the bundled font may not be loaded on the first call.
function ChartMixin:MeasureCell()
    local m, size = self.Measure, self.FontSize

    m:SetText(string.rep(Braille.Full, 10))
    local width = (m.GetUnboundedStringWidth and m:GetUnboundedStringWidth() or m:GetStringWidth()) / 10

    m:SetText(Braille.Full)
    local one = m:GetStringHeight()
    m:SetText(Braille.Full .. "\n" .. Braille.Full)
    local lineHeight = m:GetStringHeight() - one

    m:SetText("")
    if not (width and width > 0) then width = size * FALLBACK_WIDTH_RATIO end
    if not (lineHeight and lineHeight > 0) then lineHeight = size end
    return width, lineHeight
end

function ChartMixin:Layout()
    local width, height = self:GetSize()
    local cellWidth, lineHeight = self:MeasureCell()
    local cols = floor((width or 0) / cellWidth)
    local rows = floor((height or 0) / lineHeight)

    local canvas = self.Canvas
    if cols ~= canvas.Cols or rows ~= canvas.Rows then
        canvas:Resize(cols, rows)
    end
    self:Draw()
end

function ChartMixin:GetRange()
    if self.FixedMin and self.FixedMax then
        return self.FixedMin, self.FixedMax
    end
    local min, max
    for _, series in pairs(self.Series) do
        for i = 1, series.Count do
            local v = series.Values[i]
            if v ~= nil then
                if not min or v < min then min = v end
                if not max or v > max then max = v end
            end
        end
    end
    min, max = self.FixedMin or min or 0, self.FixedMax or max or 0
    if self.Style == Enums.ChartStyle.Bar and not self.FixedMin and min > 0 then
        min = 0
    end
    return min, max
end

function ChartMixin:Draw()
    local canvas = self.Canvas
    canvas:Clear()

    if canvas.Cols > 0 and canvas.Rows > 0 then
        local min, max = self:GetRange()
        local method = StyleMethods[self.Style]
        local indexes = {}
        for index in pairs(self.Series) do indexes[#indexes + 1] = index end
        table.sort(indexes)
        for _, index in ipairs(indexes) do
            local series = self.Series[index]
            canvas[method](canvas, series.Values, series.Count, min, max, series.Color)
        end
    end

    self.Text:SetText(canvas:Render(true))
end

---------------------------------------------------------------------------
-- Public chart API
---------------------------------------------------------------------------

function ChartMixin:SetSeries(index, values, color)
    self.Series[index] = {
        Values = values,
        Count  = values.n or #values,
        Color  = ToHex(color) or Chart.Palette[(index - 1) % #Chart.Palette + 1],
    }
    self:Draw()
end

function ChartMixin:SetData(values, color)
    wipe(self.Series)
    self:SetSeries(1, values, color)
end

function ChartMixin:RemoveSeries(index)
    self.Series[index] = nil
    self:Draw()
end

function ChartMixin:ClearSeries()
    wipe(self.Series)
    self:Draw()
end

function ChartMixin:SetStyle(style)
    assert(StyleMethods[style], "AuctioniteCharts: invalid ChartStyle " .. tostring(style))
    self.Style = style
    self:Draw()
end

function ChartMixin:SetRange(min, max)
    self.FixedMin, self.FixedMax = min, max
    self:Draw()
end

function ChartMixin:SetFontSize(size)
    self.FontSize = size
    self:ApplyFont()
    self:Layout()
end

function ChartMixin:GetGridSize()
    local c = self.Canvas
    return c.Cols, c.Rows, c.Width, c.Height
end
