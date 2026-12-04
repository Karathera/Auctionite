-- Run from the repository root: lua5.1 tests/test_auctions.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")

local files = {
   Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
   AuctioniteAuctions = { "AuctioniteAuctions/AH.lua", "AuctioniteAuctions/AuctionFrame.lua",
                          "AuctioniteAuctions/Tabs.lua", "AuctioniteAuctions/Debug.lua" },
}
local env = H.NewPeer("Alice", {
   files = files,
   addons = { { name = "AuctioniteAuctions", module = "1" } },
   cfg = { version = 1 },
})
local nite = env.Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame, Tabs = Auctions.AuctionFrame, Auctions.Tabs
assert(AuctionFrame.isEnabled and Tabs.isEnabled, "components enabled at login")

-- a minimal AuctionHouseFrame: display modes name content frames, the Tabs list gives the selected tab
env.AuctionHouseFrameDisplayMode = { Buy = { "BrowseResultsFrame" }, Sell = { "ItemSellFrame" } }
local ah = env.CreateFrame("Frame")
ah.BrowseResultsFrame, ah.ItemSellFrame = env.CreateFrame("Frame"), env.CreateFrame("Frame")
ah.Tabs = { env.CreateFrame("Frame"), env.CreateFrame("Frame"), env.CreateFrame("Frame") }
ah.selected, ah.mode = 1, env.AuctionHouseFrameDisplayMode.Buy
function ah:GetFrameLevel() return 1 end
function ah:GetDisplayMode() return self.mode end
function ah:SetDisplayMode(mode) self.mode = mode end
env.PanelTemplates_GetSelectedTab = function(frame) return frame.selected end
env.AuctionHouseFrame = ah
env.FireEvent("AUCTION_HOUSE_SHOW")

assert(AuctionFrame:GetBlizzardFrame() == ah and AuctionFrame.frame:IsShown(), "attached and shown")
assert(not ah.BrowseResultsFrame:IsShown(), "Blizzard content hidden")
local buyPanel = AuctionFrame.tabs.buy.panels[Tabs.Buy]
assert(buyPanel and buyPanel:IsShown() and Tabs.frames[buyPanel] ~= nil, "Tabs owns its buy panel")

-- turning Tabs off hides only its panels; the container stays
env.SlashCmdList.AUCTIONITE("disable Tabs")
assert(not buyPanel:IsShown() and AuctionFrame.tabs.buy:IsShown(), "panel hidden, container kept")
env.SlashCmdList.AUCTIONITE("enable Tabs")
assert(buyPanel:IsShown() and AuctionFrame.tabs.buy.panels[Tabs.Buy] == buyPanel, "same panel shown again")

-- turning AuctionFrame off hides the overlay and gives Blizzard's content back; hooks go quiet
env.SlashCmdList.AUCTIONITE("disable AuctionFrame")
assert(not Tabs.isEnabled and not buyPanel:IsShown(), "Tabs cascaded off")
assert(not AuctionFrame.frame:IsShown() and ah.BrowseResultsFrame:IsShown(), "overlay hidden, Blizzard restored")
ah.ItemSellFrame:Show()
assert(ah.ItemSellFrame:IsShown(), "OnShow hook inactive while disabled")
ah:SetDisplayMode(env.AuctionHouseFrameDisplayMode.Buy)
assert(not AuctionFrame.frame:IsShown(), "SetDisplayMode hook inactive while disabled")

-- turning it on again restores the overlay at once and re-hides Blizzard's content
env.SlashCmdList.AUCTIONITE("enable AuctionFrame")
assert(AuctionFrame.frame:IsShown() and not ah.BrowseResultsFrame:IsShown(), "overlay back, Blizzard hidden")
assert(Tabs.isEnabled and buyPanel:IsShown(), "Tabs came back with its panel")
ah.ItemSellFrame:Show()
assert(not ah.ItemSellFrame:IsShown(), "OnShow hook active again, installed once")

-- classic gaps: bag count, sample link and item button fall back on clients that lack the newer API
local AH = Auctions.AH
local bags = {}
env.C_Container = { GetContainerNumSlots = function(bag) bags[#bags + 1] = bag return 0 end }
env.NUM_BAG_SLOTS, env.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4, nil
AH:GetSellableItems()
assert(#bags == 5 and bags[5] == 4, "NUM_BAG_SLOTS without a reagent bag: " .. #bags)
bags = {}
env.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
AH:GetSellableItems()
assert(#bags == 6 and bags[6] == 5, "reagent bag included where the client has one")

nite.API.GetItemInfo = function(id) return "Item " .. id, "base:" .. id end
assert(AH:GetItemKeySampleLink({ itemID = 9 }) == "base:9", "base link where GetItemKeySampleLink is missing")
env.C_AuctionHouse.GetItemKeySampleLink = function(key) return "sample:" .. key.itemID end
assert(AH:GetItemKeySampleLink({ itemID = 9 }) == "sample:9", "the real API where it exists")

local ui = H.NewPeer("Cara", {
   files = {
      Auctionite = files.Auctionite,
      AuctioniteFrame = { "AuctioniteFrame/Widgets.lua" },
      AuctioniteAuctions = { "AuctioniteAuctions/AH.lua" },
   },
   addons = { { name = "AuctioniteFrame", module = "1" }, { name = "AuctioniteAuctions", module = "1" } },
   cfg = { version = 1 },
})
local set = {}
ui.SetItemButtonTexture = function(_, texture) set.texture = texture end
ui.SetItemButtonQuality = function(_, quality) set.quality = quality end
ui.SetItemButtonCount = function(_, count) set.count = count end
ui.C_AuctionHouse.GetItemKeyInfo = function() return { iconFileID = 7, quality = 3 } end
local button = ui.Auctionite.Module.Frame.Widgets:Create("ItemButton", nil, {})
button.Reset = function() end
button:SetItemKey({ itemID = 5 }, 2)
assert(set.texture == 7 and set.quality == 3 and set.count == 2, "item button uses the globals every client has")

-- a client without C_AuctionHouse: the overlay and what builds on it are unsupported, AH still runs
local old = H.NewPeer("Bob", {
   files = files,
   addons = { { name = "AuctioniteAuctions", module = "1" } },
   cfg = { version = 1 },
   legacyAH = true,
})
local legacy = old.Auctionite.Module.Auctions
assert(legacy.AuctionFrame.unsupported == "needs C_AuctionHouse" and not legacy.AuctionFrame.isEnabled)
assert(legacy.Tabs.unsupported == "needs unsupported component Auctions.AuctionFrame" and not legacy.Tabs.isEnabled)
assert(legacy.Debug.unsupported and legacy.AH.isEnabled, "AH runs without C_AuctionHouse")
for _, line in ipairs(old.printed) do
   assert(not line:find("skipped", 1, true), "no error for unsupported: " .. line)
end

print("auctions tests passed")
