local addonName, Nite = ...

_G.Auctionite = Nite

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
}

Nite.Enums = {}

function Nite:AddEnums(enums)
    for name, enum in pairs(enums) do
        assert(self.Enums[name] == nil or self.Enums[name] == enum, "Auctionite: enum '" .. name .. "' already exists")
        self.Enums[name] = enum
    end
end

function Nite:GetEnumKey(enum, value)
    for key, v in pairs(enum) do
        if v == value then return key end
    end
end

function Nite:IsEnumValue(enum, value)
    return self:GetEnumKey(enum, value) ~= nil
end

Nite:AddEnums(Enums)

---------------------------------------------------------------------------
-- AddOn API
---------------------------------------------------------------------------

-- WARN: C_AddOns exists on newer clients only; older ones expose the same functions as globals.
local A = C_AddOns or _G
local GetAddOnMetadata = A.GetAddOnMetadata
local GetNumAddOns     = A.GetNumAddOns
local GetAddOnInfo     = A.GetAddOnInfo
local IsLoaded         = A.IsAddOnLoaded
local IsLoD            = A.IsAddOnLoadOnDemand
local EnableState      = A.GetAddOnEnableState
local LoadAddOn        = A.LoadAddOn
-- WARN: DoesAddOnExist is new-only. Old clients return a nil name from GetAddOnInfo for a missing addon.
local Exists = (C_AddOns and C_AddOns.DoesAddOnExist)
    or function(name) return (GetAddOnInfo(name)) ~= nil end

local function IsDisabled(name)
    local char = UnitName("player")
    local state
    -- WARN: argument order differs: C_AddOns = (name, character), legacy global = (character, name).
    if C_AddOns then
        state = EnableState(name, char)
    else
        state = EnableState(char, name)
    end
    return state == 0
end

---------------------------------------------------------------------------
-- Constants and defaults
---------------------------------------------------------------------------

Nite.Name         = addonName
Nite.Version      = GetAddOnMetadata(addonName, "Version") or "dev"
Nite.ModulePrefix = "Auctionite"
Nite.ConfigAddOn  = "AuctioniteConfig"
Nite.LoadOnField  = "X-Auctionite-LoadOn"

local DB_VERSION  = 1
local CFG_VERSION = 1
local CHAT_PREFIX = "|cff33ccffAuctionite|r: "

Nite.Defaults = {
    DB = {
        ScanData = {},
    },
    Config = {
        ShowLoginMessage = true,
        LogLevel         = Enums.LogLevel.Info,
        ModuleLoadPolicy = Enums.ModuleLoadPolicy.OnAuctionHouseShow,
        MainWindow       = { Point = "CENTER", X = 0, Y = 0 },
    },
}

-- [fromVersion] = function(savedVariable) that upgrades it to fromVersion + 1.
Nite.Migrations = { DB = {}, CFG = {} }

Nite.Module      = {}
Nite.ModuleOrder = {}
Nite.AddOns      = {}

---------------------------------------------------------------------------
-- Util
---------------------------------------------------------------------------

local Util = {}
Nite.Util = Util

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

function Util.ShallowCopy(list)
    local copy = {}
    for i = 1, #list do copy[i] = list[i] end
    return copy
end

function Util.SplitMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    return math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100
end

-- WARN: GetMoneyString hides copper above a gold threshold only when checkGoldThreshold is true.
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

function Util.QualityColor(quality)
    local r, g, b = C_Item.GetItemQualityColor(quality or Enum.ItemQuality.Common)
    return r, g, b
end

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

