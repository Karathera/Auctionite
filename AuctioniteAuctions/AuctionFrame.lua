-- WARN: only hooksecurefunc / HookScript are used on Blizzard frames. Never replace a Blizzard method here;
-- AuctionHouseFrame is a UIPanel and replaced methods taint the panel manager.
local nite = Auctionite
local Auctions = nite.Module.Auctions

-- WARN: the overlay targets Blizzard_AuctionHouseUI, which only Modern-backend clients load. Classic Era and
-- TBC Anniversary keep Blizzard's legacy AuctionFrame until a Legacy overlay exists.
-- WARN: the tab containers are empty, so the overlay shows only in debug mode; Blizzard's Auction House works
-- as usual otherwise. Remove the debug condition once the tabs have content.
---@class Auctionite.AuctionFrame : Auctionite.Component
---@field frame Frame the overlay
---@field blizzard Frame? AuctionHouseFrame once attached
---@field tabs table<string, Frame> tab key to container
---@field tabKeys string[] by Blizzard tab index
---@field mergedKey string the container key while MergeTabs is on
local AuctionFrame = Auctions:NewComponent("AuctionFrame", {
   requires = { "Auctionite.Module.Auctions.AH.ModernAPI" },
   toggleable = true,
   description = "Overlays AuctionHouseFrame and owns the tab containers",
   defaults = {
      HideBlizzardContent = true,
      MergeTabs = true,
      -- WARN: insets derived from Blizzard's anchors (SearchBar at y = -29; MoneyFrameBorder 6 + 19 high, + 2).
      Layout = { Left = 4, Right = 4, Top = 29, Bottom = 27 },
   },
})

-- WARN: the index is the Blizzard tab index (AuctionHouseFrame.Tabs = BuyTab, SellTab, AuctionsTab).
local TAB_KEYS = { "buy", "sell", "auctions" }
local MERGED_KEY = "auctionite"
-- WARN: these must match the parentKeys in Frames/AuctionFrame.xml.
local CONTAINER_KEYS = { buy = "BuyTab", sell = "SellTab", auctions = "AuctionsTab", auctionite = "AuctioniteTab" }

AuctionFrame.tabKeys = TAB_KEYS
AuctionFrame.mergedKey = MERGED_KEY
AuctionFrame.tabs = {}

function AuctionFrame:OnInitialize()
   -- WARN: the one unnamed Auctionite frame: it is re-parented into Blizzard's AuctionHouseFrame, and
   -- staying anonymous keeps it (and its tab containers) out of the global namespace Blizzard's UI uses.
   self.frame = self:OwnFrame(CreateFrame("Frame", nil, UIParent, "AuctioniteAuctionFrameTemplate"))
   self.frame:Hide()
   for key, parentKey in pairs(CONTAINER_KEYS) do self.tabs[key] = self.frame[parentKey] end
end

function AuctionFrame:OnEnable()
   self:RegisterEvent("ADDON_LOADED", function(_, name)
      if name == "Blizzard_AuctionHouseUI" then self:TryAttach() end
   end)
   self:RegisterMessage("ConfigChanged", function(_, path)
      if path == nite.Name .. ".Debug" then self:Refresh() end
   end)
   self:RegisterEvent("AUCTION_HOUSE_SHOW", self.TryAttach)
   self:TryAttach()
   -- WARN: after a re-enable the frame is already attached, so TryAttach does nothing; Refresh hides
   -- Blizzard's content again and picks the active tab.
   self:Refresh()
end

function AuctionFrame:OnDisable()
   self:RestoreBlizzard()
   self:SetState("ActiveTab", nil)
end

function AuctionFrame:ApplyConfig()
   if not self.blizzard then return end
   self:Layout()
   if not self.config.HideBlizzardContent then self:RestoreBlizzard() end
   self:Refresh()
end

