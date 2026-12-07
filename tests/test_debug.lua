-- Run from the repository root: lua5.1 tests/test_debug.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")

-- The self-test checks AuctioniteDebug/ClientFacts.lua. Run against the mock, every fact must pass: a failure here
-- means the mock and the facts disagree.
local files = {
   Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
   AuctioniteFrame = { "AuctioniteFrame/Widgets.lua", "AuctioniteFrame/Window.lua" },
   AuctioniteAuctions = { "AuctioniteAuctions/Backend.lua", "AuctioniteAuctions/AH.lua",
                          "AuctioniteAuctions/AuctionFrame.lua", "AuctioniteAuctions/Tabs.lua",
                          "AuctioniteAuctions/ScanData.lua" },
   AuctioniteSync = { "AuctioniteSync/SHA256.lua", "AuctioniteSync/Protocol.lua", "AuctioniteSync/Exchange.lua" },
   AuctioniteDebug = { "AuctioniteDebug/Debug.lua", "AuctioniteDebug/Overlay.lua", "AuctioniteDebug/Gallery.lua",
                       "AuctioniteDebug/ClientFacts.lua", "AuctioniteDebug/SelfTest.lua" },
}
local addons = {
   { name = "AuctioniteFrame", module = "1", lod = true, commands = "show" },
   { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteFrame" },
     loadOn = "AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI" },
   { name = "AuctioniteSync", module = "1", lod = true, deps = { "AuctioniteAuctions" },
     loadOn = "AuctioniteAuctions" },
   { name = "AuctioniteDebug", module = "1", lod = true, loadOn = "Auctionite.Debug",
     commands = "state, dump, gallery, selftest", debugCommands = "" },
}

-- every fact applies to Mainline and every module is loaded, so nothing is skipped
local env = H.NewPeer("Alice", { files = files, addons = addons, interacting = true,
                                 cfg = { version = 1, Auctionite = { Debug = true } } })
local nite = env.Auctionite
env.FireEvent("AUCTION_HOUSE_SHOW")
H.Step(0)
local SelfTest = nite.Module.Debug and nite.Module.Debug.SelfTest
assert(SelfTest and SelfTest.isEnabled and nite.Module.Sync, "debug mode loaded AuctioniteDebug with SelfTest on")

local function Said(text)
   for _, line in ipairs(env.printed) do if line:find(text, 1, true) then return line end end