function Nite.SafeCall(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then geterrorhandler()(err) end
    return ok
end
local safecall = Nite.SafeCall

---------------------------------------------------------------------------
-- Logging
---------------------------------------------------------------------------

function Nite:Print(...)
    print(CHAT_PREFIX .. strjoin(" ", tostringall(...)))
end

function Nite:Log(level, ...)
    local config = self.Config and self.Config[addonName]
    if level < (config and config.LogLevel or Enums.LogLevel.Info) then return end
    self:Print("[" .. (self:GetEnumKey(Enums.LogLevel, level) or "?") .. "]", ...)
end

function Nite:Debug(...) self:Log(Enums.LogLevel.Debug, ...) end
function Nite:Warn(...)  self:Log(Enums.LogLevel.Warning, ...) end
function Nite:Error(...) self:Log(Enums.LogLevel.Error, ...) end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------

local function Migrate(savedVariable, current, steps, label)
    local version = savedVariable.version
    if type(version) ~= "number" or version < 1 or version % 1 ~= 0 then
        savedVariable.version = current
        return
    end
    -- WARN: data written by a newer Auctionite is left untouched; downgrading cannot be migrated.
    if version > current then
        Nite:Warn(label, "version", version, "is newer than this Auctionite (", current, ")")
        return
    end
    while version < current do
        local step = steps[version]
        if step then step(savedVariable) end
        version = version + 1
        savedVariable.version = version
    end
end

function Nite:InitializeSavedVariables()
    if self.DB then return end
    if type(AuctioniteDB) ~= "table" then AuctioniteDB = {} end
    if type(AuctioniteCFG) ~= "table" then AuctioniteCFG = {} end

    Migrate(AuctioniteDB, DB_VERSION, self.Migrations.DB, "AuctioniteDB")
    Migrate(AuctioniteCFG, CFG_VERSION, self.Migrations.CFG, "AuctioniteCFG")

    Util.CopyDefaults(AuctioniteDB, self.Defaults.DB)
    AuctioniteCFG[addonName] = Util.CopyDefaults(
        type(AuctioniteCFG[addonName]) == "table" and AuctioniteCFG[addonName] or {}, self.Defaults.Config)

    self.DB = AuctioniteDB
    self.Config = AuctioniteCFG
end

function Nite:GetConfig(group)
    return self.Config[group or addonName]
end

-- WARN: wipes in place so references held by modules (module.config) stay valid.
function Nite:ResetConfig(group)
    group = group or addonName
    local config = self.Config[group]
    if not config then return false end
    local enabled = config.Enabled
    wipe(config)
    if group == addonName then
        Util.CopyDefaults(config, self.Defaults.Config)
    else
        local module = self.Module[group]
        if module and module.defaults then Util.CopyDefaults(config, module.defaults) end
        config.Enabled = enabled
    end
    self:Fire("ConfigReset", group)
    return true
end

---------------------------------------------------------------------------
-- Scan data (AuctioniteDB.ScanData)
---------------------------------------------------------------------------

local function NormalizeRealm(name)
    return (name and name:gsub("[%s%-]", "")) or ""
end

-- WARN: newer clients only have C_AutoComplete.GetAutoCompleteRealms; the global is a deprecation fallback.
local GetAutoCompleteRealms = (C_AutoComplete and C_AutoComplete.GetAutoCompleteRealms) or _G.GetAutoCompleteRealms

function Nite:GetRealmKey()
    local key = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName() or GetRealmName())
    if GetAutoCompleteRealms then
        for _, realm in ipairs(GetAutoCompleteRealms() or {}) do
            realm = NormalizeRealm(realm)
            if realm ~= "" and realm < key then key = realm end
        end
    end
    return key
end

function Nite:GetScanData(realmKey)
    self:InitializeSavedVariables()
    realmKey = realmKey or self:GetRealmKey()
    local scanData = self.DB.ScanData
    scanData[realmKey] = scanData[realmKey] or {}
    return scanData[realmKey], realmKey
end

function Nite.IsNewerScanEntry(current, time, price, quantity)
    if not current then return true end
    if time ~= current.Time then return time > current.Time end
    if price ~= current.Price then return price > current.Price end
    return quantity > current.Quantity
end

