-- Run from the repository root: lua5.1 tests/test_core.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
  Auctionite = { "Auctionite/Core.lua", "Auctionite/Modules/Widgets.lua" },
  AuctioniteConfig = {},
  AuctioniteTest = { "TEST/TestModule.lua" },
}
-- a fake addon module to exercise discovery, triggers, toggles and config groups
local f = io.open(ROOT .. "tests/TestModule.lua", "w")
f:write([[
local Nite = Auctionite
local Enums = { TestMode = { A = 1, B = 2 } }
Nite:AddEnums(Enums)
local M = Nite:NewModule("Test", { toggleable = true, defaults = { Mode = Enums.TestMode.A, Nested = { X = 1 } } })
M.log = {}
function M:OnInitialize() table.insert(self.log, "init") end
function M:OnEnable() table.insert(self.log, "enable") end
function M:OnDisable() table.insert(self.log, "disable") end
Nite:RegisterCommand("testcmd", function(arg) M.cmd = arg end, "test", "Test")
]])
f:close()
files.AuctioniteTest = { "tests/TestModule.lua" }

local env = H.NewPeer("Alice", {
  files = files,
  addons = {
    { name = "AuctioniteTest", lod = true, loadOn = "SOME_EVENT, Blizzard_Thing" },
    { name = "AuctioniteOff", lod = true, enabled = false },
    { name = "AuctioniteConfig", lod = true },
  },
  cfg = { version = 1, Auctionite = { LogLevel = 3 } },
})
local N = env.Auctionite
assert(env.AuctioniteDB.version == 1 and env.AuctioniteCFG.version == 1, "versions")
assert(N.Config == env.AuctioniteCFG and N:GetConfig().LogLevel == 3 and N:GetConfig().ShowLoginMessage == true, "config merge")
assert(N.Module.Widgets and N.Module.Gallery and N.Module.Widgets.isEnabled, "core modules")
assert(N.Enums.LogLevel and N.Enums.ModuleState, "core enums")
assert(N.AddOns.AuctioniteTest.State == N.Enums.ModuleState.LoadOnDemand)
assert(N.AddOns.AuctioniteOff.State == N.Enums.ModuleState.Disabled)
assert(#N.AddOns.AuctioniteTest.LoadOn.Events == 1 and N.AddOns.AuctioniteTest.LoadOn.AddOns[1] == "Blizzard_Thing")
assert(N.AddOns.AuctioniteConfig.LoadOn.Events[1] == nil, "config addon has no policy trigger")
assert(not N.Module.Test, "not loaded yet")

-- trigger: event
env.FireEvent("SOME_EVENT")
assert(N.Module.Test, "loaded by event trigger")
local T = N.Module.Test
assert(table.concat(T.log, ",") == "init,enable", table.concat(T.log, ","))
assert(N.Enums.TestMode.B == 2, "module enums appended")
assert(env.AuctioniteCFG.Test.Mode == 1 and env.AuctioniteCFG.Test.Nested.X == 1 and T.config == env.AuctioniteCFG.Test)

-- commands gated on module
env.SlashCmdList.AUCTIONITE("testcmd hello")
assert(T.cmd == "hello")
env.SlashCmdList.AUCTIONITE("disable Test")
assert(not T.isEnabled and env.AuctioniteCFG.Test.Enabled == false and T.log[3] == "disable")
T.cmd = nil
env.SlashCmdList.AUCTIONITE("testcmd again")
assert(T.cmd == nil, "command gated while disabled")
env.SlashCmdList.AUCTIONITE("enable test")
assert(T.isEnabled and env.AuctioniteCFG.Test.Enabled == true)

-- reset keeps Enabled
env.AuctioniteCFG.Test.Mode = 2
N:ResetConfig("Test")
assert(env.AuctioniteCFG.Test.Mode == 1 and env.AuctioniteCFG.Test.Enabled == true and T.config == env.AuctioniteCFG.Test)

-- disabled addon cannot load
local ok, state = N:LoadAddOnModule("AuctioniteOff")
assert(not ok and state == N.Enums.ModuleState.Disabled)

-- migration: future version left alone, bad version reset
local env2 = H.NewPeer("Bob", { files = files, addons = {}, db = { version = 99 }, cfg = { version = "x" } })
assert(env2.AuctioniteDB.version == 99 and env2.AuctioniteCFG.version == 1)

-- help lists /nite
env.printed = {}
env.SlashCmdList.AUCTIONITE("")
assert(env.printed[1]:find("/nite"), env.printed[1])
os.remove(ROOT .. "tests/TestModule.lua")
print("core tests passed")