end
env.printed = {}
env.SlashCmdList.AUCTIONITE("selftest")
local failures = {}
for _, result in ipairs(SelfTest.results) do
   if result[3] ~= true then failures[#failures + 1] = result[1] .. " " .. result[2] .. ": " .. tostring(result[4]) end
end
assert(#failures == 0, "the mock supplies every fact:\n" .. table.concat(failures, "\n"))
local saved = env.AuctioniteDebugDB.SelfTest
assert(saved.Client == "Mainline" and saved.Version == nite.Version and saved.Failed == 0 and saved.Skipped == 0
   and saved.Passed == #SelfTest.results and #saved.Results == #SelfTest.results, "the run is saved")
assert(saved.Results[1]:find("^PASS Globals ") and SelfTest.report:find("\nPASS Hashing SHA256", 1, true),
   "results as PASS lines in the saved list and the report")
assert(Said(("Auctionite Debug|r: self-test Mainline %s: %d passed, 0 failed, 0 skipped"):format(nite.Version,
   saved.Passed)), "chat summary")
assert(SelfTest.window and SelfTest.window:IsShown(), "the results window opens")
for _, group in ipairs({ "Globals", "Values", "Calls", "Templates", "Events", "Packing", "Hashing" }) do
   assert(SelfTest.report:find(" " .. group .. " ", 1, true), "the run covers " .. group)
end

assert(SelfTest.report:find("PASS Globals C_AuctionHouse", 1, true)
   and SelfTest.report:find("PASS Events REPLICATE_ITEM_LIST_UPDATE", 1, true), "Modern facts run on Mainline")
assert(env.AuctioniteDebugDB.version == 1, "AuctioniteDebugDB version")

-- facts the client breaks fail in chat, the saved list and the report: one of every kind
local shown
SelfTest.window.Text.SetText = function(_, text) shown = text end
SelfTest.window:Hide()
local real = { wipe = env.wipe, IsInRaid = env.IsInRaid, GetTime = env.GetTime, UnitName = env.UnitName,
               CreateFrame = env.CreateFrame }
local ScanData, SHA256 = nite.Module.Auctions.ScanData, nite.Module.Sync.SHA256
local unpackSeries, sealSeries, hex = ScanData.UnpackSeries, ScanData.SealSeries, SHA256.Hex
local eventFrame = SelfTest.eventFrame
local registerEvent = eventFrame.RegisterEvent
env.wipe, env.IsInRaid = nil, nil
env.GetTime = function() error("no clock") end
env.UnitName = function() return nil end
env.Enum.PlayerInteractionType.Auctioneer = 99
env.CreateFrame = function(kind, name, parent, template)
   if template == "AuctioniteWindowTemplate" then error("no template") end
   local frame = real.CreateFrame(kind, name, parent, template)
   if template == "UICheckButtonTemplate" then frame.Text = nil end
   return frame
end
function eventFrame:RegisterEvent(event)
   if event == "IGNORELIST_UPDATE" then error("unknown event") end
   return registerEvent(self, event)
end
ScanData.UnpackSeries = function() end
SHA256.Hex = function() return "00" end
env.printed = {}
env.SlashCmdList.AUCTIONITE("selftest")
saved = env.AuctioniteDebugDB.SelfTest
local expected = {
   "FAIL Globals wipe: is nil, expected function",
   "FAIL Globals IsInRaid: is nil, expected function",
   "FAIL Values Enum.PlayerInteractionType.Auctioneer: is 99, expected 21",
   "FAIL Calls IsInRaid: is nil, expected function",
   "FAIL Calls GetTime: error: ",
   "FAIL Calls UnitName: return 1 is nil, expected string",
   "FAIL Templates UICheckButtonTemplate: no Text",
   "FAIL Templates AuctioniteWindowTemplate: CreateFrame error: ",
   "FAIL Events IGNORELIST_UPDATE: RegisterEvent error: ",
   "FAIL Packing ScanData: Time 1 is ",
   'FAIL Hashing SHA256: "" hashes to 00',
}
assert(saved.Failed == #expected, "one failure per broken fact, got " .. saved.Failed .. ":\n" .. SelfTest.report)
for _, line in ipairs(expected) do
   assert(Said("[Error] " .. line), "in chat: " .. line)
   assert(SelfTest.report:find(line, 1, true) and shown == SelfTest.report, "in the window: " .. line)
end
assert(SelfTest.window:IsShown(), "a new run shows the window again")
assert(SelfTest.report:find("FAIL Calls GetTime: error: [^\n]*no clock"), "the call's error text")
assert(next(eventFrame.events) == nil, "the event check leaves no event registered")
ScanData.UnpackSeries = unpackSeries
ScanData.SealSeries = function() return 0 end
env.SlashCmdList.AUCTIONITE("selftest")
assert(SelfTest.report:find("FAIL Packing ScanData: SealSeries did not seal 3 points", 1, true),
   "a seal that packs less")
ScanData.SealSeries, SHA256.Hex, eventFrame.RegisterEvent = sealSeries, hex, nil
for key, fn in pairs(real) do env[key] = fn end
env.Enum.PlayerInteractionType.Auctioneer = 21
env.SlashCmdList.AUCTIONITE("selftest")
assert(env.AuctioniteDebugDB.SelfTest.Failed == 0, "restored:\n" .. SelfTest.report)

-- a check whose module is not loaded is skipped; facts for other clients are left out
local lone = H.NewPeer("Bob", { files = files, addons = { addons[4] }, interacting = true, projectID = 2,
                                cfg = { version = 1, Auctionite = { Debug = true } } })
H.Step(0)
lone.SlashCmdList.AUCTIONITE("selftest")
saved = lone.AuctioniteDebugDB.SelfTest
local text = table.concat(saved.Results, "\n")
assert(saved.Client == "Vanilla" and saved.Failed == 0, "Classic Era client, no failures:\n" .. text)
local skips = select(2, text:gsub("SKIP ", ""))
assert(saved.Skipped == skips and skips == 4, "the skips are counted: " .. saved.Skipped)
assert(text:find("SKIP Packing ScanData: module Auctions not loaded", 1, true)
   and text:find("SKIP Templates AuctioniteWindowTemplate: module Frame not loaded", 1, true), "skips say why")
assert(not text:find("REPLICATE_ITEM_LIST_UPDATE", 1, true) and not text:find("C_AuctionHouse", 1, true),
   "Modern-only facts are left out")

-- debug mode off closes the window
env.SlashCmdList.AUCTIONITE("disable debug")
assert(not SelfTest.isEnabled and not SelfTest.window:IsShown(), "debug mode off closes the results window")
env.SlashCmdList.AUCTIONITE("enable debug")
assert(SelfTest.isEnabled and not SelfTest.window:IsShown(), "debug mode on again does not reopen an old report")

-- outside debug mode the self-test stays off when its module is loaded by hand
local hand = H.NewPeer("Cal", { files = files, addons = { addons[4] } })
hand.SlashCmdList.AUCTIONITE("load Debug")
assert(hand.Auctionite.Module.Debug and not hand.Auctionite.Module.Debug.SelfTest.isEnabled, "off by default")
print("debug tests passed")
