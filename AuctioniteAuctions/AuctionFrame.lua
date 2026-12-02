-- WARN: only hooksecurefunc / HookScript are used on Blizzard frames. Never replace a Blizzard method here;
-- AuctionHouseFrame is a UIPanel and replaced methods taint the panel manager.
local nite = Auctionite
local Auctions = nite.Module.Auctions

local AuctionFrame = Auctions:NewComponent("AuctionFrame", {
    toggleable = true,
    description = "Overlays AuctionHouseFrame and owns the tab containers",
    defaults = {
        HideBlizzardContent = true,
        -- WARN: insets derived from Blizzard's anchors (SearchBar at y = -29; MoneyFrameBorder 6 + 19 high, + 2).
        Layout = { Left = 4, Right = 4, Top = 29, Bottom = 27 },
    },
})

-- WARN: the index is the Blizzard tab index (AuctionHouseFrame.Tabs = BuyTab, SellTab, AuctionsTab).
local TAB_KEYS = { "buy", "sell", "auctions" }
-- WARN: these must match the parentKeys in Frames/AuctionFrame.xml.
local CONTAINER_KEYS = { buy = "BuyTab", sell = "SellTab", auctions = "AuctionsTab" }

AuctionFrame.tabKeys = TAB_KEYS
AuctionFrame.tabs = {}

function AuctionFrame:OnInitialize()
    -- WARN: the one unnamed Auctionite frame: it is re-parented into Blizzard's AuctionHouseFrame, and
    -- staying anonymous keeps it (and its tab containers) out of the global namespace Blizzard's UI uses.
    self.frame = CreateFrame("Frame", nil, UIParent, "AuctioniteAuctionFrameTemplate")
    self.frame:Hide()
    for key, parentKey in pairs(CONTAINER_KEYS) do self.tabs[key] = self.frame[parentKey] end

    nite:RegisterCallback("ADDON_LOADED", function(name)
        if name == "Blizzard_AuctionHouseUI" then self:TryAttach() end
    end)
    nite:RegisterCallback("AUCTION_HOUSE_SHOW", function() self:TryAttach() end)
end

function AuctionFrame:OnEnable()
    self:TryAttach()
end

function AuctionFrame:OnDisable()
    self.frame:Hide()
    self:RestoreBlizzard()
end

function AuctionFrame:GetFrame() return self.frame end
function AuctionFrame:GetBlizzardFrame() return self.blizzard end
function AuctionFrame:GetTab(key) return self.tabs[key] end
function AuctionFrame:GetActiveTab() return self.activeTab, self.tabs[self.activeTab] end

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
    nite:Fire("Attached", self.frame, ah)
end

function AuctionFrame:Layout()
    local ah, layout = self.blizzard, self.config.Layout
    if not ah then return end
    self.frame:ClearAllPoints()
    self.frame:SetPoint("TOPLEFT", ah, "TOPLEFT", layout.Left, -layout.Top)
    self.frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -layout.Right, layout.Bottom)
end

function AuctionFrame:SetLayout(side, pixels)
    self.config.Layout[side] = pixels
    self:Layout()
end

function AuctionFrame:InstallHooks()
    if self.hooked then return end
    self.hooked = true
    local ah = self.blizzard

    -- WARN: SetDisplayMode returns early when the mode did not change, but post-hooks still run.
    hooksecurefunc(ah, "SetDisplayMode", function() self:Refresh() end)
    ah:HookScript("OnShow", function() self:Refresh() end)

    for _, names in pairs(AuctionHouseFrameDisplayMode) do
        for _, name in ipairs(names) do
            ah[name]:HookScript("OnShow", function(content)
                if self:IsHidingBlizzard() then content:Hide() end
            end)
        end
    end
end

---------------------------------------------------------------------------
-- Blizzard content
---------------------------------------------------------------------------

function AuctionFrame:IsHidingBlizzard()
    return self.isEnabled and self.blizzard ~= nil and self.config.HideBlizzardContent
end

