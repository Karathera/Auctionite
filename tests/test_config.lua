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
   Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
   AuctioniteFrame = { "AuctioniteFrame/Widgets.lua", "AuctioniteFrame/Window.lua" },
   AuctioniteBlocklist = { "AuctioniteBlocklist/Players.lua" },
}
local env = H.NewPeer("Alice", { files = files, settings = Settings, addons = {
   { name = "AuctioniteFrame", module = "1", lod = true, commands = "show" },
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

env.SlashCmdList.AUCTIONITE("load Frame")
assert(nite.Module.Frame.Window, "/nite load Frame")
env.SlashCmdList.AUCTIONITE("config Blocklist.Players.Enabled false")
assert(not nite.Module.Blocklist.Players.isEnabled, "Enabled goes through DisableComponent")
env.SlashCmdList.AUCTIONITE("config Blocklist.Players.Enabled true")
env.SlashCmdList.AUCTIONITE("config Frame.Window.X 25")
assert(env.AuctioniteCFG.Frame.Window.X == 25)
env.SlashCmdList.AUCTIONITE("config reset Frame.Window")
assert(env.AuctioniteCFG.Frame.Window.X == 0, "component reset")
env.SlashCmdList.AUCTIONITE("config reset")
assert(nite:GetConfig().ShowLoginMessage == true, "core reset")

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
