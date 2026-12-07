---@class Auctionite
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

---@param key string
---@param value any
local function SetCoreOption(key, value)
   nite:SetConfig(nite.Name .. "." .. key, value)
end

---------------------------------------------------------------------------
-- Settings page: "Auctionite" in Blizzard's Settings window
---------------------------------------------------------------------------

local MaxFrameTimeChoices = {
   { 0, "Auto (4 ms at 140 FPS and up, 6 ms below)" },
   { 2, "2 ms" }, { 3, "3 ms" }, { 4, "4 ms" }, { 5, "5 ms" }, { 6, "6 ms" }, { 8, "8 ms" },
}

---@param dropdown table a dropdown button
---@param choices { [1]: any, [2]: string }[] value and label, in menu order
---@param key string the core setting
local function SetupChoiceDropdown(dropdown, choices, key)
   dropdown:SetupMenu(function(_, rootDescription)
      for _, choice in ipairs(choices) do
         rootDescription:CreateRadio(
            choice[2],
            function(v) return nite:GetConfig()[key] == v end,
            function(v) SetCoreOption(key, v) end,
            choice[1]
         )
      end
   end)
end

---@param dropdown table a dropdown button
---@param enum table<string, integer>
---@param labels table<integer, string>
---@param key string the core setting
local function SetupEnumDropdown(dropdown, enum, labels, key)
   local values, choices = {}, {}
   for _, value in pairs(enum) do values[#values + 1] = value end
   table.sort(values)
   for _, value in ipairs(values) do
      choices[#choices + 1] = { value, labels[value] or nite:GetEnumKey(enum, value) }
   end
   SetupChoiceDropdown(dropdown, choices, key)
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
   frame.MaxFrameTimeLabel:SetText("Max frame time")
   frame.ShowLoginMessage.Text:SetText("Show login message")
   frame.ShowLoginMessage:SetScript("OnClick", function(button)
      SetCoreOption("ShowLoginMessage", button:GetChecked() and true or false)
   end)
   SetupEnumDropdown(frame.LogLevelDropdown, Enums.LogLevel, LogLevelLabels, "LogLevel")
   SetupEnumDropdown(frame.LoadPolicyDropdown, Enums.ModuleLoadPolicy, LoadPolicyLabels, "ModuleLoadPolicy")
   SetupChoiceDropdown(frame.MaxFrameTimeDropdown, MaxFrameTimeChoices, "MaxFrameTime")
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
   frame.MaxFrameTimeDropdown:GenerateMenu()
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

---@param path string
---@param enumName string a key of nite.Enums
function nite:RegisterEnumOption(path, enumName)
   self.EnumOptions[path] = enumName
end

-- path -> { min, max }: whole numbers only, checked like enum values.
nite.RangeOptions = {
   [nite.Name .. ".MaxFrameTime"] = { 0, 16 },
}

---@param path string? a canonical path
---@param value any
---@return boolean # false when the path has a range and value is not a whole number in it
local function InRange(path, value)
   local range = path and nite.RangeOptions[path]
   return not range or (type(value) == "number" and value % 1 == 0 and value >= range[1] and value <= range[2])
end

-- WARN: paths only reach existing keys; new keys are never created. The root "version" key belongs to the
-- migrations and is never reachable. Code passes exact paths; only typed paths (/nite config) ignore case.
---@param path string
---@param ignoreCase boolean?
---@return table? # the table holding the key, nil when the path is unknown
---@return string? # the key
---@return string? # the path as stored
local function Resolve(path, ignoreCase)
   local parent, key, canonical = nite.Config, nil, {}
   for part in path:gmatch("[^%.]+") do
      if key == "version" and parent == nite.Config then return nil end
      if key then
         if type(parent[key]) ~= "table" then return nil end
         parent = parent[key]
      end
      key = nil
      if not ignoreCase then
         if parent[part] ~= nil then key = part end
      else
         for existing in pairs(parent) do
            if type(existing) == "string" and existing:lower() == part:lower() then key = existing end
         end
      end
      if not key then return nil end
      canonical[#canonical + 1] = key
   end
   if parent == nite.Config and key == "version" then return nil end
   return parent, key, table.concat(canonical, ".")
end

-- WARN: <Module>.<Component>.Enabled is handled before Resolve: the key is missing until the component was
-- toggled once (a component off by default has none), and it must go through the toggle so OnEnable and
-- OnDisable run.
---@param path string
---@param ignoreCase boolean?
---@return Auctionite.Component? # the toggleable component of a <Module>.<Component>.Enabled path
local function EnabledComponent(path, ignoreCase)
   local name = path:match("^([^%.]+%.[^%.]+)%.[Ee][Nn][Aa][Bb][Ll][Ee][Dd]$")
   if not name or (not ignoreCase and path:sub(-8) ~= ".Enabled") then return nil end
   local component = ignoreCase and nite:FindComponent(name) or nite:GetComponent(name)
   return component and component.toggleable and component or nil
end

---@param path string
---@return table<string, integer>?
local function EnumFor(path)
   local name = nite.EnumOptions[path]
   return name and Enums[name]
end

---@param path string
---@param value any
---@return string
local function FormatValue(path, value)
   local enum = EnumFor(path)
   if enum then return (nite:GetEnumKey(enum, value) or "?") .. " (" .. tostring(value) .. ")" end
   return tostring(value)
end

---@param tbl table
---@param prefix string?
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

---@param path string
---@param current any the current value, for its type
---@param text string
---@return any # nil when text is no valid value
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
      local n = tonumber(text)
      if InRange(path, n) then return n end
   elseif kind == "string" then
      return text
   end
end

-- WARN: the one way to change a setting, so ConfigChanged and ApplyConfig always run. A path must exist
-- (defaults create every key) and a value must keep the key's type, so a typo or a wrong type asserts.
-- Returns ok, reason (a toggle can fail on a missing dependency).
---@param path string
---@param value any
---@return boolean
---@return string? # why a toggle failed
function nite:SetConfig(path, value)
   local component = EnabledComponent(path, false)
   if component then
      self:Assert(type(value) == "boolean", "SetConfig", "%s expects a boolean", path)
      -- WARN: a skipped component has no config table; EnableComponent returns why.
      local old = component.config and component.config.Enabled
      local ok, reason
      if value then
         ok, reason = self:EnableComponent(component)
      else
         ok, reason = self:DisableComponent(component)
      end
      if ok and old ~= value then self:SendMessage("ConfigChanged", path, value, old) end
      return ok, reason
   end
   local parent, key, canonical = Resolve(path, false)
   self:Assert(parent, "SetConfig", "unknown config path '%s'", path)
   local old = parent[key]
   self:Assert(type(old) ~= "table", "SetConfig", "%s is a table; set one of its keys", canonical)
   self:Assert(type(value) == type(old), "SetConfig", "%s expects a %s", canonical, type(old))
   local enum = EnumFor(canonical)
   self:Assert(not enum or self:IsEnumValue(enum, value), "SetConfig", "%s expects an enum value", canonical)
   local range = self.RangeOptions[canonical]
   self:Assert(InRange(canonical, value), "SetConfig", "%s expects a whole number from %s to %s", canonical,
      range and range[1], range and range[2])
   if old == value then return true end
   parent[key] = value
   local owner = self:GetComponent(canonical:match("^([^%.]+%.[^%.]+)%.") or "")
   if owner then self:ApplyComponentConfig(owner) end
   self:SendMessage("ConfigChanged", canonical, value, old)
   return true
end

---@param arg string?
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

   local path, current
   local component = EnabledComponent(first, true)
   if component then
      path, current = component.fullName .. ".Enabled", component.isEnabled
   else
      local parent, key
      parent, key, path = Resolve(first, true)
      if not parent then return self:Print("unknown option '" .. first .. "' (try /nite config list)") end
      current = parent[key]
   end
   if type(current) == "table" then
      self:Print(path .. ":")
      return PrintTree(current, path)
   end
   if rest == "" then return self:Print(path .. " = " .. FormatValue(path, current)) end

   local value = ParseValue(path, current, rest)
   if value == nil then return self:Print("invalid value '" .. rest .. "' for " .. path) end
   local ok, reason = self:SetConfig(path, value)
   if not ok then return self:Print(path .. ": " .. tostring(reason)) end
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