function Nite:MergeScanEntry(realmKey, itemKey, time, price, quantity)
    local data = self:GetScanData(realmKey)
    local current = data[itemKey]
    if not Nite.IsNewerScanEntry(current, time, price, quantity) then return false end
    local previous
    if current then
        previous = { Time = current.Time, Price = current.Price, Quantity = current.Quantity }
        current.Time, current.Price, current.Quantity = time, price, quantity
    else
        data[itemKey] = { Time = time, Price = price, Quantity = quantity }
    end
    return true, previous
end

---------------------------------------------------------------------------
-- Callbacks and events
---------------------------------------------------------------------------

local callbacks = {}
local registeredEvents = {}
local eventFrame = CreateFrame("Frame")

-- WARN: RegisterEvent errors on event names a client does not know, hence the pcall.
function Nite:RegisterEvent(event)
    if registeredEvents[event] == nil then
        registeredEvents[event] = pcall(eventFrame.RegisterEvent, eventFrame, event) and true or false
    end
    return registeredEvents[event]
end

function Nite:RegisterCallback(event, fn, owner)
    assert(type(event) == "string" and type(fn) == "function", "RegisterCallback(event, fn [, owner])")
    callbacks[event] = callbacks[event] or {}
    table.insert(callbacks[event], { fn = fn, owner = owner })
    if event:match("^[A-Z][A-Z0-9_]+$") then self:RegisterEvent(event) end
end

function Nite:UnregisterCallback(event, fnOrOwner)
    local list = callbacks[event]
    if not list then return end
    for i = #list, 1, -1 do
        if list[i].fn == fnOrOwner or list[i].owner == fnOrOwner then table.remove(list, i) end
    end
end

-- WARN: iterates a snapshot because handlers may (un)register while being called.
function Nite:Fire(event, ...)
    local list = callbacks[event]
    if not list then return end
    for _, cb in ipairs(Util.ShallowCopy(list)) do
        if cb.owner ~= nil then safecall(cb.fn, cb.owner, ...) else safecall(cb.fn, ...) end
    end
end

---------------------------------------------------------------------------
-- Modules
---------------------------------------------------------------------------

function Nite:NewModule(name, opts)
    assert(type(name) == "string" and name ~= addonName and not self.Module[name],
        "Auctionite: module name '" .. tostring(name) .. "' is taken")
    opts = opts or {}
    local module = {
        name             = name,
        deps             = opts.deps or {},
        toggleable       = opts.toggleable and true or false,
        enabledByDefault = opts.enabledByDefault ~= false,
        defaults         = opts.defaults,
        description      = opts.description or "",
        isEnabled        = false,
    }
    self.Module[name] = module
    table.insert(self.ModuleOrder, module)
    return module
end

function Nite:GetModule(name)
    return self.Module[name]
end

function Nite:IsModuleEnabled(name)
    local module = self.Module[name]
    return module ~= nil and module.isEnabled
end

