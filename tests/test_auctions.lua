-- Run from the repository root: lua5.1 tests/test_auctions.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")

local files = {
   Auctionite = H.CoreFiles,
   AuctioniteData = { "AuctioniteData/Backend.lua", "AuctioniteData/AH.lua" },
   AuctioniteAuctions = { "AuctioniteAuctions/AuctionFrame.lua", "AuctioniteAuctions/Tabs.lua" },
   AuctioniteDebug = { "AuctioniteDebug/Debug.lua", "AuctioniteDebug/Overlay.lua", "AuctioniteDebug/Gallery.lua" },
}
local debugAddon = { name = "AuctioniteDebug", module = "1", lod = true, loadOn = "Auctionite.Debug",
                     commands = "state, dump" }
local env = H.NewPeer("Alice", {
   files = files,
   -- WARN: no debug commands here: the frame mock cannot build the gallery that debug mode opens.
   addons = { { name = "AuctioniteData", module = "1" },
              { name = "AuctioniteAuctions", module = "1", deps = { "AuctioniteData" } },
              { name = "AuctioniteDebug", module = "1", lod = true, loadOn = "Auctionite.Debug",
                commands = "state, dump", debugCommands = "" } },
   cfg = { version = 1 },
})
local nite = env.Auctionite
local Data, Auctions = nite.Module.Data, nite.Module.Auctions
assert(Data.description == "Auction House API wrappers and scan data", "the Data module's description")
assert(Auctions.description == "AuctionFrame overlay, tab containers and the Auctionite window",
   "the Auctions module's description")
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
-- the mock ignores the XML hidden="true" of AuctioniteTabContainerTemplate; anchors are recorded as y offsets
local function RecordAnchors(container)
   function container:ClearAllPoints() self.at = {} end
   function container:SetPoint(point, _, _, _, y) self.at[point] = y end
