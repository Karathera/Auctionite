-- Run from the repository root: lua5.1 tests/test_core.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")

local testFile = ROOT .. "tests/TestModule.lua"
local f = io.open(testFile, "w")
f:write([[
local addonName = ...
local nite = Auctionite
local Enums = { TestMode = { A = 1, B = 2 } }
nite:AddEnums(Enums)
local Test = nite:RegisterModule(addonName, { description = "test module" })
local Base = Test:NewComponent("Base", { defaults = { Mode = Enums.TestMode.A, Nested = { X = 1 } } })
local Extra = Test:NewComponent("Extra", { deps = { "Base" }, toggleable = true })
Extra.log = {}
function Extra:OnInitialize() table.insert(self.log, "init") end
function Extra:OnEnable() table.insert(self.log, "enable") end
function Extra:OnDisable() table.insert(self.log, "disable") end
nite:RegisterCommand("testcmd", function(arg) Extra.cmd = arg end, "test", Extra)
]])
f:close()

local files = {
  Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
  AuctioniteTest = { "tests/TestModule.lua" },
  AuctioniteLate = { "tests/TestModule.lua" },
}
local env = H.NewPeer("Alice", {
  files = files,
  addons = {
    { name = "AuctioniteTest", lod = true, loadOn = "SOME_EVENT, Blizzard_Thing", commands = "testcmd" },
    { name = "AuctioniteOff", lod = true, enabled = false },
    { name = "AuctioniteNoTrigger", lod = true },
  },
  cfg = { version = 1, Auctionite = { LogLevel = 3 } },
})
local nite = env.Auctionite
assert(env.Auctionite and env.SlashCmdList.AUCTIONITE and env.SLASH_AUCTIONITE2 == "/nite", "globals")
assert(env.AuctioniteCFG.version == 1 and nite.Config == env.AuctioniteCFG, "config saved variable")
assert(nite:GetConfig().LogLevel == 3 and nite:GetConfig().ShowLoginMessage == true, "core config merged")
assert(nite.Enums.LogLevel and nite.Enums.ModuleState and nite.Enums.ModuleLoadPolicy, "core enums")
assert(next(nite.Module) == nil, "core registers no module itself")
assert(nite.Available.Test.State == nite.Enums.ModuleState.LoadOnDemand)
assert(nite.Available.Off.State == nite.Enums.ModuleState.Disabled)
assert(nite.Available.NoTrigger.LoadOn.Events[1] == "AUCTION_HOUSE_SHOW", "policy fallback")
assert(nite.Available.Test.LoadOn.AddOns[1] == "Blizzard_Thing")

-- slash command declared in the toc loads the module, then runs
env.SlashCmdList.AUCTIONITE("testcmd hello")
local Test = nite.Module.Test
assert(Test and Test.Extra.cmd == "hello", "toc command loaded the module and ran")
assert(Test.Base and Test.Components.Extra == Test.Extra, "Module[Name].Component addressing")
assert(table.concat(Test.Extra.log, ",") == "init,enable", table.concat(Test.Extra.log, ","))
assert(nite.Enums.TestMode.B == 2, "module enums appended")
assert(env.AuctioniteCFG.Test.Base.Mode == 1 and env.AuctioniteCFG.Test.Base.Nested.X == 1, "component config")
assert(Test.Extra.fullName == "Test.Extra" and Test.Extra.deps[1] == "Test.Base", "qualified deps")

-- component toggles and gated commands
env.SlashCmdList.AUCTIONITE("disable Extra")
assert(not Test.Extra.isEnabled and env.AuctioniteCFG.Test.Extra.Enabled == false and Test.Extra.log[3] == "disable")
Test.Extra.cmd = nil
env.SlashCmdList.AUCTIONITE("testcmd again")
assert(Test.Extra.cmd == nil, "command gated while its component is disabled")
env.SlashCmdList.AUCTIONITE("enable Test.Extra")
assert(Test.Extra.isEnabled and env.AuctioniteCFG.Test.Extra.Enabled == true)
local ok = nite:DisableComponent("Base")
assert(not ok, "non-toggleable component")

-- reset keeps Enabled and the table
local cfg = Test.Base.config
cfg.Mode = 2
assert(nite:ResetConfig("Test", "Base"))
assert(cfg.Mode == 1 and Test.Base.config == cfg)

-- commands cannot be replaced by another module
assert(not pcall(nite.RegisterCommand, nite, "testcmd", function() end), "duplicate command refused")
-- module names are unique
assert(not pcall(nite.RegisterModule, nite, "AuctioniteTest"), "duplicate module refused")

-- disabled addon module cannot load
local loaded, state = nite:LoadModule("Off")
assert(not loaded and state == nite.Enums.ModuleState.Disabled)

-- saved variable versions: invalid reset, newer left alone
local env2 = H.NewPeer("Bob", { files = files, addons = {}, cfg = { version = "x" } })
assert(env2.AuctioniteCFG.version == 1)
local env3 = H.NewPeer("Cara", { files = files, addons = {}, cfg = { version = 99 } })
assert(env3.AuctioniteCFG.version == 99)

-- runtime state: never saved, per module and component, StateChanged on change only
assert(nite.State.Auctionite.LoggedIn == true, "LoggedIn in State")
assert(Test.state == nite.State.Test and Test.Extra.state == nite.State.Test.Extra, "state tables")
assert(env.AuctioniteCFG.State == nil and rawget(env, "AuctioniteState") == nil, "state is not saved")
local changes = {}
nite:RegisterCallback("StateChanged", function(path, value, old) changes[#changes + 1] = path .. "=" .. tostring(value) .. "<" .. tostring(old) end)
assert(nite:SetState("Test.Extra.Busy", true) == true)
assert(nite:SetState("Test.Extra.Busy", true) == false, "unchanged value does not fire")
nite:SetState("Test.Extra.Busy", false)
assert(table.concat(changes, ",") == "Test.Extra.Busy=true<nil,Test.Extra.Busy=false<true", table.concat(changes, ","))
assert(nite:GetState("Test.Extra.Busy") == false and Test.Extra.state.Busy == false)
assert(nite:GetState("Nope.Missing.Key") == nil)

os.remove(testFile)
print("core tests passed")
