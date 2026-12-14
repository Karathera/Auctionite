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
local Lib = Test:NewComponent("Lib", { toggleable = true })
local User = Test:NewComponent("User", { deps = { "Lib" }, toggleable = true })
Lib.pings, Lib.ticks, Lib.afters, Lib.limited, Lib.hooked, Lib.shows = 0, 0, 0, 0, 0, 0
Lib.target = { Do = function() end }
function Lib:OnInitialize()
   self.earlyOk = pcall(self.RegisterMessage, self, "TestPing", print)
   self.early = self:OwnFrame(CreateFrame("Frame"))
end
function Lib:OnEnable()
   self.panel = self.panel or self:OwnFrame(CreateFrame("Frame"))
   self:Hook(self.target, "Do", function(c, _, n) c.hooked = c.hooked + n end)
   self:HookScript(self.panel, "OnShow", function(c) c.shows = c.shows + 1 end)
   self:RegisterMessage("TestPing", function(c, n) c.pings = c.pings + n end)
   self:NewTicker(1, function(c) c.ticks = c.ticks + 1 end)
   self:After(5, function(c) c.afters = c.afters + 1 end)
   self:NewTicker(1, function(c) c.limited = c.limited + 1 end, 2)
end
User.pings = 0
function User:OnEnable() self:RegisterMessage("TestPing2", function(c) c.pings = c.pings + 1 end) end
local Broken = Test:NewComponent("Broken", { deps = { "Nope.Missing" } })
local Stuck = Test:NewComponent("Stuck", { deps = { "Extra" } })
local Quiet = Test:NewComponent("Quiet", { toggleable = true, enabledByDefault = false })
local Old = Test:NewComponent("Old", { requires = { "C_NoSuchApi" }, toggleable = true })
local OldUser = Test:NewComponent("OldUser", { deps = { "Old" }, toggleable = true })
-- WARN: registered before its dependency, so the sort reaches OldLate first through EarlyUser.
Test:NewComponent("EarlyUser", { deps = { "OldLate" }, toggleable = true })
Test:NewComponent("OldLate", { requires = { "C_NoSuchApi.Thing" }, toggleable = true })
local Has = Test:NewComponent("Has", { requires = { "C_Timer", "C_Timer.After" } })
Test.supportedCalls = 0
Test:NewComponent("Unsup", { supported = function() return false, "needs the moon" end, toggleable = true })
Test:NewComponent("UnsupUser", { deps = { "Unsup" }, toggleable = true })
Test:NewComponent("UnsupQuiet", { supported = function() return false end, toggleable = true })
Test:NewComponent("Sup", { supported = function() Test.supportedCalls = Test.supportedCalls + 1 return true end })
Test:NewComponent("Both", { requires = { "C_NoSuchApi" }, toggleable = true,
   supported = function() Test.bothCalled = true return true end })
nite:RegisterCommand("oldcmd", function() end, "old", Old)
local Throws = Test:NewComponent("Throws", { toggleable = true, enabledByDefault = false })
Test:NewComponent("Trigger", { toggleable = true, enabledByDefault = false })
Throws.tries = 0
function Throws:OnEnable()
   self.tries = self.tries + 1
   self:RegisterMessage("TestPing", function() end)
   error("boom")
end
Base.applied = 0
function Base:ApplyConfig() self.applied = self.applied + 1 end
]])
f:close()