end
for _, container in pairs(AuctionFrame.tabs) do container:Hide() RecordAnchors(container) end
AuctionFrame.merged:Hide()
-- the sub-tab row: Blizzard's tab helpers, markup and tab strings
env.PanelTemplates_TabResize = function() end
env.PanelTemplates_SelectTab = function(button) button.selected = true end
env.PanelTemplates_DeselectTab = function(button) button.selected = false end
env.CreateAtlasMarkup = function(atlas) return "|A:" .. atlas .. "|a" end
env.CreateSimpleTextureMarkup = function(file) return "|T" .. file .. "|t" end
local buttonTemplates = {}
local createFrame = env.CreateFrame
env.CreateFrame = function(kind, name, parent, template)
   if kind == "Button" then buttonTemplates[#buttonTemplates + 1] = template end
   return createFrame(kind, name, parent, template)
end
env.AUCTION_HOUSE_BUY_TAB, env.AUCTION_HOUSE_SELL_TAB, env.AUCTION_HOUSE_AUCTIONS_SUB_TAB = "Buy", "Sell", "Auctions"
local function ActiveTab() return nite:GetState("Auctions.AuctionFrame.ActiveTab") end
local function TabButtonsShown(shown)
   for i, tab in ipairs(ah.Tabs) do
      if tab:IsShown() ~= shown then return false, "Blizzard tab button " .. i end
   end
   return true
end
local tabEvents = {}
nite:RegisterMessage("TabShown", function(key) tabEvents[#tabEvents + 1] = "shown " .. key end)
nite:RegisterMessage("TabHidden", function(key) tabEvents[#tabEvents + 1] = "hidden " .. key end)
env.FireEvent("AUCTION_HOUSE_SHOW")

-- the tabs are empty, so outside debug mode the overlay stays hidden and Blizzard's Auction House works
assert(AuctionFrame:GetBlizzardFrame() == ah and not AuctionFrame.frame:IsShown(), "attached, hidden outside debug")
assert(ah.BrowseResultsFrame:IsShown() and nite:GetState("Auctions.AuctionFrame.ActiveTab") == nil, "Blizzard kept")
ah.BrowseResultsFrame:Hide()
ah:SetDisplayMode(env.AuctionHouseFrameDisplayMode.Buy)
assert(not ah.BrowseResultsFrame:IsShown() and not AuctionFrame.frame:IsShown(), "hooks leave Blizzard alone")
ah.BrowseResultsFrame:Show()
AuctionFrame:SelectTab("buy")
assert(#tabEvents == 0, "no tab messages outside debug mode")
assert(nite:GetState("Auctions.AuctionFrame.MergedTab") == "buy", "a sub-tab picked outside debug mode is kept")
assert(TabButtonsShown(true))

env.SlashCmdList.AUCTIONITE("enable debug")
assert(AuctionFrame.frame:IsShown(), "debug mode shows the overlay")
assert(not ah.BrowseResultsFrame:IsShown(), "Blizzard content hidden")

-- MergeTabs is on by default: Blizzard's tab buttons hidden, a sub-tab row on top over the same containers
local function Events() local text = table.concat(tabEvents, ",") tabEvents = {} return text end
assert(Events() == "shown buy" and ActiveTab() == "buy", "buy sub-tab shown first")
assert(TabButtonsShown(false))
local top = AuctionFrame.subTabs.top
assert(AuctionFrame.merged:IsShown() and top and top:IsShown() and not AuctionFrame.subTabs.bottom, "row on top")
assert(top:GetSelected() == "buy" and #top.tabButtons == 3, "three sub-tabs, buy selected")
assert(#buttonTemplates == 3 and buttonTemplates[1] == "AuctioniteTopTabButtonTemplate", "top tab buttons")
local buy = AuctionFrame.tabs.buy
assert(buy.at.TOPLEFT == -32 and buy.at.BOTTOMRIGHT == 0, "the containers leave room for the row on top")

-- a sub-tab click sends the same messages as Blizzard's tabs; Blizzard's selected tab is ignored
top:SelectTab("sell")
assert(Events() == "hidden buy,shown sell" and ActiveTab() == "sell", "sell sub-tab")
assert(nite:GetState("Auctions.AuctionFrame.MergedTab") == "sell", "the sub-tab is kept")
ah.selected = 3
ah:SetDisplayMode(env.AuctionHouseFrameDisplayMode.Buy)
assert(ActiveTab() == "sell" and Events() == "", "Blizzard's selected tab is ignored")
ah.selected = 1
AuctionFrame:SelectTab("auctions")
assert(Events() == "hidden sell,shown auctions" and top:GetSelected() == "auctions", "SelectTab picks the sub-tab")

-- SubTabsAtBottom moves the row below the containers; each side's TabGroup is built once
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.SubTabsAtBottom true")
local bottom = AuctionFrame.subTabs.bottom
assert(bottom and bottom:IsShown() and not top:IsShown(), "row at the bottom")
assert(#buttonTemplates == 6 and buttonTemplates[4] == "AuctioniteTabButtonTemplate", "bottom tab buttons")
assert(bottom:GetSelected() == "auctions" and ActiveTab() == "auctions" and Events() == "", "same sub-tab, no messages")
local auctions = AuctionFrame.tabs.auctions
assert(auctions.at.TOPLEFT == 0 and auctions.at.BOTTOMRIGHT == 32, "the containers leave room at the bottom")
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.SubTabsAtBottom false")
assert(AuctionFrame.subTabs.top == top and top:IsShown() and not bottom:IsShown(), "the top row is reused")

-- the sub-tab comes back after debug mode off and on
env.SlashCmdList.AUCTIONITE("disable debug")
env.SlashCmdList.AUCTIONITE("enable debug")
assert(Events() == "hidden auctions,shown auctions" and ActiveTab() == "auctions", "sub-tab remembered")

-- closing and opening the Auction House keeps the sub-tab; with RememberTab off it opens on buy again
local function Reopen()
   ah:Hide()
   ah.scripts.OnHide(ah)
   ah:Show()
end
Reopen()
assert(ActiveTab() == "auctions" and Events() == "", "sub-tab kept through close and open")
local LAST_TAB = "Auctions.AuctionFrame.LastTab"
assert(nite:GetConfig(LAST_TAB) == nite.Enums.AuctionTab.Auctions, "the sub-tab is saved in AuctioniteCFG")
-- after a /reload only AuctioniteCFG is left
nite:SetState("Auctions.AuctionFrame.MergedTab", nil)
Reopen()
assert(ActiveTab() == "auctions" and Events() == "", "the saved sub-tab comes back after a reload")
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.RememberTab false")
assert(ActiveTab() == "auctions" and Events() == "", "the setting changes nothing until the Auction House closes")
Reopen()
assert(Events() == "hidden auctions,shown buy" and ActiveTab() == "buy", "opens on buy")
top:SelectTab("sell")
assert(nite:GetConfig(LAST_TAB) == nite.Enums.AuctionTab.Auctions, "nothing saved while RememberTab is off")
nite:SetState("Auctions.AuctionFrame.MergedTab", nil)
Reopen()
assert(ActiveTab() == "buy", "a saved sub-tab is ignored while RememberTab is off")
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.RememberTab true")
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.LastTab sell")
assert(nite:GetConfig(LAST_TAB) == nite.Enums.AuctionTab.Sell, "LastTab takes an enum name")
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.LastTab nope")
assert(nite:GetConfig(LAST_TAB) == nite.Enums.AuctionTab.Sell, "an unknown tab is refused")
top:SelectTab("auctions")
Events()

-- MergeTabs off: Blizzard's tab buttons come back, each with its own container at full size
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.MergeTabs false")
assert(Events() == "hidden auctions,shown buy" and ActiveTab() == "buy", "buy tab shown")
assert(TabButtonsShown(true) and not AuctionFrame.merged:IsShown(), "Blizzard's buttons back, row hidden")
assert(buy.at.TOPLEFT == 0 and buy.at.BOTTOMRIGHT == 0, "full size")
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

-- MergeTabs on again hides the tab buttons; turning AuctionFrame off shows them
env.SlashCmdList.AUCTIONITE("config Auctions.AuctionFrame.MergeTabs true")
assert(ActiveTab() == "auctions" and TabButtonsShown(false), "merged again")
env.SlashCmdList.AUCTIONITE("disable AuctionFrame")
assert(TabButtonsShown(true))
env.SlashCmdList.AUCTIONITE("enable AuctionFrame")
assert(ActiveTab() == "auctions" and TabButtonsShown(false), "merged after enable")

-- debug mode off hides the overlay, sends TabHidden and gives Blizzard's content and tab buttons back
tabEvents = {}
env.SlashCmdList.AUCTIONITE("disable debug")
assert(not AuctionFrame.frame:IsShown() and ah.BrowseResultsFrame:IsShown(), "overlay hidden, Blizzard restored")
assert(tabEvents[1] == "hidden auctions" and #tabEvents == 1, "TabHidden for the open tab")
assert(TabButtonsShown(true))
assert(nite:GetState("Auctions.AuctionFrame.ActiveTab") == nil, "no active tab")
ah.ItemSellFrame:Show()
ah:SetDisplayMode(env.AuctionHouseFrameDisplayMode.Sell)
assert(ah.ItemSellFrame:IsShown() and not AuctionFrame.frame:IsShown(), "hooks quiet again outside debug")
env.SlashCmdList.AUCTIONITE("enable AuctionFrame")
assert(not AuctionFrame.frame:IsShown(), "an enabled AuctionFrame stays hidden outside debug mode")

-- classic gaps: bag count, sample link and item button fall back on clients that lack the newer API
local AH = Data.AH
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
      AuctioniteData = { "AuctioniteData/Backend.lua", "AuctioniteData/AH.lua" },
   },
   addons = { { name = "AuctioniteData", module = "1" } },
   cfg = { version = 1 },
})
local set = {}
ui.SetItemButtonTexture = function(_, texture) set.texture = texture end
ui.SetItemButtonQuality = function(_, quality) set.quality = quality end
ui.SetItemButtonCount = function(_, count) set.count = count end
ui.C_AuctionHouse.GetItemKeyInfo = function() return { iconFileID = 7, quality = 3 } end
local button = ui.Auctionite.Widgets:Create("ItemButton", nil, {})
button.Reset = function() end
button:SetItemKey({ itemID = 5 }, 2)
assert(set.texture == 7 and set.quality == 3 and set.count == 2, "item button uses the globals every client has")

-- a client without C_AuctionHouse: the overlay and what builds on it are unsupported, AH still runs
local NEEDS_MODERN = "needs the Modern backend"
local dataAndAuctions = { { name = "AuctioniteData", module = "1" },
                          { name = "AuctioniteAuctions", module = "1", deps = { "AuctioniteData" } } }
local old = H.NewPeer("Bob", {
   files = files,
   addons = dataAndAuctions,
   cfg = { version = 1 },
   legacyAH = true,
   projectID = 2,
})
local legacyData, legacy = old.Auctionite.Module.Data, old.Auctionite.Module.Auctions
assert(legacyData.Backend == old.Auctionite.Enums.Backend.Legacy and legacyData.ModernAPI == nil)
local Backend = old.Auctionite.Enums.Backend
assert(legacyData:IsBackend(Backend.Legacy) and not legacyData:IsBackend(Backend.Modern), "IsBackend is the switch")
assert(legacy.AuctionFrame.unsupported == NEEDS_MODERN and not legacy.AuctionFrame.isEnabled)
assert(legacy.Tabs.unsupported == "needs unsupported component Auctions.AuctionFrame" and not legacy.Tabs.isEnabled)
assert(legacyData.AH.isEnabled, "AH runs without C_AuctionHouse")
for _, line in ipairs(old.printed) do
   assert(not line:find("skipped", 1, true), "no error for unsupported: " .. line)
end

-- the backend follows the game type: a classic client that carries C_AuctionHouse still gets Legacy
local function backendFor(peerName, projectID, legacyAH)
   local peer = H.NewPeer(peerName, {
      files = files,
      addons = dataAndAuctions,
      cfg = { version = 1 },
      projectID = projectID,
      legacyAH = legacyAH,
   })
   local modules = peer.Auctionite.Module
   return peer.Auctionite:GetEnumKey(peer.Auctionite.Enums.Backend, modules.Data.Backend), modules
end
for projectID, expected in pairs({ [1] = "Modern", [18] = "Modern", [19] = "Modern", [2] = "Legacy",
                                   [5] = "Legacy", [99] = "Modern" }) do
   local backend = backendFor("Q" .. projectID, projectID)
   assert(backend == expected, "project " .. projectID .. ": " .. tostring(backend))
end
assert(backendFor("Q99old", 99, true) == "Legacy", "unknown game type without C_AuctionHouse")
assert(backendFor("Q1old", 1, true) == "Legacy", "a Modern game type without C_AuctionHouse")
local _, retail = backendFor("Retail", 1)
assert(retail.Data.ModernAPI ~= nil and retail.Auctions.AuctionFrame.unsupported == nil, "Modern runs the overlay")
local _, era = backendFor("Era", 2)
assert(era.Auctions.AuctionFrame.unsupported == NEEDS_MODERN and era.Auctions.Tabs.unsupported,
   "no overlay on the legacy backend")
local ok, err = pcall(era.Data.AH.IsReady, era.Data.AH)
local legacyText = "Auctionite Data.AH: the Legacy backend is not implemented yet"
   .. " (AH:IsThrottledMessageSystemReady)"
assert(not ok and err:find(legacyText, 1, true), "wrappers refuse on Legacy")

-- /nite dump: every auction of the open house via ReplicateItems, read in batches, no player names kept
local CAH = env.C_AuctionHouse
local replicated, seen = 0, {}
CAH.ReplicateItems = function() replicated = replicated + 1 end
CAH.GetNumReplicateItems = function() return 2500 end
CAH.GetReplicateItemInfo = function(i)
   seen[i] = true
   return "Name", 1, i % 3 + 1, 2, true, 30, "", 5, 1, 1000 + i, 0, false, nil, "Owner", "Owner-Realm", 0, 2589 + i % 2
end
CAH.GetReplicateItemLink = function(i) if i % 2 == 0 then return "|Hitem:15550::::::693:7:30|h[Crown]|h" end end
local function Printed(text)
   for _, line in ipairs(env.printed) do if line:find(text, 1, true) then return true end end
end
env.SlashCmdList.AUCTIONITE("dump")
assert(not Printed("dump requested"), "dump is off while Overlay is off")
env.SlashCmdList.AUCTIONITE("enable Debug.Overlay")
env.SlashCmdList.AUCTIONITE("dump")
assert(replicated == 1 and Printed("dump requested"), "dump asks for the whole house")
env.SlashCmdList.AUCTIONITE("dump")
assert(replicated == 1 and Printed("already running"), "one dump at a time")
env.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
H.Run(1)
env.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
H.Run(1.5)
assert(not next(seen), "reading waits until the events settle")
local steps = 0
while not next(seen) and steps < 8 do H.Step(0.25) steps = steps + 1 end
local first = 0
for _ in pairs(seen) do first = first + 1 end
assert(first == 1000 and not (env.AuctioniteDebugDB and env.AuctioniteDebugDB.Dumps[1]),
   "auctions are read 1000 per frame")
H.Run(1)
local dumpDB = env.AuctioniteDebugDB
local dump = dumpDB and dumpDB.Dumps[1]
assert(dump and dump.Total == 2500 and #dump.Auctions == 2500 and dump.NoLink == 1250, "every auction read")
assert(seen[0] and seen[2499] and not seen[2500], "the replicate list is indexed from 0")
assert(dump.Auctions[1] == "15550:0:693,1,1000" and dump.Auctions[2] == "2590,2,1001", "item key, count, buyout")
assert(dump.House == Data.AH:GetHouseKey() and dump.Time and dump.Client == nite.API.Client, "dump header")
for _, text in ipairs(dump.Auctions) do assert(not text:find("Owner"), "no player names") end
assert(Printed("dump 1 saved: 2500 auctions, 1250 without a link"), "saved message")
local dumpPerf = dump.Perf
assert(dump.Events == 2 and dumpPerf.Frames == 3 and env.memoryUpdated == 1, "the dump saves its events and frames")
assert(dumpPerf.DataMemoryKB == 512 and dumpPerf.AuctionsMemoryKB == 2048 and dumpPerf.MemoryKB == nil,
   "the dump saves the memory of AuctioniteData and AuctioniteAuctions")
assert(dumpPerf.WaitMs >= 0 and dumpPerf.EventsMs >= 1000 and dumpPerf.ReadMs >= 0 and dumpPerf.PeakFrameMs >= 0,
   "the dump saves its phase times")
assert(Printed("2 events over") and Printed("in 3 frames") and Printed("memory Data 0.5 MB, Auctions 2.0 MB"),
   "the dump prints its times")
assert(next(nite.Perf) == nil, "timings are not recorded outside debug mode")
env.SlashCmdList.AUCTIONITE("dump list")
assert(Printed("1 dumps") and Printed("1 " .. dump.House .. " "), "dump list")
env.SlashCmdList.AUCTIONITE("dump")
H.Run(61)
assert(replicated == 2 and #dumpDB.Dumps == 1 and Printed("no data after 60 s"), "a throttled request gives up")
env.FireEvent("AUCTION_HOUSE_CLOSED")
env.SlashCmdList.AUCTIONITE("dump")
assert(replicated == 2 and Printed("open the Auction House first"), "dump needs the open Auction House")
env.FireEvent("AUCTION_HOUSE_SHOW")
env.SlashCmdList.AUCTIONITE("dump clear")
assert(#dumpDB.Dumps == 0 and Printed("dumps cleared"), "dump clear")
env.SlashCmdList.AUCTIONITE("disable Debug.Overlay")

-- house key: realm plus house; split clients take the house from the auctioneer's faction
local houseFiles = { Auctionite = files.Auctionite, AuctioniteData = H.DataFiles }
local function housePeer(peerName, opts)
   opts.files = houseFiles
   opts.addons = { { name = "AuctioniteData", module = "1" } }
   opts.cfg = opts.cfg or { version = 1 }
   local peer = H.NewPeer(peerName, opts)
   return peer, peer.Auctionite.Module.Data
end
for projectID, split in pairs({ [1] = false, [99] = false, [2] = true, [5] = true, [18] = true, [19] = true }) do
   local _, module = housePeer("H" .. projectID, { projectID = projectID, faction = "Horde" })
   local expected = split and "Realm-Horde" or "Realm-Shared"
   assert(module.AH:GetHouseKey() == expected, "home house for project " .. projectID)
end
local horde, shop = housePeer("Goblin", { projectID = 2, faction = "Horde" })
assert(shop.AH:GetHomeHouseKey() == "Realm-Horde" and shop.ScanData:Get() == shop.ScanData:Get("Realm-Horde"))
horde.FireEvent("AUCTION_HOUSE_SHOW")
assert(shop.AH:GetHouseKey() == "Realm-Neutral", "an auctioneer without a faction is the neutral house")
assert(select(2, shop.ScanData:Get()) == "Realm-Neutral", "scan data follows the open house")
assert(shop.AH:GetHomeHouseKey() == "Realm-Horde", "the home house does not change")
horde.FireEvent("AUCTION_HOUSE_CLOSED")
assert(shop.AH:GetHouseKey() == "Realm-Neutral", "the last opened house stays after closing")
local _, other = housePeer("Spy", { projectID = 2, faction = "Horde", npcFaction = "Alliance" })
other.AH.state.House = nil
assert(other.AH:GetHouseKey() == "Realm-Horde")
local spy = H.NewPeer("Spy2", { files = houseFiles, addons = { { name = "AuctioniteData", module = "1" } },
   cfg = { version = 1 }, projectID = 2, faction = "Horde", npcFaction = "Alliance", interacting = true })
assert(spy.Auctionite.Module.Data.AH:GetHouseKey() == "Realm-Alliance", "house read when loaded at the open AH")
local _, forever = housePeer("Forever", { projectID = 18, realm = "", npcFaction = "Alliance", interacting = true })
assert(forever.AH:GetHouseKey() == "US-Alliance", "Forever houses are keyed by region")
-- Retail commodities are keyed by region, gear and pets by realm and house
local commodityPeer, commodityShop = housePeer("Commodities", { projectID = 1, region = "EU" })
local itemInfo = { [2589] = { isCommodity = true }, [15550] = { isCommodity = false } }
commodityPeer.C_AuctionHouse.GetItemKeyInfo = function(itemKey) return itemInfo[itemKey.itemID] end
local CA = commodityShop.AH
assert(CA:GetCommodityHouseKey() == "EU-Commodity", "the commodity house is keyed by region")
assert(CA:GetItemHouseKey({ itemID = 2589 }) == "EU-Commodity" and CA:GetItemHouseKey({ itemID = 15550 })
   == "Realm-Shared", "commodities go to the region house, other items to the realm house")
assert(CA:IsCommodity({ itemID = 999 }) == nil and CA:GetItemHouseKey({ itemID = 999 }) == nil,
   "no house while the item data is missing")
assert(select(2, commodityShop.ScanData:Get(CA:GetCommodityHouseKey())) == "EU-Commodity", "scan data per house key")
local splitPeer, splitShop = housePeer("SplitCommodities", { projectID = 18, realm = "", npcFaction = "Alliance",
   interacting = true })
splitPeer.C_AuctionHouse.GetItemKeyInfo = function() return { isCommodity = true } end
assert(splitShop.AH:GetCommodityHouseKey() == nil and splitShop.AH:GetItemHouseKey({ itemID = 2589 }) == "US-Alliance",
   "Forever has no separate commodity house")
-- version 1 scan data (one entry per item, no sender) is dropped, not migrated, before 1.0
local oldDB = { version = 1, ScanData = { ["Realm-Shared"] = { ["2589"] = { Time = 1, Price = 2, Quantity = 3 } } } }
local _, fresh = housePeer("Fresh", { projectID = 1, db = oldDB })
local freshHouse = fresh.ScanData:Get("Realm-Shared")
assert(oldDB.version == 2 and not freshHouse["2589"] and next(freshHouse.Local) == nil, "version 1 data dropped")
local _, retail = housePeer("Shared", { projectID = 1, faction = "Horde", npcFaction = "Alliance" })
assert(retail.AH:DetectHouse() == retail.AH:GetHomeHouse(), "one house where houses are not split")

-- retention: tiered keeps every point for RawDays, then the last real point per day, then per week
local DAY = 86400
local now = horde.GetServerTime()
local SD = shop.ScanData
local function Pt(t, price)
   return { Time = t, MinPrice = price or t % 1000, MedianPrice = 1, Quantity = 1, Auctions = 1 }
end
local function SeriesOf(times)
   local series = { Time = {}, MinPrice = {}, MedianPrice = {}, Quantity = {}, Auctions = {} }
   for _, t in ipairs(times) do
      for field, v in pairs(Pt(t)) do table.insert(series[field], v) end
   end
   return series
end
local dayStart = math.floor(now / DAY) * DAY
local d10, d11 = dayStart - 10 * DAY, dayStart - 11 * DAY
local w = math.floor((now - 120 * DAY) / (7 * DAY)) * 7 * DAY
local series = SeriesOf({ w + 1, w + 2, w + 7 * DAY + 1, d11 + 5, d10 + 1, d10 + 2, d10 + 3, now - DAY, now - 10, now })
local removed = SD.ThinSeries(series, now, 7, 90)
local expected = { w + 2, w + 7 * DAY + 1, d11 + 5, d10 + 3, now - DAY, now - 10, now }
assert(removed == 3 and #series.Time == #expected, "tiered thinning removed " .. removed)
for i, t in ipairs(expected) do
   assert(series.Time[i] == t and series.MinPrice[i] == t % 1000, "kept point " .. i .. " is the real point")
end
assert(SD.ThinSeries(series, now, 7, 90) == 0, "thinning twice changes nothing")
local noon = dayStart + DAY / 2
local edge = SeriesOf({ noon - 7 * DAY - 5, noon - 7 * DAY + 5 })
assert(SD.ThinSeries(edge, noon, 7, 90) == 1 and edge.Time[1] == noon - 7 * DAY + 5,
   "a day still covered by a raw point keeps only that point")
assert(SD.config.Retention == horde.Auctionite.Enums.ScanRetention.Tiered and SD.config.RawDays == 7
   and SD.config.DailyDays == 90, "retention defaults")
assert(horde.Auctionite:GetConfig("Data.ScanData.RawDays") == 7, "retention settings live under Data.ScanData")
assert(SD:AddLocal(nil, "777", Pt(now - 100 * DAY)), "a lone old point is kept")
assert(SD:AddLocal(nil, "777", Pt(now - 100 * DAY + 60)), "the later point of the week replaces it")
assert(#SD:Get().Local["777"].Time == 1 and SD:Get().Local["777"].Time[1] == now - 100 * DAY + 60, "one per week")
assert(not SD:AddLocal(nil, "777", Pt(now - 100 * DAY + 30)), "a point thinned at once is not stored")
local stored = SD:AddRemote(nil, "777", "Bob-Realm", Pt(now - 100 * DAY))
assert(stored, "a lone old remote point is kept")
stored = SD:AddRemote(nil, "777", "Bob-Realm", Pt(now - 100 * DAY + 60))
assert(stored and not SD:AddRemote(nil, "777", "Bob-Realm", Pt(now - 100 * DAY + 30)),
   "a remote point thinned at once is not stored, so a resend is refused again")
SD.config.Retention = horde.Auctionite.Enums.ScanRetention.All
assert(SD:AddLocal(nil, "777", Pt(now - 100 * DAY + 30)) and #SD:Get().Local["777"].Time == 2, "All keeps every point")
SD.config.Retention = horde.Auctionite.Enums.ScanRetention.Tiered
local w2 = math.floor((now - 20 * DAY) / (7 * DAY)) * 7 * DAY
SD.config.RawDays = 60
assert(SD:Thin(SeriesOf({ d10 + 1, d10 + 2 })) == 0, "RawDays is read from the settings")
SD.config.RawDays = 7
assert(SD:Thin(SeriesOf({ w2 + 1, w2 + DAY + 1 })) == 0, "two days of one week stay daily within DailyDays")
SD.config.DailyDays = 7
assert(SD:Thin(SeriesOf({ w2 + 1, w2 + DAY + 1 })) == 1, "DailyDays is read from the settings")
SD.config.DailyDays = 90

-- timeframe reads
local rangeHouse = SD:Get("Range-Shared")
rangeHouse.Local["1"] = SeriesOf({ 100, 200, 300, 400 })
rangeHouse.Remote["1"] = { ["Bob-Realm"] = SeriesOf({ 150, 250 }) }
local slice = SD:GetPoints("Range-Shared", "1", 200, 300)
assert(#slice.Time == 2 and slice.Time[1] == 200 and slice.Time[2] == 300 and slice.MinPrice[2] == 300,
   "from and to are inclusive")
assert(#SD:GetPoints("Range-Shared", "1", 250).Time == 2 and #SD:GetPoints("Range-Shared", "1", nil, 250).Time == 2,
   "a missing bound is open")
assert(#SD:GetPoints("Range-Shared", "1").Time == 4 and #SD:GetPoints("Range-Shared", "1", 500).Time == 0,
   "whole and empty")
slice = SD:GetPoints("Range-Shared", "1", 200, nil, "Bob-Realm")
assert(#slice.Time == 1 and slice.Time[1] == 250, "a sender's series")
assert(#SD:GetPoints("Range-Shared", "2").Time == 0, "an unknown item gives an empty series")
slice.Time[1] = 0
assert(rangeHouse.Remote["1"]["Bob-Realm"].Time[2] == 250, "a slice is a copy")

-- pruning at enable thins every series, a batch per frame
local oldTimes = {}
for i = 1, 6 do oldTimes[i] = d10 + i end
local houses = { ["Old-Shared"] = { Local = {}, Remote = {} } }
for i = 1, 700 do houses["Old-Shared"].Local[tostring(i)] = SeriesOf(oldTimes) end
houses["Old-Shared"].Remote["1"] = { ["Bob-Realm"] = SeriesOf(oldTimes) }
local pruneDB = { version = 2, ScanData = houses }
local pruner, pruned = housePeer("Pruner", { projectID = 1, db = pruneDB,
   cfg = { version = 1, Auctionite = { Debug = true } } })
local thinned = 0
for _, s in pairs(houses["Old-Shared"].Local) do if #s.Time == 1 then thinned = thinned + 1 end end
assert(thinned > 0 and thinned < 700, "the first batch is thinned at once, the rest later: " .. thinned)
H.Run(1)
thinned = 0
for _, s in pairs(houses["Old-Shared"].Local) do
   if #s.Time == 1 and s.Time[1] == d10 + 6 then thinned = thinned + 1 end
end
assert(thinned == 700 and #houses["Old-Shared"].Remote["1"]["Bob-Realm"].Time == 1, "every series pruned")
assert(pruned.ScanData == pruner.Auctionite.Module.Data.ScanData)
local prunePerf = pruner.Auctionite.Perf
assert(prunePerf["Data.ScanData.Prune"].Count == 1 and prunePerf["Data.ScanData.PruneFrame"].Count == 2,
   "pruning is timed in total and per frame")

-- packed blocks: points older than a day as one string of base-36 differences per series
local B36, F36 = SD.ToB36, SD.FromB36
for _, v in ipairs({ 0, 1, 35, 36, 1295, 1296, 2 ^ 32 - 1, 2 ^ 32, 2 ^ 32 + 5, 99999999999, 2 ^ 53 - 1 }) do
   assert(F36(B36(v)) == v and F36(B36(-v)) == -v, "base 36 round trip " .. v)
end
assert(B36(0) == "" and B36(35) == "z" and B36(-36) == "-10" and F36("zzzzzzz") == 36 ^ 7 - 1, "base 36 digits")
-- Windows builds of Lua 5.1 read tonumber(s, 36) through a 32-bit strtoul, which stops at 2^32 - 1
horde.tonumber = function(text, base)
   local n = tonumber(text, base)
   if base and n and n > 2 ^ 32 - 1 then return 2 ^ 32 - 1 end
   return n
end
assert(F36(B36(99999999999)) == 99999999999 and F36(B36(2 ^ 53 - 1)) == 2 ^ 53 - 1, "values over 2^32 on Windows")
horde.tonumber = nil
local function Same(a, b, label)
   assert(#a.Time == #b.Time, label .. ": " .. #a.Time .. " points, expected " .. #b.Time)
   for _, field in ipairs(SD.PointFields) do
      for i = 1, #b.Time do assert(a[field][i] == b[field][i], label .. ": " .. field .. " " .. i) end
   end
end
local sealFrom = now - 7 * DAY
local packed = SeriesOf({ d11 + 5, d10 + 3, now - 9 * DAY, now - 8 * DAY, now - DAY, now })
packed.MinPrice[2], packed.MedianPrice[3] = 2 ^ 40, 0
local whole = SD.SliceSeries(packed)
assert(SD.SealSeries(packed, sealFrom) == 4 and packed.Packed, "the four old points are sealed")
assert(#packed.Time == 2 and packed.Time[1] == now - DAY, "packed points leave the arrays")
assert(SD.NewestPackedTime(packed) == now - 8 * DAY, "the block starts with its newest point")
Same(SD.SliceSeries(packed), whole, "whole read across the block")
for _, range in ipairs({ { d10, now - 8 * DAY }, { d10 + 3, d10 + 3 }, { now - 8 * DAY, now - DAY }, { now - 2 * DAY },
                         { nil, d10 }, { d11 + 6, now - 9 * DAY }, { d11 + 5, d11 + 5 } }) do
   local from, to = range[1], range[2]
   Same(SD.SliceSeries(packed, from, to), SD.SliceSeries(whole, from, to),
      "range " .. tostring(from) .. " to " .. tostring(to))
end
local tampered = { Packed = packed.Packed .. ";-zzzzzz,,,,", Time = packed.Time }
for _, field in ipairs(SD.PointFields) do tampered[field] = tampered[field] or packed[field] end
assert(#SD.SliceSeries(tampered, now - 9 * DAY).Time == 4 and #SD.SliceSeries(tampered).Time == 7,
   "a read stops at its from time without decoding older records")
assert(SD.GetLatest(packed).Time == now, "the latest point is never packed")
local block = packed.Packed
local older = block:match(";(.*)$")
assert(SD.SealSeries(packed, now - 3600) == 1 and packed.Packed:sub(-#older) == older and #packed.Time == 1
   and SD.NewestPackedTime(packed) == now - DAY, "sealing again puts the new point in front and keeps the rest")
Same(SD.SliceSeries(packed), whole, "whole read after a second seal")
assert(SD.SealSeries(packed, now + 3600) == 0 and #packed.Time == 1, "the newest point always stays in the arrays")
local lone = SeriesOf({ d10 + 1, now })
assert(SD.SealSeries(lone, sealFrom) == 1 and #lone.Time == 1 and #SD.SliceSeries(lone).Time == 2,
   "a lone old point is packed once")
SD.UnpackSeries(packed)
assert(not packed.Packed, "unpacked")
Same(packed, whole, "unpacking restores every point once")
local newer = SeriesOf({ d11 + 1, d10 + 1, now })
SD.SealSeries(newer, sealFrom)
assert(SD:Store(newer, Pt(d10 + 2)) and newer.Packed and #newer.Time == 2 and newer.Time[1] == d10 + 2,
   "a point newer than the block goes into the arrays without unpacking")
local resent = SeriesOf({ d11 + 1, d10 + 1, now - 8 * DAY, now })
SD.SealSeries(resent, sealFrom)
assert(not SD:Store(resent, Pt(d10 + 1)) and not resent.Packed and #resent.Time == 4,
   "a point older than the block's newest unpacks the series, so a resent packed point is refused")
SD.SealSeries(resent, sealFrom)
assert(not SD:Store(resent, Pt(now - 8 * DAY)) and #SD.SliceSeries(resent).Time == 4,
   "the block's newest point resent is refused")
SD.SealSeries(resent, sealFrom)
assert(SD:Store(resent, Pt(now - 9 * DAY)) and SD.SliceSeries(resent, now - 9 * DAY, now - 9 * DAY).Time[1],
   "an older point received later goes into its place")
local packHouse = SD:Get("Pack-Shared")
packHouse.Local["5"] = SeriesOf({ d11 + 1, d10 + 1, now - 8 * DAY, now })
SD.SealSeries(packHouse.Local["5"], sealFrom)
assert(SD:AddLocal("Pack-Shared", "5", Pt(now - 9 * DAY)) and #SD:GetPoints("Pack-Shared", "5").Time == 5
   and SD:GetNewest("Pack-Shared", "5").Time == now, "AddLocal and the reads work on packed series")

-- pruning seals old points and re-thins packed blocks once a week or after a retention change
local w3 = math.floor((now - 50 * DAY) / (7 * DAY)) * 7 * DAY
local function OldSeries()
   local series = SeriesOf({ w + 1, w + DAY + 1, w3 + 1, w3 + DAY + 1, d10 + 1, now - 8 * DAY, now - DAY,
                             now - 3600, now })
   SD.SealSeries(series, sealFrom)
   return series
end
local week = OldSeries()
older = week.Packed:match(";(.*)$")
local weekly = { ["Week-Shared"] = { Local = { ["1"] = week }, Remote = {} } }
local weeklyDB = { version = 2, ScanData = weekly, ThinnedAt = now - DAY }
local _, weeklyModule = housePeer("Weekly", { projectID = 1, db = weeklyDB })
local SD2 = weeklyModule.ScanData
assert(week.Packed:sub(-#older) == older and #SD.SliceSeries(week).Time == 9 and weeklyDB.ThinnedAt == now - DAY,
   "within a week of the last re-thin, packed points are not unpacked")
assert(#week.Time == 2 and week.Time[1] == now - 3600, "Prune seals points older than a day, not RawDays")
weeklyDB.ThinnedAt = now - 8 * DAY
SD2:Prune()
local times = SD.SliceSeries(week).Time
assert(#times == 8 and times[1] == w + DAY + 1 and weeklyDB.ThinnedAt >= now,
   "a week later, packed points are re-thinned")
assert(week.Packed and #week.Time == 2 and week.Time[1] == now - 3600, "and sealed again, keeping only the last day")
SD2:SetConfig("DailyDays", 30)
H.Run(1)
times = SD.SliceSeries(week).Time
assert(#times == 7 and times[2] == w3 + DAY + 1, "a retention change re-thins packed points at once")
SD2:SetConfig("DailyDays", 90)
week = OldSeries()
weekly["Week-Shared"].Local["2"] = week
SD2.config.Retention = horde.Auctionite.Enums.ScanRetention.All
weeklyDB.ThinnedAt = nil
SD2:Prune()
H.Run(1)
assert(#SD.SliceSeries(week).Time == 9 and not weeklyDB.ThinnedAt, "All never re-thins")
weekly["Week-Shared"].Local["3"] = SeriesOf({ d10 + 1, d10 + 2, now })
SD2:Prune()
assert(weekly["Week-Shared"].Local["3"].Packed and #SD.SliceSeries(weekly["Week-Shared"].Local["3"]).Time == 3,
   "All seals old points without thinning")
SD2.config.Retention = horde.Auctionite.Enums.ScanRetention.Tiered

-- a prune frame stops after its time budget
local budgeted = { ["Budget-Shared"] = { Local = {}, Remote = {} } }
local budgetPeer, budgetModule = housePeer("Budget", { projectID = 1, db = { version = 2, ScanData = budgeted } })
for i = 1, 10 do budgeted["Budget-Shared"].Local[tostring(i)] = SeriesOf({ d11 + 1, d10 + 1, now }) end
local ticks = 0
budgetPeer.debugprofilestop = function() ticks = ticks + 1 return ticks end
budgetModule.ScanData:Prune()
local sealed = 0
for _, s in pairs(budgeted["Budget-Shared"].Local) do if s.Packed then sealed = sealed + 1 end end
assert(sealed == 3, "about 4 ms per frame: " .. sealed .. " series in the first frame")
H.Run(1)
sealed = 0
for _, s in pairs(budgeted["Budget-Shared"].Local) do if s.Packed then sealed = sealed + 1 end end
assert(sealed == 10, "the rest in later frames")
local budgeted6 = { ["Budget6-Shared"] = { Local = {}, Remote = {} } }
local budget6Peer, budget6Module = housePeer("Budget6", { projectID = 1, db = { version = 2, ScanData = budgeted6 } })
for i = 1, 10 do budgeted6["Budget6-Shared"].Local[tostring(i)] = SeriesOf({ d11 + 1, d10 + 1, now }) end
budget6Peer.Auctionite:SetConfig("Auctionite.MaxFrameTime", 6)
local ticks6 = 0
budget6Peer.debugprofilestop = function() ticks6 = ticks6 + 1 return ticks6 end
budget6Module.ScanData:Prune()
sealed = 0
for _, s in pairs(budgeted6["Budget6-Shared"].Local) do if s.Packed then sealed = sealed + 1 end end
assert(sealed == 5, "a max frame time of 6 ms: " .. sealed .. " series in the first frame")
H.Run(1)

-- scans: the points of one source that share a Time are one scan, counted per item class
H.itemClasses[101], H.itemClasses[102], H.itemClasses[103], H.itemClasses[104] = 0, 0, 7, false
local scanPeer, scanModule = housePeer("Scans", { projectID = 1 })
local SD3 = scanModule.ScanData
local t1, t2 = now - 3600, now - 60
local function ScanPt(t, price)
   return { Time = t, MinPrice = price, MedianPrice = price + 1, Quantity = 2, Auctions = 1 }
end
assert(SD3.ItemClass("101") == 0 and SD3.ItemClass("103:0:5") == 7 and SD3.ItemClass("104") == -1,
   "item class from the client's item database, -1 when unknown")
SD3:AddLocal(nil, "101", ScanPt(t1, 10))
SD3:AddLocal(nil, "102", ScanPt(t1, 20))
SD3:AddLocal(nil, "103:0:5", ScanPt(t1, 30))
SD3:AddRemote(nil, "101", "Bob-Realm", ScanPt(t1, 11))
SD3:AddRemote(nil, "102", "Bob-Realm", ScanPt(t1, 21))
SD3:AddLocal(nil, "101", ScanPt(now - 8 * DAY, 9))
local scans = SD3:GetScans(nil)
assert(#scans == 2 and scans[1].Time == t1 and scans[1].Scanner == nil and scans[2].Scanner == "Bob-Realm",
   "one scan per source and Time, Local first; points older than RawDays are not indexed")
assert(scans[1].Classes[0] == 2 and scans[1].Classes[7] == 1 and scans[2].Classes[0] == 2, "points per item class")
SD3:AddLocal(nil, "101", ScanPt(t2, 12))
SD3:AddRemote(nil, "104", "Bob-Realm", ScanPt(t1, 40))
scans = SD3:GetScans(nil)
assert(#scans == 3 and scans[1].Time == t2 and scans[1].Classes[0] == 1 and scans[3].Classes[-1] == 1,
   "points added after the index is built are counted")
scans[1].Classes[0] = 99
assert(SD3:GetScans(nil)[1].Classes[0] == 1, "GetScans returns copies")
assert(#SD3:GetScans(nil, t2) == 1, "from bounds the scans")
local points = SD3:GetScanPoints(nil, nil, t1, 0)
assert(#points == 2 and points[1].ItemKey == "101" and points[1].MinPrice == 10 and points[2].ItemKey == "102",
   "a scan's points in one class, sorted by item key")
points = SD3:GetScanPoints(nil, "Bob-Realm", t1)
assert(#points == 3 and points[1].MinPrice == 11 and points[3].ItemKey == "104", "a scanner's scan, every class")
local scanHouse = SD3:Get()
SD.SealSeries(scanHouse.Local["101"], now - 600)
assert(SD3:GetScanPoints(nil, nil, t1, 0)[1].MinPrice == 10, "scan points are read from packed series too")
local function Joined(keys) return table.concat(keys, " ") end
assert(Joined(SD3:GetScanKeys(nil, nil)) == "101 102 103:0:5" and Joined(SD3:GetScanKeys(nil, nil, 0)) == "101 102"
   and Joined(SD3:GetScanKeys(nil, "Bob-Realm")) == "101 102 104" and #SD3:GetScanKeys(nil, "Zed-Realm") == 0,
   "scan keys per source and class, sorted")
local packedPoint, arrayPoint = SD3:GetScanPoint(nil, nil, "101", t1), SD3:GetScanPoint(nil, nil, "101", t2)
assert(packedPoint.MinPrice == 10 and packedPoint.ItemKey == "101" and arrayPoint.MinPrice == 12
   and arrayPoint.ItemKey == "101", "one scan point from the packed block or the arrays, with its item key")
assert(not SD3:GetScanPoint(nil, nil, "101", t1 + 1) and not SD3:GetScanPoint(nil, nil, "101", t2 - 1)
   and not SD3:GetScanPoint(nil, nil, "101", t2 + 1) and not SD3:GetScanPoint(nil, nil, "102", t2)
   and not SD3:GetScanPoint(nil, "Zed-Realm", "101", t1) and not SD3:GetScanPoint(nil, nil, "105", t1),
   "no scan point at another time, item key or source")
SD3:SetConfig("RawDays", 10)
scans = SD3:GetScans(nil)
assert(#scans == 4 and scans[4].Time == now - 8 * DAY, "a retention change rebuilds the index from packed points")
SD3:SetConfig("RawDays", 7)
H.itemClasses = {}

-- item key strings: one shape on every client, trailing zeros dropped
local K = Data.AH
assert(K.ItemKeyToString({ itemID = 2589, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }) == "2589")
assert(K.ItemKeyToString({ itemID = 19019, itemLevel = 0, itemSuffix = 1234, battlePetSpeciesID = 0 })
   == "19019:0:1234")
assert(K.ItemKeyToString({ itemID = 82800, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 39 }) == "82800:0:0:39")
assert(K.ItemKeyToString({ itemID = 5, itemLevel = 200 }) == "5:200", "missing fields count as 0")
assert(K.ItemKeyToString({ itemID = 5, itemSuffix = 3 }) == "5:0:3", "a missing middle field is 0")
assert(K.ItemKeyToString({ itemID = 0 }) == "0", "the itemID is always kept")
for _, text in ipairs({ "2589", "19019:0:1234", "82800:0:0:39", "15210:0:-12", "5:200" }) do
   assert(K.ItemKeyToString(K.StringToItemKey(text)) == text, "round trip " .. text)
end
local parsed = K.StringToItemKey("82800:0:0:39")
assert(parsed.itemID == 82800 and parsed.itemLevel == 0 and parsed.itemSuffix == 0 and parsed.battlePetSpeciesID == 39)
assert(K.StringToItemKey("7").battlePetSpeciesID == 0, "absent fields are 0")
for _, bad in ipairs({ "", "x", "1:2:3:4:5", "1:a" }) do assert(K.StringToItemKey(bad) == nil, "rejects " .. bad) end
local function linkKey(link) local key = K.ItemKeyFromLink(link) return key and K.ItemKeyToString(key) end
assert(linkKey("|cff1eff00|Hitem:15210:0:0:0:0:0:1185:0:60|h[Raider's Shoulders of the Bear]|h|r") == "15210:0:1185")
assert(linkKey("|cffffffff|Hitem:2589::::::::60:::::|h[Linen Cloth]|h|r") == "2589", "empty link fields are 0")
assert(linkKey("item:15210:0:0:0:0:0:-12:5") == "15210:0:-12", "negative suffix")
assert(K.ItemKeyFromLink("item:7").itemSuffix == 0, "a short link has suffix 0")
assert(linkKey("item:7") == "7" and linkKey("no link") == nil and linkKey(nil) == nil and linkKey("item::") == nil)

print("auctions tests passed")

-- components of a module that is not loaded yet: Module.Component loads it; a bare name explains why it is unknown
local lodAddons = { { name = "AuctioniteData", module = "1", lod = true },
                    { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteData" } }, debugAddon }
local function LodPeer(peerName, cfg)
   local peer = H.NewPeer(peerName, { files = files, addons = lodAddons, cfg = cfg or { version = 1 } })
   assert(peer.Auctionite.Module.Auctions == nil, "Auctions not loaded before the Auction House opens")
   local function Said(text)
      for _, line in ipairs(peer.printed) do if line:find(text, 1, true) then return true end end
   end
   return peer, Said
end
local early, earlySaid = LodPeer("Early")
early.SlashCmdList.AUCTIONITE("enable Tabs")
assert(earlySaid("unknown. Not loaded yet: Auctions, Data, Debug. Use Module.Component, as in Auctions.Tabs"),
   "a bare name names the unloaded modules")
assert(early.Auctionite.Module.Auctions == nil, "a bare name loads nothing")
early.SlashCmdList.AUCTIONITE("enable Auctions.Tabs")
assert(early.Auctionite.Module.Auctions and early.Auctionite.Module.Auctions.Tabs.isEnabled,
   "Module.Component loads the module and enables the component")
assert(earlySaid("Auctions.Tabs: enabled"))

-- a component that needs a module not loaded yet waits for it without an error; its command loads that module
local waiter, waiterSaid = LodPeer("Waiter", { version = 1, Auctionite = { Debug = true } })
H.Step(0.25)
local overlay = waiter.Auctionite.Module.Debug and waiter.Auctionite.Module.Debug.Overlay
assert(overlay and overlay.waiting == "Auctions" and not overlay.isEnabled, "Overlay waits for Auctions")
assert(not waiterSaid("skipped"), "waiting is not an error")
waiter.SlashCmdList.AUCTIONITE("modules")
assert(waiterSaid("(waits for module Auctions)"), "/nite modules shows the wait")
waiter.SlashCmdList.AUCTIONITE("help")
assert(waiterSaid("(loads Auctions)"), "help says the command loads the module")
waiter.SlashCmdList.AUCTIONITE("state")
assert(waiter.Auctionite.Module.Auctions and overlay.isEnabled and not overlay.waiting, "state loaded Auctions")
assert(waiterSaid("AuctionHouseFrame not attached yet"), "and then ran")

-- debug mode: /nite enable debug loads AuctioniteDebug and switches its components, also once their dependency
-- loads
local dbg, dbgSaid = LodPeer("Debugger")
local dnite = dbg.Auctionite
dnite:Debug("hidden")
assert(not dbgSaid("hidden"), "debug messages hidden outside debug mode")
-- the gallery needs no module, since the widget toolkit is in the core; debug mode on opens it
dbg.SlashCmdList.AUCTIONITE("load Debug")
local gallery = dnite.Module.Debug.Gallery
assert(not gallery.waiting and not dnite.Module.Frame, "Gallery waits for no module")
-- WARN: the frame mock cannot build the gallery's widgets, so Build returns a plain hidden frame.
-- the mock cannot build the gallery, so its toolkit reference is checked where Build reads it
local galleryW
for i = 1, 50 do
   local name, value = debug.getupvalue(gallery.Build, i)
   if not name then break end
   if name == "W" then galleryW = value end
end
assert(galleryW and galleryW == dnite.Widgets, "the gallery builds from nite.Widgets")
function gallery:Build() local frame = dbg.CreateFrame("Frame") frame:Hide() return frame end
dbg.SlashCmdList.AUCTIONITE("enable debug")
assert(gallery.isEnabled and gallery.window:IsShown(), "debug mode on opened the gallery")
assert(dbgSaid("debug mode on") and dbg.AuctioniteCFG.Auctionite.Debug == true and dnite:IsDebug(), "debug mode on")
dnite:Debug("shown")
assert(dbgSaid("[Debug] shown"), "debug messages shown in debug mode")
dbg.FireEvent("AUCTION_HOUSE_SHOW")
assert(dnite.Module.Auctions and dnite.Module.Debug.Overlay.isEnabled, "on once its dependency loads")
dbg.SlashCmdList.AUCTIONITE("disable debug")
assert(dbgSaid("debug mode off") and not dnite:IsDebug() and not dnite.Module.Debug.Overlay.isEnabled,
   "debug mode off switches Debug components off")
assert(not gallery.isEnabled and not gallery.window:IsShown(), "debug mode off closes the gallery")
dbg.SlashCmdList.AUCTIONITE("toggle debug")
assert(dnite:IsDebug() and dnite.Module.Debug.Overlay.isEnabled, "toggle debug on")
assert(gallery.window:IsShown(), "the gallery opens again, not toggled shut by its restore")
dbg.SlashCmdList.AUCTIONITE("toggle debug")
assert(not dnite:IsDebug() and not dnite.Module.Debug.Overlay.isEnabled, "toggle debug off")
dbg.SlashCmdList.AUCTIONITE("config Auctionite.Debug true")
assert(dnite.Module.Debug.Overlay.isEnabled, "/nite config Auctionite.Debug does the same")
local own = LodPeer("Own", { version = 1, Debug = { Overlay = { Enabled = true } } })
own.SlashCmdList.AUCTIONITE("load Debug")
own.FireEvent("AUCTION_HOUSE_SHOW")
assert(own.Auctionite.Module.Debug.Overlay.isEnabled, "a component enabled on its own stays on at load")
assert(not own.Auctionite.Module.Debug.Gallery.isEnabled, "the gallery is off outside debug mode")

-- timers: always measured, recorded in Auctionite.Perf only in debug mode; /nite perf prints them and memory
H.cpuMs = 0
local timer = dnite:StartTimer("Test.Work")
H.cpuMs = 5
assert(timer:Stop() == 5, "Stop returns the elapsed milliseconds")
timer = dnite:StartTimer("Test.Work")
H.cpuMs = 8
assert(timer:Elapsed() == 3 and dnite.Perf["Test.Work"].Count == 1, "Elapsed reads without recording")
timer:Stop()
local work = dnite.Perf["Test.Work"]
assert(work.Count == 2 and work.TotalMs == 8 and work.LastMs == 3 and work.PeakMs == 5, "count, total, last, peak")
dbg.SlashCmdList.AUCTIONITE("perf")
assert(dbgSaid("Test.Work  2 x  total 8.0 ms  last 3.0 ms  peak 5.0 ms"), "/nite perf prints timings")
assert(dbgSaid("memory: Auctionite 0.5 MB, Auctions 2.0 MB, Data 0.5 MB") and dbg.memoryUpdated == 1,
   "/nite perf refreshes and prints memory per module")
dbg.SlashCmdList.AUCTIONITE("perf reset")
assert(next(dnite.Perf) == nil, "/nite perf reset clears timings")
dbg.SlashCmdList.AUCTIONITE("disable debug")
timer = dnite:StartTimer("Test.Off")
H.cpuMs = 10
assert(timer:Stop() == 2 and dnite.Perf["Test.Off"] == nil, "measured but not recorded outside debug mode")
dbg.SlashCmdList.AUCTIONITE("perf")
assert(dbgSaid("they are recorded in debug mode"), "/nite perf explains an empty list")
H.cpuMs = 0
