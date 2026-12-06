local nite = Auctionite
local Frame = nite.Module.Frame
local W = Frame.Widgets

---@class Auctionite.Window : Auctionite.Component
---@field frame Auctionite.Widget?
local Window = Frame:NewComponent("Window", {
   deps = { "Widgets" },
   description = "/nite show toggles the Auctionite window",
   defaults = { Point = "CENTER", X = 0, Y = 0 },
})

---@return Auctionite.Widget # the window, created on the first call
function Window:Get()
   if self.frame then return self.frame end
   local frame = W:Create("Window", UIParent, { name = "AuctioniteWindow", title = "Auctionite", width = 600, height = 420 })
   local pos = self.config
   frame:ClearAllPoints()
   frame:SetPoint(pos.Point, UIParent, pos.Point, pos.X, pos.Y)
   frame:HookScript("OnDragStop", function(f)
      local point, _, _, x, y = f:GetPoint(1)
      pos.Point, pos.X, pos.Y = point, x, y
   end)
   self.frame = frame
   return frame
end

function Window:Toggle()
   local frame = self:Get()
   frame:SetShown(not frame:IsShown())
end

-- WARN: /nite show is a debug command (X-Auctionite-DebugCommands), so the window closes with debug mode.
function Window:OnEnable()
   self:RegisterMessage("ConfigChanged", function(_, path, value)
      if path == nite.Name .. ".Debug" and not value and self.frame then self.frame:Hide() end
   end)
end

nite:RegisterCommand("show", function() Window:Toggle() end, "toggle the Auctionite window", Window)
