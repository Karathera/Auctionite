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

---@class Auctionite.Chart : Auctionite.Component
---@field Braille table the Braille library
---@field FontPath string
---@field Palette string[] RRGGBB colors for series without one
local Chart = Module:NewComponent("Chart", {
   description = "Braille chart widget (AuctioniteChartTemplate)",
   defaults = { FontSize = 12 },
})
Chart.Braille = Braille
Chart.FontPath = "Interface\\AddOns\\" .. addonName .. "\\Fonts\\DejaVuSansBraille.ttf"
Chart.Palette = { "33CCFF", "FFCC33", "66FF66", "FF6666", "CC66FF", "FFFFFF" }

-- WARN: only used until the font can be measured; DejaVu Sans braille glyphs are 1500/2048 em wide.
local FALLBACK_WIDTH_RATIO = 1500 / 2048

---@param color any RRGGBB text, a ColorMixin, or { r, g, b }
---@return string? # RRGGBB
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

---@class Auctionite.ChartFrame : Frame
---@field series table<integer, { Values: table, Count: integer, Color: string }>
---@field style integer Enums.ChartStyle
---@field fontSize number
---@field canvas Auctionite.BrailleCanvas
---@field fixedMin number?
---@field fixedMax number?
local ChartMixin = {}
Chart.ChartMixin = ChartMixin

---@param frame Frame an AuctioniteChartTemplate frame
function Chart:Attach(frame)
   Mixin(frame, ChartMixin)
   frame:Init()
end

---@param parent Frame?
---@param style integer? Enums.ChartStyle
---@return Auctionite.ChartFrame
function Chart:Create(parent, style)
   local chart = CreateFrame("Frame", nite.Util.NextFrameName("Chart"), parent, "AuctioniteChartTemplate")
   if style then chart:SetStyle(style) end
   return chart
end

function ChartMixin:Init()
   self.series   = {}
   self.style    = Enums.ChartStyle.Line
   -- WARN: charts can be created before the module is initialized (from XML), so config may not exist yet.
   self.fontSize = Chart.config and Chart.config.FontSize or 12
   self.canvas   = Braille.NewCanvas(0, 0)

   self:ApplyFont()
   self:SetScript("OnSizeChanged", self.Layout)
   self:SetScript("OnShow", self.Layout)
end

function ChartMixin:ApplyFont()
   local size = self.fontSize
   if not self.Text:SetFont(Chart.FontPath, size, "") then
      nite:Error("AuctioniteCharts: could not load font", Chart.FontPath)
   end
   self.Measure:SetFont(Chart.FontPath, size, "")
   self.Text:SetSpacing(0)
   self.Measure:SetSpacing(0)
end

-- WARN: measured on every layout because the bundled font may not be loaded on the first call.
---@return number # glyph width
---@return number # line height
function ChartMixin:MeasureCell()
   local m, size = self.Measure, self.fontSize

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

   local canvas = self.canvas
   if cols ~= canvas.cols or rows ~= canvas.rows then
      canvas:Resize(cols, rows)
   end
   self:Draw()
end

---@return number # min
---@return number # max
function ChartMixin:GetRange()
   if self.fixedMin and self.fixedMax then
      return self.fixedMin, self.fixedMax
   end
   local min, max
   for _, series in pairs(self.series) do
      for i = 1, series.Count do
         local v = series.Values[i]
         if v ~= nil then
            if not min or v < min then min = v end
            if not max or v > max then max = v end
         end
      end
   end
   min, max = self.fixedMin or min or 0, self.fixedMax or max or 0
   if self.style == Enums.ChartStyle.Bar and not self.fixedMin and min > 0 then
      min = 0
   end
   return min, max
end

function ChartMixin:Draw()
   local canvas = self.canvas
   canvas:Clear()

   if canvas.cols > 0 and canvas.rows > 0 then
      local min, max = self:GetRange()
      local method = StyleMethods[self.style]
      local indexes = {}
      for index in pairs(self.series) do indexes[#indexes + 1] = index end
      table.sort(indexes)
      for _, index in ipairs(indexes) do
         local series = self.series[index]
         canvas[method](canvas, series.Values, series.Count, min, max, series.Color)
      end
   end

   self.Text:SetText(canvas:Render(true))
end

---------------------------------------------------------------------------
-- Public chart API
---------------------------------------------------------------------------

---@param index integer
---@param values table values[1..n]; n is values.n or #values
---@param color string|table? RRGGBB, a ColorMixin or { r, g, b }; nil takes the palette color
function ChartMixin:SetSeries(index, values, color)
   self.series[index] = {
      Values = values,
      Count  = values.n or #values,
      Color  = ToHex(color) or Chart.Palette[(index - 1) % #Chart.Palette + 1],
   }
   self:Draw()
end

---@param values table values[1..n]; n is values.n or #values
---@param color string|table? RRGGBB, a ColorMixin or { r, g, b }; nil takes the palette color
function ChartMixin:SetData(values, color)
   wipe(self.series)
   self:SetSeries(1, values, color)
end

---@param index integer
function ChartMixin:RemoveSeries(index)
   self.series[index] = nil
   self:Draw()
end

function ChartMixin:ClearSeries()
   wipe(self.series)
   self:Draw()
end

---@param style integer Enums.ChartStyle
function ChartMixin:SetStyle(style)
   assert(StyleMethods[style], "AuctioniteCharts: invalid ChartStyle " .. tostring(style))
   self.style = style
   self:Draw()
end

---@param min number? nil follows the data
---@param max number? nil follows the data
function ChartMixin:SetRange(min, max)
   self.fixedMin, self.fixedMax = min, max
   self:Draw()
end

---@param size number
function ChartMixin:SetFontSize(size)
   self.fontSize = size
   self:ApplyFont()
   self:Layout()
end

---@return integer # glyph columns
---@return integer # glyph rows
---@return integer # dots across
---@return integer # dots down
function ChartMixin:GetGridSize()
   local c = self.canvas
   return c.cols, c.rows, c.width, c.height
end
