-- Run from the repository root: lua5.1 tests/test_charts.lua
local root = (arg[0]:match("^(.-)tests/[^/]*$") or "")
local ns = {}
local B = assert(loadfile(root .. "AuctioniteCharts/Braille.lua"))("AuctioniteCharts", ns)

-- Encoding checks
assert(B.Encode(0) == "\226\160\128", "U+2800")
assert(B.Encode(255) == "\226\163\191", "U+28FF")
assert(B.Encode(0x47) == "\226\161\135", "U+2847")
local c = B.NewCanvas(2, 1)
c:SetDot(0,0); c:SetDot(0,3); c:SetDot(1,1); c:SetDot(3,3)
assert(c.bits[1] == 0x01 + 0x40 + 0x10, "bits " .. c.bits[1]); assert(c.bits[2] == 0x80)
c:SetDot(0,0) -- idempotent
assert(c.bits[1] == 0x51)
c:SetDot(-1,0); c:SetDot(4,0); c:SetDot(0,4) -- out of bounds ignored

-- Mock WoW API
local function newFS() local fs = {text=""}
   function fs:SetFont() return true end function fs:SetSpacing() end
   function fs:SetText(t) self.text = t end
   function fs:GetUnboundedStringWidth() local n = select(2, self.text:gsub("\226[\160-\163].", "")) return n * 8.8 end
   function fs:GetStringWidth() return self:GetUnboundedStringWidth() end
   function fs:GetStringHeight() local _, nl = self.text:gsub("\n", "") return (nl + 1) * 12 + 2 end
   return fs end
_G.Mixin = function(o, m) for k, v in pairs(m) do o[k] = v end return o end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local W, H = 300, 120
_G.CreateFrame = function(_, _, parent, template)
   local f = { Text = newFS(), Measure = newFS(), scripts = {} }
   function f:SetScript(k, fn) self.scripts[k] = fn end
   function f:GetSize() return W, H end
   _G.Auctionite.Module.Charts.Chart:Attach(f) -- template OnLoad
   return f end
local enum = {}
_G.Auctionite = { Enums = enum, Module = {}, Util = { NextFrameName = function(p) return "Auctionite" .. p .. "1" end },
   AddEnums = function(self, e) for k, v in pairs(e) do self.Enums[k] = v end end,
   RegisterModule = function(self, addon)
      local m = { name = addon:sub(11) }
      function m:NewComponent(n, opts)
         local c = { name = n, config = opts.defaults, fullName = m.name .. "." .. n }
         function c:Assert(cond, fmt, ...) if not cond then error(fmt:format(...), 2) end return cond end
         function c:Error(...) print("ERROR", ...) end
         self[n] = c
         return c
      end
      self.Module[m.name] = m
      return m
   end }
assert(loadfile(root .. "AuctioniteCharts/Chart.lua"))("AuctioniteCharts", ns)
local Charts = Auctionite.Module.Charts.Chart

local chart = Charts:Create({})
chart:Layout()
local cols, rows, pw, ph = chart:GetGridSize()
print("grid", cols, rows, pw, ph)
assert(cols == math.floor(300/8.8) and rows == math.floor(120/12))

local vals = {}
for i = 1, 40 do vals[i] = math.sin(i / 4) * 10 + i / 2 end
chart:SetSeries(1, vals)
local out = chart.Text.text
assert(out:find("|cff33CCFF"), "color escape")
local plain = chart.canvas:Render(false)
print("Line:\n" .. plain)

chart:SetData({3, 7, 2, 9, 5, 6, 1, 8})
local asLine = chart.canvas:Render(false)
chart:SetStyle(enum.ChartStyle.Bar)
local asBar = chart.canvas:Render(false)
assert(asBar ~= asLine, "SetStyle redraws in the new style")
print("Bar:\n" .. asBar)

chart:SetStyle(enum.ChartStyle.Scatter)
chart:SetSeries(2, {n = 5, 1, nil, 4, 2, 5}, {1, 0, 0})
assert(chart.series[2].Color == "FF0000")
print("Scatter (2 series):\n" .. chart.canvas:Render(false))

chart:SetStyle(enum.ChartStyle.Line)
chart:SetData({n = 6, 1, 2, nil, 4, 5, 6})
print("Line with gap:\n" .. chart.canvas:Render(false))

local autoScaled = chart.canvas:Render(false)
chart:SetRange(0, 100)
assert(chart.canvas:Render(false) ~= autoScaled, "SetRange rescales")
chart:SetRange(nil, nil)
assert(chart.canvas:Render(false) == autoScaled, "clearing the range scales to the data again")

-- Resize: grid follows the container
W, H = 100, 48; chart:Layout()
print("resized grid", chart:GetGridSize())
assert(chart.canvas.cols == 11 and chart.canvas.rows == 4)
print("all tests passed")
