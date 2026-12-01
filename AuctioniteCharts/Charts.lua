--[[
    AuctioniteCharts - Charts.lua

    Braille charting widget for Auctionite Modules.

    The widget is the XML template `AuctioniteChartTemplate` (Frames/Chart.xml).
    It fills its parent container (setAllPoints) and sizes its braille grid
    from the container's width and height, re-drawing whenever it is resized.

    From XML (inside any container frame):
        <Frame parentKey="Chart" inherits="AuctioniteChartTemplate"/>
    From Lua:
        local chart = Auctionite:GetModule("AuctioniteCharts"):Create(container)
    Then:
        chart:SetStyle(Auctionite.Enum.ChartStyle.Line)
        chart:SetSeries(1, { 10, 12, 9, 15 }, "33CCFF")
]]

local addonName, ns = ...
local Nite = Auctionite
local NiteEnum = Nite.Enum
local Braille = ns.Braille

local floor = math.floor

--- How a series is drawn.
NiteEnum.ChartStyle = {
    Line    = 0, -- Connected line; nil values leave gaps.
    Scatter = 1, -- One dot per value.
    Bar     = 2, -- Vertical bars from the baseline.
}

local StyleMethods = {
    [NiteEnum.ChartStyle.Line]    = "PlotLine",
    [NiteEnum.ChartStyle.Scatter] = "PlotPoints",
    [NiteEnum.ChartStyle.Bar]     = "PlotBars",
}

local Charts = Nite:NewModule(addonName)
Charts.Braille = Braille
Charts.FontPath = "Interface\\AddOns\\" .. addonName .. "\\Fonts\\DejaVuSansBraille.ttf"
Charts.Defaults = { FontSize = 12 }
Charts.Palette = { "33CCFF", "FFCC33", "66FF66", "FF6666", "CC66FF", "FFFFFF" }

-- Braille glyph width / font size in DejaVu Sans (1500 / 2048 units per em).
-- Used only if the font can't be measured yet.
local FALLBACK_WIDTH_RATIO = 1500 / 2048

local function GetConfig()
    Charts.Config = Charts.Config or Nite:GetModuleConfig(addonName, Charts.Defaults)
    return Charts.Config
end

function Charts:OnInitialize()
    GetConfig()
end

--- Normalizes a color to an "RRGGBB" hex string.
--- Accepts "RRGGBB", "AARRGGBB", a ColorMixin, or { r, g, b } / { r = , g = , b = } (0..1).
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

----------------------------------------------------------------------
-- Chart mixin (applied to AuctioniteChartTemplate instances)
----------------------------------------------------------------------

local ChartMixin = {}
Charts.ChartMixin = ChartMixin

--- Called from the template's OnLoad.
function Charts:Attach(frame)
    Mixin(frame, ChartMixin)
    frame:Init()
end

--- Creates a chart that fills `parent`.
---@param parent Frame The container whose width and height the chart uses.
---@param style number|nil Nite.Enum.ChartStyle
function Charts:Create(parent, style)
    local chart = CreateFrame("Frame", nil, parent, "AuctioniteChartTemplate")
    if style then
        chart:SetStyle(style)
    end
    return chart
end

function ChartMixin:Init()
    self.Series   = {}
    self.Style    = NiteEnum.ChartStyle.Line
    self.FontSize = GetConfig().FontSize
    self.Canvas   = Braille.NewCanvas(0, 0)

    self:ApplyFont()
    self:SetScript("OnSizeChanged", self.Layout)
    self:SetScript("OnShow", self.Layout)
end

function ChartMixin:ApplyFont()
    local size = self.FontSize
    if not self.Text:SetFont(Charts.FontPath, size, "") then
        Nite:Error("AuctioniteCharts: could not load font", Charts.FontPath)
    end
    self.Measure:SetFont(Charts.FontPath, size, "")
    self.Text:SetSpacing(0)
    self.Measure:SetSpacing(0)
end

--- Measures one braille character: width and line height, in UI units.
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

--- Resizes the braille grid to the container's size and redraws.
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

--- Returns the effective value range (fixed via SetRange, else from the data).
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
    if self.Style == NiteEnum.ChartStyle.Bar and not self.FixedMin and min > 0 then
        min = 0 -- bars grow from zero unless a minimum was fixed
    end
    return min, max
end

function ChartMixin:Draw()
    local canvas = self.Canvas
    canvas:Clear()

    if canvas.Cols > 0 and canvas.Rows > 0 then
        local min, max = self:GetRange()
        local method = StyleMethods[self.Style]
        -- Draw in index order so higher series paint over lower ones.
        local indexes = {}
        for index in pairs(self.Series) do
            indexes[#indexes + 1] = index
        end
        table.sort(indexes)
        for _, index in ipairs(indexes) do
            local series = self.Series[index]
            canvas[method](canvas, series.Values, series.Count, min, max, series.Color)
        end
    end

    self.Text:SetText(canvas:Render(true))
end

----------------------------------------------------------------------
-- Public chart API
----------------------------------------------------------------------

--- Sets (or replaces) a series. `values` may contain nil gaps if `values.n` is set.
---@param index number Series slot, 1 = drawn first.
---@param values table Array of numbers.
---@param color any|nil See ToHex; defaults to the palette.
function ChartMixin:SetSeries(index, values, color)
    self.Series[index] = {
        Values = values,
        Count  = values.n or #values,
        Color  = ToHex(color) or Charts.Palette[(index - 1) % #Charts.Palette + 1],
    }
    self:Draw()
end

--- Replaces all series with one.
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

---@param style number Nite.Enum.ChartStyle
function ChartMixin:SetStyle(style)
    assert(StyleMethods[style], "AuctioniteCharts: invalid ChartStyle " .. tostring(style))
    self.Style = style
    self:Draw()
end

--- Fixes the value range. Pass nil for either bound to compute it from the data.
function ChartMixin:SetRange(min, max)
    self.FixedMin, self.FixedMax = min, max
    self:Draw()
end

function ChartMixin:SetFontSize(size)
    self.FontSize = size
    self:ApplyFont()
    self:Layout()
end

--- Returns cols, rows (characters) and pixel width, height (braille dots).
function ChartMixin:GetGridSize()
    local c = self.Canvas
    return c.Cols, c.Rows, c.Width, c.Height
end
