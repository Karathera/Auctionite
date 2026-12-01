local Nite = Auctionite
local Enums = Nite.Enums

local ConfigModule = Nite:NewModule("Config", {
    description = "Settings panel and /nite config option commands",
})

local LogLevelLabels = {
    [Enums.LogLevel.Debug]   = "Debug",
    [Enums.LogLevel.Info]    = "Info",
    [Enums.LogLevel.Warning] = "Warning",
    [Enums.LogLevel.Error]   = "Error",
    [Enums.LogLevel.None]    = "None",
}

local LoadPolicyLabels = {
    [Enums.ModuleLoadPolicy.Manual]             = "Manually",
    [Enums.ModuleLoadPolicy.OnLogin]            = "On login",
    [Enums.ModuleLoadPolicy.OnAuctionHouseShow] = "When the Auction House opens",
}

ConfigModule.EnumOptions = {
    [Nite.Name] = { LogLevel = "LogLevel", ModuleLoadPolicy = "ModuleLoadPolicy" },
}

function ConfigModule:RegisterEnumOption(group, path, enumName)
    self.EnumOptions[group] = self.EnumOptions[group] or {}
    self.EnumOptions[group][path] = enumName
end

local function SetCoreOption(key, value)
    Nite:GetConfig()[key] = value
    Nite:Fire("ConfigChanged", Nite.Name, key, value)
end

---------------------------------------------------------------------------
-- Settings panel (layout in Frames/ConfigPanel.xml)
---------------------------------------------------------------------------