---@return Frame # the overlay
function AuctionFrame:GetFrame() return self.frame end
---@return Frame? # AuctionHouseFrame once attached
function AuctionFrame:GetBlizzardFrame() return self.blizzard end
---@param key string buy, sell, auctions or auctionite
---@return Frame? # the tab container
function AuctionFrame:GetTab(key) return self.tabs[key] end
---@return string? # the tab key
---@return Frame? # the tab container
function AuctionFrame:GetActiveTab()
   local key = self.state.ActiveTab
   return key, key and self.tabs[key]
end

---------------------------------------------------------------------------
-- Attaching
---------------------------------------------------------------------------

-- WARN: Blizzard_AuctionHouseUI is load-on-demand, so AuctionHouseFrame does not exist until the
-- first Auction House visit (or an explicit load). TryAttach is safe to call any time. Auctionite normally
-- loads this add-on from inside AUCTION_HOUSE_SHOW or the Blizzard add-on's ADDON_LOADED, after which
-- OnEnable attaches at once; the callbacks cover loading it earlier (/nite load) than the Auction House.
function AuctionFrame:TryAttach()
   local ah = _G.AuctionHouseFrame
   if self.blizzard or not self.isEnabled or not ah then return end
   self.blizzard = ah
   self.frame:SetParent(ah)
   self.frame:SetFrameLevel(ah:GetFrameLevel() + 20)
   self:Layout()
   self:InstallHooks()
   self:Refresh()
   self:SetState("Attached", true)
   nite:SendMessage("Attached", self.frame, ah)
end

function AuctionFrame:Layout()
   local ah, layout = self.blizzard, self.config.Layout
   if not ah then return end
   self.frame:ClearAllPoints()
   self.frame:SetPoint("TOPLEFT", ah, "TOPLEFT", layout.Left, -layout.Top)
   self.frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -layout.Right, layout.Bottom)
end

-- WARN: goes through SetConfig, so ConfigChanged is sent and ApplyConfig re-anchors the frame.
---@param side string Left, Right, Top or Bottom
---@param pixels number
function AuctionFrame:SetLayout(side, pixels)
   self:SetConfig("Layout." .. side, pixels)
end

---@param component Auctionite.AuctionFrame
---@param content Frame
local function HideIfHiding(component, content)
   if component:IsHidingBlizzard() then content:Hide() end
end

function AuctionFrame:InstallHooks()
   local ah = self.blizzard

   -- WARN: SetDisplayMode returns early when the mode did not change, but post-hooks still run.
   self:Hook(ah, "SetDisplayMode", self.Refresh)
   self:HookScript(ah, "OnShow", self.Refresh)

   for _, names in pairs(AuctionHouseFrameDisplayMode) do
      for _, name in ipairs(names) do self:HookScript(ah[name], "OnShow", HideIfHiding) end
   end
end

---------------------------------------------------------------------------
-- Blizzard content
---------------------------------------------------------------------------

---@return boolean # attached, enabled and in debug mode
function AuctionFrame:IsActive()
   return self.isEnabled and self.blizzard ~= nil and nite:IsDebug()
end

---@return boolean
function AuctionFrame:IsHidingBlizzard()
   return self:IsActive() and self.config.HideBlizzardContent
end

function AuctionFrame:HideBlizzardContent()
   local ah = self.blizzard
   for _, names in pairs(AuctionHouseFrameDisplayMode) do
      for _, name in ipairs(names) do
         if ah[name]:IsShown() then ah[name]:Hide() end
      end
   end
end

-- WARN: Blizzard sets up its tab buttons once in OnLoad and never shows or hides them after
-- (no PanelTemplates_HideTab or ShowTab in Blizzard_AuctionHouseUI), so a hidden button stays hidden until
-- Auctionite shows it. Only Hide and Show are called: nothing is written into Blizzard's tables.
---@param shown boolean
function AuctionFrame:SetBlizzardTabsShown(shown)
   for _, tab in ipairs(self.blizzard.Tabs) do
      if tab:IsShown() ~= shown then tab:SetShown(shown) end
   end
end

