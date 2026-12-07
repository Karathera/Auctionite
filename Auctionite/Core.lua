local addonName = ...

---@class Auctionite
---@field Enums table<string, table<string, integer>>
---@field API table client API wrappers
---@field Util table helpers used by more than one module
---@field Perf table<string, { Count: integer, TotalMs: number, LastMs: number, PeakMs: number }>
---@field Name string
---@field Version string
---@field Config table AuctioniteCFG
---@field Defaults table the core's settings
---@field Messages table<string, string> message name to the module that declares it
---@field State table runtime state, never saved
---@field Module table<string, Auctionite.Module>
---@field ComponentOrder Auctionite.Component[] dependencies first
---@field Available table<string, Auctionite.ModuleInfo>
---@field ModulePrefix string the addon name prefix of a module
---@field ModuleField string toc field marking a module
---@field LoadOnField string toc field with the load triggers
---@field CommandField string toc field with the commands
---@field DebugCommandField string toc field with the commands only debug mode allows
---@field MessageField string toc field with the messages
---@field Migrations table<integer, fun(saved: table)> AuctioniteCFG migrations
---@field EnumOptions table<string, string> config path to enum name
---@field SettingsPage Frame? the core's Settings page
---@field SettingsCategory table? the core's Settings category
Auctionite = {}
---@class Auctionite
local nite = Auctionite

-- INFO: every message starts "<addon> <source>: ", the source naming who speaks: a module in chat
-- (Auctionite Sync: ...), a component or core function in developer errors (Auctionite Sync.Exchange: ...).
---@param source string?
---@return string
local function Prefix(source)
   return source and (addonName .. " " .. source) or addonName
end

-- WARN: error level 4 counts Raise, Assert or Fail, the function holding that call, and its caller: the caller
-- is blamed, the usual place of a wrong argument. Callers of Raise must stay one call deep. The message is
-- formatted only on failure; arguments go through tostring, since Lua 5.1's %s refuses nil.
---@param source string the component or core function the error belongs to
---@param fmt string a string.format pattern
---@param ... any
local function Raise(source, fmt, ...)
   local args = { ... }
   for i = 1, select("#", ...) do args[i] = tostring(args[i]) end
   error(Prefix(source) .. ": " .. fmt:format(unpack(args, 1, select("#", ...))), 4)
end

---@generic T
---@param cond T
---@param source string the component or core function the error belongs to
---@param fmt string a string.format pattern
---@param ... any
---@return T # cond
function nite:Assert(cond, source, fmt, ...)
   if not cond then Raise(source, fmt, ...) end
   return cond
end

---@param source string the component or core function the error belongs to
---@param fmt string a string.format pattern
---@param ... any
function nite:Fail(source, fmt, ...)
   Raise(source, fmt, ...)
end

local Enums = {
   LogLevel = {
      Debug   = 1,
      Info    = 2,
      Warning = 3,
      Error   = 4,
      None    = 5,
   },
   ModuleState = {
      Missing      = 0,
      Disabled     = 1,
      Loaded       = 2,
      Unloaded     = 3,
      LoadOnDemand = 4,
      Loading      = 5,
      Failed       = 6,
   },
   ModuleLoadPolicy = {
      Manual             = 0,
      OnLogin            = 1,
      OnAuctionHouseShow = 2,
   },
   GameClient = {
      Mainline = 1,
      Vanilla  = 2,
      TBC      = 3,
      -- INFO: 4 was Cata (Cata Classic, project 14), removed while Blizzard does not provide that client.
      -- Reuse 4 for it if Cata support returns.
      Mists    = 5,
      Forever  = 6,
   },
}

nite.Enums = {}

---@param enums table<string, table<string, integer>> enum name to enum
function nite:AddEnums(enums)
   for name, enum in pairs(enums) do
      self:Assert(self.Enums[name] == nil or self.Enums[name] == enum, "AddEnums", "enum '%s' already exists", name)
      self.Enums[name] = enum
   end
end

---@param enum table<string, integer>
---@param value integer
---@return string? # the key holding value, nil when none does
function nite:GetEnumKey(enum, value)
   for key, v in pairs(enum) do
      if v == value then return key end
   end
end

---@param enum table<string, integer>
---@param value integer
---@return boolean
function nite:IsEnumValue(enum, value)
   return self:GetEnumKey(enum, value) ~= nil
end

nite:AddEnums(Enums)

---------------------------------------------------------------------------
-- API wrappers: one codebase for every client
---------------------------------------------------------------------------

local API = {}
nite.API = API

-- WARN: C_AddOns exists on newer clients only; older ones expose the same functions as globals.
local AddOns = C_AddOns or _G
API.GetAddOnMetadata    = AddOns.GetAddOnMetadata
API.GetNumAddOns        = AddOns.GetNumAddOns
API.GetAddOnInfo        = AddOns.GetAddOnInfo
API.IsAddOnLoadOnDemand = AddOns.IsAddOnLoadOnDemand
API.LoadAddOn           = AddOns.LoadAddOn
API.UpdateAddOnMemoryUsage = UpdateAddOnMemoryUsage
API.GetAddOnMemoryUsage    = GetAddOnMemoryUsage

-- WARN: newer clients return loadedOrLoading, loaded; only the first value is used.
---@param name string
---@return boolean
function API.IsAddOnLoaded(name)
   return (AddOns.IsAddOnLoaded(name)) and true or false
end

-- WARN: DoesAddOnExist is new-only. Old clients return a nil name from GetAddOnInfo for a missing addon.
API.DoesAddOnExist = (C_AddOns and C_AddOns.DoesAddOnExist)
   or function(name) return (AddOns.GetAddOnInfo(name)) ~= nil end

-- WARN: argument order differs: C_AddOns = (name, character), legacy global = (character, name).
---@param name string
---@return boolean # true when disabled for this character
function API.IsAddOnDisabled(name)
   local char = UnitName("player")
   local state
   if C_AddOns then
      state = AddOns.GetAddOnEnableState(name, char)
   else
      state = AddOns.GetAddOnEnableState(char, name)
   end
   return state == 0
end

-- WARN: newer clients only have C_AutoComplete.GetAutoCompleteRealms; the global is a deprecation fallback.
API.GetAutoCompleteRealms = (C_AutoComplete and C_AutoComplete.GetAutoCompleteRealms) or _G.GetAutoCompleteRealms

API.GetItemQualityColor = (C_Item and C_Item.GetItemQualityColor) or _G.GetItemQualityColor
API.GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
API.GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant

-- WARN: the game type is read from WOW_PROJECT_ID, not from which APIs exist: a client can carry part of a
-- namespace it does not use. The numbers are the WOW_PROJECT_* values in the Blizzard dumps; literals because
-- a missing WOW_PROJECT_* global would make a nil table key. Forever reports 18 (WOW_PROJECT_CAMELOT), not
-- Mainline. An unknown project leaves API.Client nil and callers fall back to feature checks.
local PROJECT_CLIENTS = {
   [1]  = Enums.GameClient.Mainline,
   [2]  = Enums.GameClient.Vanilla,
   [5]  = Enums.GameClient.TBC,
   -- INFO: [14] = Cata Classic (WOW_PROJECT_CATACLYSM_CLASSIC) is not mapped while its support is removed; it
   -- reads as an unknown project.
   [18] = Enums.GameClient.Forever,
   [19] = Enums.GameClient.Mists,
}
API.Client = PROJECT_CLIENTS[WOW_PROJECT_ID]

---------------------------------------------------------------------------
-- Util: helpers used by more than one module
---------------------------------------------------------------------------

local Util = {}
nite.Util = Util

---@param target table
---@param defaults table
---@return table # target
function Util.CopyDefaults(target, defaults)
   for key, value in pairs(defaults) do
      if type(value) == "table" then
         if type(target[key]) ~= "table" then target[key] = {} end
         Util.CopyDefaults(target[key], value)
      elseif target[key] == nil then
         target[key] = value
      end
   end
   return target
end

---@param list any[]
---@return any[]
function Util.ShallowCopy(list)
   local copy = {}
   for i = 1, #list do copy[i] = list[i] end
   return copy
end

---@param copper number|string
---@return integer # gold
---@return integer # silver
---@return integer # copper
function Util.SplitMoney(copper)
   copper = math.floor(tonumber(copper) or 0)
   return math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100
end

