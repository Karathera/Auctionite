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
