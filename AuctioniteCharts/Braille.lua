--[[
    AuctioniteCharts - Braille.lua

    Pure-Lua braille canvas (no WoW API), so it can be tested outside the game.

    Each Unicode braille character (U+2800-U+28FF) is a 2x4 grid of dots, so a
    canvas of `cols` x `rows` characters has a resolution of
    (cols * 2) x (rows * 4) pixels. Pixel (0, 0) is the top-left corner.

    Dot numbering and bit values inside one character:

        col 0  col 1
        1 0x01 4 0x08   row 0
        2 0x02 5 0x10   row 1
        3 0x04 6 0x20   row 2
        7 0x40 8 0x80   row 3

    Character = U+2800 + bitmask, encoded as 3-byte UTF-8:
        0xE2, 0xA0 + floor(mask / 64), 0x80 + (mask % 64)
]]

local _, ns = ...

local floor = math.floor
local abs = math.abs
local concat = table.concat

local Braille = {}
ns.Braille = Braille

-- DOT_BITS[dx][dy] for dx 0..1, dy 0..3.
local DOT_BITS = {
    [0] = { [0] = 0x01, [1] = 0x02, [2] = 0x04, [3] = 0x40 },
    [1] = { [0] = 0x08, [1] = 0x10, [2] = 0x20, [3] = 0x80 },
}

--- Returns the UTF-8 string for braille character U+2800 + mask (0..255).
function Braille.Encode(mask)
    return string.char(0xE2, 0xA0 + floor(mask / 64), 0x80 + mask % 64)
end

-- Precomputed glyphs: Glyphs[0..255].
local Glyphs = {}
for mask = 0, 255 do
    Glyphs[mask] = Braille.Encode(mask)
end
Braille.Glyphs = Glyphs
Braille.Blank  = Glyphs[0]   -- U+2800, keeps column alignment (unlike a space)
Braille.Full   = Glyphs[255] -- U+28FF

----------------------------------------------------------------------
-- Canvas
----------------------------------------------------------------------

local Canvas = {}
Canvas.__index = Canvas
Braille.Canvas = Canvas

--- Creates a canvas of `cols` x `rows` braille characters.
function Braille.NewCanvas(cols, rows)
    local canvas = setmetatable({ Bits = {}, Owner = {} }, Canvas)
    canvas:Resize(cols or 0, rows or 0)
    return canvas
end

function Canvas:Resize(cols, rows)
    self.Cols   = math.max(floor(cols), 0)
    self.Rows   = math.max(floor(rows), 0)
    self.Width  = self.Cols * 2 -- pixels
    self.Height = self.Rows * 4 -- pixels
    self:Clear()
end

function Canvas:Clear()
    local bits, owner = self.Bits, self.Owner
    for i = #bits, 1, -1 do
        bits[i] = nil
    end
    for k in pairs(owner) do
        owner[k] = nil
    end
    for i = 1, self.Cols * self.Rows do
        bits[i] = 0
    end
end

--- Sets the pixel at (x, y). `color` tags the character for rendering;
--- the last color drawn into a character wins.
function Canvas:SetDot(x, y, color)
    x, y = floor(x), floor(y)
    if x < 0 or y < 0 or x >= self.Width or y >= self.Height then
        return
    end
    local index = floor(y / 4) * self.Cols + floor(x / 2) + 1
    local bit = DOT_BITS[x % 2][y % 4]
    local mask = self.Bits[index]
    if floor(mask / bit) % 2 == 0 then -- no bit library in plain Lua 5.1
        self.Bits[index] = mask + bit
    end
    if color then
        self.Owner[index] = color
    end
end

--- Draws a line between two pixels (Bresenham).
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

--- Draws a vertical line in column x from y0 to y1 (inclusive).
function Canvas:VLine(x, y0, y1, color)
    if y0 > y1 then y0, y1 = y1, y0 end
    for y = y0, y1 do
        self:SetDot(x, y, color)
    end
end

--- Renders the canvas as rows of braille joined by "\n".
--- If `colorize` is true, colored characters are wrapped in WoW color escapes
--- (|cffRRGGBB ... |r), using the color tags as RRGGBB hex strings.
function Canvas:Render(colorize)
    local lines = {}
    local parts = {}
    local cols, bits, owner = self.Cols, self.Bits, self.Owner
    for row = 0, self.Rows - 1 do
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

--- Maps a value to a pixel row (0 = top). Out-of-range values are clamped.
function Canvas:ScaleY(value, min, max)
    local h = self.Height - 1
    if max == min then
        return floor(h / 2)
    end
    local y = floor((max - value) / (max - min) * h + 0.5)
    if y < 0 then return 0 elseif y > h then return h end
    return y
end

--- Maps point index i (1..n) to a pixel column spread across the width.
function Canvas:ScaleX(i, n)
    if n <= 1 then return 0 end
    return floor((i - 1) * (self.Width - 1) / (n - 1) + 0.5)
end

--- Connected line; nil values leave a gap.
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

--- One dot per value.
function Canvas:PlotPoints(values, n, min, max, color)
    for i = 1, n do
        local v = values[i]
        if v ~= nil then
            self:SetDot(self:ScaleX(i, n), self:ScaleY(v, min, max), color)
        end
    end
end

--- Vertical bars from the baseline (0 if in range, else the bottom).
--- Bars at least 3 pixels wide get a 1-pixel gap between them.
function Canvas:PlotBars(values, n, min, max, color)
    if n < 1 then return end
    local width = self.Width
    local base = (min < 0 and max > 0) and self:ScaleY(0, min, max) or (self.Height - 1)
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
