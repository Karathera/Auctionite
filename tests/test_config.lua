-- Run from the repository root: lua5.1 tests/test_config.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local opened
local Settings = {}
Settings.RegisterCanvasLayoutCategory = function(frame, name) return { name = name, GetID = function() return 7 end } end
Settings.RegisterAddOnCategory = function(category) Settings.registered = category end
Settings.OpenToCategory = function(id) opened = id end
local files = {
  Auctionite = { "Auctionite/Core.lua" },
  AuctioniteConfig = { "AuctioniteConfig/Components/Config.lua" },
  AuctioniteFrame = { "AuctioniteFrame/Components/Widgets.lua" },
}
local env = H.NewPeer("Alice", { files = files, settings = Settings, addons = {
  { name = "AuctioniteConfig" },
  { name = "AuctioniteFrame", lod = true, commands = "show, gallery" },
} })
local nite = env.Auctionite
assert(nite.Module.Config and nite.Module.Config.Panel.isEnabled, "Config always loaded")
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
assert(nite.Module.Frame.Gallery.isEnabled, "/nite load Frame")
env.SlashCmdList.AUCTIONITE("config Frame.Gallery.Enabled false")
assert(not nite.Module.Frame.Gallery.isEnabled, "Enabled goes through DisableComponent")
env.SlashCmdList.AUCTIONITE("config Frame.Window.X 25")
assert(env.AuctioniteCFG.Frame.Window.X == 25)
env.SlashCmdList.AUCTIONITE("config reset Frame.Window")
assert(env.AuctioniteCFG.Frame.Window.X == 0, "component reset")
env.SlashCmdList.AUCTIONITE("config reset")
assert(nite:GetConfig().ShowLoginMessage == true, "core reset")
print("config tests passed")
