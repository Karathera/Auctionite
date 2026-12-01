--[[
    Auctionite - Core.lua

    Main file of the Auctionite core addon.

    Globals:
      Auctionite   - The addon namespace (aliased locally as `Nite`).
      AuctioniteDB - SavedVariable. `Auctionite.Config` references `AuctioniteDB.Config`.

    Auctionite Modules are any addons whose name starts with "Auctionite"
    other than this core addon. They access the core through the
    `Auctionite` global and register themselves with `Auctionite:NewModule()`.
]]

local addonName, Nite = ...

-- Expose the addon namespace as the `Auctionite` global.
_G.Auctionite = Nite

local NiteEnum = Nite.Enum

----------------------------------------------------------------------
-- AddOn API, independent of client version
----------------------------------------------------------------------

-- Resolve each API once. C_AddOns exists on newer clients; older ones expose globals.
local A = C_AddOns or _G
local GetAddOnMetadata = A.GetAddOnMetadata
local GetNumAddOns     = A.GetNumAddOns
local GetAddOnInfo     = A.GetAddOnInfo
local IsLoaded         = A.IsAddOnLoaded
local IsLoD            = A.IsAddOnLoadOnDemand
local EnableState      = A.GetAddOnEnableState
local LoadAddOn        = A.LoadAddOn
-- DoesAddOnExist is new-only. Old clients return a nil name from GetAddOnInfo for a missing addon.
local Exists = (C_AddOns and C_AddOns.DoesAddOnExist)
    or function(name) return (GetAddOnInfo(name)) ~= nil end

local function IsDisabled(name)
    local char = UnitName("player")
    -- Argument order differs: C_AddOns = (name, character), legacy global = (character, name).
    local state
    if C_AddOns then
        state = EnableState(name, char)
    else
        state = EnableState(char, name)
    end
    return state == 0 -- 0 = disabled, 1/2 = enabled (some/all characters)
end

----------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------

Nite.Name          = addonName
Nite.Version       = GetAddOnMetadata(addonName, "Version") or "dev"
Nite.ModulePrefix  = "Auctionite"
Nite.ConfigModule  = "AuctioniteConfig"

local DB_VERSION = 1
local CHAT_PREFIX = "|cff33ccffAuctionite|r: "

----------------------------------------------------------------------
-- Defaults
----------------------------------------------------------------------

Nite.Defaults = {
    Config = {
        ShowLoginMessage = true,
        LogLevel         = NiteEnum.LogLevel.Info,
        ModuleLoadPolicy = NiteEnum.ModuleLoadPolicy.OnAuctionHouseShow,
        MainFrame = {
            Point = "CENTER",
            X     = 0,
            Y     = 0,
        },
    },
    Modules  = {}, -- Per-module saved config, keyed by module name.
    ScanData = {}, -- Auction scan results, see "Scan data" below.
}

-- Until the SavedVariables are loaded, Config holds a copy of the defaults.
-- InitializeDB() replaces it with a reference to AuctioniteDB.Config.
Nite.Config  = CopyTable(Nite.Defaults.Config)
Nite.Modules = {} -- [moduleName] = module entry (see ScanModules)

----------------------------------------------------------------------
-- Utilities
----------------------------------------------------------------------

--- Recursively fills missing keys in `target` from `defaults`.
local function ApplyDefaults(target, defaults)
    for key, value in pairs(defaults) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then
                target[key] = {}
            end
            ApplyDefaults(target[key], value)
        elseif target[key] == nil then
            target[key] = value
        end
    end
    return target
end
Nite.ApplyDefaults = ApplyDefaults

function Nite:Print(...)
    print(CHAT_PREFIX .. strjoin(" ", tostringall(...)))
end

--- Logs a message if `level` (a Nite.Enum.LogLevel) meets the configured threshold.
function Nite:Log(level, ...)
    if level < (self.Config.LogLevel or NiteEnum.LogLevel.Info) then
        return
    end
    local label = self:GetEnumKey(NiteEnum.LogLevel, level) or "?"
    self:Print("[" .. label .. "]", ...)
end

function Nite:Debug(...) self:Log(NiteEnum.LogLevel.Debug, ...) end
function Nite:Warn(...)  self:Log(NiteEnum.LogLevel.Warning, ...) end
function Nite:Error(...) self:Log(NiteEnum.LogLevel.Error, ...) end