local files = {
   Auctionite = H.CoreFiles,
   AuctioniteTest = { "tests/TestModule.lua" },
   AuctioniteLate = { "tests/TestModule.lua" },
}
local env = H.NewPeer("Alice", {
   files = files,
   addons = {
      { name = "AuctioniteTest", module = "1", lod = true, loadOn = "SOME_EVENT, Blizzard_Thing", commands = "testcmd",
        messages = "TestPing, TestPing2" },
      { name = "AuctioniteOff", module = "1", lod = true, enabled = false },
      { name = "AuctioniteNoTrigger", module = "1", lod = true, messages = "TestPing", commands = "latecmd" },
      { name = "AuctioniteForeign", lod = true },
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
assert(nite.Available.Foreign == nil and not nite:IsModuleAddOn("AuctioniteForeign"), "no toc field, not a module")
assert(nite:IsModuleName("AuctioniteForeign") and not nite:IsModuleName("Auctionite"), "name prefix test")
assert(not pcall(nite.RegisterModule, nite, "AuctioniteForeign"), "RegisterModule needs the toc field")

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
env.printed = {}
env.SlashCmdList.AUCTIONITE("testcmd again")
assert(Test.Extra.cmd == nil, "command gated while its component is disabled")
assert(env.printed[1]:find("Test.Extra is off", 1, true), "explains why: " .. tostring(env.printed[1]))

-- help groups commands by module, Core first, and shows why a command is off
env.printed = {}
env.SlashCmdList.AUCTIONITE("help")
local help = "\n" .. table.concat(env.printed, "\n"):gsub("|cff33ccffAuctionite|r: ", "") .. "\n"
local core, test, late = help:find("\nCore\n", 1, true), help:find("\nTest\n", 1, true),
   help:find("\nNoTrigger (not loaded)\n", 1, true)
assert(core and test and late and core < late and late < test, "groups in order:\n" .. help)
assert(help:find("\n  config [", core, true) < late, "core command under Core, usage not repeated")
assert(help:find("\n  help - list commands", core, true), "name added when the help text lacks it")
assert(help:find("testcmd - test (off: /nite enable Test.Extra)", test, true), "off command explained:\n" .. help)
assert(help:find("latecmd - loads the module", late, true), "toc command of an unloaded module")

-- modules list: state as sign and word, no green/red
env.printed = {}
env.SlashCmdList.AUCTIONITE("modules")
local list = table.concat(env.printed, "\n")
assert(list:find("+ on", 1, true) and list:find("- off", 1, true), "sign and word:\n" .. list)
assert(not list:find("ff00ff00", 1, true) and not list:find("ffff4040", 1, true), "no green/red")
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

-- game type from WOW_PROJECT_ID; an unknown or missing project leaves API.Client nil
local GameClient = nite.Enums.GameClient
for projectID, client in pairs({ [1] = GameClient.Mainline, [2] = GameClient.Vanilla, [5] = GameClient.TBC,
                                 [14] = false, [19] = GameClient.Mists, [18] = GameClient.Forever,
                                 [11] = false }) do
   local peer = H.NewPeer("P" .. projectID,
      { files = files, addons = {}, cfg = { version = 1 }, projectID = projectID })
   assert(peer.Auctionite.API.Client == (client or nil), "project " .. projectID)
end
-- realm key: the first of the connected realms; the region where there is no realm (Forever)
for _, case in ipairs({
   { realm = "Realm", key = "Realm" },
   { realm = "Zeta", realms = { "Alpha Beta", "Zeta" }, key = "AlphaBeta" },
   { realm = "", key = "US" },
   { realm = "", region = "EU", key = "EU" },
}) do
   local peer = H.NewPeer("R" .. case.key, { files = files, addons = {}, cfg = { version = 1 }, realm = case.realm,
      realms = case.realms, region = case.region })
   assert(peer.Auctionite.Util.GetRealmKey() == case.key, "realm key " .. case.key)
end
local unset = H.NewPeer("Pnil", { files = files, addons = {}, cfg = { version = 1 }, projectID = false })
assert(unset.Auctionite.API.Client == nil, "no WOW_PROJECT_ID")

-- fix 1 + 8: a cascaded disable is not saved and the dependant returns with its dependency
local Lib, User = Test.Lib, Test.User
assert(Lib.isEnabled and User.isEnabled)
env.SlashCmdList.AUCTIONITE("disable Lib")
assert(not User.isEnabled and env.AuctioniteCFG.Test.User.Enabled ~= false, "cascade not saved")
env.SlashCmdList.AUCTIONITE("enable Lib")
assert(User.isEnabled, "dependant came back")
env.SlashCmdList.AUCTIONITE("disable User")
env.SlashCmdList.AUCTIONITE("disable Lib")
env.SlashCmdList.AUCTIONITE("enable Lib")
assert(not User.isEnabled and env.AuctioniteCFG.Test.User.Enabled == false, "user choice kept")

-- fix 4: an unknown dependency skips that component only
assert(Test.Broken.broken and not Test.Broken.initialized and Test.Base.initialized, "broken component skipped")

-- option rules: mistakes in the call assert, an always-on component needing a toggleable one is skipped
assert(Test.Stuck.broken and Test.Stuck.broken:find("always on", 1, true) and not Test.Stuck.initialized,
   "always-on component with a toggleable dependency skipped: " .. tostring(Test.Stuck.broken))
assert(not pcall(Test.NewComponent, Test, "Typo", { togglable = true }), "unknown option refused")
assert(not pcall(Test.NewComponent, Test, "Off", { enabledByDefault = false }), "enabledByDefault needs toggleable")
assert(not pcall(Test.NewComponent, Test, "Reserved", { toggleable = true, defaults = { Enabled = true } }),
   "Enabled reserved in defaults")
assert(pcall(Test.NewComponent, Test, "Fine", { toggleable = true, enabledByDefault = false, defaults = { X = 1 } }),
   "valid options accepted")

-- requires: a missing client API makes a component and its dependants unsupported, not broken
local Old, OldUser, Has = Test.Old, Test.OldUser, Test.Has
assert(Old.unsupported == "needs C_NoSuchApi" and not Old.broken and not Old.initialized and not Old.isEnabled,
   "missing API: " .. tostring(Old.unsupported))
assert(OldUser.unsupported == "needs unsupported component Test.Old" and not OldUser.broken,
   tostring(OldUser.unsupported))
assert(Has.isEnabled and not Has.unsupported, "present API and dotted path accepted")
assert(Test.EarlyUser.unsupported == "needs unsupported component Test.OldLate" and not Test.EarlyUser.initialized,
   "dependant registered first: " .. tostring(Test.EarlyUser.unsupported))
env.printed = {}
nite:InitializeComponents()
for _, line in ipairs(env.printed) do assert(not line:find("Old", 1, true), "unsupported is not an error: " .. line) end
env.SlashCmdList.AUCTIONITE("enable Old")
assert(env.printed[#env.printed]:find("Test.Old: unsupported on this client: needs C_NoSuchApi", 1, true),
   tostring(env.printed[#env.printed]))
local setOk, setWhy = nite:SetConfig("Test.Old.Enabled", true)
assert(not setOk and setWhy:find("unsupported", 1, true), "SetConfig on an unsupported component")
assert(not nite:DisableComponent(Old), "an unsupported component cannot be toggled")
assert(not pcall(Test.NewComponent, Test, "BadReq", { requires = "C_Timer" }), "requires must be a list")

-- supported: a false result makes a component and its dependants unsupported, with its reason
assert(Test.Unsup.unsupported == "needs the moon" and not Test.Unsup.broken and not Test.Unsup.isEnabled,
   tostring(Test.Unsup.unsupported))
assert(Test.UnsupUser.unsupported == "needs unsupported component Test.Unsup", tostring(Test.UnsupUser.unsupported))
assert(Test.UnsupQuiet.unsupported == "not supported on this client", tostring(Test.UnsupQuiet.unsupported))
assert(Test.Sup.isEnabled and not Test.Sup.unsupported and Test.supportedCalls == 1, "supported is called once")
assert(Test.Both.unsupported == "needs C_NoSuchApi" and not Test.bothCalled, "a missing global wins over supported")
local supOk, supErr = pcall(Test.NewComponent, Test, "BadSup", { supported = true })
assert(not supOk and supErr:find("supported must be a function", 1, true), tostring(supErr))
env.printed = {}
env.SlashCmdList.AUCTIONITE("modules")
local listed = table.concat(env.printed, "\n")
assert(listed:find("x unsupported|r (needs C_NoSuchApi)", 1, true), "unsupported listed:\n" .. listed)
env.printed = {}
env.SlashCmdList.AUCTIONITE("help")
assert(table.concat(env.printed, "\n"):find("oldcmd - old (unsupported on this client)", 1, true),
   "help says unsupported")

-- an OnEnable that throws leaves the component off, released, and reported
local Throws = Test.Throws
local thrown = {}
local handler = env.geterrorhandler
env.geterrorhandler = function() return function(e) thrown[#thrown + 1] = e end end
local enOk, enWhy = nite:EnableComponent(Throws)
assert(not enOk and enWhy == "failed: OnEnable error" and #thrown == 1, tostring(enWhy))
assert(not Throws.isEnabled and Throws.failed and next(Throws.messages) == nil, "released after a failed enable")
nite:EnableComponent(Test.Trigger)
assert(Throws.tries == 1, "a cascade does not retry a failed component")
env.printed = {}
env.SlashCmdList.AUCTIONITE("modules")
assert(table.concat(env.printed, "\n"):find("! error|r (OnEnable error)", 1, true), "failed listed")
env.SlashCmdList.AUCTIONITE("enable Throws")
assert(Throws.tries == 2 and not Throws.isEnabled, "an explicit enable tries again")
Throws.enableAttempted = nil
nite:EnablePendingComponents()
assert(Throws.tries == 3 and not Throws.waitingForDeps, "a failed login enable does not wait for dependencies")
nite:DisableComponent(Test.Trigger)
nite:EnableComponent(Test.Trigger)
assert(Throws.tries == 3, "and is not retried by a cascade")
env.geterrorhandler = handler

-- two channels: WoW events from the client, declared messages from Auctionite
local declaredTwice = false
env.printed = {}
nite:ScanModules()
for _, line in ipairs(env.printed) do
   if line:find("NoTrigger declares message TestPing, already declared by Test", 1, true) then declaredTwice = true end
end
assert(declaredTwice and nite.Messages.TestPing == "Test", "a message declared by two modules is reported, first kept")
assert(nite.Messages.Attached == nil, "messages of modules that are not installed are not declared")
assert(not pcall(nite.RegisterMessage, nite, "Atached", print), "undeclared message refused on register")
assert(not pcall(nite.SendMessage, nite, "Atached"), "undeclared message refused on send")
assert(not pcall(nite.SendMessage, nite, "AUCTION_HOUSE_SHOW"), "a WoW event cannot be sent as a message")
local seen = {}
assert(nite:RegisterEvent("SOME_EVENT", function(...) seen[#seen + 1] = select("#", ...) .. ":" .. tostring((...)) end))
assert(nite:RegisterEvent("UNKNOWN_EVENT", print) == false, "an event this client lacks returns false")
env.FireEvent("SOME_EVENT", "arg")
assert(seen[1] == "1:arg", "event handler gets the arguments only: " .. tostring(seen[1]))
local owned = {}
nite:RegisterEvent("SOME_EVENT", function(o, a) owned[#owned + 1] = tostring(o == owned) .. a end, owned)
env.FireEvent("SOME_EVENT", "x")
assert(owned[1] == "truex", "with an owner the handler gets the owner first")
nite:UnregisterEvent("SOME_EVENT", owned)
env.FireEvent("SOME_EVENT", "y")
assert(#owned == 1 and #seen == 3, "unregister by owner")

-- fix 2: the version key is not reachable from /nite config
env.SlashCmdList.AUCTIONITE("config version 7")
assert(env.AuctioniteCFG.version == 1, "version protected")

-- fix 10: set and reset re-apply a component's settings
local applied = Test.Base.applied
env.SlashCmdList.AUCTIONITE("config Test.Base.Mode 2")
assert(Test.Base.applied == applied + 1 and env.AuctioniteCFG.Test.Base.Mode == 2)
nite:ResetConfig("Test", "Base")
assert(Test.Base.applied == applied + 2 and env.AuctioniteCFG.Test.Base.Mode == 1)

-- one path scheme for State and config: SetConfig is the one way to change a setting
local sent = {}
nite:RegisterMessage("ConfigChanged", function(path, value, old)
   sent[#sent + 1] = path .. "=" .. tostring(value) .. "<" .. tostring(old)
end)
applied = Test.Base.applied
assert(nite:SetConfig("Test.Base.Nested.X", 5) and env.AuctioniteCFG.Test.Base.Nested.X == 5, "nested key set")
assert(Test.Base.applied == applied + 1, "ApplyConfig ran")
assert(sent[#sent] == "Test.Base.Nested.X=5<1", "ConfigChanged with old value: " .. tostring(sent[#sent]))
local count = #sent
assert(nite:SetConfig("Test.Base.Nested.X", 5) and #sent == count, "unchanged value sends nothing")
assert(not pcall(nite.SetConfig, nite, "Test.Base.Nested.Y", 1), "unknown path asserts")
assert(not pcall(nite.SetConfig, nite, "test.base.mode", 1), "code paths are exact case")
assert(not pcall(nite.SetConfig, nite, "Test.Base.Mode", "B"), "wrong type asserts")
assert(not pcall(nite.SetConfig, nite, "Test.Base.Nested", {}), "a table is not set whole")
assert(not pcall(nite.SetConfig, nite, "Auctionite.LogLevel", 99), "enum value checked")
assert(not pcall(nite.SetConfig, nite, "version", 2), "version unreachable")
assert(nite:GetConfig("Test.Base.Nested.X") == 5 and nite:GetConfig().LogLevel == 3, "GetConfig with and without path")

-- component shortcuts use keys relative to the component
assert(Test.Base:GetConfig("Nested.X") == 5 and Test.Base:SetConfig("Nested.X", 1), "component config shortcut")
assert(sent[#sent] == "Test.Base.Nested.X=1<5")
assert(Test.Base:SetState("Busy", true) and nite.State.Test.Base.Busy == true and Test.Base:GetState("Busy"),
   "component state shortcut")

-- Enabled of a component never toggled (off by default) has no saved key yet, but is reachable
assert(not Test.Quiet.isEnabled and Test.Quiet.config.Enabled == nil, "Quiet starts off with no Enabled key")
env.SlashCmdList.AUCTIONITE("config test.quiet.enabled on")
assert(Test.Quiet.isEnabled and Test.Quiet.config.Enabled == true, "typed path reaches Enabled")
assert(sent[#sent] == "Test.Quiet.Enabled=true<nil", tostring(sent[#sent]))
assert(nite:SetConfig("Test.Quiet.Enabled", false) and not Test.Quiet.isEnabled, "SetConfig toggles")
assert(not pcall(nite.SetConfig, nite, "Test.Quiet.Enabled", "on"), "Enabled expects a boolean")

-- fix 11: load policy changes mention /reload
env.printed = {}
env.SlashCmdList.AUCTIONITE("config Auctionite.ModuleLoadPolicy Manual")
local noticed = false
for _, line in ipairs(env.printed) do if line:find("/reload", 1, true) then noticed = true end end
assert(noticed, "reload notice")

-- runtime state: never saved, per module and component, StateChanged on change only
assert(nite.State.Auctionite.LoggedIn == true, "LoggedIn in State")
assert(Test.state == nite.State.Test and Test.Extra.state == nite.State.Test.Extra, "state tables")
assert(env.AuctioniteCFG.State == nil and rawget(env, "AuctioniteState") == nil, "state is not saved")
local changes = {}
nite:RegisterMessage("StateChanged", function(path, value, old)
   changes[#changes + 1] = path .. "=" .. tostring(value) .. "<" .. tostring(old)
end)
assert(nite:SetState("Test.Extra.Busy", true) == true)
assert(nite:SetState("Test.Extra.Busy", true) == false, "unchanged value does not fire")
nite:SetState("Test.Extra.Busy", false)
assert(table.concat(changes, ",") == "Test.Extra.Busy=true<nil,Test.Extra.Busy=false<true", table.concat(changes, ","))
assert(nite:GetState("Test.Extra.Busy") == false and Test.Extra.state.Busy == false)
assert(nite:GetState("Nope.Missing.Key") == nil)

-- the load-policy event loads modules without triggers, never a foreign addon with the prefix only
env.FireEvent("AUCTION_HOUSE_SHOW")
assert(env.loadedAddOns.AuctioniteNoTrigger and not env.loadedAddOns.AuctioniteForeign, "foreign addon not loaded")

-- component callbacks and timers: registered in OnEnable, active while enabled, released on disable
assert(Lib.earlyOk == false, "component RegisterMessage refused before enable")
assert(Lib.isEnabled, "Lib was enabled, disabled and enabled again above")
nite:SendMessage("TestPing", 2)
assert(Lib.pings == 2, "one registration after several enables, got " .. Lib.pings)
Lib.ticks = 0
for _ = 1, 6 do H.Step(1) end
assert(Lib.ticks == 6, "one ticker after several enables, got " .. Lib.ticks)
assert(Lib.afters == 1 and Lib.limited == 2, "After fires once, ticker stops after its iterations")
env.SlashCmdList.AUCTIONITE("disable Lib")
nite:SendMessage("TestPing", 2)
H.Step(1)
assert(Lib.pings == 2 and Lib.ticks == 6, "nothing runs while disabled")
assert(next(Lib.timers) == nil and next(Lib.messages) == nil, "released on disable")
env.SlashCmdList.AUCTIONITE("enable Lib")
H.Step(1)
assert(Lib.ticks == 7, "OnEnable registered the ticker again")
-- a handler that disables a component stops that component's later handlers in the same Fire
env.SlashCmdList.AUCTIONITE("disable User")
nite:RegisterMessage("TestPing2", function() nite:DisableComponent(User) end)
env.SlashCmdList.AUCTIONITE("enable User")
nite:SendMessage("TestPing2")
assert(not User.isEnabled and User.pings == 0, "removed handler skipped during Fire")

-- owned frames and hooks: hidden and quiet while off, one hook however often OnEnable runs
env.SlashCmdList.AUCTIONITE("enable Lib")
assert(Lib.isEnabled and not Lib.early:IsShown(), "frame owned while off is hidden, not restored")
assert(Lib.panel:IsShown(), "panel built in OnEnable is shown")
Lib.hooked, Lib.shows = 0, 0
Lib.target:Do(1)
Lib.panel:Show()
assert(Lib.hooked == 1 and Lib.shows == 1, "one hook after several enables: " .. Lib.hooked .. " " .. Lib.shows)
env.SlashCmdList.AUCTIONITE("disable Lib")
assert(not Lib.panel:IsShown(), "owned frame hidden on disable")
Lib.target:Do(1)
assert(Lib.hooked == 1, "hook quiet while disabled")
env.SlashCmdList.AUCTIONITE("enable Lib")
assert(Lib.panel:IsShown() and Lib.shows == 2, "core showed the panel again")
Lib.target:Do(1)
assert(Lib.hooked == 2, "hook active again")
Lib.panel:Hide()
env.SlashCmdList.AUCTIONITE("disable Lib")
env.SlashCmdList.AUCTIONITE("enable Lib")
assert(not Lib.panel:IsShown(), "a frame the component hid stays hidden")

-- error and chat helpers: one "Auctionite <source>: " prefix, formatted only on failure, blaming the caller
local function Raised(fn)
   local ok, err = pcall(fn)
   assert(not ok, "expected an error")
   return err
end
assert(Raised(function() nite:Fail("Src", "got %s and %s", nil, 3) end) == "Auctionite Src: got nil and 3",
   "Fail formats nil args through tostring")
assert(Raised(function() nite:Fail(nil, "plain") end) == "Auctionite: plain", "no source, addon name alone")
assert(nite:Assert(7, "Src", "%d", "not a number") == 7, "a passing Assert returns cond without formatting")
assert(Test.Base:Assert("v", "%d", "not a number") == "v", "a passing component Assert skips formatting too")
local setLine
local setErr = Raised(function()
   setLine = debug.getinfo(1, "l").currentline + 1
   nite:SetConfig("Test.Base.Mode", "B")
end)
assert(setErr:find("test_core.lua:" .. setLine .. ": Auctionite SetConfig: ", 1, true),
   "blames the caller of SetConfig: " .. setErr)
local baseLine
local baseErr = Raised(function()
   local function Check() Test.Base:Assert(false, "bad %s", "x") end
   baseLine = debug.getinfo(1, "l").currentline + 1
   Check()
end)
assert(baseErr:find("test_core.lua:" .. baseLine .. ": Auctionite Test.Base: bad x", 1, true),
   "component Assert names the component and blames the caller: " .. baseErr)
env.printed = {}
nite:Print("core line")
Test.Base:Print("module line")
Test.Base:Warn("careful")
assert(env.printed[1] == "|cff33ccffAuctionite|r: core line", tostring(env.printed[1]))
assert(env.printed[2] == "|cff33ccffAuctionite Test|r: module line",
   "chat names the module: " .. tostring(env.printed[2]))
assert(env.printed[3] == "|cff33ccffAuctionite Test|r: [Warning] careful", tostring(env.printed[3]))
local wasDebug = nite:IsDebug()
nite.Config.Auctionite.Debug = false
env.printed = {}
Test.Base:Debug("hidden")
nite:LogFrom("Src", nite.Enums.LogLevel.Error, "shown")
assert(#env.printed == 1 and env.printed[1] == "|cff33ccffAuctionite Src|r: [Error] shown",
   "LogFrom keeps the threshold: " .. table.concat(env.printed, " / "))
local level = nite.Config.Auctionite.LogLevel
nite.Config.Auctionite.LogLevel = nite.Enums.LogLevel.Error
env.printed = {}
Test.Base:Warn("quiet")
assert(#env.printed == 0, "LogLevel Error hides warnings")
nite.Config.Auctionite.LogLevel = level
nite.Config.Auctionite.Debug = wasDebug

-- setting paths in X-Auctionite-LoadOn: load when the setting is true, at login or on the change
local waitFile = ROOT .. "tests/WaitModule.lua"
f = io.open(waitFile, "w")
f:write([[
local addonName = ...
local Mod = Auctionite:RegisterModule(addonName)
if addonName == "AuctioniteMissing" then
   Mod:NewComponent("Thing")
else
   Mod:NewComponent("First", { deps = { "Missing.Thing" } })
   Mod:NewComponent("Second", { deps = { "First" } })
   local Third = Mod:NewComponent("Third", { deps = { "Gone.Thing" } })
   Auctionite:RegisterCommand("thirdcmd", function() Third.ran = true end, "third", Third)
end
]])
f:close()
local function SettingPeer(name, debug)
   return H.NewPeer(name, {
      files = { Auctionite = H.CoreFiles,
                AuctioniteWatch = { "tests/WaitModule.lua" }, AuctioniteMissing = { "tests/WaitModule.lua" } },
      addons = { { name = "AuctioniteWatch", module = "1", lod = true, loadOn = "Auctionite.Debug" },
                 { name = "AuctioniteMissing", module = "1", lod = true },
                 { name = "AuctioniteGone", module = "1", lod = true, enabled = false } },
      cfg = { version = 1, Auctionite = { Debug = debug } },
   })
end
local on = SettingPeer("Carol", true)
local watch = on.Auctionite.Available.Watch
assert(watch.LoadOn.Settings[1] == "Auctionite.Debug" and #watch.LoadOn.AddOns == 0, "dotted token is a setting")
assert(#watch.LoadOn.Events == 0, "a setting trigger replaces the load policy event")
assert(not watch.Loaded, "deferred out of ADDON_LOADED")
H.Step(0.25)
assert(watch.Loaded, "saved true loads it after login")
on.Auctionite:ScanModules()
assert(#watch.LoadOn.Settings == 1, "a rescan replaces the triggers")
local off = SettingPeer("Dave", false)
watch = off.Auctionite.Available.Watch
H.Step(0.25)
assert(not watch.Loaded, "saved false leaves it unloaded")
off.SlashCmdList.AUCTIONITE("disable debug")
assert(not watch.Loaded, "a change to false loads nothing")
off.SlashCmdList.AUCTIONITE("enable debug")
assert(watch.Loaded, "the change to true loads it")
off.SlashCmdList.AUCTIONITE("disable debug")
assert(watch.Loaded and watch.State == off.Auctionite.Enums.ModuleState.Loaded, "stays loaded after off")
-- a dependency in a module not loaded yet: waiting, also for a component behind it, and no error
local Watch = off.Auctionite.Module.Watch
assert(Watch.First.waiting == "Missing" and Watch.Second.waiting == "Missing", "a wait passes down the chain")
assert(not Watch.First.broken and not Watch.Second.broken and not Watch.Second.unsupported, "waiting is no error")
off.printed = {}
off.SlashCmdList.AUCTIONITE("thirdcmd")
assert(not Watch.Third.ran and #off.printed == 1 and off.printed[1]:find("thirdcmd: Watch.Third waits for module Gone", 1, true),
   "a module that cannot load leaves the command waiting: " .. tostring(off.printed[1]))
off.SlashCmdList.AUCTIONITE("load Missing")
assert(Watch.First.isEnabled and Watch.Second.isEnabled and not Watch.First.waiting, "the wait ends at the load")
os.remove(waitFile)

-- each toc lists its addon's Lua files in the harness order
for addon, files in pairs({ Auctionite = H.CoreFiles, AuctioniteData = H.DataFiles,
                            AuctioniteAuctions = H.AuctionsFiles, AuctioniteSync = H.SyncFiles }) do
   local listed = {}
   for line in io.lines(ROOT .. addon .. "/" .. addon .. ".toc") do
      line = line:match("^%s*(.-)%s*$")
      if line:match("%.lua$") and not line:match("^#") then listed[#listed + 1] = addon .. "/" .. line:gsub("\\", "/") end
   end
   assert(table.concat(listed, " ") == table.concat(files, " "),
      addon .. ".toc lists " .. table.concat(listed, " ") .. ", the harness " .. table.concat(files, " "))
end

-- AuctioniteData owns the scan data and loads at login with Sync, before any Auction House visit
for _, case in ipairs({
   { "AuctioniteData", "Dependencies", "Auctionite" },
   { "AuctioniteData", "LoadOnDemand", "1" },
   { "AuctioniteData", "X-Auctionite-Module", "1" },
   { "AuctioniteData", "SavedVariables", "AuctioniteDB" },
   { "AuctioniteData", "X-Auctionite-LoadOn", nil },
   { "AuctioniteData", "X-Auctionite-Messages", "ScanDataUpdated" },
   { "AuctioniteAuctions", "Dependencies", "Auctionite, AuctioniteData" },
   { "AuctioniteAuctions", "SavedVariables", nil },
   { "AuctioniteAuctions", "X-Auctionite-LoadOn", "AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI" },
   { "AuctioniteAuctions", "X-Auctionite-Messages", "Attached, TabShown, TabHidden" },
   { "AuctioniteSync", "Dependencies", "Auctionite, AuctioniteData" },
   { "AuctioniteSync", "X-Auctionite-LoadOn", "PLAYER_LOGIN" },
}) do
   local addon, field, want = case[1], case[2], case[3]
   local got = H.TocField(addon, field)
   assert(got == want, addon .. ".toc " .. field .. ": " .. tostring(got) .. ", expected " .. tostring(want))
end

-- the widget toolkit is part of the core: there at login with no module loaded, free of Auction House code
local bare = H.NewPeer("Bare", { files = { Auctionite = H.CoreFiles } })
local BW = bare.Auctionite.Widgets
assert(type(BW) == "table" and type(BW.Create) == "function" and bare.Auctionite.Module.Frame == nil,
   "nite.Widgets is in the core")
local shown = {}
bare.SetItemButtonTexture = function(_, texture) shown.texture = texture end
bare.SetItemButtonQuality = function(_, quality) shown.quality = quality end
bare.SetItemButtonCount = function(_, count) shown.count = count end
local itemButton = BW:Create("ItemButton", nil, {})
itemButton.Reset = function() end
local resolved, why = pcall(itemButton.SetItemKey, itemButton, { itemID = 5 }, 2)
assert(not resolved and tostring(why):find("SetItemKey needs an item key resolver", 1, true),
   "SetItemKey without a resolver: " .. tostring(why))
BW:SetItemKeyResolver(function(itemKey) return { iconFileID = itemKey.itemID * 2, quality = 4 } end)
itemButton:SetItemKey({ itemID = 5 }, 2)
assert(shown.texture == 10 and shown.quality == 4 and shown.count == 2 and itemButton.itemKey.itemID == 5,
   "SetItemKey shows what the resolver returns")
for _, case in ipairs({
   { function() BW:SetItemKeyResolver("x") end, "Auctionite Widgets: SetItemKeyResolver expects a function" },
   { function() BW:Register("Bad", "x") end, "Auctionite Widgets: Register expects (name, constructor)" },
   { function() BW:Register(5, function() end) end, "Auctionite Widgets: Register expects (name, constructor)" },
   { function() BW:Create("Nope") end, "Auctionite Widgets: unknown widget 'Nope'" },
}) do
   local ok, err = pcall(case[1])
   assert(not ok and tostring(err):find(case[2], 1, true), "error: " .. tostring(err))
end
local toolkit = {}
for _, path in ipairs(H.WidgetFiles) do toolkit[#toolkit + 1] = path end
toolkit[#toolkit + 1] = H.WidgetFiles[1]:match("^(.-)Widgets%.lua$") .. "Frames/Templates.xml"
for _, path in ipairs(toolkit) do
   local file = assert(io.open(ROOT .. path), path)
   local text = file:read("*a")
   file:close()
   for _, name in ipairs({ "Module%.Auctions", "Module%.Data", "AuctionHouse" }) do
      assert(not text:find(name), path .. " names " .. name:gsub("%%", "") .. "; the toolkit stays free of AH code")
   end
end

os.remove(testFile)
print("core tests passed")