function AuctionFrame:HideBlizzardContent()
    local ah = self.blizzard
    for _, names in pairs(AuctionHouseFrameDisplayMode) do
        for _, name in ipairs(names) do
            if ah[name]:IsShown() then ah[name]:Hide() end
        end
    end
end

-- WARN: calling ah:SetDisplayMode(sameMode) would do nothing, so the current mode's frames are shown directly.
function AuctionFrame:RestoreBlizzard()
    local ah = self.blizzard
    local mode = ah and ah:GetDisplayMode()
    if not mode then return end
    for _, name in ipairs(mode) do ah[name]:Show() end
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------

-- WARN: ItemBuy and CommoditiesBuy are not in Blizzard's tabsForDisplayMode, but the Buy tab stays
-- selected for them, so the selected tab index is the reliable source.
function AuctionFrame:ResolveTab()
    return TAB_KEYS[PanelTemplates_GetSelectedTab(self.blizzard) or 1]
end

function AuctionFrame:ActivateTab(key)
    local previous = self.activeTab
    for otherKey, container in pairs(self.tabs) do
        if otherKey ~= key and container:IsShown() then
            container:Hide()
            nite:Fire("TabHidden", otherKey, container)
        end
    end
    self.activeTab = key
    local container = self.tabs[key]
    if not container:IsShown() then
        container:Show()
        nite:Fire("TabShown", key, container, previous)
    end
end

function AuctionFrame:SelectTab(key)
    for index, tabKey in ipairs(TAB_KEYS) do
        if tabKey == key then self.blizzard.Tabs[index]:Click() end
    end
end

function AuctionFrame:Refresh()
    if not (self.isEnabled and self.blizzard) then return end
    self.frame:Show()
    if self.config.HideBlizzardContent then self:HideBlizzardContent() end
    self:ActivateTab(self:ResolveTab())
end

function AuctionFrame:OnTabInit(key, builder)
    local container = assert(self.tabs[key], "Auctionite: unknown tab '" .. tostring(key) .. "'")
    container.builders = container.builders or {}
    if container.builders[builder] then return end
    container.builders[builder] = true
    nite.SafeCall(builder, container, self)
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

---------------------------------------------------------------------------
-- Tabs module: build your UI in these functions
---------------------------------------------------------------------------

local Tabs = Auctions:NewComponent("Tabs", {
    deps = { "AuctionFrame" },
    toggleable = true,
    description = "Builders for the buy, sell and auctions tab containers",
})

function Tabs.Buy(container, frame)
end

function Tabs.Sell(container, frame)
end

function Tabs.Auctions(container, frame)
end

function Tabs:OnEnable()
    AuctionFrame:OnTabInit("buy", self.Buy)
    AuctionFrame:OnTabInit("sell", self.Sell)
    AuctionFrame:OnTabInit("auctions", self.Auctions)
end

---------------------------------------------------------------------------
-- Debug module: tint tab containers and report Blizzard frame state
---------------------------------------------------------------------------

local AH = Auctions.AH

local Debug = Auctions:NewComponent("Debug", {
    deps = { "AuctionFrame" },
    toggleable = true,
    enabledByDefault = false,
    description = "Tints tab containers; /nite state prints frame state",
})

local TINTS = {
    buy = { 0.2, 0.6, 1, 0.15 },
    sell = { 0.2, 1, 0.4, 0.15 },
    auctions = { 1, 0.6, 0.2, 0.15 },
}

function Debug:SetTint(shown)
    for key, container in pairs(AuctionFrame.tabs) do
        container.DebugBackground:SetColorTexture(unpack(TINTS[key]))
        container.DebugBackground:SetShown(shown)
    end
end

function Debug:OnEnable() self:SetTint(true) end
function Debug:OnDisable() self:SetTint(false) end

nite:RegisterCommand("state", function()
    local ah = AuctionFrame:GetBlizzardFrame()
    if not ah then return nite:Print("AuctionHouseFrame not attached yet") end
    nite:Print("active tab:", tostring(AuctionFrame:GetActiveTab()),
        "| Blizzard tab:", tostring(PanelTemplates_GetSelectedTab(ah)),
        "| AH open:", tostring(AH:IsOpen()))
end, "print attach and tab state", Debug)