----------------------------------------------------------------------
-- SavedVariables
----------------------------------------------------------------------

--- Initializes AuctioniteDB and binds Nite.Config to AuctioniteDB.Config.
--- Safe to call multiple times.
function Nite:InitializeDB()
    if self.DB then
        return self.DB
    end

    if type(AuctioniteDB) ~= "table" then
        AuctioniteDB = {}
    end

    local db = AuctioniteDB
    ApplyDefaults(db, self.Defaults)
    self:MigrateDB(db)
    db.Version = DB_VERSION

    self.DB = db
    self.Config = db.Config -- Same table: writes to Nite.Config persist.
    return db
end

--- Upgrades older AuctioniteDB layouts. Add steps as DB_VERSION increases.
function Nite:MigrateDB(db)
    local version = db.Version or DB_VERSION
    if version < DB_VERSION then
        self:Debug("Migrating AuctioniteDB from version", version, "to", DB_VERSION)
    end
end

--- Resets AuctioniteDB.Config to defaults, keeping the same table reference.
function Nite:ResetConfig()
    local config = self:InitializeDB().Config
    wipe(config)
    ApplyDefaults(config, self.Defaults.Config)
    self:Fire("CONFIG_RESET")
end

----------------------------------------------------------------------
-- Scan data (AuctioniteDB.ScanData)
----------------------------------------------------------------------
--[[
    AuctioniteDB.ScanData[realmKey][itemKey] = {
        Time     = <server time (seconds) the price was observed>,
        Price    = <lowest buyout, in copper>,
        Quantity = <quantity available>,
    }

    realmKey: see Nite:GetRealmKey(). itemKey: string matching "^[%w:%-]+$",
    e.g. "12345" or an item string without the "item:" prefix.

    Entries are last-writer-wins registers: an entry is only replaced by a
    newer observation (see Nite.IsNewerScanEntry), so data from any source
    (a scan, AuctioniteSync) can be merged in any order and still agree.

    Writers call Nite:MergeScanEntry() per item and then fire
    "SCAN_DATA_UPDATED" (realmKey, changedCount, source) once per batch.
]]

local function NormalizeRealm(name)
    return (name and name:gsub("[%s%-]", "")) or ""
end

--- Returns the key for the current connected-realm group: the alphabetically
--- first realm name of the group, so every character sharing an auction house
--- uses the same key.
function Nite:GetRealmKey()
    local key = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName() or GetRealmName())
    if GetAutoCompleteRealms then
        for _, realm in ipairs(GetAutoCompleteRealms() or {}) do
            realm = NormalizeRealm(realm)
            if realm ~= "" and realm < key then
                key = realm
            end
        end
    end
    return key
end

--- Returns AuctioniteDB.ScanData[realmKey] (created if needed) and the realm key.
function Nite:GetScanData(realmKey)
    local db = self:InitializeDB()
    realmKey = realmKey or self:GetRealmKey()
    db.ScanData[realmKey] = db.ScanData[realmKey] or {}
    return db.ScanData[realmKey], realmKey
end

--- Last-writer-wins rule. Ties on Time are broken by Price, then Quantity,
--- so every peer picks the same winner.
function Nite.IsNewerScanEntry(current, time, price, quantity)
    if not current then return true end
    if time ~= current.Time then return time > current.Time end
    if price ~= current.Price then return price > current.Price end
    return quantity > current.Quantity
end

--- Stores an observation if it is newer than the current one.
---@return boolean changed
---@return table|nil previous A copy of the replaced entry, if any.
function Nite:MergeScanEntry(realmKey, itemKey, time, price, quantity)
    local data = self:GetScanData(realmKey)
    local current = data[itemKey]
    if not Nite.IsNewerScanEntry(current, time, price, quantity) then
        return false
    end
    local previous
    if current then
        previous = { Time = current.Time, Price = current.Price, Quantity = current.Quantity }
        current.Time, current.Price, current.Quantity = time, price, quantity
    else
        data[itemKey] = { Time = time, Price = price, Quantity = quantity }
    end
    return true, previous
end

----------------------------------------------------------------------
-- Internal callbacks (lightweight message bus for core <-> modules)
----------------------------------------------------------------------

local callbacks = {}

function Nite:RegisterCallback(message, owner, func)
    callbacks[message] = callbacks[message] or {}
    callbacks[message][owner] = func or owner[message]
