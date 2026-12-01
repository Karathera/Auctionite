--[[
    AuctioniteConfig - Config.lua

    Load-on-demand Auctionite Module providing the settings panel.
    The core loads it when the Settings window or the Auctionite window
    is shown (and via /nite). The panel fills the Settings canvas the core
    registered, so the category exists before this addon loads.
]]

local addonName = ...
local Nite = Auctionite
local NiteEnum = Nite.Enum

local ConfigModule = Nite:NewModule(addonName)

-- Display labels for enum values.
local LogLevelLabels = {
    [NiteEnum.LogLevel.Debug]   = "Debug",
    [NiteEnum.LogLevel.Info]    = "Info",
    [NiteEnum.LogLevel.Warning] = "Warning",
    [NiteEnum.LogLevel.Error]   = "Error",
    [NiteEnum.LogLevel.None]    = "None",
}

local LoadPolicyLabels = {
    [NiteEnum.ModuleLoadPolicy.Manual]             = "Manually",
    [NiteEnum.ModuleLoadPolicy.OnLogin]            = "On login",
    [NiteEnum.ModuleLoadPolicy.OnAuctionHouseShow] = "When the Auction House opens",
}

--- Builds a radio-style dropdown bound to an enum-valued Nite.Config key.
local function SetupEnumDropdown(dropdown, enum, labels, configKey)
    dropdown:SetupMenu(function(_, rootDescription)
        local values = {}
        for _, value in pairs(enum) do
            values[#values + 1] = value
        end
        table.sort(values)

        for _, value in ipairs(values) do
            rootDescription:CreateRadio(
                labels[value] or Nite:GetEnumKey(enum, value),
                function(v) return Nite.Config[configKey] == v end,
                function(v)
                    Nite.Config[configKey] = v
                    Nite:Fire("CONFIG_CHANGED", configKey, v)
                end,
                value
            )
        end
    end)
end

function ConfigModule:CreatePanel()
    -- Fill the Settings canvas the core registered (Nite.SettingsCanvas).
    local panel = CreateFrame("Frame", nil, Nite.SettingsCanvas, "AuctioniteConfigPanelTemplate")
    panel:SetAllPoints()

    panel.Title:SetText("Auctionite")
    panel.Version:SetText("v" .. Nite.Version)
    panel.LogLevelLabel:SetText("Log level")
    panel.LoadPolicyLabel:SetText("Load modules")

    panel.ShowLoginMessage.Text:SetText("Show login message")
    panel.ShowLoginMessage:SetScript("OnClick", function(button)
        Nite.Config.ShowLoginMessage = button:GetChecked()
        Nite:Fire("CONFIG_CHANGED", "ShowLoginMessage", Nite.Config.ShowLoginMessage)
    end)

    SetupEnumDropdown(panel.LogLevelDropdown, NiteEnum.LogLevel, LogLevelLabels, "LogLevel")
    SetupEnumDropdown(panel.LoadPolicyDropdown, NiteEnum.ModuleLoadPolicy, LoadPolicyLabels, "ModuleLoadPolicy")

    panel.ResetButton:SetText("Reset to defaults")
    panel.ResetButton:SetScript("OnClick", function()
        Nite:ResetConfig()
        ConfigModule:Refresh()
    end)

    panel:SetScript("OnShow", function() ConfigModule:Refresh() end)

    self.Panel = panel
    return panel
end

--- Syncs the widgets with the current Nite.Config (AuctioniteDB.Config).
function ConfigModule:Refresh()
    local panel = self.Panel
    if not panel then return end
    panel.ShowLoginMessage:SetChecked(Nite.Config.ShowLoginMessage)
    panel.LogLevelDropdown:GenerateMenu()
    panel.LoadPolicyDropdown:GenerateMenu()
end

function ConfigModule:Open()
    Nite:OpenConfig()
end

function ConfigModule:OnInitialize()
    self:CreatePanel()
    self:Refresh()
end