-- WARN: GetMoneyString hides copper above a gold threshold only when checkGoldThreshold is true.
---@param copper number|string
---@param plain boolean? "1g 2s 3c" text instead of the client's coin string
---@return string
function Util.FormatMoney(copper, plain)
   copper = math.floor(tonumber(copper) or 0)
   if not plain then return GetMoneyString(copper, true) end
   local gold, silver, rest = Util.SplitMoney(copper)
   local parts = {}
   if gold > 0 then parts[#parts + 1] = gold .. "g" end
   if silver > 0 then parts[#parts + 1] = silver .. "s" end
   if rest > 0 or #parts == 0 then parts[#parts + 1] = rest .. "c" end
   return table.concat(parts, " ")
end

---@param text string|number "1g 2s 3c" or gold as a plain number; a number is copper
---@return number? # copper, nil when text holds no amount
function Util.ParseMoney(text)
   if type(text) == "number" then return text end
   if type(text) ~= "string" then return nil end
   text = text:lower():gsub(",", "")
   local total, found = 0, false
   for amount, unit in text:gmatch("([%d%.]+)%s*([gsc])") do
      local n = tonumber(amount)
      if n then
         found = true
         total = total + n * (unit == "g" and 10000 or unit == "s" and 100 or 1)
      end
   end
   if found then return math.floor(total + 0.5) end
   local n = tonumber(text)
   return n and math.floor(n * 10000 + 0.5) or nil
end

---@param quality integer? item quality, 1 when nil
---@return number # red
---@return number # green
---@return number # blue
function Util.QualityColor(quality)
   local r, g, b = API.GetItemQualityColor(quality or 1)
   return r, g, b
end

---@param delay number seconds
---@param fn function
---@return function # runs fn delay seconds after its last call, with the arguments of that call
function Util.Debounce(delay, fn)
   local token = 0
   return function(...)
      token = token + 1
      local mine, args = token, { n = select("#", ...), ... }
      C_Timer.After(delay, function()
         if mine == token then fn(unpack(args, 1, args.n)) end
      end)
   end
end

-- WARN: every frame Auctionite creates is named (only the overlay hooked onto Blizzard's Auction House
-- window, its tab containers and their panels are not), so names must be unique: "Auctionite" .. prefix .. counter.
local frameCounter = 0
---@param prefix string
---@return string
function Util.NextFrameName(prefix)
   frameCounter = frameCounter + 1
   return "Auctionite" .. prefix .. frameCounter
end

---@param name string?
---@return string # name without spaces and hyphens
local function NormalizeRealm(name)
   return (name and name:gsub("[%s%-]", "")) or ""
end

---@return string # the key of this auction house
function Util.GetRealmKey()
   local key = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName() or GetRealmName())
   if API.GetAutoCompleteRealms then
      for _, realm in ipairs(API.GetAutoCompleteRealms() or {}) do
         realm = NormalizeRealm(realm)
         if realm ~= "" and realm < key then key = realm end
      end
   end
   -- WARN: Forever has no realms: the realm name is empty and the realm ID 0, so its houses are keyed by region.
   if key == "" and GetCurrentRegionName then key = NormalizeRealm(GetCurrentRegionName()) end
   return key
end

---@param fn function
---@param ... any
---@return boolean # false when fn raised an error
function nite.SafeCall(fn, ...)
   local ok, err = pcall(fn, ...)
   if not ok then geterrorhandler()(err) end
   return ok
end
local safecall = nite.SafeCall

---------------------------------------------------------------------------
-- Logging
---------------------------------------------------------------------------

---@param source string?
---@param ... any
local function Say(source, ...)
   print("|cff33ccff" .. Prefix(source) .. "|r: " .. strjoin(" ", tostringall(...)))
end

---@param ... any
function nite:Print(...)
   Say(nil, ...)
end

---@return boolean
function nite:IsDebug()
   local config = self.Config and self.Config[addonName]
   return config ~= nil and config.Debug == true
end

-- WARN: debug mode shows Debug messages whatever LogLevel says.
---@param level integer Enums.LogLevel
---@param ... any
function nite:Log(level, ...)
   self:LogFrom(nil, level, ...)
end

---@param source string? nil for the core
---@param level integer Enums.LogLevel
---@param ... any
function nite:LogFrom(source, level, ...)
   local config = self.Config and self.Config[addonName]
   local threshold = self:IsDebug() and Enums.LogLevel.Debug or (config and config.LogLevel or Enums.LogLevel.Info)
   if level < threshold then return end
   Say(source, "[" .. (self:GetEnumKey(Enums.LogLevel, level) or "?") .. "]", ...)
end

---@param ... any
function nite:Debug(...) self:Log(Enums.LogLevel.Debug, ...) end
---@param ... any
function nite:Warn(...)  self:Log(Enums.LogLevel.Warning, ...) end
---@param ... any
function nite:Error(...) self:Log(Enums.LogLevel.Error, ...) end

---------------------------------------------------------------------------
-- Performance timers: always measure, recorded in nite.Perf only in debug mode
---------------------------------------------------------------------------

nite.Perf = {}

---@class Auctionite.Timer
---@field label string
---@field start number
local Timer = {}
Timer.__index = Timer

---@param label string the key in nite.Perf
---@return Auctionite.Timer
function nite:StartTimer(label)
   return setmetatable({ label = label, start = debugprofilestop() }, Timer)
end

---@return number # milliseconds since the start
function Timer:Elapsed()
   return debugprofilestop() - self.start
end

--- Records the elapsed time under the timer's label.
---@return number # the elapsed milliseconds
function Timer:Stop()
   local ms = debugprofilestop() - self.start
   nite:AddTiming(self.label, ms)
   return ms
end

---@param label string
---@param ms number
function nite:AddTiming(label, ms)
   if not self:IsDebug() then return end
   local entry = self.Perf[label]
   if not entry then
      entry = { Count = 0, TotalMs = 0, LastMs = 0, PeakMs = 0 }
      self.Perf[label] = entry
   end
   entry.Count = entry.Count + 1
   entry.TotalMs = entry.TotalMs + ms
   entry.LastMs = ms
   if ms > entry.PeakMs then entry.PeakMs = ms end
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------

nite.Name         = addonName
nite.Version      = API.GetAddOnMetadata(addonName, "Version") or "dev"
nite.ModulePrefix = "Auctionite"
nite.ModuleField  = "X-Auctionite-Module"
nite.LoadOnField  = "X-Auctionite-LoadOn"
nite.CommandField = "X-Auctionite-Commands"
nite.DebugCommandField = "X-Auctionite-DebugCommands"
nite.MessageField = "X-Auctionite-Messages"

local CFG_VERSION = 1

nite.Defaults = {
   ShowLoginMessage = true,
   Debug            = false,
   LogLevel         = Enums.LogLevel.Info,
   ModuleLoadPolicy = Enums.ModuleLoadPolicy.OnAuctionHouseShow,
}

nite.Migrations = {}

-- WARN: data written by a newer Auctionite is left untouched; downgrading cannot be migrated.
---@param globalName string the saved variable
---@param version integer the data version this code writes
---@param defaults table?
---@param migrations table<integer, fun(saved: table)>? migrations[n] moves data from version n to n + 1
---@return table # the saved variable
function nite:InitSavedVariable(globalName, version, defaults, migrations)
   local saved = _G[globalName]
   if type(saved) ~= "table" then
      saved = {}
      _G[globalName] = saved
   end
   local current = saved.version
   if type(current) ~= "number" or current < 1 or current % 1 ~= 0 then
      saved.version = version
   elseif current > version then
      self:Warn(globalName, "version", current, "is newer than this code (", version, ")")
   else
      while current < version do
         local step = migrations and migrations[current]
         if step then step(saved) end
         current = current + 1
         saved.version = current
      end
   end
   if defaults then Util.CopyDefaults(saved, defaults) end
   return saved
end

---@return table # AuctioniteCFG
function nite:InitializeConfig()
   if self.Config then return self.Config end
   self.Config = self:InitSavedVariable("AuctioniteCFG", CFG_VERSION, nil, self.Migrations)
   self.Config[addonName] = Util.CopyDefaults(
      type(self.Config[addonName]) == "table" and self.Config[addonName] or {}, self.Defaults)
   return self.Config
end

-- WARN: without a path this returns the core's settings table (Auctionite.*), as before paths existed.
---@param path string? dotted path in AuctioniteCFG
---@return any
function nite:GetConfig(path)
   if path == nil then return self.Config[addonName] end
   local value = self.Config
   for part in path:gmatch("[^%.]+") do
      if type(value) ~= "table" then return nil end
      value = value[part]
   end
   return value
end

-- WARN: components that cache settings define ApplyConfig(); it runs after a reset or a /nite config change.
---@param component Auctionite.Component
function nite:ApplyComponentConfig(component)
   if component.isEnabled and component.ApplyConfig then safecall(component.ApplyConfig, component) end
end

-- WARN: wipes in place so references held by components (component.config) stay valid.
---@param moduleName string? nil or the core's name resets the core's settings
---@param componentName string? nil resets every component of the module
---@return boolean # false for an unknown module or component
function nite:ResetConfig(moduleName, componentName)
   local function reset(config, defaults)
      local enabled = config.Enabled
      wipe(config)
      if defaults then Util.CopyDefaults(config, defaults) end
      config.Enabled = enabled
   end
   if not moduleName or moduleName == addonName then
      local config = self:GetConfig()
      wipe(config)
      Util.CopyDefaults(config, self.Defaults)
   else
      local module = self.Module[moduleName]
      if not module then return false end
      for name, component in pairs(module.Components) do
         if not componentName or componentName == name then
            reset(component.config, component.defaults)
            self:ApplyComponentConfig(component)
         end
      end
      if componentName and not module.Components[componentName] then return false end
   end
   self:SendMessage("ConfigReset", moduleName or addonName, componentName)
   return true
end

---------------------------------------------------------------------------
-- Callbacks and events
---------------------------------------------------------------------------

-- WARN: two channels. Events are WoW's, sent by the client to the event frame; messages are Auctionite's,
-- sent with SendMessage. A message name must be declared (the core's list below, or a module's
-- ## X-Auctionite-Messages), so a typo on either side asserts instead of never firing.
local events, messages = {}, {}
local knownEvents = {}
local eventFrame = CreateFrame("Frame", "AuctioniteEventFrame")

nite.Messages = {}
for _, name in ipairs({ "Initialized", "ModuleLoaded", "ComponentEnabled", "ComponentDisabled",
                        "ConfigChanged", "ConfigReset", "StateChanged" }) do
   nite.Messages[name] = addonName
end

---@param channel table
---@param name string
---@param fn function
---@param owner any
local function AddHandler(channel, name, fn, owner)
   channel[name] = channel[name] or {}
   table.insert(channel[name], { fn = fn, owner = owner })
end

---@param channel table
---@param name string
---@param fnOrOwner any
local function RemoveHandlers(channel, name, fnOrOwner)
   local list = channel[name]
   if not list then return end
   for i = #list, 1, -1 do
      if list[i].fn == fnOrOwner or list[i].owner == fnOrOwner then
         list[i].removed = true
         table.remove(list, i)
      end
   end
end

-- WARN: iterates a snapshot because handlers may (un)register while being called; an entry removed during
-- the loop (for example by a handler that disables a component) is skipped.
---@param channel table
---@param name string
---@param ... any
local function Dispatch(channel, name, ...)
   local list = channel[name]
   if not list then return end
   for _, cb in ipairs(Util.ShallowCopy(list)) do
      if not cb.removed then
         if cb.owner ~= nil then safecall(cb.fn, cb.owner, ...) else safecall(cb.fn, ...) end
      end
   end
end

-- WARN: RegisterEvent errors on event names a client does not know, hence the pcall. The handler is kept
-- either way; the return value tells the caller whether this client has the event.
---@param event string
---@param fn function
---@param owner any passed to fn as its first argument
---@return boolean # false when this client lacks the event
function nite:RegisterEvent(event, fn, owner)
   nite:Assert(type(event) == "string" and type(fn) == "function", "RegisterEvent", "expects (event, fn [, owner])")
   AddHandler(events, event, fn, owner)
   if knownEvents[event] == nil then
      knownEvents[event] = pcall(eventFrame.RegisterEvent, eventFrame, event) and true or false
   end
   return knownEvents[event]
end

---@param event string
---@param fnOrOwner any the handler function or its owner
function nite:UnregisterEvent(event, fnOrOwner)
   RemoveHandlers(events, event, fnOrOwner)
end

---@param name string
---@param method string
local function AssertMessage(name, method)
   nite:Assert(type(name) == "string" and nite.Messages[name], method,
      "message '%s' is not declared (## %s in the sending module's toc)", name, nite.MessageField)
end

---@param name string
---@param fn function
---@param owner any passed to fn as its first argument
function nite:RegisterMessage(name, fn, owner)
   AssertMessage(name, "RegisterMessage")
   nite:Assert(type(fn) == "function", "RegisterMessage", "expects (name, fn [, owner])")
   AddHandler(messages, name, fn, owner)
end

---@param name string
---@param fnOrOwner any the handler function or its owner
function nite:UnregisterMessage(name, fnOrOwner)
   RemoveHandlers(messages, name, fnOrOwner)
end

---@param name string
---@param ... any
function nite:SendMessage(name, ...)
   AssertMessage(name, "SendMessage")
   Dispatch(messages, name, ...)
end

---------------------------------------------------------------------------
-- State: runtime state shared between modules (never saved)
---------------------------------------------------------------------------

nite.State = { [addonName] = { LoggedIn = false } }

---@param path string
---@param create boolean create missing tables
---@return table? # the table holding the last key
---@return string? # the last key
local function StateParent(path, create)
   local parent, key = nite.State, nil
   for part in path:gmatch("[^%.]+") do
      if key then
         if type(parent[key]) ~= "table" then
            if not create then return nil end
            parent[key] = {}
         end
         parent = parent[key]
      end
      key = part
   end
   return parent, key
end

---@param path string dotted path in nite.State
---@return any
function nite:GetState(path)
   local parent, key = StateParent(path, false)
   if parent and key then return parent[key] end
end

-- WARN: fires StateChanged only when the value changes; tables are compared by reference, so replace a
-- table to signal a change instead of mutating it in place.
---@param path string dotted path in nite.State
---@param value any
---@return boolean # false when the value is unchanged
function nite:SetState(path, value)
   local parent, key = StateParent(path, true)
   nite:Assert(key, "SetState", "empty state path")
   local old = parent[key]
   if old == value then return false end
   parent[key] = value
   self:SendMessage("StateChanged", path, value, old)
   return true
end

---------------------------------------------------------------------------
-- Modules and components
---------------------------------------------------------------------------

nite.Module         = {}
nite.ComponentOrder = {}
nite.Available      = {}

---@class Auctionite.Module
---@field name string
---@field addon string
---@field description string
---@field Components table<string, Auctionite.Component>
---@field state table nite.State[name]
---@field config table AuctioniteCFG[name]
---@field [string] any its components, by name
local ModuleMethods = {}
---@class Auctionite.Component
---@field name string
---@field fullName string Module.Component
---@field module Auctionite.Module
---@field deps string[] full names
---@field toggleable boolean
---@field enabledByDefault boolean
---@field defaults table?
---@field description string
---@field unsupportedReason string? why this client cannot run it, from requires or supported
---@field isEnabled boolean
---@field state table
---@field config table set by InitializeComponents
---@field broken string?
---@field unsupported string?
---@field waiting string? the module a dependency belongs to, while that module is not loaded
---@field failed string?
---@field waitingForDeps boolean?
---@field OnInitialize fun(self: Auctionite.Component)?
---@field OnEnable fun(self: Auctionite.Component)?
---@field OnDisable fun(self: Auctionite.Component)?
---@field ApplyConfig fun(self: Auctionite.Component)?
---@field events table<string, true> events registered through the component
---@field messages table<string, true> messages registered through the component
---@field timers table<Auctionite.TimerHandle, true>
---@field frames table<Frame, boolean> owned frames; true when the core hid it
---@field hooks table<table, table<string, function>> hook handlers by target
---@field initialized boolean?
---@field enableAttempted boolean?
---@field reportedBroken string? the broken reason last reported
local ComponentMethods = {}

---@generic T
---@param cond T
---@param fmt string a string.format pattern
---@param ... any
---@return T # cond
function ComponentMethods:Assert(cond, fmt, ...)
   if not cond then Raise(self.fullName, fmt, ...) end
   return cond
end

---@param ... any
function ComponentMethods:Print(...) Say(self.module.name, ...) end
---@param ... any
function ComponentMethods:Debug(...) nite:LogFrom(self.module.name, Enums.LogLevel.Debug, ...) end
---@param ... any
function ComponentMethods:Warn(...) nite:LogFrom(self.module.name, Enums.LogLevel.Warning, ...) end
---@param ... any
function ComponentMethods:Error(...) nite:LogFrom(self.module.name, Enums.LogLevel.Error, ...) end

---@param name any
---@return boolean
function nite:IsModuleName(name)
   return type(name) == "string" and name ~= addonName
      and name:sub(1, #self.ModulePrefix) == self.ModulePrefix and #name > #self.ModulePrefix
end

-- WARN: the name prefix alone is not enough: a foreign addon named Auctionite... would be loaded by the
-- load triggers. A module also declares "## X-Auctionite-Module: 1" in its toc.
---@param addon string
---@return boolean
function nite:IsModuleAddOn(addon)
   return self:IsModuleName(addon) and API.GetAddOnMetadata(addon, self.ModuleField) == "1"
end

---@param addon string as AuctioniteSync
---@return string # as Sync
function nite:ModuleNameOf(addon)
   return addon:sub(#self.ModulePrefix + 1)
end

---@param addon string the module's addon name
---@param opts { description: string? }?
---@return Auctionite.Module
function nite:RegisterModule(addon, opts)
   self:Assert(self:IsModuleAddOn(addon), "RegisterModule",
      "'%s' is not a module (needs the %s name prefix and ## %s: 1)", addon, self.ModulePrefix, self.ModuleField)
   local name = self:ModuleNameOf(addon)
   self:Assert(not self.Module[name], "RegisterModule", "module '%s' is already registered", name)
   opts = opts or {}
   local module = {
      name        = name,
      addon       = addon,
      description = opts.description or "",
      Components  = {},
   }
   for key, fn in pairs(ModuleMethods) do module[key] = fn end
   self.Module[name] = module
   self.State[name] = self.State[name] or {}
   module.state = self.State[name]
   self:InitializeConfig()
   if type(self.Config[name]) ~= "table" then self.Config[name] = {} end
   module.config = self.Config[name]
   return module
end

---@class Auctionite.ComponentOptions
---@field deps string[]? components it needs; a name without a dot is in the same module
---@field toggleable boolean? the player can switch it off
---@field enabledByDefault boolean? false starts it off; needs toggleable
---@field defaults table? its settings in AuctioniteCFG.<Module>.<Component>
---@field description string?
---@field requires string[]? client globals it needs, as C_AuctionHouse
---@field supported (fun(): boolean, string?)? false and a reason when this client cannot run it

local COMPONENT_OPTIONS = {
   deps = true, toggleable = true, enabledByDefault = true, defaults = true, description = true, requires = true,
   supported = true,
}

-- WARN: requires names client globals that exist when the client starts (C_AuctionHouse,
-- C_AuctionHouse.GetItemKeySampleLink), never frames of Blizzard addons that load on demand: it is checked
-- once, when the component is created.
---@param path string dotted, as C_AuctionHouse.GetItemKeySampleLink
---@return any
local function FindGlobal(path)
   local value = _G
   for part in path:gmatch("[^%.]+") do
      if type(value) ~= "table" then return nil end
      value = value[part]
   end
   return value
end

-- WARN: a component is reachable as module[name], so it must not collide with module fields or methods.
-- Option mistakes visible in the call assert here, at the line that made them; the dependency rule needs
-- the dependencies resolved, so SortComponents checks it.
---@param name string
---@param opts Auctionite.ComponentOptions?
---@return Auctionite.Component
function ModuleMethods:NewComponent(name, opts)
   nite:Assert(type(name) == "string" and self[name] == nil, self.name,
      "component name '%s' is taken in module %s", name, self.name)
   opts = opts or {}
   local where = self.name .. "." .. name
   for key in pairs(opts) do
      nite:Assert(COMPONENT_OPTIONS[key], where, "unknown component option '%s'", key)
   end
   nite:Assert(opts.enabledByDefault ~= false or opts.toggleable, where, "enabledByDefault = false needs toggleable")
   nite:Assert(opts.defaults == nil or opts.defaults.Enabled == nil, where, "Enabled is reserved in defaults")
   local unsupportedReason
   nite:Assert(opts.requires == nil or type(opts.requires) == "table", where, "requires must be a list of global names")
   for _, path in ipairs(opts.requires or {}) do
      nite:Assert(type(path) == "string", where, "requires must be a list of global names")
      if not unsupportedReason and FindGlobal(path) == nil then unsupportedReason = "needs " .. path end
   end
   -- WARN: called once, like requires: what it reads must be settled when the component is created.
   nite:Assert(opts.supported == nil or type(opts.supported) == "function", where, "supported must be a function")
   if opts.supported and not unsupportedReason then
      local ok, reason = opts.supported()
      if not ok then unsupportedReason = reason or "not supported on this client" end
   end
   local deps = {}
   for i, dep in ipairs(opts.deps or {}) do
      deps[i] = dep:find(".", 1, true) and dep or (self.name .. "." .. dep)
   end
   local component = {
      name              = name,
      fullName          = self.name .. "." .. name,
      module            = self,
      deps              = deps,
      toggleable        = opts.toggleable and true or false,
      enabledByDefault  = opts.enabledByDefault ~= false,
      defaults          = opts.defaults,
      description       = opts.description or "",
      unsupportedReason = unsupportedReason,
      isEnabled         = false,
      events            = {},
      messages          = {},
      timers            = {},
      frames            = {},
      hooks             = {},
   }
   for key, fn in pairs(ComponentMethods) do component[key] = fn end
   nite.State[self.name][name] = nite.State[self.name][name] or {}
   component.state = nite.State[self.name][name]
   self[name] = component
   self.Components[name] = component
   table.insert(nite.ComponentOrder, component)
   return component
end

-- WARN: events, messages and timers registered through these methods belong to the component. They only work
-- while it is enabled, so call them from OnEnable or later; the core removes all of them when the component
-- is disabled, and OnEnable registers them again on the next enable.
---@param component Auctionite.Component
---@param method string
local function AssertEnabled(component, method)
   nite:Assert(component.isEnabled, component.fullName, "%s needs the component enabled (call it from OnEnable)",
      method)
end

---@param event string
---@param fn fun(self: Auctionite.Component, ...: any)
---@return boolean # false when this client lacks the event
function ComponentMethods:RegisterEvent(event, fn)
   AssertEnabled(self, "RegisterEvent")
   self.events[event] = true
   return nite:RegisterEvent(event, fn, self)
end

---@param event string
function ComponentMethods:UnregisterEvent(event)
   nite:UnregisterEvent(event, self)
   self.events[event] = nil
end

---@param name string
---@param fn fun(self: Auctionite.Component, ...: any)
function ComponentMethods:RegisterMessage(name, fn)
   AssertEnabled(self, "RegisterMessage")
   nite:RegisterMessage(name, fn, self)
   self.messages[name] = true
end

---@param name string
function ComponentMethods:UnregisterMessage(name)
   nite:UnregisterMessage(name, self)
   self.messages[name] = nil
end

-- WARN: keys are relative to the component: self:SetState("ActiveTab", key) writes the State path
-- <Module>.<Component>.ActiveTab. A component writes only its own state and config; reading others is fine.
---@param key string
---@return any
function ComponentMethods:GetState(key) return nite:GetState(self.fullName .. "." .. key) end
---@param key string
---@param value any
---@return boolean # false when the value is unchanged
function ComponentMethods:SetState(key, value) return nite:SetState(self.fullName .. "." .. key, value) end
---@param key string
---@return any
function ComponentMethods:GetConfig(key) return nite:GetConfig(self.fullName .. "." .. key) end
---@param key string
---@param value any
---@return boolean
---@return string? # why a toggle failed
function ComponentMethods:SetConfig(key, value) return nite:SetConfig(self.fullName .. "." .. key, value) end

---@param component Auctionite.Component
---@param seconds number
---@param fn fun(self: Auctionite.Component)
---@param iterations integer? nil repeats until cancelled
---@return Auctionite.TimerHandle
local function StartTimer(component, seconds, fn, iterations)
   local timers = component.timers
   ---@class Auctionite.TimerHandle
   ---@field timer table the C_Timer ticker
   local handle = {}
   function handle:Cancel()
      self.timer:Cancel()
      timers[self] = nil
   end
   local left = iterations
   local function run()
      if timers[handle] == nil then return end
      if left then
         left = left - 1
         if left <= 0 then handle:Cancel() end
      end
      safecall(fn, component)
   end
   timers[handle] = true
   handle.timer = C_Timer.NewTicker(seconds, run, iterations)
   return handle
end

---@param seconds number
---@param fn fun(self: Auctionite.Component)
---@return Auctionite.TimerHandle
function ComponentMethods:After(seconds, fn)
   AssertEnabled(self, "After")
   return StartTimer(self, seconds, fn, 1)
end

---@param seconds number
---@param fn fun(self: Auctionite.Component)
---@param iterations integer? nil repeats until cancelled
---@return Auctionite.TimerHandle
function ComponentMethods:NewTicker(seconds, fn, iterations)
   AssertEnabled(self, "NewTicker")
   return StartTimer(self, seconds, fn, iterations)
end

-- WARN: WoW cannot delete a frame or remove a hook before /reload, so off means hidden and inactive.
-- Owned frames are hidden on disable; the ones the core hid are shown again on enable, before OnEnable.
-- A hidden frame still gets events from frame:RegisterEvent: use self:RegisterEvent instead.
---@generic F : Frame
---@param frame F
---@return F # frame
function ComponentMethods:OwnFrame(frame)
   if self.frames[frame] == nil then
      self.frames[frame] = false
      if not self.isEnabled and frame:IsShown() then frame:Hide() end
   end
   return frame
end

-- WARN: one real hook per component, object and method, installed on the first call. A later call
-- replaces the handler, so calling this from OnEnable does not stack hooks. The handler runs as
-- fn(component, ...) only while the component is enabled.
---@param component Auctionite.Component
---@param key string "method:" or "script:"
---@param target table
---@param name string
---@param fn function
---@param install fun(target: table, name: string, hook: function)
local function InstallHook(component, key, target, name, fn, install)
   local hooks = component.hooks[target]
   if not hooks then
      hooks = {}
      component.hooks[target] = hooks
   end
   local installed = hooks[key .. name] ~= nil
   hooks[key .. name] = fn
   if installed then return end
   install(target, name, function(...)
      if component.isEnabled then safecall(hooks[key .. name], component, ...) end
   end)
end

---@param object table
---@param method string
---@param fn fun(self: Auctionite.Component, ...: any)
function ComponentMethods:Hook(object, method, fn)
   self:Assert(type(object) == "table" and type(object[method]) == "function",
      "Hook needs an object and the name of one of its methods")
   InstallHook(self, "method:", object, method, fn, hooksecurefunc)
end

---@param frame Frame
---@param script string
---@param fn fun(self: Auctionite.Component, ...: any)
function ComponentMethods:HookScript(frame, script, fn)
   InstallHook(self, "script:", frame, script, fn, function(f, name, hook) f:HookScript(name, hook) end)
end

---@param component Auctionite.Component
local function ReleaseComponent(component)
   for event in pairs(component.events) do nite:UnregisterEvent(event, component) end
   wipe(component.events)
   for name in pairs(component.messages) do nite:UnregisterMessage(name, component) end
   wipe(component.messages)
   for handle in pairs(component.timers) do handle.timer:Cancel() end
   wipe(component.timers)
   for frame in pairs(component.frames) do
      local shown = frame:IsShown() and true or false
      component.frames[frame] = shown
      if shown then frame:Hide() end
   end
end

---@param component Auctionite.Component
local function RestoreFrames(component)
   for frame, hidden in pairs(component.frames) do
      if hidden then
         component.frames[frame] = false
         frame:Show()
      end
   end
end

---@param name string
---@return Auctionite.Component?
function ModuleMethods:GetComponent(name)
   return self.Components[name]
end

---@param fullName string Module.Component
---@return Auctionite.Component?
function nite:GetComponent(fullName)
   local moduleName, name = fullName:match("^([^%.]+)%.(.+)$")
   local module = moduleName and self.Module[moduleName]
   return module and module.Components[name]
end

---@param text string Component or Module.Component, in any case
---@return Auctionite.Component?
---@return string? # why none was found
function nite:FindComponent(text)
   local exact = self:GetComponent(text)
   if exact then return exact end
   local found
   for _, component in ipairs(self.ComponentOrder) do
      if component.name:lower() == text:lower() or component.fullName:lower() == text:lower() then
         if found then return nil, "ambiguous, use Module.Component" end
         found = component
      end
   end
   return found
end

-- WARN: a component with an unknown or circular dependency is marked broken and skipped, never asserted on:
-- an error here would abort the ADDON_LOADED handling of every module. A dependency that appears later
-- (its module loads afterwards) clears the mark on the next sort. A component missing a required client API,
-- or depending on one that is, is unsupported: skipped like a broken one, but expected on that client, so it
-- is not reported as an error. A component that needs one from a module not loaded yet waits for that module:
-- skipped without an error until the module loads.
local function SortComponents()
   local sorted, broken, visiting, done = {}, {}, {}, {}
   local function visit(component)
      if done[component] then return not (component.broken or component.unsupported or component.waiting) end
      if visiting[component] then
         component.broken = "circular dependency"
         return false
      end
      visiting[component] = true
      component.broken = nil
      component.waiting = nil
      component.unsupported = component.unsupportedReason
      for _, depName in ipairs(component.deps) do
         local dep = nite:GetComponent(depName)
         local depModule = nite.Available[depName:match("^[^%.]+")]
         if not dep and depModule and not depModule.Loaded then
            component.waiting = component.waiting or depModule.Name
         elseif not dep then
            component.broken = "needs unknown component " .. depName
         elseif not visit(dep) then
            if dep.waiting then
               component.waiting = component.waiting or dep.waiting
            elseif dep.broken then
               component.broken = component.broken or ("needs broken component " .. depName)
            else
               component.unsupported = component.unsupported or ("needs unsupported component " .. depName)
            end
         elseif dep.toggleable and not component.toggleable then
            -- WARN: a cascade from dep would switch this always-on component off anyway.
            component.broken = component.broken or ("is always on but needs toggleable component " .. depName)
         end
      end
      visiting[component], done[component] = nil, true
      if component.broken then
         broken[#broken + 1] = component
         if component.reportedBroken ~= component.broken then
            component.reportedBroken = component.broken
            nite:Error(component.fullName .. " skipped: " .. component.broken)
         end
         return false
      elseif component.unsupported or component.waiting then
         broken[#broken + 1] = component
         return false
      end
      sorted[#sorted + 1] = component
      return true
   end
   for _, component in ipairs(nite.ComponentOrder) do visit(component) end
   for _, component in ipairs(broken) do sorted[#sorted + 1] = component end
   nite.ComponentOrder = sorted
end

---@param component Auctionite.Component
---@return boolean
local function WantsEnabled(component)
   if not component.toggleable then return true end
   local wanted = component.config.Enabled
   if wanted == nil then wanted = component.enabledByDefault end
   return wanted
end

---@param component Auctionite.Component
---@return string? # nil when the component can run
local function SkipReason(component)
   if component.broken then return "broken: " .. component.broken end
   if component.unsupported then return "unsupported on this client: " .. component.unsupported end
   if component.waiting then return "waits for module " .. component.waiting end
end

-- WARN: an OnEnable that throws leaves the component half set up, so the core releases what it registered and
-- keeps it off (failed) instead of reporting it on. Its saved Enabled stays, so /reload or an explicit
-- enable tries again; a cascade does not.
---@param component Auctionite.Component|string a component, or a name for FindComponent
---@return boolean # true when enabled
---@return string? # why not
function nite:EnableComponent(component)
   if type(component) == "string" then component = self:FindComponent(component) end
   if not component then return false, "unknown component" end
   local skipped = SkipReason(component)
   if skipped then return false, skipped end
   if component.isEnabled then return true end
   for _, depName in ipairs(component.deps) do
      local dep = self:GetComponent(depName)
      if not (dep and dep.isEnabled) then return false, "needs component " .. depName end
   end
   component.isEnabled = true
   component.waitingForDeps = nil
   component.failed = nil
   if component.toggleable then component.config.Enabled = true end
   RestoreFrames(component)
   if component.OnEnable and not safecall(component.OnEnable, component) then
      component.isEnabled = false
      component.failed = "OnEnable error"
      ReleaseComponent(component)
      return false, "failed: OnEnable error"
   end
   self:SendMessage("ComponentEnabled", component.fullName)
   for _, other in ipairs(self.ComponentOrder) do
      if other.waitingForDeps and not other.isEnabled and WantsEnabled(other) then
         self:EnableComponent(other)
      end
   end
   return true
end

-- WARN: a dependant switched off because its dependency was disabled keeps its saved Enabled flag and
-- comes back with the dependency (waitingForDeps); only a disable the user asked for is saved.
---@param self Auctionite
---@param component Auctionite.Component
local function DisableDependants(self, component)
   for _, other in ipairs(self.ComponentOrder) do
      if other.isEnabled then
         for _, depName in ipairs(other.deps) do
            if depName == component.fullName then
               DisableDependants(self, other)
               other.isEnabled = false
               other.waitingForDeps = true
               if other.OnDisable then safecall(other.OnDisable, other) end
               ReleaseComponent(other)
               self:SendMessage("ComponentDisabled", other.fullName)
               break
            end
         end
      end
   end
end

---@param component Auctionite.Component|string a component, or a name for FindComponent
---@return boolean # true when disabled
---@return string? # why not
function nite:DisableComponent(component)
   if type(component) == "string" then component = self:FindComponent(component) end
   if not component then return false, "unknown component" end
   local skipped = SkipReason(component)
   if skipped then return false, skipped end
   if not component.toggleable then return false, "component is not toggleable" end
   component.config.Enabled = false
   component.waitingForDeps = nil
   if not component.isEnabled then return true end
   DisableDependants(self, component)
   component.isEnabled = false
   if component.OnDisable then safecall(component.OnDisable, component) end
   ReleaseComponent(component)
   self:SendMessage("ComponentDisabled", component.fullName)
   return true
end

-- WARN: idempotent on purpose: it runs for every module that loads. Components are enabled only once
-- the player is logged in, so OnEnable can rely on realm and player data.
function nite:InitializeComponents()
   SortComponents()
   for _, component in ipairs(self.ComponentOrder) do
      if not component.initialized and not SkipReason(component) then
         component.initialized = true
         local moduleConfig = component.module.config
         local config = type(moduleConfig[component.name]) == "table" and moduleConfig[component.name] or {}
         if component.defaults then Util.CopyDefaults(config, component.defaults) end
         moduleConfig[component.name] = config
         component.config = config
         if component.OnInitialize then safecall(component.OnInitialize, component) end
      end
   end
   if self.State[addonName].LoggedIn then self:EnablePendingComponents() end
end

function nite:EnablePendingComponents()
   for _, component in ipairs(self.ComponentOrder) do
      if component.initialized and not component.enableAttempted then
         component.enableAttempted = true
         if WantsEnabled(component) then
            local ok, reason = self:EnableComponent(component)
            if not ok and not component.failed then
               component.waitingForDeps = true
               self:Debug(component.fullName .. " waits: " .. reason)
            end
         end
      end
   end
end

---------------------------------------------------------------------------
-- Loading modules (addons named Auctionite<Name>)
---------------------------------------------------------------------------

-- WARN: check order matters. IsAddOnLoaded is false for both disabled and unloaded load-on-demand
-- addons, and a disabled load-on-demand addon must not be reported as loadable.
---@param addon string
---@return integer # Enums.ModuleState
function nite:GetAddOnState(addon)
   if not API.DoesAddOnExist(addon) then return Enums.ModuleState.Missing end
   if API.IsAddOnLoaded(addon) then return Enums.ModuleState.Loaded end
   if API.IsAddOnDisabled(addon) then return Enums.ModuleState.Disabled end
   if API.IsAddOnLoadOnDemand(addon) then return Enums.ModuleState.LoadOnDemand end
   return Enums.ModuleState.Unloaded
end

---@param name string
---@param addon string
---@return Auctionite.ModuleInfo
local function GetOrCreateAvailable(name, addon)
   local info = nite.Available[name]
   if not info then
      ---@class Auctionite.ModuleInfo
      ---@field Name string
      ---@field AddOn string
      ---@field State integer Enums.ModuleState
      ---@field LoadOn { Events: string[], AddOns: string[], Settings: string[] } what loads it
      ---@field Commands string[] from X-Auctionite-Commands
      ---@field DebugCommands string[] from X-Auctionite-DebugCommands
      ---@field Messages string[] from X-Auctionite-Messages
      ---@field Title string?
      ---@field Notes string?
      ---@field LoadOnDemand boolean?
      ---@field Loaded boolean?
      info = { Name = name, AddOn = addon, State = Enums.ModuleState.Missing,
               LoadOn = { Events = {}, AddOns = {}, Settings = {} }, Commands = {}, DebugCommands = {}, Messages = {} }
      nite.Available[name] = info
   end
   return info
end

---@param value string? separated by commas or spaces
---@return string[]
local function ParseList(value)
   local list = {}
   for token in (value or ""):gmatch("[^,%s]+") do list[#list + 1] = token end
   return list
end

local PolicyEvents = {
   [Enums.ModuleLoadPolicy.OnLogin]            = "PLAYER_LOGIN",
   [Enums.ModuleLoadPolicy.OnAuctionHouseShow] = "AUCTION_HOUSE_SHOW",
}

-- WARN: the load policy and triggers are read when the core initializes; changes apply after /reload.
---@return table<string, Auctionite.ModuleInfo> # nite.Available
function nite:ScanModules()
   local policyEvent = PolicyEvents[self:GetConfig().ModuleLoadPolicy]
   for index = 1, API.GetNumAddOns() do
      local addon, title, notes = API.GetAddOnInfo(index)
      if self:IsModuleAddOn(addon) then
         local info = GetOrCreateAvailable(self:ModuleNameOf(addon), addon)
         info.Title, info.Notes = title, notes
         info.LoadOnDemand = API.IsAddOnLoadOnDemand(addon) and true or false
         if info.State ~= Enums.ModuleState.Loading and info.State ~= Enums.ModuleState.Failed then
            info.State = self:GetAddOnState(addon)
         end
         info.LoadOn = { Events = {}, AddOns = {}, Settings = {} }
         for _, token in ipairs(ParseList(API.GetAddOnMetadata(addon, self.LoadOnField))) do
            local kind = token:match("^[A-Z][A-Z0-9_]+$") and "Events" or token:find(".", 1, true) and "Settings"
               or "AddOns"
            table.insert(info.LoadOn[kind], token)
         end
         info.Commands = ParseList(API.GetAddOnMetadata(addon, self.CommandField))
         info.DebugCommands = ParseList(API.GetAddOnMetadata(addon, self.DebugCommandField))
         info.Messages = ParseList(API.GetAddOnMetadata(addon, self.MessageField))
         for _, message in ipairs(info.Messages) do
            local owner = self.Messages[message]
            if owner and owner ~= info.Name then
               -- WARN: reported, not asserted: an assert here would abort ADDON_LOADED for every module.
               self:Error(info.Name .. " declares message " .. message .. ", already declared by " .. owner)
            else
               self.Messages[message] = info.Name
            end
         end
         if info.LoadOnDemand and policyEvent and #info.LoadOn.Events == 0 and #info.LoadOn.AddOns == 0
            and #info.LoadOn.Settings == 0 then
            info.LoadOn.Events = { policyEvent }
         end
      end
   end
   return self.Available
end

---@param addon string
function nite:ModuleLoaded(addon)
   local info = GetOrCreateAvailable(self:ModuleNameOf(addon), addon)
   info.State = Enums.ModuleState.Loaded
   if info.Loaded then return end
   info.Loaded = true
   self:InitializeComponents()
   self:SendMessage("ModuleLoaded", info.Name)
end

---@param name string module or addon name
---@return boolean # true when loaded
---@return integer # Enums.ModuleState
function nite:LoadModule(name)
   if self:IsModuleName(name) then name = self:ModuleNameOf(name) end
   local info = self.Available[name]
   if not info then return false, Enums.ModuleState.Missing end
   if info.Loaded then return true, Enums.ModuleState.Loaded end

   local state = self:GetAddOnState(info.AddOn)
   if state == Enums.ModuleState.Loaded then
      self:ModuleLoaded(info.AddOn)
      return true, state
   elseif state ~= Enums.ModuleState.LoadOnDemand then
      info.State = state
      return false, state
   end

   info.State = Enums.ModuleState.Loading
   -- WARN: LoadAddOn return values differ across clients; only the first one is tested.
   if API.LoadAddOn(info.AddOn) then
      self:ModuleLoaded(info.AddOn)
   else
      info.State = Enums.ModuleState.Failed
   end
   return info.Loaded == true, info.State
end

-- WARN: a failed load is reported once and not retried automatically; /nite load retries it.
---@param name string module name
local function AutoLoad(name)
   local info = nite.Available[name]
   if info.Loaded or info.State == Enums.ModuleState.Failed then return end
   local ok, state = nite:LoadModule(name)
   if not ok and state ~= Enums.ModuleState.Disabled then
      nite:Print(info.AddOn .. " not loaded: " .. tostring(nite:GetEnumKey(Enums.ModuleState, state)))
   end
end

function nite:RegisterLoadTriggers()
   local byEvent = {}
   for name, info in pairs(self.Available) do
      for _, event in ipairs(info.LoadOn.Events) do
         byEvent[event] = byEvent[event] or {}
         table.insert(byEvent[event], name)
      end
   end
   for event, names in pairs(byEvent) do
      self:RegisterEvent(event, function()
         for _, name in ipairs(names) do AutoLoad(name) end
      end)
   end
end

-- WARN: deferred by one frame. ADDON_LOADED of the trigger addon can arrive while the client is still inside
-- LoadAddOn for it, and loading another addon from there would nest LoadAddOn calls.
---@param addon string
local function LoadModulesTriggeredBy(addon)
   for name, info in pairs(nite.Available) do
      for _, trigger in ipairs(info.LoadOn.AddOns) do
         if trigger == addon then C_Timer.After(0, function() AutoLoad(name) end) end
      end
   end
end

-- WARN: a trigger addon can already be loaded when the core initializes; its ADDON_LOADED was missed.
-- A setting trigger already true loads its module one frame later, outside ADDON_LOADED.
function nite:LoadTriggeredModules()
   for name, info in pairs(self.Available) do
      for _, trigger in ipairs(info.LoadOn.AddOns) do
         if API.IsAddOnLoaded(trigger) then LoadModulesTriggeredBy(trigger) end
      end
      for _, path in ipairs(info.LoadOn.Settings) do
         if self:GetConfig(path) == true then C_Timer.After(0, function() AutoLoad(name) end) end
      end
   end
end

-- INFO: registered before the core's debug handler, so a module loaded by Auctionite.Debug is there when the
-- debug commands run.
nite:RegisterMessage("ConfigChanged", function(path, value)
   if value ~= true then return end
   for name, info in pairs(nite.Available) do
      for _, trigger in ipairs(info.LoadOn.Settings) do
         if trigger == path then AutoLoad(name) end
      end
   end
end)

---------------------------------------------------------------------------
-- Slash command: /auctionite, alias /nite
---------------------------------------------------------------------------

local commands = {}

-- WARN: a command can be registered once; modules cannot replace each other's commands.
-- owner is a component (the command works only while it is enabled) or a module (always works);
-- help lists the command under the owner's module, or under Core without an owner.
---@param name string
---@param handler fun(arg: string)
---@param help string? the help line; starting it with the name replaces "name - "
---@param owner Auctionite.Component|Auctionite.Module?
function nite:RegisterCommand(name, handler, help, owner)
   name = name:lower()
   nite:Assert(not commands[name], "RegisterCommand", "command '%s' is already registered", name)
   commands[name] = { handler = handler, help = help or name, owner = owner }
end

---@param command table
---@return boolean
local function IsAvailable(command)
   return not command.owner or command.owner.isEnabled ~= false
end

---@param command table
---@return string
local function CommandGroup(command)
   local owner = command.owner
   if not owner then return "Core" end
   return owner.module and owner.module.name or owner.name
end

---@param name string
---@return string? # the unloaded module declaring it
local function ModuleForCommand(name)
   for moduleName, info in pairs(nite.Available) do
      if not info.Loaded then
         for _, command in ipairs(info.Commands) do
            if command:lower() == name then return moduleName end
         end
      end
   end
end

-- WARN: read from the tocs, so a debug command is refused before its module would be loaded.
---@param name string a lower-case command name
---@return boolean # declared in a module's X-Auctionite-DebugCommands
local function IsDebugCommand(name)
   for _, info in pairs(nite.Available) do
      for _, command in ipairs(info.DebugCommands) do
         if command:lower() == name then return true end
      end
   end
   return false
end

---@param name string?
---@param arg string?
---@return boolean # false for an unknown command
function nite:RunCommand(name, arg)
   name = (name or ""):lower()
   if name ~= "" and not self:IsDebug() and IsDebugCommand(name) then
      self:Print(name .. ": debug mode only (/nite enable debug)")
      return true
   end
   local command = commands[name]
   if not command and name ~= "" then
      local moduleName = ModuleForCommand(name)
      if moduleName then
         AutoLoad(moduleName)
         command = commands[name]
      end
   end
   -- WARN: like a toc command, a command whose component waits for a module loads that module.
   local waiting = command and command.owner and command.owner.waiting
   if waiting then AutoLoad(waiting) end
   if command and IsAvailable(command) then
      safecall(command.handler, arg or "")
      return true
   elseif command and command.owner.waiting then
      self:Print(name .. ": " .. command.owner.fullName .. " waits for module " .. command.owner.waiting)
      return true
   elseif command then
      local owner = command.owner
      self:Print(name .. ": " .. (owner.fullName or owner.name) .. " is off (/nite enable "
         .. (owner.fullName or owner.name) .. ")")
      return true
   end
   return false
end

-- WARN: grouped by module so a reader sees where a command comes from. Commands of a module that is not
-- loaded yet come from its toc (X-Auctionite-Commands); a command whose component is off says how to turn it on.
local function PrintHelp()
   nite:Print("v" .. nite.Version .. " commands (/auctionite or /nite):")
   local groups = {}
   local function add(group, line)
      groups[group] = groups[group] or {}
      table.insert(groups[group], line)
   end
   for name, command in pairs(commands) do
      local help = command.help
      local line = help:sub(1, #name + 1) == name .. " " and help or (name .. " - " .. help)
      if IsDebugCommand(name) then line = line .. " (debug mode)" end
      if not IsAvailable(command) then
         local owner = command.owner
         if owner.unsupported then
            line = line .. " (unsupported on this client)"
         elseif owner.waiting then
            line = line .. " (loads " .. owner.waiting .. ")"
         else
            line = line .. " (off: /nite enable " .. (owner.fullName or owner.name) .. ")"
         end
      end
      add(CommandGroup(command), line)
   end
   for moduleName, info in pairs(nite.Available) do
      if not info.Loaded and info.State == Enums.ModuleState.LoadOnDemand then
         for _, name in ipairs(info.Commands) do
            if not commands[name:lower()] then
               local debugOnly = IsDebugCommand(name:lower()) and " (debug mode)" or ""
               add(moduleName .. " (not loaded)", name:lower() .. " - loads the module" .. debugOnly)
            end
         end
      end
   end
   local order = {}
   for group in pairs(groups) do
      if group ~= "Core" then order[#order + 1] = group end
   end
   table.sort(order)
   table.insert(order, 1, "Core")
   for _, group in ipairs(order) do
      if groups[group] then
         table.sort(groups[group])
         nite:Print(group)
         for _, line in ipairs(groups[group]) do nite:Print("  " .. line) end
      end
   end
end

-- WARN: sign and word carry the state; the colors (Okabe-Ito sky blue, orange, vermillion, and grey) only
-- support them, and sky blue and orange stay apart for colorblind readers, unlike green and red.
---@param component Auctionite.Component
---@return string
local function ComponentStateText(component)
   if component.isEnabled then
      return "|cff56b4e9+ on|r" .. (component.toggleable and "" or " (always on)")
   elseif component.unsupported then
      return "|cffa0a0a0x unsupported|r (" .. component.unsupported .. ")"
   elseif component.broken or component.failed then
      return "|cffd55e00! error|r (" .. (component.broken or component.failed) .. ")"
   elseif component.waiting then
      return "|cffe69f00- off|r (waits for module " .. component.waiting .. ")"
   end
   return "|cffe69f00- off|r" .. (component.toggleable and "" or " (always on)")
end

local function ListModules()
   nite:ScanModules()
   local names = {}
   for name in pairs(nite.Available) do names[#names + 1] = name end
   table.sort(names)
   for _, name in ipairs(names) do
      local info = nite.Available[name]
      nite:Print(("%s (%s): %s"):format(name, info.AddOn, tostring(nite:GetEnumKey(Enums.ModuleState, info.State))))
      local module = nite.Module[name]
      if module then
         for _, component in ipairs(nite.ComponentOrder) do
            if component.module == module then
               nite:Print(("  %s: %s %s"):format(component.fullName, ComponentStateText(component),
                  component.description))
            end
         end
      end
   end
end

nite:RegisterCommand("help", PrintHelp, "list commands")
nite:RegisterCommand("modules", ListModules, "list modules and their components")

-- WARN: UpdateAddOnMemoryUsage walks every addon's memory and can hitch, so it runs only on /nite perf.
nite:RegisterCommand("perf", function(arg)
   if (arg or ""):lower() == "reset" then
      wipe(nite.Perf)
      return nite:Print("timings cleared")
   end
   local labels = {}
   for label in pairs(nite.Perf) do labels[#labels + 1] = label end
   table.sort(labels)
   if #labels == 0 then
      nite:Print("no timings" .. (nite:IsDebug() and "" or "; they are recorded in debug mode (/nite enable debug)"))
   end
   for _, label in ipairs(labels) do
      local e = nite.Perf[label]
      nite:Print(string.format("%s  %d x  total %.1f ms  last %.1f ms  peak %.1f ms", label, e.Count, e.TotalMs,
         e.LastMs, e.PeakMs))
   end
   if API.UpdateAddOnMemoryUsage and API.GetAddOnMemoryUsage then
      API.UpdateAddOnMemoryUsage()
      local parts = { string.format("%s %.1f MB", addonName, API.GetAddOnMemoryUsage(addonName) / 1024) }
      local names = {}
      for name, info in pairs(nite.Available) do if info.Loaded then names[#names + 1] = name end end
      table.sort(names)
      for _, name in ipairs(names) do
         local addon = nite.Available[name].AddOn
         parts[#parts + 1] = string.format("%s %.1f MB", name, API.GetAddOnMemoryUsage(addon) / 1024)
      end
      nite:Print("memory:", table.concat(parts, ", "))
   end
end, "perf [reset] (timings recorded in debug mode, and memory per module)")
nite:RegisterCommand("load", function(arg)
   nite:ScanModules()
   local target
   for name, info in pairs(nite.Available) do
      if name:lower() == arg:lower() or info.AddOn:lower() == arg:lower() then target = name end
   end
   if not target then return nite:Print("unknown module '" .. arg .. "'") end
   local info = nite.Available[target]
   if info.State == Enums.ModuleState.Failed then info.State = nite:GetAddOnState(info.AddOn) end
   local ok, state = nite:LoadModule(target)
   nite:Print(info.AddOn, ok and "loaded" or ("not loaded: " .. tostring(nite:GetEnumKey(Enums.ModuleState, state))))
end, "load <Module> (loads a load-on-demand module now)")

---@param module Auctionite.Module
---@return boolean # the module loads on debug mode (X-Auctionite-LoadOn: Auctionite.Debug)
local function LoadsOnDebug(module)
   local info = nite.Available[module.name]
   for _, path in ipairs(info and info.LoadOn.Settings or {}) do
      if path == addonName .. ".Debug" then return true end
   end
   return false
end

-- WARN: debug mode switches every toggleable component named Debug, and every toggleable component of a module
-- that loads on debug mode. A module loading later only gets them switched on, so one enabled on its own is not
-- switched off at login.
---@param on boolean
function nite:ApplyDebug(on)
   for _, component in ipairs(self.ComponentOrder) do
      local switched = component.name == "Debug" or LoadsOnDebug(component.module)
      if switched and component.toggleable and component.isEnabled ~= on then
         if on then self:EnableComponent(component) else self:DisableComponent(component) end
      end
   end
end

-- WARN: runs on the change to on only, not at login, so a saved debug mode does not open windows every session.
function nite:RunDebugCommands()
   local names = {}
   for name in pairs(self.Available) do names[#names + 1] = name end
   table.sort(names)
   for _, name in ipairs(names) do
      for _, command in ipairs(self.Available[name].DebugCommands) do self:RunCommand(command, "") end
   end
end

nite:RegisterMessage("ConfigChanged", function(path, value)
   if path ~= addonName .. ".Debug" then return end
   nite:ApplyDebug(value)
   if value then nite:RunDebugCommands() end
end)
nite:RegisterMessage("ModuleLoaded", function()
   if nite:IsDebug() then nite:ApplyDebug(true) end
end)

---@return string[]
local function UnloadedModules()
   local names = {}
   for name, info in pairs(nite.Available) do
      if not info.Loaded then names[#names + 1] = name end
   end
   table.sort(names)
   return names
end

-- WARN: components exist only once their module has loaded, so Module.Component loads a load-on-demand module
-- first; a bare name cannot tell which module to load.
---@param arg string
---@return Auctionite.Component?
---@return string? # why none was found
local function ResolveComponent(arg)
   local component, why = nite:FindComponent(arg)
   if component then return component end
   local moduleName = arg:match("^([^%.]+)%.[^%.]+$")
   local target
   for name, info in pairs(nite.Available) do
      if moduleName and name:lower() == moduleName:lower() and not info.Loaded then target = name end
   end
   if target then
      local ok, state = nite:LoadModule(target)
      if not ok then
         local stateName = tostring(nite:GetEnumKey(Enums.ModuleState, state))
         return nil, nite.Available[target].AddOn .. " not loaded: " .. stateName
      end
      return nite:FindComponent(arg)
   end
   local unloaded = UnloadedModules()
   if not why and #unloaded > 0 then
      why = "unknown. Not loaded yet: " .. table.concat(unloaded, ", ") .. ". Use Module.Component, as in "
         .. unloaded[1] .. "." .. arg
   end
   return nil, why
end

for _, verb in ipairs({ "enable", "disable", "toggle" }) do
   nite:RegisterCommand(verb, function(arg)
      if arg:lower() == "debug" then
         local on = (verb == "enable") or (verb == "toggle" and not nite:IsDebug())
         nite:SetConfig(addonName .. ".Debug", on)
         return nite:Print("debug mode", on and "on" or "off")
      end
      nite:ScanModules()
      local component, why = ResolveComponent(arg)
      if not component then return nite:Print("component '" .. arg .. "': " .. (why or "unknown")) end
      local enable = (verb == "enable") or (verb == "toggle" and not component.isEnabled)
      local ok, reason
      if enable then ok, reason = nite:EnableComponent(component) else ok, reason = nite:DisableComponent(component) end
      nite:Print(component.fullName .. ": " .. (ok and (enable and "enabled" or "disabled") or reason))
   end, verb .. " <Component | Module.Component | debug> (debug: debug mode for the core and every module)")
end

SLASH_AUCTIONITE1 = "/auctionite"
SLASH_AUCTIONITE2 = "/nite"
SlashCmdList.AUCTIONITE = function(msg)
   local name, arg = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
   if not nite:RunCommand(name, arg) then PrintHelp() end
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

function nite:Initialize()
   self:InitializeConfig()
   self:ScanModules()
   self:RegisterLoadTriggers()
   self:SendMessage("Initialized")
   self:LoadTriggeredModules()
end

function nite:OnLogin()
   self:SetState(addonName .. ".LoggedIn", true)
   self:EnablePendingComponents()
   if self:GetConfig().ShowLoginMessage then
      self:Print("v" .. self.Version, "loaded. Type /nite for commands.")
   end
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
   if event == "ADDON_LOADED" then
      local name = ...
      if name == addonName then
         nite:Initialize()
      elseif nite.Config then
         if nite:IsModuleAddOn(name) then nite:ModuleLoaded(name) end
         LoadModulesTriggeredBy(name)
      end
   elseif event == "PLAYER_LOGIN" then
      nite:OnLogin()
   end
   Dispatch(events, event, ...)
end)
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
