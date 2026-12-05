local addonName = ...
local nite = Auctionite

local Module = nite:RegisterModule(addonName, { description = "Players cut off from Sync" })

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

local function PlayerRealm()
   local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
   return (realm:gsub("[%s%-]", ""))
end

-- WARN: checked in game on Retail and TBC Anniversary: the ignore list keeps a player of the own realm by short name
-- and IsIgnored("Name-OwnRealm") is false; a player of a connected realm is kept and matched as Name-Realm.
-- Names reach Auctionite as Name-Realm, so the short name is tried on the own realm.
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

-- ScanData, once AuctioniteAuctions has loaded; the scan data is not readable before.
function Players:ScanData()
   local auctions = nite.Module.Auctions
   return auctions and auctions.ScanData and auctions.ScanData.db and auctions.ScanData or nil
end

-- Blocked scanners with stored points: { [name] = points }, total points, number of scanners.
function Players:FindBlockedData()
   local found, total, count = {}, 0, 0
   local scanData = self:ScanData()
   if not scanData then return found, total, count end
   for scanner, points in pairs(scanData:GetScannerPoints()) do
      if self:IsBlocked(scanner) then
         found[scanner] = points
         total, count = total + points, count + 1
      end
   end
   return found, total, count
end

local function Signature(found)
   local names = {}
   for name in pairs(found) do names[#names + 1] = name end
   table.sort(names)
   return table.concat(names, "~")
end

-- WARN: blocking is meant to cut off future contact, not to judge past data, so nothing is purged unless the
-- setting is on and the player says yes. A "no" holds until the next login or until the blocked players with
-- stored data change.
function Players:CheckPurge()
   if not self.isEnabled or not self.config.PurgeBlockedData then return end
   local found, total, count = self:FindBlockedData()
   if total == 0 then return end
   local signature = Signature(found)
   if signature == self.declined then return end
   self.declined = signature
   StaticPopup_Show(POPUP, total, count, found)
end

function Players:Purge(found)
   local scanData = self:ScanData()
   if not scanData then return 0 end
   local removed, count = 0, 0
   for scanner in pairs(found) do
      removed = removed + scanData:DropScanner(scanner)
      count = count + 1
   end
   self.declined = nil
   nite:Print(("Blocklist: purged %d price points from %d players."):format(removed, count))
   return removed
end

StaticPopupDialogs[POPUP] = {
   text = "Auctionite: purge %s price points from %s ignored or blocked players? This cannot be undone.",
   button1 = YES,
   button2 = NO,
   OnAccept = function(_, found) Players:Purge(found) end,
   timeout = 0,
   whileDead = true,
   hideOnEscape = true,
   preferredIndex = 3,
}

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
      .. "not asked for, stored or passed on. Data already stored is kept unless you purge it.")
   local purge = CreateFrame("CheckButton", "AuctioniteBlocklistPurgeCheck", frame, "UICheckButtonTemplate")
   purge:SetSize(26, 26)
   purge:SetPoint("TOPLEFT", about, "BOTTOMLEFT", -4, -16)
   purge.Text:SetText("Purge Data sourced from Ignored/Blocked Players")
   purge:SetScript("OnClick", function(button)
      Players:SetConfig("PurgeBlockedData", button:GetChecked() and true or false)
   end)
   frame:SetScript("OnShow", function() purge:SetChecked(Players.config.PurgeBlockedData) end)
   Players.page = frame
   Players.category = Settings.RegisterCanvasLayoutSubcategory(nite.SettingsCategory, frame, "Blocklist")
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function Players:IGNORELIST_UPDATE()
   self:CheckPurge()
end

function Players:OnModuleLoaded(name)
   if name == "Auctions" then self:CheckPurge() end
end

function Players:OnInitialize()
   CreateSettingsPage()
end

-- Turning the component on, or ticking the box, asks at once, even after an earlier "no".
function Players:OnEnable()
   self:RegisterEvent("IGNORELIST_UPDATE", self.IGNORELIST_UPDATE)
   self:RegisterMessage("ModuleLoaded", self.OnModuleLoaded)
   self.declined = nil
   self:CheckPurge()
end

function Players:ApplyConfig()
   self.declined = nil
   self:CheckPurge()
end
