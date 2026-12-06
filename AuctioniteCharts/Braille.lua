local _, ns = ...

local floor = math.floor
local abs = math.abs
local concat = table.concat

local Braille = {}
ns.Braille = Braille

-- WARN: the bottom row is dots 7 and 8 (0x40, 0x80), not the next bits after the top three rows.
local DOT_BITS = {
   [0] = { [0] = 0x01, [1] = 0x02, [2] = 0x04, [3] = 0x40 },
   [1] = { [0] = 0x08, [1] = 0x10, [2] = 0x20, [3] = 0x80 },
}

---@param mask integer 0 to 255, one bit per dot
---@return string # the UTF-8 braille glyph
function Braille.Encode(mask)
   return string.char(0xE2, 0xA0 + floor(mask / 64), 0x80 + mask % 64)
end

local Glyphs = {}
for mask = 0, 255 do
   Glyphs[mask] = Braille.Encode(mask)
end
Braille.Glyphs = Glyphs
-- WARN: empty cells must use U+2800, not a space, or columns stop lining up.
Braille.Blank  = Glyphs[0]
Braille.Full   = Glyphs[255]

----------------------------------------------------------------------
-- Canvas
----------------------------------------------------------------------

---@class Auctionite.BrailleCanvas
---@field cols integer
---@field rows integer
---@field width integer dots across, cols * 2
---@field height integer dots down, rows * 4
---@field bits integer[] dot mask per glyph
---@field owner table<integer, string> color per glyph
local Canvas = {}
Canvas.__index = Canvas
Braille.Canvas = Canvas

---@param cols integer? glyph columns
---@param rows integer? glyph rows
---@return Auctionite.BrailleCanvas
function Braille.NewCanvas(cols, rows)
   local canvas = setmetatable({ bits = {}, owner = {} }, Canvas)
   canvas:Resize(cols or 0, rows or 0)
   return canvas
end

---@param cols number
---@param rows number
function Canvas:Resize(cols, rows)
   self.cols   = math.max(floor(cols), 0)
   self.rows   = math.max(floor(rows), 0)
   self.width  = self.cols * 2
   self.height = self.rows * 4
   self:Clear()
end

function Canvas:Clear()
   local bits, owner = self.bits, self.owner
   for i = #bits, 1, -1 do
      bits[i] = nil
   end
   for k in pairs(owner) do
      owner[k] = nil
   end
   for i = 1, self.cols * self.rows do
      bits[i] = 0
   end
end

---@param x number dot column, from 0
---@param y number dot row, from 0 at the top
---@param color string? RRGGBB of the glyph
function Canvas:SetDot(x, y, color)
   x, y = floor(x), floor(y)
   if x < 0 or y < 0 or x >= self.width or y >= self.height then
      return
   end
   local index = floor(y / 4) * self.cols + floor(x / 2) + 1
   local bit = DOT_BITS[x % 2][y % 4]
   local mask = self.bits[index]
   -- WARN: arithmetic instead of bit.bor so this file also runs in plain Lua 5.1 tests.
   if floor(mask / bit) % 2 == 0 then
      self.bits[index] = mask + bit
   end
   if color then
      self.owner[index] = color
   end
end

---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param color string?
function Canvas:Line(x0, y0, x1, y1, color)
   x0, y0, x1, y1 = floor(x0), floor(y0), floor(x1), floor(y1)
   local dx, dy = abs(x1 - x0), -abs(y1 - y0)
   local sx = x0 < x1 and 1 or -1
   local sy = y0 < y1 and 1 or -1
   local err = dx + dy
   while true do
      self:SetDot(x0, y0, color)
      if x0 == x1 and y0 == y1 then break end
      local e2 = 2 * err
      if e2 >= dy then err = err + dy; x0 = x0 + sx end
      if e2 <= dx then err = err + dx; y0 = y0 + sy end
   end
end

---@param x number
---@param y0 number
---@param y1 number
---@param color string?
function Canvas:VLine(x, y0, y1, color)
   if y0 > y1 then y0, y1 = y1, y0 end
   for y = y0, y1 do
      self:SetDot(x, y, color)
   end
end

---@param colorize boolean? wrap glyphs in their color codes
---@return string # rows of glyphs joined by newlines
function Canvas:Render(colorize)
   local lines = {}
   local parts = {}
   local cols, bits, owner = self.cols, self.bits, self.owner
   for row = 0, self.rows - 1 do
      local n = 0
      local current
      for col = 1, cols do
         local index = row * cols + col
         local mask = bits[index]
         if colorize and mask > 0 then
            local color = owner[index]
            if color ~= current then
               if current then n = n + 1; parts[n] = "|r" end
               if color then n = n + 1; parts[n] = "|cff" .. color end
               current = color
            end
         end
         n = n + 1
         parts[n] = Glyphs[mask]
      end
      if current then n = n + 1; parts[n] = "|r" end
      lines[row + 1] = concat(parts, "", 1, n)
   end
   return concat(lines, "\n")
end

----------------------------------------------------------------------
-- Plotting (values -> pixels)
----------------------------------------------------------------------

---@param value number
---@param min number
---@param max number
---@return integer # dot row, max at 0
function Canvas:ScaleY(value, min, max)
   local h = self.height - 1
   if max == min then
      return floor(h / 2)
   end
   local y = floor((max - value) / (max - min) * h + 0.5)
   if y < 0 then return 0 elseif y > h then return h end
   return y
end

---@param i integer value index, from 1
---@param n integer value count
---@return integer # dot column
function Canvas:ScaleX(i, n)
   if n <= 1 then return 0 end
   return floor((i - 1) * (self.width - 1) / (n - 1) + 0.5)
end

---@param values table values[1..n]; nil is a gap
---@param n integer
---@param min number
---@param max number
---@param color string?
function Canvas:PlotLine(values, n, min, max, color)
   local px, py
   for i = 1, n do
      local v = values[i]
      if v ~= nil then
         local x, y = self:ScaleX(i, n), self:ScaleY(v, min, max)
         if px then
            self:Line(px, py, x, y, color)
         else
            self:SetDot(x, y, color)
         end
         px, py = x, y
      else
         px, py = nil, nil
      end
   end
end

---@param values table values[1..n]; nil is a gap
---@param n integer
---@param min number
---@param max number
---@param color string?
function Canvas:PlotPoints(values, n, min, max, color)
   for i = 1, n do
      local v = values[i]
      if v ~= nil then
         self:SetDot(self:ScaleX(i, n), self:ScaleY(v, min, max), color)
      end
   end
end

---@param values table values[1..n]; nil is a gap
---@param n integer
---@param min number
---@param max number
---@param color string?
function Canvas:PlotBars(values, n, min, max, color)
   if n < 1 then return end
   local width = self.width
   local base = (min < 0 and max > 0) and self:ScaleY(0, min, max) or (self.height - 1)
   local gap = width / n >= 3
   for x = 0, width - 1 do
      local i = floor(x * n / width) + 1
      local lastColumnOfBar = floor((x + 1) * n / width) + 1 ~= i
      local v = values[i]
      if v ~= nil and not (gap and lastColumnOfBar) then
         self:VLine(x, self:ScaleY(v, min, max), base, color)
      end
   end
end

return Braille
