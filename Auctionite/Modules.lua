local addonName, ns = ...

-- INFO: the core's module and component system. Core.lua loads first and shares the private helpers used here on ns.
---@class Auctionite
local nite = Auctionite
local API, Enums, Util = nite.API, nite.Enums, nite.Util
---@type fun(source: string, fmt: string, ...: any)
local Raise = ns.Raise
---@type fun(source: string?, ...: any)
local Say = ns.Say
---@type fun(fn: function, ...: any): boolean
local safecall = ns.safecall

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