-- WARN: calling ah:SetDisplayMode(sameMode) would do nothing, so the current mode's frames are shown directly.
function AuctionFrame:RestoreBlizzard()
   local ah = self.blizzard
   if not ah then return end
   self:SetBlizzardTabsShown(true)
   local mode = ah:GetDisplayMode()
   if not mode then return end
   for _, name in ipairs(mode) do ah[name]:Show() end
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------

-- WARN: ItemBuy and CommoditiesBuy are not in Blizzard's tabsForDisplayMode, but the Buy tab stays
-- selected for them, so the selected tab index is the reliable source.
---@return string # auctionite while MergeTabs is on, otherwise the tab key of Blizzard's selected tab
function AuctionFrame:ResolveTab()
   if self.config.MergeTabs then return MERGED_KEY end
   return TAB_KEYS[PanelTemplates_GetSelectedTab(self.blizzard) or 1]
end

---@param key string
function AuctionFrame:ActivateTab(key)
   local previous = self.state.ActiveTab
   for otherKey, container in pairs(self.tabs) do
      if otherKey ~= key and container:IsShown() then
         container:Hide()
         nite:SendMessage("TabHidden", otherKey, container)
      end
   end
   self:SetState("ActiveTab", key)
   local container = self.tabs[key]
   if not container:IsShown() then
      container:Show()
      nite:SendMessage("TabShown", key, container, previous)
   end
end

---@param key string
function AuctionFrame:SelectTab(key)
   for index, tabKey in ipairs(TAB_KEYS) do
      if tabKey == key then self.blizzard.Tabs[index]:Click() end
   end
end

-- WARN: only on the change from active to inactive, so Blizzard's own display mode changes are left alone.
function AuctionFrame:Deactivate()
   if not self.frame:IsShown() then return end
   for key, container in pairs(self.tabs) do
      if container:IsShown() then
         container:Hide()
         nite:SendMessage("TabHidden", key, container)
      end
   end
   self:SetState("ActiveTab", nil)
   self.frame:Hide()
   self:RestoreBlizzard()
end

function AuctionFrame:Refresh()
   if not (self.isEnabled and self.blizzard) then return end
   if not self:IsActive() then return self:Deactivate() end
   self.frame:Show()
   if self.config.HideBlizzardContent then self:HideBlizzardContent() end
   self:SetBlizzardTabsShown(not self.config.MergeTabs)
   self:ActivateTab(self:ResolveTab())
end

-- WARN: each builder gets its own panel, owned by the component that registered it, so turning that
-- component off hides what it built without touching the container or other components' panels.
---@param key string buy, sell, auctions or auctionite
---@param builder fun(panel: Frame, auctionFrame: Auctionite.AuctionFrame)
---@param owner Auctionite.Component the component that owns the panel
---@return Frame # the panel, built once per builder
function AuctionFrame:OnTabInit(key, builder, owner)
   local container = assert(self.tabs[key], "Auctionite: unknown tab '" .. tostring(key) .. "'")
   assert(type(owner) == "table" and owner.OwnFrame, "Auctionite: OnTabInit needs the owning component")
   container.panels = container.panels or {}
   if container.panels[builder] then return container.panels[builder] end
   local panel = owner:OwnFrame(CreateFrame("Frame", nil, container))
   panel:SetAllPoints(container)
   container.panels[builder] = panel
   nite.SafeCall(builder, panel, self)
   return panel
end

nite:RegisterCommand("layout", function(arg)
   local side, pixels = arg:match("^(%a+)%s+(-?%d+)$")
   side = side and (side:sub(1, 1):upper() .. side:sub(2):lower())
   if side and AuctionFrame.config.Layout[side] then
      AuctionFrame:SetLayout(side, tonumber(pixels))
   else
      local layout = AuctionFrame.config.Layout
      nite:Print(("left=%d right=%d top=%d bottom=%d"):format(layout.Left, layout.Right, layout.Top, layout.Bottom))
   end
end, "layout <left|right|top|bottom> <pixels>", AuctionFrame)