local function SetupEnumDropdown(dropdown, enum, labels, key)
    dropdown:SetupMenu(function(_, rootDescription)
        local values = {}
        for _, value in pairs(enum) do values[#values + 1] = value end
        table.sort(values)
        for _, value in ipairs(values) do
            rootDescription:CreateRadio(
                labels[value] or Nite:GetEnumKey(enum, value),
                function(v) return Nite:GetConfig()[key] == v end,
                function(v) SetCoreOption(key, v) end,
                value
            )
        end
    end)
end

function ConfigModule:CreatePanel()
    local panel = CreateFrame("Frame", nil, Nite.SettingsCanvas, "AuctioniteConfigPanelTemplate")
    panel:SetAllPoints()

    panel.Title:SetText("Auctionite")
    panel.Version:SetText("v" .. Nite.Version)
    panel.LogLevelLabel:SetText("Log level")
    panel.LoadPolicyLabel:SetText("Load modules")

    panel.ShowLoginMessage.Text:SetText("Show login message")
    panel.ShowLoginMessage:SetScript("OnClick", function(button)
        SetCoreOption("ShowLoginMessage", button:GetChecked() and true or false)
    end)

    SetupEnumDropdown(panel.LogLevelDropdown, Enums.LogLevel, LogLevelLabels, "LogLevel")
    SetupEnumDropdown(panel.LoadPolicyDropdown, Enums.ModuleLoadPolicy, LoadPolicyLabels, "ModuleLoadPolicy")

    panel.ResetButton:SetText("Reset to defaults")
    panel.ResetButton:SetScript("OnClick", function()
        Nite:ResetConfig()
        ConfigModule:Refresh()
    end)

    panel:SetScript("OnShow", function() ConfigModule:Refresh() end)
    self.Panel = panel
    return panel
end

function ConfigModule:Refresh()
    local panel = self.Panel
    if not panel then return end
    panel.ShowLoginMessage:SetChecked(Nite:GetConfig().ShowLoginMessage)
    panel.LogLevelDropdown:GenerateMenu()
    panel.LoadPolicyDropdown:GenerateMenu()
end

function ConfigModule:Open()
    Nite:OpenConfig()
end

---------------------------------------------------------------------------
-- /nite config
---------------------------------------------------------------------------

local function FindGroup(name)
    for group, value in pairs(Nite.Config) do
        if type(value) == "table" and group:lower() == name:lower() then return group end
    end
end

-- WARN: paths only reach existing keys; new keys are never created from the command line.
local function Resolve(group, path)
    local parent, key = Nite.Config[group], nil
    for part in path:gmatch("[^%.]+") do
        if key then
            if type(parent[key]) ~= "table" then return nil end
            parent = parent[key]
        end
        key = nil
        for existing in pairs(parent) do
            if type(existing) == "string" and existing:lower() == part:lower() then key = existing end
        end
        if not key then return nil end
    end
    return parent, key
end

local function FormatValue(group, path, value)
    local enumName = ConfigModule.EnumOptions[group] and ConfigModule.EnumOptions[group][path]
    local enum = enumName and Enums[enumName]
    if enum then return (Nite:GetEnumKey(enum, value) or "?") .. " (" .. tostring(value) .. ")" end
    return tostring(value)
end

local function PrintGroup(group, tbl, prefix)
    local keys = {}
    for key in pairs(tbl) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
        local path = prefix and (prefix .. "." .. key) or tostring(key)
        if type(tbl[key]) == "table" then
            PrintGroup(group, tbl[key], path)
        else
            Nite:Print("  " .. path .. " = " .. FormatValue(group, path, tbl[key]))
        end
    end
end

local function ParseValue(group, path, current, text)
    local enumName = ConfigModule.EnumOptions[group] and ConfigModule.EnumOptions[group][path]
    local enum = enumName and Enums[enumName]
    if enum then
        for key, value in pairs(enum) do
            if key:lower() == text:lower() then return value end
        end
        local n = tonumber(text)
        if n and Nite:IsEnumValue(enum, n) then return n end
        return nil
    end
    local kind = type(current)
    if kind == "boolean" then
        text = text:lower()
        if text == "true" or text == "on" or text == "1" then return true end
        if text == "false" or text == "off" or text == "0" then return false end
    elseif kind == "number" then
        return tonumber(text)
    elseif kind == "string" then
        return text
    end
end

local function ConfigCommand(arg)
    local first, rest = (arg or ""):match("^(%S*)%s*(.-)$")
    if first == "" then return Nite:OpenConfig() end

    if first:lower() == "list" then
        local groups = {}
        for group, value in pairs(Nite.Config) do
            if type(value) == "table" then groups[#groups + 1] = group end
        end
        table.sort(groups)
        return Nite:Print("config groups: " .. table.concat(groups, ", "))
    end

    if first:lower() == "reset" then
        local group = rest ~= "" and FindGroup(rest) or Nite.Name
        if not group or not Nite:ResetConfig(group) then return Nite:Print("unknown config group '" .. rest .. "'") end
        ConfigModule:Refresh()
        return Nite:Print(group .. " settings reset")
    end

    local group = FindGroup(first)
    if not group then return Nite:Print("unknown config group '" .. first .. "' (try /nite config list)") end

    local path, valueText = rest:match("^(%S*)%s*(.-)$")
    if path == "" then
        Nite:Print(group .. ":")
        return PrintGroup(group, Nite.Config[group])
    end

    local parent, key = Resolve(group, path)
    if not parent or type(parent[key]) == "table" then
        return Nite:Print("unknown option '" .. path .. "' in " .. group)
    end
    local canonical = path:gsub("[^%.]+$", key)
    if valueText == "" then
        return Nite:Print(group .. " " .. canonical .. " = " .. FormatValue(group, canonical, parent[key]))
    end

    local value = ParseValue(group, canonical, parent[key], valueText)
    if value == nil then return Nite:Print("invalid value '" .. valueText .. "' for " .. canonical) end
    local module = Nite.Module[group]
    -- WARN: a module's Enabled flag must go through Enable/DisableModule so OnEnable/OnDisable run.
    if canonical == "Enabled" and module and module.toggleable then
        local ok, reason
        if value then ok, reason = Nite:EnableModule(group) else ok, reason = Nite:DisableModule(group) end
        if not ok then return Nite:Print(group .. ": " .. tostring(reason)) end
    else
        parent[key] = value
    end
    Nite:Fire("ConfigChanged", group, canonical, value)
    ConfigModule:Refresh()
    Nite:Print(group .. " " .. canonical .. " = " .. FormatValue(group, canonical, value))
end

function ConfigModule:OnInitialize()
    self:CreatePanel()
    self:Refresh()
    Nite:RegisterCommand("config",
        ConfigCommand, "config [list | reset [group] | <group> [option [value]]] (no argument opens settings)")
end
