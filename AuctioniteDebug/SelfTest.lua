local _, ns = ...
local nite = Auctionite
local Debug = nite.Module.Debug
local Facts = ns.ClientFacts

---@class Auctionite.SelfTest : Auctionite.Component
---@field results table[]? the last run: { group, name, ok, detail }; ok is nil for a skipped check
---@field report string? the last run as text
---@field window Frame?
local SelfTest = Debug:NewComponent("SelfTest", {
   toggleable = true,
   enabledByDefault = false,
   description = "/nite selftest checks the client against what the test mock assumes",
})

local DAY = 86400
local HASHES = {
   { "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
   { "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
}

---@return string # the GameClient key, as the facts name clients
local function ClientKey()
   return nite:GetEnumKey(nite.Enums.GameClient, nite.API.Client) or tostring(nite.API.Client)
end

---@param path string dotted; API. reads Auctionite.API
---@return any
local function Resolve(path)
   local value, rest = _G, path
   if path:sub(1, 4) == "API." then value, rest = nite.API, path:sub(5) end
   for part in rest:gmatch("[^%.]+") do
      if type(value) ~= "table" then return nil end
      value = value[part]
   end
   return value
end

---@param value any
---@param expected string a type name, or several joined by |
---@return boolean
local function IsType(value, expected)
   return ("|" .. expected .. "|"):find("|" .. type(value) .. "|", 1, true) ~= nil
end

---@param fact table
---@param client string the GameClient key
---@return boolean # the fact holds on this client
local function OnClient(fact, client)
   if not fact.clients then return true end
   for _, key in ipairs(fact.clients) do
      if key == client then return true end
   end
   return false
end

---@param fact table
---@return string? # why the check cannot run now
local function SkipReason(fact)
   local info = fact.module and nite.Available[fact.module]
   if fact.module and not (info and info.Loaded) then return "module " .. fact.module .. " not loaded" end
end

---@param fact table { path, type }
---@return boolean, string?
local function CheckGlobal(fact)
   local value = Resolve(fact[1])
   if IsType(value, fact[2]) then return true end
   return false, "is " .. type(value) .. ", expected " .. fact[2]
end

---@param fact table { path, value }
---@return boolean, string?
local function CheckValue(fact)
   local value = Resolve(fact[1])
   if value == fact[2] then return true end
   return false, "is " .. tostring(value) .. ", expected " .. tostring(fact[2])
end

---@param fact table { path, args, returns }
---@return boolean, string?
local function CheckCall(fact)
   local fn = Resolve(fact[1])
   if type(fn) ~= "function" then return false, "is " .. type(fn) .. ", expected function" end
   local returns = { pcall(fn, unpack(fact[2])) }
   if not returns[1] then return false, "error: " .. tostring(returns[2]) end
   for i, expected in ipairs(fact[3]) do
      local value = returns[i + 1]
      if not IsType(value, expected) then
         return false, "return " .. i .. " is " .. type(value) .. ", expected " .. expected
      end
   end
   return true
end

-- WARN: the frame made from the template stays for the session; WoW cannot delete frames. It is hidden.
-- Child keys are read with rawget: a frame's metatable answers for its methods, not for its children.
---@param fact table { name, frameType, keys }
---@return boolean, string?
local function CheckTemplate(fact)
   local ok, frame = pcall(CreateFrame, fact[2], nil, UIParent, fact[1])
   if not ok then return false, "CreateFrame error: " .. tostring(frame) end
   frame:Hide()
   local missing = {}
   for _, key in ipairs(fact[3]) do
      local value = frame
      for part in key:gmatch("[^%.]+") do value = type(value) == "table" and rawget(value, part) or nil end
      if value == nil then missing[#missing + 1] = key end
   end
   if #missing == 0 then return true end
   return false, "no " .. table.concat(missing, ", ")
end

---@param fact table { event }
---@return boolean, string?
function SelfTest:CheckEvent(fact)
   self.eventFrame = self.eventFrame or CreateFrame("Frame")
   local frame = self.eventFrame
   local ok, err = pcall(frame.RegisterEvent, frame, fact[1])
   if not ok then return false, "RegisterEvent error: " .. tostring(err) end
   frame:UnregisterEvent(fact[1])
   return true
end

-- WARN: a copy of the series is packed, so saved scan data is never touched.
---@return boolean, string?
local function CheckPacking()
   local ScanData = nite.Module.Auctions.ScanData
   local now = GetServerTime()
   local series = {}
   for f, field in ipairs(ScanData.PointFields) do
      series[field] = {}
      for i, age in ipairs({ 20, 10, 9, 1, 0 }) do
         series[field][i] = field == "Time" and now - age * DAY or f * 1000 + i
      end
   end
   series[ScanData.PointFields[2]][2] = 2 ^ 40
   local whole = ScanData.SliceSeries(series)
   if ScanData.SealSeries(series, now - 7 * DAY) ~= 3 then return false, "SealSeries did not seal 3 points" end
   ScanData.UnpackSeries(series)
   for _, field in ipairs(ScanData.PointFields) do
      for i = 1, #whole.Time do
         if series[field][i] ~= whole[field][i] then
            return false, field .. " " .. i .. " is " .. tostring(series[field][i]) .. " after unpacking"
         end
      end
   end
   return true
end

---@return boolean, string?
local function CheckHashing()
   local SHA256 = nite.Module.Sync.SHA256
   for _, vector in ipairs(HASHES) do
      local hex = SHA256.Hex(vector[1])
      if hex ~= vector[2] then return false, ("%q hashes to %s"):format(vector[1], hex) end
   end
   return true
end

local CHECKS = {
   { "Globals", CheckGlobal }, { "Values", CheckValue }, { "Calls", CheckCall }, { "Templates", CheckTemplate },
   { "Events", function(fact) return SelfTest:CheckEvent(fact) end },
}

---@return table[] # { group, name, ok, detail }; ok is nil for a skipped check
function SelfTest:Run()
   local client = ClientKey()
   local results = {}
   local function add(group, name, ok, detail) results[#results + 1] = { group, name, ok, detail } end
   for _, check in ipairs(CHECKS) do
      local group, fn = check[1], check[2]
      for _, fact in ipairs(Facts[group]) do
         if OnClient(fact, client) then
            local skip = SkipReason(fact)
            if skip then add(group, fact[1], nil, skip) else add(group, fact[1], fn(fact)) end
         end
      end
   end
   for _, check in ipairs({ { "Packing", "ScanData", "Auctions", CheckPacking },
                            { "Hashing", "SHA256", "Sync", CheckHashing } }) do
      local skip = SkipReason({ module = check[3] })
      if skip then add(check[1], check[2], nil, skip) else add(check[1], check[2], check[4]()) end
   end
   self.results = results
   return results
end

---@param result table
---@return string
local function ResultLine(result)
   local word = result[3] and "PASS" or (result[3] == false and "FAIL" or "SKIP")
   return word .. " " .. result[1] .. " " .. result[2] .. (result[4] and (": " .. result[4]) or "")
end

-- WARN: the saved copy reaches the file only at /reload or logout; the window gives the text at once.
function SelfTest:RunAndReport()
   local results = self:Run()
   local passed, failed, skipped, lines = 0, 0, 0, {}
   for _, result in ipairs(results) do
      if result[3] then passed = passed + 1 elseif result[3] == false then failed = failed + 1 else
         skipped = skipped + 1 end
      lines[#lines + 1] = ResultLine(result)
   end
   local client = ClientKey()
   local summary = ("self-test %s %s: %d passed, %d failed, %d skipped"):format(client, nite.Version, passed, failed,
      skipped)
   self:Print(summary)
   for _, result in ipairs(results) do
      if result[3] == false then self:Error(ResultLine(result)) end
   end
   Debug:GetDB().SelfTest = { Client = client, Version = nite.Version, Time = GetServerTime(), Passed = passed,
                              Failed = failed, Skipped = skipped, Results = lines }
   self.report = "Auctionite " .. summary .. " (" .. date("%Y-%m-%d %H:%M") .. ")\n" .. table.concat(lines, "\n")
   self:ShowReport()
end

---@return Frame
function SelfTest:BuildWindow()
   local frame = CreateFrame("Frame", "AuctioniteSelfTest", UIParent, "BasicFrameTemplateWithInset")
   frame:SetSize(640, 420)
   frame:SetPoint("CENTER")
   frame:SetFrameStrata("DIALOG")
   frame:SetMovable(true)
   frame:EnableMouse(true)
   frame:RegisterForDrag("LeftButton")
   frame:SetScript("OnDragStart", frame.StartMoving)
   frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
   local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
   title:SetPoint("TOP", 0, -5)
   title:SetText("Auctionite self-test")
   local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
   hint:SetPoint("BOTTOMLEFT", 12, 10)
   hint:SetText("Click the text, then Ctrl+A and Ctrl+C (Cmd on a Mac) to copy it for a bug report")
   local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
   scroll:SetPoint("TOPLEFT", 12, -30)
   scroll:SetPoint("BOTTOMRIGHT", -32, 30)
   local box = CreateFrame("EditBox", nil, scroll)
   box:SetMultiLine(true)
   box:SetAutoFocus(false)
   box:SetFontObject(ChatFontNormal)
   box:SetWidth(590)
   box:SetScript("OnEscapePressed", box.ClearFocus)
   -- WARN: typing would change the report; the text is put back on any edit, so it stays a copy of the run.
   box:SetScript("OnTextChanged", function(edit, userInput)
      if userInput then edit:SetText(self.report or "") end
   end)
   scroll:SetScrollChild(box)
   frame.Text = box
   table.insert(UISpecialFrames, "AuctioniteSelfTest")
   return frame
end

function SelfTest:ShowReport()
   self.window = self.window or self:OwnFrame(self:BuildWindow())
   self.window.Text:SetText(self.report or "")
   self.window:Show()
end

-- WARN: hidden here, before the core releases the window, so enabling again does not show an old report.
function SelfTest:OnDisable()
   if self.window then self.window:Hide() end
end

nite:RegisterCommand("selftest", function() SelfTest:RunAndReport() end,
   "check the client against the test mock; prints, saves and shows the results", SelfTest)
