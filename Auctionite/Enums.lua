--[[
    Auctionite - Enums.lua

    Lua-styled enums (in the style of Blizzard's global `Enum` table).
    Use these wherever a plain boolean can't express the state.

    Access via `Nite.Enum.<Name>.<Key>` (or `Auctionite.Enum...` from modules).
    Reverse lookups (value -> key) are done with `Nite:GetEnumKey(enum, value)`.
]]

local _, Nite = ...

Nite.Enum = Nite.Enum or {}

--- Logging verbosity. Messages below the configured level are suppressed.
Nite.Enum.LogLevel = {
    Debug   = 1,
    Info    = 2,
    Warning = 3,
    Error   = 4,
    None    = 5,
}

--- Lifecycle state of an addon / Auctionite Module.
Nite.Enum.ModuleState = {
    Missing      = 0, -- No addon with that name exists.
    Disabled     = 1, -- Installed but disabled for this character.
    Loaded       = 2, -- Loaded and running.
    Unloaded     = 3, -- Enabled but not loaded: failed dependency, or pending /reload.
    LoadOnDemand = 4, -- Enabled, load-on-demand, and not loaded yet.
    Loading      = 5, -- LoadAddOn in progress (tracked by the core).
    Failed       = 6, -- LoadAddOn was attempted and failed (tracked by the core).
}

--- When load-on-demand Auctionite Modules are loaded automatically.
Nite.Enum.ModuleLoadPolicy = {
    Manual             = 0, -- Only when explicitly requested.
    OnLogin            = 1, -- At PLAYER_LOGIN.
    OnAuctionHouseShow = 2, -- The first time the auction house opens.
}

--- Returns the key name for an enum value, or nil if not found.
---@param enum table
---@param value any
---@return string|nil
function Nite:GetEnumKey(enum, value)
    for key, v in pairs(enum) do
        if v == value then
            return key
        end
    end
    return nil
end

--- Returns true if `value` is a member of `enum`.
---@param enum table
---@param value any
---@return boolean
function Nite:IsEnumValue(enum, value)
    return self:GetEnumKey(enum, value) ~= nil
end