local function SortModules()
    local sorted, visiting, done = {}, {}, {}
    local function visit(module)
        if done[module] then return end
        assert(not visiting[module], "Auctionite: circular module dependency at " .. module.name)
        visiting[module] = true
        for _, depName in ipairs(module.deps) do
            local dep = Nite.Module[depName]
            assert(dep, "Auctionite: module " .. module.name .. " needs unknown module " .. depName)
            visit(dep)
        end
        visiting[module], done[module] = nil, true
        sorted[#sorted + 1] = module
    end
    for _, module in ipairs(Nite.ModuleOrder) do visit(module) end
    Nite.ModuleOrder = sorted
end

function Nite:EnableModule(name)
    local module = self.Module[name]
    if not module then return false, "unknown module" end
    if module.isEnabled then return true end
    for _, depName in ipairs(module.deps) do
        if not self:IsModuleEnabled(depName) then return false, "needs module " .. depName end
    end
    module.isEnabled = true
    if module.toggleable then module.config.Enabled = true end
    if module.OnEnable then safecall(module.OnEnable, module) end
    self:Fire("ModuleEnabled", name)
    return true
end

function Nite:DisableModule(name)
    local module = self.Module[name]
    if not module then return false, "unknown module" end
    if not module.toggleable then return false, "module is not toggleable" end
    if not module.isEnabled then
        module.config.Enabled = false
        return true
    end
    for _, other in ipairs(self.ModuleOrder) do
        if other.isEnabled then
            for _, depName in ipairs(other.deps) do
                if depName == name then self:DisableModule(other.name) end
            end
        end
    end
    module.isEnabled = false
    module.config.Enabled = false
    if module.OnDisable then safecall(module.OnDisable, module) end
    self:Fire("ModuleDisabled", name)
    return true
end

-- WARN: idempotent on purpose: it serves the core at ADDON_LOADED and every add-on module loading later.
-- Modules are enabled only once the player is logged in, so OnEnable can rely on realm and player data.
function Nite:InitializeModules()
    SortModules()
    for _, module in ipairs(self.ModuleOrder) do
        if not module.initialized then
            module.initialized = true
            local config = type(self.Config[module.name]) == "table" and self.Config[module.name] or {}
            if module.defaults then Util.CopyDefaults(config, module.defaults) end
            self.Config[module.name] = config
            module.config = config
            if module.OnInitialize then safecall(module.OnInitialize, module) end
        end
    end
    if self.LoggedIn then self:EnablePendingModules() end
end

function Nite:EnablePendingModules()
    for _, module in ipairs(self.ModuleOrder) do
        if module.initialized and not module.enableAttempted then
            module.enableAttempted = true
            local wanted = true
            if module.toggleable then
                wanted = module.config.Enabled
                if wanted == nil then wanted = module.enabledByDefault end
            end
            if wanted then
                local ok, reason = self:EnableModule(module.name)
                if not ok then self:Print("module " .. module.name .. " not enabled: " .. reason) end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Add-on modules: addons whose name starts with "Auctionite"
---------------------------------------------------------------------------

function Nite:IsAddOnModuleName(name)
    return type(name) == "string" and name ~= addonName
        and name:sub(1, #self.ModulePrefix) == self.ModulePrefix
end

local function GetOrCreateAddOn(name)
    local entry = Nite.AddOns[name]
    if not entry then
        entry = { Name = name, State = Enums.ModuleState.Missing, LoadOn = { Events = {}, AddOns = {} } }
        Nite.AddOns[name] = entry
    end
    return entry
end

-- WARN: check order matters. IsAddOnLoaded is false for both disabled and unloaded load-on-demand
-- addons, and a disabled load-on-demand addon must not be reported as loadable.
function Nite:GetAddonState(name)
    if not Exists(name) then return Enums.ModuleState.Missing end
    if (IsLoaded(name)) then return Enums.ModuleState.Loaded end
    if IsDisabled(name) then return Enums.ModuleState.Disabled end
    if IsLoD(name) then return Enums.ModuleState.LoadOnDemand end
    return Enums.ModuleState.Unloaded
end

-- WARN: LoadAddOn return values differ across clients; only the first one is tested.
function Nite:LoadIfPossible(name)
    if self:GetAddonState(name) ~= Enums.ModuleState.LoadOnDemand then return false end
    return (LoadAddOn(name)) and true or false
end

function Nite:GetAddOnModuleState(name)
    local entry = self.AddOns[name]
    if entry and (entry.State == Enums.ModuleState.Loading or entry.State == Enums.ModuleState.Failed) then
        return entry.State
    end
    return self:GetAddonState(name)
end

local function ParseLoadOn(value)
    local loadOn = { Events = {}, AddOns = {} }
    for token in (value or ""):gmatch("[^,%s]+") do
        if token:match("^[A-Z][A-Z0-9_]+$") then
            table.insert(loadOn.Events, token)
        else
            table.insert(loadOn.AddOns, token)
        end
    end
    return loadOn
end

local PolicyEvents = {
    [Enums.ModuleLoadPolicy.OnLogin]            = "PLAYER_LOGIN",
    [Enums.ModuleLoadPolicy.OnAuctionHouseShow] = "AUCTION_HOUSE_SHOW",
}

-- WARN: the load policy is read here, at core initialization; changing it takes effect after /reload.
function Nite:ScanAddOnModules()
    local policyEvent = PolicyEvents[self:GetConfig().ModuleLoadPolicy]
    for index = 1, GetNumAddOns() do
        local name, title, notes = GetAddOnInfo(index)
        if self:IsAddOnModuleName(name) then
            local entry = GetOrCreateAddOn(name)
            entry.Title = title
            entry.Notes = notes
            entry.LoadOnDemand = IsLoD(name) and true or false
            entry.State = self:GetAddOnModuleState(name)
            entry.LoadOn = ParseLoadOn(GetAddOnMetadata(name, self.LoadOnField))
            if #entry.LoadOn.Events == 0 and #entry.LoadOn.AddOns == 0
                and entry.LoadOnDemand and name ~= self.ConfigAddOn and policyEvent then
                entry.LoadOn.Events = { policyEvent }
            end
        end
    end
    return self.AddOns
end

function Nite:AddOnModuleLoaded(name)
    local entry = GetOrCreateAddOn(name)
    entry.State = Enums.ModuleState.Loaded
    if entry.Loaded then return end
    entry.Loaded = true
    self:InitializeModules()
    self:Fire("AddOnModuleLoaded", name)
end

function Nite:LoadAddOnModule(name)
    if not self:IsAddOnModuleName(name) then return false, Enums.ModuleState.Missing end
    if not self.DB then return false, Enums.ModuleState.Unloaded end
    local entry = GetOrCreateAddOn(name)
    entry.State = self:GetAddOnModuleState(name)

    if entry.State == Enums.ModuleState.Loaded then
        self:AddOnModuleLoaded(name)
        return true, entry.State
    elseif entry.State ~= Enums.ModuleState.LoadOnDemand then
        return false, entry.State
    end

    entry.State = Enums.ModuleState.Loading
    if self:LoadIfPossible(name) then
        self:AddOnModuleLoaded(name)
    else
        entry.State = Enums.ModuleState.Failed
    end
    return entry.Loaded == true, entry.State
end

-- WARN: a failed load is reported once and not retried automatically; /auctionite load retries it.
local function AutoLoad(name)
    local entry = Nite.AddOns[name]
    if entry.Loaded or entry.State == Enums.ModuleState.Failed then return end
    local ok, state = Nite:LoadAddOnModule(name)
    if not ok and state ~= Enums.ModuleState.Disabled then
        Nite:Print(name .. " not loaded: " .. tostring(Nite:GetEnumKey(Enums.ModuleState, state)))
    end
end

function Nite:RegisterAddOnTriggers()
    local events = {}
    for name, entry in pairs(self.AddOns) do
        for _, event in ipairs(entry.LoadOn.Events) do
            events[event] = events[event] or {}
            table.insert(events[event], name)
        end
    end
    for event, names in pairs(events) do
        self:RegisterCallback(event, function()
            for _, name in ipairs(names) do AutoLoad(name) end
        end)
    end
end

local function LoadAddOnsTriggeredBy(triggerName)
    for name, entry in pairs(Nite.AddOns) do
        for _, trigger in ipairs(entry.LoadOn.AddOns) do
            if trigger == triggerName then AutoLoad(name) end
        end
    end
end

-- WARN: a trigger addon can already be loaded when the core initializes; its ADDON_LOADED was missed.
function Nite:LoadTriggeredAddOnModules()
    for _, entry in pairs(self.AddOns) do
        for _, trigger in ipairs(entry.LoadOn.AddOns) do
            if (IsLoaded(trigger)) then LoadAddOnsTriggeredBy(trigger) end
        end
    end
end

---------------------------------------------------------------------------
-- Settings window and AuctioniteConfig
---------------------------------------------------------------------------

-- WARN: the core owns the Settings category so "Auctionite" is listed before the load-on-demand
-- AuctioniteConfig has loaded. AuctioniteConfig fills Nite.SettingsCanvas.
function Nite:RegisterSettingsCategory()
    if self.SettingsCategory or not Settings then return end
    local canvas = CreateFrame("Frame")
    canvas:SetScript("OnShow", function() Nite:LoadConfig() end)
    self.SettingsCanvas = canvas
    self.SettingsCategory = Settings.RegisterCanvasLayoutCategory(canvas, "Auctionite")
    Settings.RegisterAddOnCategory(self.SettingsCategory)
end

function Nite:HookSettingsPanel()
    if self.SettingsPanelHooked or not SettingsPanel then return end
    self.SettingsPanelHooked = true
    SettingsPanel:HookScript("OnShow", function() Nite:LoadConfig() end)
end

function Nite:LoadConfig()
    local loaded, state = self:LoadAddOnModule(self.ConfigAddOn)
    if not loaded then
        self:Error("Unable to load " .. self.ConfigAddOn .. ":", self:GetEnumKey(Enums.ModuleState, state))
    end
    return loaded
end

function Nite:OpenConfig()
    if not self:LoadConfig() or not self.SettingsCategory then return end
    Settings.OpenToCategory(self.SettingsCategory:GetID())
end

---------------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------------

function Nite:GetMainWindow()
    if self.MainWindow then return self.MainWindow end
    local window = self.Module.Widgets:Create("Window", UIParent, {
        name = "AuctioniteMainWindow", title = "Auctionite", width = 600, height = 420,
    })
    local pos = self:GetConfig().MainWindow
    window:ClearAllPoints()
    window:SetPoint(pos.Point, UIParent, pos.Point, pos.X, pos.Y)
    window:HookScript("OnShow", function() Nite:LoadConfig() end)
    window:HookScript("OnDragStop", function(frame)
        local point, _, _, x, y = frame:GetPoint(1)
        local saved = Nite:GetConfig().MainWindow
        saved.Point, saved.X, saved.Y = point, x, y
    end)
    self.MainWindow = window
    return window
end

function Nite:ToggleMainWindow()
    local window = self:GetMainWindow()
    window:SetShown(not window:IsShown())
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

function Nite:Initialize()
    self:InitializeSavedVariables()
    self:InitializeModules()
    self:ScanAddOnModules()
    self:RegisterAddOnTriggers()
    self:RegisterSettingsCategory()
    self:HookSettingsPanel()
    self:Fire("Initialized")
    self:LoadTriggeredAddOnModules()
end

function Nite:OnLogin()
    self.LoggedIn = true
    self:EnablePendingModules()
    if self:GetConfig().ShowLoginMessage then
        self:Print("v" .. self.Version, "loaded. Type /nite for commands.")
    end
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        local name = ...
        if name == addonName then
            Nite:Initialize()
        elseif Nite.DB then
            -- WARN: Blizzard_Settings_Shared (Settings, SettingsPanel) loads before addons on the clients checked;
            -- this only covers a client where it loads later.
            if name == "Blizzard_Settings_Shared" then
                Nite:RegisterSettingsCategory()
                Nite:HookSettingsPanel()
            end
            if Nite:IsAddOnModuleName(name) then Nite:AddOnModuleLoaded(name) end
            LoadAddOnsTriggeredBy(name)
        end
    elseif event == "PLAYER_LOGIN" then
        Nite:OnLogin()
    end
    Nite:Fire(event, ...)
end)
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")

---------------------------------------------------------------------------
-- Slash commands: /auctionite and /nite
---------------------------------------------------------------------------

local commands = {}

function Nite:RegisterCommand(name, handler, help, moduleName)
    commands[name:lower()] = { handler = handler, help = help or "", module = moduleName }
end

function Nite:RunCommand(name, arg)
    local command = commands[(name or ""):lower()]
    if command and (not command.module or self:IsModuleEnabled(command.module)) then
        safecall(command.handler, arg or "")
        return true
    end
    return false
end

local function PrintHelp()
    Nite:Print("v" .. Nite.Version .. " commands (/auctionite or /nite):")
    local names = {}
    for name, info in pairs(commands) do
        if not info.module or Nite:IsModuleEnabled(info.module) then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do Nite:Print("  " .. name .. " - " .. commands[name].help) end
end

local function ListModules()
    for _, module in ipairs(Nite.ModuleOrder) do
        local state = module.isEnabled and "|cff00ff00on|r" or "|cffff4040off|r"
        local kind = module.toggleable and "" or " (always on)"
        Nite:Print(("%s: %s%s %s"):format(module.name, state, kind, module.description))
    end
    Nite:ScanAddOnModules()
    for name, entry in pairs(Nite.AddOns) do
        if not entry.Loaded then
            Nite:Print(("addon %s: %s"):format(name, tostring(Nite:GetEnumKey(Enums.ModuleState, entry.State))))
        end
    end
end

local function ConfigBootstrap(arg)
    local before = commands.config
    -- WARN: AuctioniteConfig replaces the "config" command when it loads; the call is then forwarded once.
    if Nite:LoadConfig() and commands.config ~= before then
        Nite:RunCommand("config", arg)
    elseif commands.config == before then
        Nite:OpenConfig()
    end
end

Nite:RegisterCommand("help", PrintHelp, "list commands")
Nite:RegisterCommand("modules", ListModules, "list modules and addon modules with their state")
Nite:RegisterCommand("config", ConfigBootstrap, "open settings (loads AuctioniteConfig)")
Nite:RegisterCommand("show", function() Nite:ToggleMainWindow() end, "toggle the Auctionite window")
Nite:RegisterCommand("load", function(arg)
    local target
    Nite:ScanAddOnModules()
    for name in pairs(Nite.AddOns) do
        if name:lower() == arg:lower() then target = name end
    end
    if not target then return Nite:Print("unknown addon module '" .. arg .. "'") end
    if Nite.AddOns[target].State == Enums.ModuleState.Failed then
        Nite.AddOns[target].State = Nite:GetAddonState(target)
    end
    local ok, state = Nite:LoadAddOnModule(target)
    Nite:Print(target, ok and "loaded" or ("not loaded: " .. tostring(Nite:GetEnumKey(Enums.ModuleState, state))))
end, "load <addon> (loads a load-on-demand addon module now)")

for _, verb in ipairs({ "enable", "disable", "toggle" }) do
    Nite:RegisterCommand(verb, function(arg)
        local name = Nite.Module[arg] and arg
        if not name then
            for moduleName in pairs(Nite.Module) do
                if moduleName:lower() == arg:lower() then name = moduleName end
            end
        end
        if not name then return Nite:Print("unknown module '" .. arg .. "'") end
        local enable = (verb == "enable") or (verb == "toggle" and not Nite:IsModuleEnabled(name))
        local ok, reason
        if enable then ok, reason = Nite:EnableModule(name) else ok, reason = Nite:DisableModule(name) end
        Nite:Print(ok and (name .. (enable and " enabled" or " disabled")) or (name .. ": " .. reason))
    end, verb .. " <module>")
end

SLASH_AUCTIONITE1 = "/auctionite"
SLASH_AUCTIONITE2 = "/nite"
SlashCmdList.AUCTIONITE = function(msg)
    local name, arg = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    if not Nite:RunCommand(name, arg) then PrintHelp() end
end
