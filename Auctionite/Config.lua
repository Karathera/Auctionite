local nite = Auctionite
local Enums = nite.Enums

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

local function SetCoreOption(key, value)
    nite:GetConfig()[key] = value
    nite:SendMessage("ConfigChanged", nite.Name .. "." .. key, value)
end

---------------------------------------------------------------------------
-- Settings page: "Auctionite" in Blizzard's Settings window
---------------------------------------------------------------------------

local function SetupEnumDropdown(dropdown, enum, labels, key)
    dropdown:SetupMenu(function(_, rootDescription)
        local values = {}
        for _, value in pairs(enum) do values[#values + 1] = value end
        table.sort(values)
        for _, value in ipairs(values) do
            rootDescription:CreateRadio(
                labels[value] or nite:GetEnumKey(enum, value),
                function(v) return nite:GetConfig()[key] == v end,
                function(v) SetCoreOption(key, v) end,
                value
            )
        end
    end)
end

-- WARN: runs on the core's Initialized event; clients without the Settings API get no page,
-- and /nite config still works there.
function nite:CreateSettingsPage()
    if self.SettingsPage or not Settings then return end
    local frame = CreateFrame("Frame", "AuctioniteSettingsPage", nil, "AuctioniteConfigPanelTemplate")
    frame.Title:SetText("Auctionite")
    frame.Version:SetText("v" .. self.Version)
    frame.LogLevelLabel:SetText("Log level")
    frame.LoadPolicyLabel:SetText("Load modules")
    frame.ShowLoginMessage.Text:SetText("Show login message")
    frame.ShowLoginMessage:SetScript("OnClick", function(button)
        SetCoreOption("ShowLoginMessage", button:GetChecked() and true or false)
    end)
    SetupEnumDropdown(frame.LogLevelDropdown, Enums.LogLevel, LogLevelLabels, "LogLevel")
    SetupEnumDropdown(frame.LoadPolicyDropdown, Enums.ModuleLoadPolicy, LoadPolicyLabels, "ModuleLoadPolicy")
    frame.ResetButton:SetText("Reset to defaults")
    frame.ResetButton:SetScript("OnClick", function()
        nite:ResetConfig()
        nite:RefreshSettingsPage()
    end)
    frame:SetScript("OnShow", function() nite:RefreshSettingsPage() end)

    self.SettingsPage = frame
    self.SettingsCategory = Settings.RegisterCanvasLayoutCategory(frame, "Auctionite")
    Settings.RegisterAddOnCategory(self.SettingsCategory)
end

function nite:RefreshSettingsPage()
    local frame = self.SettingsPage
    if not frame then return end
    frame.ShowLoginMessage:SetChecked(self:GetConfig().ShowLoginMessage)
    frame.LogLevelDropdown:GenerateMenu()
    frame.LoadPolicyDropdown:GenerateMenu()
end

function nite:OpenSettings()
    if not self.SettingsCategory then
        return self:Print("this client has no Settings window page; use /nite config <path> [value]")
    end
    Settings.OpenToCategory(self.SettingsCategory:GetID())
end

nite:RegisterMessage("Initialized", function() nite:CreateSettingsPage() end)

---------------------------------------------------------------------------
-- /nite config over AuctioniteCFG
---------------------------------------------------------------------------

nite.EnumOptions = {
    [nite.Name .. ".LogLevel"]         = "LogLevel",
    [nite.Name .. ".ModuleLoadPolicy"] = "ModuleLoadPolicy",
}

function nite:RegisterEnumOption(path, enumName)
    self.EnumOptions[path] = enumName
end

-- WARN: paths only reach existing keys; new keys are never created from the command line. The root
-- "version" key belongs to the migrations and is never reachable.
local function Resolve(path)
    local parent, key, canonical = nite.Config, nil, {}
    for part in path:gmatch("[^%.]+") do
        if key == "version" and parent == nite.Config then return nil end
        if key then
            if type(parent[key]) ~= "table" then return nil end
            parent = parent[key]
        end
        key = nil
        for existing in pairs(parent) do
            if type(existing) == "string" and existing:lower() == part:lower() then key = existing end
        end
        if not key then return nil end
        canonical[#canonical + 1] = key
    end
    if parent == nite.Config and key == "version" then return nil end
    return parent, key, table.concat(canonical, ".")
end

local function EnumFor(path)
    local name = nite.EnumOptions[path]
    return name and Enums[name]
end

local function FormatValue(path, value)
    local enum = EnumFor(path)
    if enum then return (nite:GetEnumKey(enum, value) or "?") .. " (" .. tostring(value) .. ")" end
    return tostring(value)
end

local function PrintTree(tbl, prefix)
    local keys = {}
    for key in pairs(tbl) do
        if key ~= "version" then keys[#keys + 1] = key end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
        local path = prefix and (prefix .. "." .. key) or tostring(key)
        if type(tbl[key]) == "table" then
            PrintTree(tbl[key], path)
        else
            nite:Print("  " .. path .. " = " .. FormatValue(path, tbl[key]))
        end
    end
end

local function ParseValue(path, current, text)
    local enum = EnumFor(path)
    if enum then
        for key, value in pairs(enum) do
            if key:lower() == text:lower() then return value end
        end
        local n = tonumber(text)
        if n and nite:IsEnumValue(enum, n) then return n end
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

-- WARN: a component's Enabled flag must go through Enable/DisableComponent so OnEnable/OnDisable run.
local function SetValue(parent, key, path, value)
    local moduleName, componentName = path:match("^([^%.]+)%.([^%.]+)%.Enabled$")
    local component = moduleName and nite:GetComponent(moduleName .. "." .. componentName)
    if component and component.toggleable then
        if value then return nite:EnableComponent(component) end
        return nite:DisableComponent(component)
    end
    parent[key] = value
    component = moduleName == nil and nite:GetComponent((path:match("^([^%.]+%.[^%.]+)%.") or ""))
    if component then nite:ApplyComponentConfig(component) end
    return true
end

function nite:RunConfigCommand(arg)
    local first, rest = (arg or ""):match("^(%S*)%s*(.-)$")
    if first == "" then return self:OpenSettings() end

    if first:lower() == "list" then
        self:Print("AuctioniteCFG:")
        return PrintTree(self.Config)
    end

    if first:lower() == "reset" then
        local moduleName, componentName = rest:match("^([^%.%s]*)%.?(%S*)$")
        if moduleName == "" then moduleName = nil end
        if componentName == "" then componentName = nil end
        if not self:ResetConfig(moduleName, componentName) then return self:Print("unknown '" .. rest .. "'") end
        self:RefreshSettingsPage()
        return self:Print((rest ~= "" and rest or self.Name) .. " reset")
    end

    local parent, key, path = Resolve(first)
    if not parent then return self:Print("unknown option '" .. first .. "' (try /nite config list)") end
    if type(parent[key]) == "table" then
        self:Print(path .. ":")
        return PrintTree(parent[key], path)
    end
    if rest == "" then return self:Print(path .. " = " .. FormatValue(path, parent[key])) end

    local value = ParseValue(path, parent[key], rest)
    if value == nil then return self:Print("invalid value '" .. rest .. "' for " .. path) end
    local ok, reason = SetValue(parent, key, path, value)
    if not ok then return self:Print(path .. ": " .. tostring(reason)) end
    self:SendMessage("ConfigChanged", path, value)
    self:RefreshSettingsPage()
    self:Print(path .. " = " .. FormatValue(path, value))
end

nite:RegisterMessage("ConfigChanged", function(path)
    if path == nite.Name .. ".ModuleLoadPolicy" then
        nite:Print("module load policy changes take effect after /reload")
    end
end)

nite:RegisterCommand("config", function(arg) nite:RunConfigCommand(arg) end,
    "config [list | reset [Module[.Component]] | <path> [value]] (no argument opens settings)")