end

function Nite:UnregisterCallback(message, owner)
    if callbacks[message] then
        callbacks[message][owner] = nil
    end
end

function Nite:Fire(message, ...)
    local handlers = callbacks[message]
    if not handlers then return end
    for owner, func in pairs(handlers) do
        securecallfunction(func, owner, message, ...)
    end
end

----------------------------------------------------------------------
-- Game events
----------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local eventHandlers = {}

function Nite:RegisterEvent(event, handler)
    eventHandlers[event] = handler or self[event]
    eventFrame:RegisterEvent(event)
end

function Nite:UnregisterEvent(event)
    eventHandlers[event] = nil
    eventFrame:UnregisterEvent(event)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local handler = eventHandlers[event]
    if handler then
        handler(Nite, event, ...)
    end
end)

----------------------------------------------------------------------
-- Auctionite Modules
----------------------------------------------------------------------

--- Returns true if `name` is an Auctionite Module (not the core addon).
function Nite:IsModuleName(name)
    return type(name) == "string"
        and name ~= addonName
        and name:sub(1, #self.ModulePrefix) == self.ModulePrefix
end

local function GetOrCreateEntry(name)
    local entry = Nite.Modules[name]
    if not entry then
        entry = { Name = name, State = NiteEnum.ModuleState.Missing }
        Nite.Modules[name] = entry
    end
    return entry
end

--- Computes the current Nite.Enum.ModuleState for an addon name.
--- Works for any addon, not only Auctionite Modules.
---@param name string
---@return number state Nite.Enum.ModuleState
function Nite:GetAddonState(name)
    if not Exists(name) then return NiteEnum.ModuleState.Missing end
    -- Check loaded first, because IsAddOnLoaded is false for both disabled and unloaded LoD addons.
    -- Take only the first return value (newer clients add a second).
    if (IsLoaded(name)) then return NiteEnum.ModuleState.Loaded end
    -- Disabled must be checked before LoD, so a disabled LoD addon isn't reported as loadable.
    if IsDisabled(name) then return NiteEnum.ModuleState.Disabled end
    if IsLoD(name) then return NiteEnum.ModuleState.LoadOnDemand end
    -- Enabled but not loaded: failed dependency, or pending /reload.
    return NiteEnum.ModuleState.Unloaded
end

--- Loads `name` only if it is an enabled, not-yet-loaded load-on-demand addon.
---@param name string
---@return boolean loaded
function Nite:LoadIfPossible(name)
    if self:GetAddonState(name) ~= NiteEnum.ModuleState.LoadOnDemand then return false end
    -- Return values differ slightly across clients, so test only the first one.
    return (LoadAddOn(name)) and true or false
end

--- Like GetAddonState, but reports Loading/Failed while tracked by the core.
function Nite:GetModuleState(name)
    local entry = self.Modules[name]
    if entry and (entry.State == NiteEnum.ModuleState.Loading
               or entry.State == NiteEnum.ModuleState.Failed) then
        return entry.State
    end
    return self:GetAddonState(name)
end

--- Discovers all installed Auctionite Modules and refreshes their state.
function Nite:ScanModules()
    for index = 1, GetNumAddOns() do
        local name, title, notes = GetAddOnInfo(index)
        if self:IsModuleName(name) then
            local entry = GetOrCreateEntry(name)
            entry.Title        = title
            entry.Notes        = notes
            entry.LoadOnDemand = IsLoD(name) and true or false
            entry.State        = self:GetModuleState(name)
        end
    end
    return self.Modules
end

--- Called by a module's main file to register itself with the core.
--- Lifecycle hooks the module may define:
---   module:OnInitialize()  - after the module's ADDON_LOADED
---   module:OnEnable()      - at PLAYER_LOGIN, or immediately if loaded later
---@param name string The module's addon folder name.
---@param module table|nil Optional existing table to use as the module.
---@return table module
function Nite:NewModule(name, module)
    assert(self:IsModuleName(name), "Auctionite: invalid module name '" .. tostring(name) .. "'")

    local entry = GetOrCreateEntry(name)
    assert(not entry.Object, "Auctionite: module '" .. name .. "' is already registered")

    module = module or {}
    module.Name = name
    module.Core = self
    entry.Object = module
    return module
end

--- Returns the registered module table, or nil.
function Nite:GetModule(name)
    local entry = self.Modules[name]
    return entry and entry.Object
end

--- Returns (and initializes) AuctioniteDB.Modules[name], merged with `defaults`.
function Nite:GetModuleConfig(name, defaults)
    local db = self:InitializeDB()
    db.Modules[name] = db.Modules[name] or {}
    if defaults then
        ApplyDefaults(db.Modules[name], defaults)
    end
    return db.Modules[name]
end

--- Loads an Auctionite Module.
---@return boolean loaded
---@return number state Nite.Enum.ModuleState
function Nite:LoadModule(name)
    if not self:IsModuleName(name) then
        return false, NiteEnum.ModuleState.Missing
    end

    local entry = GetOrCreateEntry(name)
    entry.State = self:GetModuleState(name)

    if entry.State == NiteEnum.ModuleState.Loaded then
        return true, entry.State
    elseif entry.State ~= NiteEnum.ModuleState.LoadOnDemand then
        return false, entry.State
    end

    entry.State = NiteEnum.ModuleState.Loading
    local loaded = self:LoadIfPossible(name)
    entry.State = loaded and NiteEnum.ModuleState.Loaded or NiteEnum.ModuleState.Failed
    if not loaded then
        self:Error("Failed to load", name)
    end
    return loaded, entry.State
end

--- Loads every installed, load-on-demand module that isn't loaded yet.
function Nite:LoadAllModules()
    self:ScanModules()
    for name, entry in pairs(self.Modules) do
        if entry.LoadOnDemand
            and name ~= self.ConfigModule
            and entry.State == NiteEnum.ModuleState.LoadOnDemand then
            self:LoadModule(name)
        end
    end
end

local function InitializeModule(entry)
    local module = entry.Object
    if not module or entry.Initialized then return end
    entry.Initialized = true
    if module.OnInitialize then
        securecallfunction(module.OnInitialize, module)
    end
end

local function EnableModule(entry)
    local module = entry.Object
    if not module or entry.Enabled then return end
    entry.Enabled = true
    if module.OnEnable then
        securecallfunction(module.OnEnable, module)
    end
    Nite:Fire("MODULE_ENABLED", entry.Name, module)
end

----------------------------------------------------------------------
-- Settings (AuctioniteConfig, load on demand)
----------------------------------------------------------------------

-- The core owns the Settings category so "Auctionite" is always listed in the
-- Settings window. AuctioniteConfig builds its panel inside this canvas when
-- it loads, which happens when the Settings window or the Auctionite window opens.

--- Registers the (initially empty) Auctionite canvas in the Settings window.
function Nite:RegisterSettingsCategory()
    if self.SettingsCategory or not Settings then return end

    local canvas = CreateFrame("Frame")
    canvas:SetScript("OnShow", function() Nite:LoadConfig() end) -- fallback
    self.SettingsCanvas = canvas
    self.SettingsCategory = Settings.RegisterCanvasLayoutCategory(canvas, "Auctionite")
    Settings.RegisterAddOnCategory(self.SettingsCategory)
end

--- Loads AuctioniteConfig when the Blizzard Settings window opens.
function Nite:HookSettingsPanel()
    if self.SettingsPanelHooked or not SettingsPanel then return end
    self.SettingsPanelHooked = true
    SettingsPanel:HookScript("OnShow", function() Nite:LoadConfig() end)
end

--- Loads the AuctioniteConfig module if needed.
---@return boolean loaded
function Nite:LoadConfig()
    local loaded, state = self:LoadModule(self.ConfigModule)
    if not loaded then
        self:Error("Unable to load settings:", self:GetEnumKey(NiteEnum.ModuleState, state))
    end
    return loaded
end

--- Opens the Settings window on the Auctionite category.
function Nite:OpenConfig()
    if not self:LoadConfig() or not self.SettingsCategory then return end
    Settings.OpenToCategory(self.SettingsCategory:GetID())
end

----------------------------------------------------------------------
-- Main frame (layout lives in Frames/MainFrame.xml)
----------------------------------------------------------------------

function Nite:GetMainFrame()
    if self.MainFrame then
        return self.MainFrame
    end

    local frame = CreateFrame("Frame", nil, UIParent, "AuctioniteMainFrameTemplate")
    frame.Title:SetText("Auctionite")

    local pos = self.Config.MainFrame
    frame:ClearAllPoints()
    frame:SetPoint(pos.Point, UIParent, pos.Point, pos.X, pos.Y)

    frame:SetScript("OnShow", function() Nite:LoadConfig() end)
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        local point, _, _, x, y = f:GetPoint(1)
        local saved = Nite.Config.MainFrame
        saved.Point, saved.X, saved.Y = point, x, y
    end)

    self.MainFrame = frame
    return frame
