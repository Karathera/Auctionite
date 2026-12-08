local addonName, ns = ...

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
---@field Widgets Auctionite.Widgets the widget toolkit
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
   MaxFrameTime     = 0,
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

-- WARN: a 144 Hz frame lasts about 6.9 ms and the game's own work shares it, so work spread over frames stops at
-- this budget. MaxFrameTime 0 is Auto: 4 ms at 140 FPS and up, 6 ms below; 1 to 16 is a fixed value.
--- The time budget in milliseconds for work spread over frames, read once per frame step.
---@return integer
function nite:GetMaxFrameTime()
   local fixed = self:GetConfig().MaxFrameTime
   if type(fixed) == "number" and fixed >= 1 and fixed <= 16 and fixed % 1 == 0 then return fixed end
   return (GetFramerate() or 0) >= 140 and 4 or 6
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

-- INFO: the module and component system is in Modules.lua, which loads next and reads these.
ns.Raise, ns.Say, ns.safecall = Raise, Say, safecall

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
