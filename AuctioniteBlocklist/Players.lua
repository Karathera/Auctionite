local addonName = ...
local nite = Auctionite

local Module = nite:RegisterModule(addonName, { description = "Players cut off from Sync" })

---@class Auctionite.Players : Auctionite.Component
---@field asking boolean? the purge question is open
---@field page Frame? the settings page
---@field check CheckButton? the purge check box on the settings page
---@field category table? the settings category
local Players = Module:NewComponent("Players", {
   toggleable = true,
   description = "Cuts off Sync with players on the ignore list",
   defaults = {
      PurgeBlockedData = false,
   },
})

local POPUP = "AUCTIONITE_PURGE_BLOCKED"

-- WARN: C_FriendList exists on every supported client; the global is a fallback for older ones. A client with
-- neither blocks no one.
local IsIgnored = (C_FriendList and C_FriendList.IsIgnored) or _G.IsIgnored

---@return string # the own realm without spaces and hyphens
local function PlayerRealm()
   local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
   return (realm:gsub("[%s%-]", ""))
end

-- WARN: checked in game on Retail and TBC Anniversary: the ignore list keeps a player of the own realm by short name
-- and IsIgnored("Name-OwnRealm") is false; a player of a connected realm is kept and matched as Name-Realm.
-- Names reach Auctionite as Name-Realm, so the short name is tried on the own realm.
---@param name any a player name, Name-Realm
---@return boolean
function Players:IsBlocked(name)
   if not IsIgnored or type(name) ~= "string" then return false end
   local ok, ignored = pcall(IsIgnored, name)
   if ok and ignored then return true end
   local short, realm = name:match("^(.-)%-(.*)$")
   if short and realm == PlayerRealm() then
      ok, ignored = pcall(IsIgnored, short)
      return ok and ignored == true
   end
   return false
end

---------------------------------------------------------------------------
-- Purging stored data
---------------------------------------------------------------------------

--- ScanData, once AuctioniteAuctions has loaded; the scan data is not readable before.
---@return Auctionite.ScanData?
function Players:ScanData()
   local auctions = nite.Module.Auctions
   return auctions and auctions.ScanData and auctions.ScanData.db and auctions.ScanData or nil
end

--- Blocked scanners with stored points: { [name] = points }.
---@return table<string, integer>
function Players:FindBlockedData()
   local found = {}
   local scanData = self:ScanData()
   if not scanData then return found end
   for scanner, points in pairs(scanData:GetScannerPoints()) do
      if self:IsBlocked(scanner) then found[scanner] = points end
   end
   return found
end

--- Deletes the stored points of every blocked scanner.
---@return integer # the points removed
function Players:PurgeBlocked()
   local scanData = self:ScanData()
   local found = self:FindBlockedData()
   if not next(found) then return 0 end
   local removed, count = 0, 0
   for scanner in pairs(found) do
      removed = removed + scanData:DropScanner(scanner)
      count = count + 1
   end
   nite:Print(("Blocklist: deleted %d price points from %d ignored or blocked players."):format(removed, count))
   return removed
end

-- While the setting is on and confirmed, data from players blocked later goes too, without asking again.
function Players:AutoPurge()
   if self.isEnabled and self.config.PurgeBlockedData and not self.asking then self:PurgeBlocked() end
end

local PURGE_PATH = "Blocklist.Players.PurgeBlockedData"

-- WARN: blocking is meant to cut off future contact, not to judge past data, so turning the setting on asks
-- first, and anything but a yes turns it off again.
StaticPopupDialogs[POPUP] = {
   text = "Auctionite: delete all scan data from ignored and blocked players?\n\nThis removes the prices, "
      .. "quantities and auction counts from their scans in every auction house, and the same for players you "
      .. "block later while this setting is on. Your own scans are kept.\n\nThis cannot be undone.",
   button1 = YES,
   button2 = NO,
   OnAccept = function()
      Players.asking = nil
      Players:PurgeBlocked()
   end,
   -- WARN: the client calls OnCancel for No, for Escape, and when it has no free popup to show.
   OnCancel = function()
      Players.asking = nil
      nite:SetConfig(PURGE_PATH, false)
   end,
   timeout = 0,
   whileDead = true,
   hideOnEscape = true,
   preferredIndex = 3,
}

-- WARN: registered on the core, not the component, so ticking the box asks even while the component is off.
nite:RegisterMessage("ConfigChanged", function(path, value)
   if path ~= PURGE_PATH then return end
   if Players.check then Players.check:SetChecked(value) end
   if value then
      Players.asking = true
      StaticPopup_Show(POPUP)
   elseif Players.asking then
      Players.asking = nil
      StaticPopup_Hide(POPUP)
   end
end)

-- WARN: a reload or logout with the question open would save the setting on without a yes.
nite:RegisterEvent("PLAYER_LOGOUT", function()
   if Players.asking then nite:SetConfig(PURGE_PATH, false) end
end)

---------------------------------------------------------------------------
-- Settings page
---------------------------------------------------------------------------

-- WARN: a Settings category cannot be removed, so the page is made once, at initialize, and stays while the
-- component is off. The core's category exists only on clients with the Settings API; without it the setting is
-- reached through /nite config.
local function CreateSettingsPage()
   if not nite.SettingsCategory then return end
   local frame = CreateFrame("Frame", "AuctioniteBlocklistSettingsPage")
   local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
   title:SetPoint("TOPLEFT", 16, -16)
   title:SetText("Blocklist")
   local about = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
   about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
   about:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
   about:SetJustifyH("LEFT")
   about:SetText("Players on your ignore list are cut off from Sync: their messages are dropped, and their scans are "
      .. "not asked for, stored or passed on. Data already stored is kept unless you delete it.")
   local purge = CreateFrame("CheckButton", "AuctioniteBlocklistPurgeCheck", frame, "UICheckButtonTemplate")
   purge:SetSize(26, 26)
   purge:SetPoint("TOPLEFT", about, "BOTTOMLEFT", -4, -16)
   purge.Text:SetText("Purge Data sourced from Ignored/Blocked Players")
   purge:SetScript("OnClick", function(button)
      Players:SetConfig("PurgeBlockedData", button:GetChecked() and true or false)
   end)
   frame:SetScript("OnShow", function() purge:SetChecked(Players.config.PurgeBlockedData) end)
   Players.page, Players.check = frame, purge
   Players.category = Settings.RegisterCanvasLayoutSubcategory(nite.SettingsCategory, frame, "Blocklist")
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function Players:IGNORELIST_UPDATE()
   self:AutoPurge()
end

---@param name string the module name
function Players:OnModuleLoaded(name)
   if name == "Auctions" then self:AutoPurge() end
end

function Players:OnInitialize()
   CreateSettingsPage()
end

function Players:OnEnable()
   self:RegisterEvent("IGNORELIST_UPDATE", self.IGNORELIST_UPDATE)
   self:RegisterMessage("ModuleLoaded", self.OnModuleLoaded)
   self:AutoPurge()
end