end

function Nite:ToggleMainFrame()
    local frame = self:GetMainFrame()
    frame:SetShown(not frame:IsShown())
end

----------------------------------------------------------------------
-- Event handlers
----------------------------------------------------------------------

function Nite:ADDON_LOADED(_, loadedName)
    if loadedName == addonName then
        self:InitializeDB()
        self:ScanModules()
        self:RegisterSettingsCategory()
        self:HookSettingsPanel()
        self:Fire("CORE_LOADED")
        return
    end

    -- In case the Blizzard Settings UI loads after the core.
    if loadedName == "Blizzard_Settings" then
        self:RegisterSettingsCategory()
        self:HookSettingsPanel()
        return
    end

    if self:IsModuleName(loadedName) then
        local entry = GetOrCreateEntry(loadedName)
        entry.State = NiteEnum.ModuleState.Loaded
        InitializeModule(entry)
        if IsLoggedIn() then
            EnableModule(entry)
        end
        self:Fire("MODULE_LOADED", loadedName, entry.Object)
    end
end

function Nite:PLAYER_LOGIN()
    for _, entry in pairs(self.Modules) do
        if entry.State == NiteEnum.ModuleState.Loaded then
            InitializeModule(entry)
            EnableModule(entry)
        end
    end

    local policy = self.Config.ModuleLoadPolicy
    if policy == NiteEnum.ModuleLoadPolicy.OnLogin then
        self:LoadAllModules()
    elseif policy == NiteEnum.ModuleLoadPolicy.OnAuctionHouseShow then
        self:RegisterEvent("AUCTION_HOUSE_SHOW")
    end

    if self.Config.ShowLoginMessage then
        self:Print("v" .. self.Version, "loaded. Type /nite for settings.")
    end
