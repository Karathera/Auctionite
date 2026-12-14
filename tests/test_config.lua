-- Run from the repository root: lua5.1 tests/test_config.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local opened
local Settings = {}
Settings.RegisterCanvasLayoutCategory = function(frame, name) return { name = name, GetID = function() return 7 end } end
Settings.RegisterAddOnCategory = function(category) Settings.registered = category end
Settings.OpenToCategory = function(id) opened = id end
Settings.RegisterCanvasLayoutSubcategory = function(parent, frame, name)
   Settings.sub = { parent = parent, frame = frame, name = name }
   return Settings.sub
end
local files = {
   Auctionite = H.CoreFiles,
   AuctioniteData = H.DataFiles,
   AuctioniteAuctions = H.AuctionsFiles,
   AuctioniteBlocklist = { "AuctioniteBlocklist/Players.lua" },
}
local env = H.NewPeer("Alice", { files = files, settings = Settings, addons = {
   { name = "AuctioniteData", module = "1", lod = true },
   { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteData" }, commands = "show" },
   { name = "AuctioniteBlocklist", module = "1", lod = true, loadOn = "PLAYER_LOGIN" },
} })
local nite = env.Auctionite
assert(nite.Module.Config == nil and nite.SettingsPage, "settings are part of the core")
assert(env.AuctioniteSettingsPage == nite.SettingsPage, "settings page is named")
assert(Settings.registered and Settings.registered.name == "Auctionite", "Settings category registered at login")
env.SlashCmdList.AUCTIONITE("config")
assert(opened == 7, "/nite config opens the Settings page")

env.SlashCmdList.AUCTIONITE("config auctionite.loglevel warning")
assert(nite:GetConfig().LogLevel == nite.Enums.LogLevel.Warning, "enum by name, case-insensitive path")
env.SlashCmdList.AUCTIONITE("config Auctionite.ShowLoginMessage off")
assert(nite:GetConfig().ShowLoginMessage == false)
env.SlashCmdList.AUCTIONITE("config Auctionite.Nope 1")
assert(nite:GetConfig().Nope == nil, "no new keys")

env.SlashCmdList.AUCTIONITE("load Auctions")
assert(nite.Module.Auctions.Window and not nite.Module.Frame, "the window is part of Auctions")
env.SlashCmdList.AUCTIONITE("config Blocklist.Players.Enabled false")
assert(not nite.Module.Blocklist.Players.isEnabled, "Enabled goes through DisableComponent")
env.SlashCmdList.AUCTIONITE("config Blocklist.Players.Enabled true")
env.SlashCmdList.AUCTIONITE("config Auctions.Window.X 25")
assert(env.AuctioniteCFG.Auctions.Window.X == 25)
env.SlashCmdList.AUCTIONITE("config reset Auctions.Window")
assert(env.AuctioniteCFG.Auctions.Window.X == 0, "component reset")
env.SlashCmdList.AUCTIONITE("config reset")
assert(nite:GetConfig().ShowLoginMessage == true, "core reset")

-- max frame time: 0 is Auto, 4 ms at 140 FPS and up, 6 ms below; 1 to 16 is fixed
assert(nite:GetConfig().MaxFrameTime == 0, "Auto by default")
for _, case in ipairs({ { 144, 4 }, { 140, 4 }, { 139.9, 6 }, { 60, 6 }, { 0, 6 }, { false, 6 } }) do
   H.framerate = case[1] or nil
   assert(nite:GetMaxFrameTime() == case[2], "Auto at " .. tostring(case[1]) .. " FPS")
end
nite:SetConfig("Auctionite.MaxFrameTime", 5)
for _, fps in ipairs({ 144, 60 }) do
   H.framerate = fps
   assert(nite:GetMaxFrameTime() == 5, "a fixed value at any frame rate")
end
H.framerate = 144
for _, bad in ipairs({ -1, 2.5, 17 }) do
   nite:GetConfig().MaxFrameTime = bad
   assert(nite:GetMaxFrameTime() == 4, tostring(bad) .. " reads as Auto")
end
nite:GetConfig().MaxFrameTime = 0
for _, bad in ipairs({ "100", "2.5", "-1", "17" }) do
   env.SlashCmdList.AUCTIONITE("config Auctionite.MaxFrameTime " .. bad)
   assert(nite:GetConfig().MaxFrameTime == 0 and env.printed[#env.printed]:find("invalid value '" .. bad, 1, true),
      "the command refuses " .. bad)
end
local rangeOk, rangeErr = pcall(nite.SetConfig, nite, "Auctionite.MaxFrameTime", 100)
assert(not rangeOk and nite:GetConfig().MaxFrameTime == 0, "code setting a value outside 0 to 16 asserts")
assert(tostring(rangeErr):find("expects a whole number from 0 to 16", 1, true), "the error names the range")
assert(not pcall(nite.SetConfig, nite, "Auctionite.MaxFrameTime", 2.5), "a fraction asserts")
env.SlashCmdList.AUCTIONITE("config Auctionite.MaxFrameTime 3")
assert(nite:GetConfig().MaxFrameTime == 3 and nite:GetMaxFrameTime() == 3, "set by command")
env.SlashCmdList.AUCTIONITE("config reset")
assert(nite:GetConfig().MaxFrameTime == 0, "reset gives Auto")
H.framerate = 144

-- the settings page lists Auto, then fixed values; a choice saves it
local settingsPage = nite.SettingsPage
assert(settingsPage.MaxFrameTimeLabel.text == "Max frame time", "labelled")
local radios = {}
local function CreateRadio(_, label, isSelected, setSelected, value)
   radios[#radios + 1] = { Label = label, IsSelected = isSelected, Set = setSelected, Value = value }
end
settingsPage.MaxFrameTimeDropdown.menu(settingsPage.MaxFrameTimeDropdown, { CreateRadio = CreateRadio })
local labels = {}
for _, radio in ipairs(radios) do labels[#labels + 1] = radio.Label end
assert(table.concat(labels, "|") == "Auto (4 ms at 140 FPS and up, 6 ms below)|2 ms|3 ms|4 ms|5 ms|6 ms|8 ms",
   "choices in order: " .. table.concat(labels, "|"))
assert(radios[1].IsSelected(radios[1].Value) and not radios[5].IsSelected(radios[5].Value), "Auto is selected")
radios[5].Set(radios[5].Value)
assert(nite:GetConfig().MaxFrameTime == 5 and radios[5].IsSelected(radios[5].Value), "choosing 5 ms saves 5")
for i = 2, #radios do
   assert(radios[i].Label == radios[i].Value .. " ms", "each choice saves the value its label names")
end
local generated = settingsPage.MaxFrameTimeDropdown.generated or 0
settingsPage.ResetButton.scripts.OnClick(settingsPage.ResetButton)
assert(nite:GetConfig().MaxFrameTime == 0, "reset gives Auto")
assert(settingsPage.MaxFrameTimeDropdown.generated == generated + 1, "a reset redraws the menu")

-- the log level dropdown lists every level, lowest first, under its label
radios = {}
settingsPage.LogLevelDropdown.menu(settingsPage.LogLevelDropdown, { CreateRadio = CreateRadio })
labels = {}
for _, radio in ipairs(radios) do labels[#labels + 1] = radio.Label end
assert(table.concat(labels, "|") == "Debug|Info|Warning|Error|None", "levels in order: " .. table.concat(labels, "|"))
radios[3].Set(radios[3].Value)
assert(nite:GetConfig().LogLevel == nite.Enums.LogLevel.Warning and radios[3].IsSelected(radios[3].Value),
   "choosing Warning saves it")
radios = {}
settingsPage.LoadPolicyDropdown.menu(settingsPage.LoadPolicyDropdown, { CreateRadio = CreateRadio })
assert(radios[#radios].Label == "When the Auction House opens", "load policies show their labels, not enum keys")
nite:ResetConfig()

-- the Blocklist page is a subcategory; its checkbox and /nite config change the same setting
local players = nite.Module.Blocklist.Players
local page, check = env.AuctioniteBlocklistSettingsPage, env.AuctioniteBlocklistPurgeCheck
assert(Settings.sub and Settings.sub.parent == Settings.registered and Settings.sub.frame == page
   and Settings.sub.name == "Blocklist" and players.category == Settings.sub, "Blocklist page under Auctionite")
page:Show()
assert(check.checked == false, "the checkbox shows the setting, off by default")
check:SetChecked(true)
check.scripts.OnClick(check)
assert(env.AuctioniteCFG.Blocklist.Players.PurgeBlockedData == true and #env.popups == 1,
   "ticking the checkbox turns the setting on and asks")
env.StaticPopupDialogs.AUCTIONITE_PURGE_BLOCKED.OnCancel()
assert(env.AuctioniteCFG.Blocklist.Players.PurgeBlockedData == false and check.checked == false,
   "a no unticks the checkbox")
check:SetChecked(true)
check.scripts.OnClick(check)
env.StaticPopupDialogs.AUCTIONITE_PURGE_BLOCKED.OnAccept()
assert(check.checked == true, "a yes keeps it ticked")
check:SetChecked(false)
check.scripts.OnClick(check)
assert(env.AuctioniteCFG.Blocklist.Players.PurgeBlockedData == false and #env.popups == 2, "unticking does not ask")
env.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
assert(check.checked == true, "the checkbox follows /nite config")
print("config tests passed")