end

function Nite:AUCTION_HOUSE_SHOW()
    self:UnregisterEvent("AUCTION_HOUSE_SHOW")
    self:LoadAllModules()
end

Nite:RegisterEvent("ADDON_LOADED")
Nite:RegisterEvent("PLAYER_LOGIN")

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------

local function PrintModules()
    Nite:ScanModules()
    local any = false
    for name, entry in pairs(Nite.Modules) do
        any = true
        Nite:Print(" -", name, "(" .. (Nite:GetEnumKey(NiteEnum.ModuleState, entry.State) or "?") .. ")")
    end
    if not any then
        Nite:Print("No Auctionite Modules installed.")
    end
end

local slashHelp = { "config", "show", "modules", "load <ModuleName>" }

local slashCommands = {
    [""]        = function() Nite:OpenConfig() end,
    ["config"]  = function() Nite:OpenConfig() end,
    ["options"] = function() Nite:OpenConfig() end, -- alias of config
    ["show"]    = function() Nite:ToggleMainFrame() end,
    ["modules"] = PrintModules,
    ["load"]    = function(arg)
        local loaded, state = Nite:LoadModule(arg)
        Nite:Print(arg, "->", Nite:GetEnumKey(NiteEnum.ModuleState, state))
    end,
    ["help"]    = function()
        Nite:Print("Commands: /nite [" .. table.concat(slashHelp, " | ") .. " | help]")
    end,
}

--- Adds a `/nite <command>` subcommand. `handler(arg)` receives the rest of the line.
---@param command string
---@param handler function
---@param usage string|nil Shown in /nite help, e.g. "sync [now]".
function Nite:RegisterSlashCommand(command, handler, usage)
    command = command:lower()
    assert(not slashCommands[command], "Auctionite: slash command '" .. command .. "' already exists")
    slashCommands[command] = handler
    slashHelp[#slashHelp + 1] = usage or command
end

SLASH_AUCTIONITE1 = "/auctionite"
SLASH_AUCTIONITE2 = "/nite"
SlashCmdList.AUCTIONITE = function(msg)
    local command, arg = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
    local handler = slashCommands[command:lower()] or slashCommands.help
    handler(arg)
end
