local addonName, ns = ...
local nite = Auctionite
local P = ns.Protocol

local Enums = {
   SyncSendResult = {
      Sent      = 0,
      Throttled = 1,
      Failed    = 2,
   },
}
nite:AddEnums(Enums)

local min = math.min
local random = math.random

local Module = nite:RegisterModule(addonName, { description = "Peer-to-peer sync of scan data" })
-- INFO: public for the self-test in AuctioniteDebug, which checks it in game.
Module.SHA256 = ns.SHA256

---@class Auctionite.Exchange : Auctionite.Component
---@field houseKey string? the player's home house, set on enable
---@field playerName string?
---@field classes table? ParseClasses of the Classes setting
---@field stats { Sent: integer, Received: integer, Merged: integer, Rejected: integer }
---@field tokens number send budget, BURST at most
local Exchange = Module:NewComponent("Exchange", {
   deps = { "Auctions.ScanData" },
   toggleable = true,
   description = "Peer-to-peer sync of scan data with guild and group members",
   defaults = {
      Guild            = true,
      Group            = true,
      AnnounceInterval = 900,
      MaxQueue         = 2000,
      WindowDays       = 7,
      Classes          = "",
      MinItemLevel     = 0,
      MaxScansPerDay   = 8,
   },
})

local DAY              = 86400
local BURST            = 8
local PUMP_INTERVAL    = 0.25
local WANT_INTERVAL    = 30

---------------------------------------------------------------------------
-- Addon message API
---------------------------------------------------------------------------

-- WARN: C_ChatInfo exists since 8.0; older clients expose the same functions as globals.
local ChatInfo = C_ChatInfo or _G
local SendAddonMessage = ChatInfo.SendAddonMessage
local RegisterAddonMessagePrefix = ChatInfo.RegisterAddonMessagePrefix
local InChatMessagingLockdown = ChatInfo.InChatMessagingLockdown

-- WARN: return values differ by client: nothing (old), a boolean (8.x-10.x) or Enum.SendAddonMessageResult.
-- A plain false is most often a throttle, so it is retried; retries are capped.
---@param text string
---@param channel string
---@param target string?
---@return integer # Enums.SyncSendResult
local function Send(text, channel, target)
   local ok, result = pcall(SendAddonMessage, P.Prefix, text, channel, target)
   if not ok then return Enums.SyncSendResult.Failed end
   if result == nil or result == true then
      return Enums.SyncSendResult.Sent
   elseif result == false then
      return Enums.SyncSendResult.Throttled
   end
   local Result = Enum and Enum.SendAddonMessageResult
   if Result then
      if result == Result.Success then
         return Enums.SyncSendResult.Sent
      elseif result == Result.AddonMessageThrottle or result == Result.ChannelThrottle then
         return Enums.SyncSendResult.Throttled
      end
   end
   return Enums.SyncSendResult.Failed
end

local HOME = LE_PARTY_CATEGORY_HOME

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

-- heard:    scan key -> { Scanner, Time, Counts = { [class] = points }, Hashes = { [class] = hash } }, as announced
--           by the scanner itself; only these hashes let a scan in.
-- holders:  scan key -> { [peer] = { Channel, Counts = { [class] = points } } }
-- wants:    class key -> { Holder, Since }, asked and not yet answered
-- complete: class key -> points of the copy that passed its hash
-- incoming: class key -> { Points = { [itemKey] = point }, N, Count, Peers, Since }
-- requests: scan key -> { Scanner, Local, Time, Classes = { [class] = true }, Peers, Channel }, wants for us
-- workJobs: queue of { Label, Load, Each, Done, Items, Next, Timer, Frames }, worked through by WorkStep
-- workPaused: true while combat holds the work queue
-- hashingOwn: own hash key -> true while queued
-- verifying: class key -> points of the copy whose hash is being checked
Exchange.heard    = {}
Exchange.holders  = {}
Exchange.wants    = {}
Exchange.complete = {}
Exchange.incoming = {}
Exchange.requests = {}
Exchange.rejected = {}
Exchange.control  = {}
Exchange.data     = {}
Exchange.pending  = {}
Exchange.hashes   = {}
Exchange.workJobs   = {}
Exchange.hashingOwn = {}
Exchange.verifying  = {}
Exchange.blockedLogged = {}
Exchange.tokens   = BURST
Exchange.stats    = { Sent = 0, Received = 0, Merged = 0, Rejected = 0 }

---@return number # seconds, GetTime
local function Now()
   return GetTime()
end

---@return string
local function PlayerRealm()
   return (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName() or ""):gsub("[%s%-]", "")
end

-- WARN: senders on the player's own realm arrive without "-Realm"; compare full names only.
---@param name string?
---@return string? # Name-Realm
local function FullName(name)
   if name and not name:find("-", 1, true) then
      name = name .. "-" .. PlayerRealm()
   end
   return name
end

---@param scanner string
---@param time integer
---@return string
local function ScanKey(scanner, time)
   return scanner .. "~" .. time
end

-- Okabe-Ito shades: done, waiting or in progress, failed or refused; anything else prints white.
local STATUS_COLORS = {
   STORED = "009e73", SENT = "009e73", CHECKED = "009e73", HASHED = "009e73", RESTORED = "009e73",
   RESUMED = "009e73",
   HASHING = "f0e442", CHECKING = "f0e442", SENDING = "f0e442", RECEIVING = "f0e442", ASKED = "f0e442",
   PAUSED = "f0e442", SAVED = "f0e442",
   REJECTED = "d55e00", DROPPED = "d55e00", FAILED = "d55e00", GAVE_UP = "d55e00", BLOCKED = "d55e00",
   REFUSED = "d55e00",
}

-- WARN: debug lines are one per action, never one per message; one Forever scan is about 600 messages. Fields are
-- separated by ", ", so lists inside a field use spaces or "/".
--- Logs one sync event in debug mode: `<STATUS> progress, source, checksum - reason`; a missing field prints "-".
---@param status string upper case, colored by STATUS_COLORS
---@param progress string? done/total with a unit
---@param source string? what the event is about, and from or to whom
---@param hash string? the scan hash; its first 8 characters are shown
---@param reason string?
local function LogEvent(status, progress, source, hash, reason)
   Exchange:Debug(("|cff%s<%s>|r %s, %s, %s%s"):format(STATUS_COLORS[status] or "ffffff", status, progress or "-",
      source or "-", hash and hash:sub(1, 8) or "-", reason and (" - " .. reason) or ""))
end

---@param scanner string
---@param time integer
---@return string # for the debug log
local function ScanName(scanner, time)
   return scanner .. " " .. date("%m-%d %H:%M", time)
end

---@param scanner string
---@param time integer
---@param class integer
---@return string # for the debug log
local function ClassName(scanner, time, class)
   return ScanName(scanner, time) .. " class " .. class
end

---@param peers table<string, any>
---@return string # " from A/B", or "" for none
local function FromPeers(peers)
   local names = {}
   for name in pairs(peers) do names[#names + 1] = name end
   table.sort(names)
   return #names > 0 and (" from " .. table.concat(names, "/")) or ""
end

---@param scanKey string
---@param class integer
---@return string
local function ClassKey(scanKey, class)
   return scanKey .. "~" .. class
end

---@return Auctionite.ScanData
function Exchange:ScanData()
   return nite.Module.Auctions.ScanData
end

-- WARN: the window never reaches past RawDays: older points are thinned, so copies of one scan would differ.
---@return integer # server time of the oldest scan synced
function Exchange:WindowStart()
   local days = min(self.config.WindowDays, self:ScanData().config.RawDays)
   return GetServerTime() - days * DAY
end

-- INFO: the parts in Exchange/ load next and read these.
ns.Send, ns.InChatMessagingLockdown, ns.HOME = Send, InChatMessagingLockdown, HOME
ns.LogEvent, ns.Now, ns.ScanName, ns.ScanKey, ns.ClassKey = LogEvent, Now, ScanName, ScanKey, ClassKey
ns.FullName = FullName
ns.BURST, ns.DAY = BURST, DAY
ns.ClassName, ns.FromPeers = ClassName, FromPeers

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local EVENTS = { "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT" }

function Exchange:OnEnable()
   -- WARN: Sync exchanges the player's home house only, so peers of one faction share one data set; a
   -- neutral house visited later is scanned but not synced.
   self.houseKey = nite.Module.Auctions.AH:GetHomeHouseKey()
   self.playerName = FullName(UnitName("player"))
   self.groupSize = GetNumGroupMembers(HOME)
   self.classes = Exchange.ParseClasses(self.config.Classes)

   if not self.prefixRegistered then
      RegisterAddonMessagePrefix(P.Prefix)
      self.prefixRegistered = true
   end
   for _, event in ipairs(EVENTS) do
      self:RegisterEvent(event, self[event])
   end
   self:RegisterMessage("ScanDataUpdated", self.OnScanDataUpdated)

   self:NewTicker(PUMP_INTERVAL, self.Pump)
   self:NewTicker(WANT_INTERVAL, self.WantMissing)
   self.announceTicker = self:NewTicker(self.config.AnnounceInterval, self.Announce)
   -- WARN: random first delay so a guild logging in together does not announce at once.
   self:ScheduleAnnounce(15 + random() * 30)
   self:RestoreState()
end

function Exchange:ApplyConfig()
   self.classes = Exchange.ParseClasses(self.config.Classes)
   self.announceTicker:Cancel()
   self.announceTicker = self:NewTicker(self.config.AnnounceInterval, self.Announce)
end

-- WARN: an addon message prefix cannot be unregistered; a disabled module just ignores its messages.
function Exchange:OnDisable()
   self.announceTicker, self.announceTimer, self.wantTimer, self.collectTimer = nil, nil, nil, nil
   self.workTimer, self.workPaused = nil, nil
   for _, t in ipairs({ self.control, self.data, self.pending, self.wants, self.incoming, self.requests,
                        self.workJobs, self.hashingOwn, self.verifying }) do
      wipe(t)
   end
end

---------------------------------------------------------------------------
-- Work kept across a reload
---------------------------------------------------------------------------

local SAVE         = "AuctioniteSyncDB"
local KEEP_SECONDS = 900

---@param t table?
---@return integer
local function Count(t)
   local n = 0
   for _ in pairs(t or {}) do n = n + 1 end
   return n
end

---@param save table
---@return string progress
---@return string source
local function KeptSummary(save)
   return ("%d transfers"):format(#(save.Transfers or {})),
      ("%d scans heard %d asks %d requests %d own hashes"):format(Count(save.Heard), Count(save.Wants),
         Count(save.Requests), Count(save.Hashes))
end

-- WARN: SavedVariables are written on logout, reload and disconnect, not on a crash.
--- Saves the queues for the next session: heard scans and holders, asks with their ages, requests, queued
--- transfers and own hashes in the window. Half-received copies are not kept; they are asked for again.
function Exchange:PLAYER_LOGOUT()
   local now, from = Now(), self:WindowStart()
   local heard, holders, wants, transfers, hashes = {}, {}, {}, {}, {}
   for scanKey, scan in pairs(self.heard) do
      if scan.Time >= from then heard[scanKey] = scan end
   end
   for scanKey, peers in pairs(self.holders) do
      if tonumber(scanKey:match("~(%d+)$")) >= from then holders[scanKey] = peers end
   end
   for classKey, want in pairs(self.wants) do
      wants[classKey] = { Holder = want.Holder, Age = now - want.Since }
   end
   for i, job in ipairs(self.data) do
      transfers[i] = { Scanner = job.Scanner, Local = job.Local, Time = job.Time, Class = job.Class,
         Channel = job.Channel, Target = job.Target }
   end
   for key, hash in pairs(self.hashes) do
      if tonumber(key:match("^(%d+)~")) >= from then hashes[key] = hash end
   end
   local save = { Player = self.playerName, House = self.houseKey, Version = nite.Version, Saved = GetServerTime(),
      Heard = heard, Holders = holders, Wants = wants, Requests = self.requests, Transfers = transfers,
      Hashes = hashes }
   _G[SAVE] = save
   local progress, source = KeptSummary(save)
   LogEvent("SAVED", progress, source)
end

---@param save any
---@return string? # why the save does not fit, nil when it does
function Exchange:WhyNotRestored(save)
   if type(save) ~= "table" then return "not a table" end
   if type(save.Saved) ~= "number" then return "saved ?" end
   local age = GetServerTime() - save.Saved
   if age < 0 then return "saved in the future" end
   if age >= KEEP_SECONDS then return ("saved %d s ago"):format(age) end
   if save.Player ~= self.playerName then return "from " .. tostring(save.Player) end
   if save.House ~= self.houseKey then return "from house " .. tostring(save.House) end
   if save.Version ~= nite.Version then return "from version " .. tostring(save.Version) end
end

---@param ok any
local function Check(ok)
   if not ok then error("unreadable") end
end

---@param value any
---@return boolean
local function IsTable(value)
   return type(value) == "table"
end

-- WARN: raises an error on a malformed entry, so RestoreState drops a broken save whole.
---@param save table
---@param now number GetTime
---@param away integer seconds between the save and now
---@return table # Heard, Holders, Wants (with Since), Hashes, Transfers, Requests
local function ReadSave(save, now, away)
   local parts = { Heard = {}, Holders = {}, Wants = {}, Hashes = {}, Transfers = {}, Requests = {} }
   for key, scan in pairs(save.Heard or {}) do
      Check(IsTable(scan) and type(scan.Scanner) == "string" and type(scan.Time) == "number" and IsTable(scan.Counts)
         and IsTable(scan.Hashes))
      parts.Heard[key] = scan
   end
   for key, peers in pairs(save.Holders or {}) do
      Check(IsTable(peers))
      for _, holder in pairs(peers) do
         Check(IsTable(holder) and type(holder.Channel) == "string" and IsTable(holder.Counts))
      end
      parts.Holders[key] = peers
   end
   for key, want in pairs(save.Wants or {}) do
      Check(IsTable(want) and type(want.Holder) == "string" and type(want.Age) == "number")
      parts.Wants[key] = { Holder = want.Holder, Since = now - want.Age - away }
   end
   for key, hash in pairs(save.Hashes or {}) do
      Check(type(hash) == "string")
      parts.Hashes[key] = hash
   end
   for i, job in ipairs(save.Transfers or {}) do
      Check(IsTable(job) and type(job.Scanner) == "string" and type(job.Time) == "number"
         and type(job.Class) == "number" and type(job.Channel) == "string"
         and (job.Target == nil or type(job.Target) == "string"))
      parts.Transfers[i] = job
   end
   for key, request in pairs(save.Requests or {}) do
      Check(IsTable(request) and type(request.Scanner) == "string" and type(request.Time) == "number"
         and IsTable(request.Classes) and IsTable(request.Peers) and type(request.Channel) == "string")
      parts.Requests[key] = request
   end
   return parts
end

--- Takes back the work saved at the last logout when it is this player's, house's and version's and under 15
--- minutes old. The save is cleared either way.
function Exchange:RestoreState()
   local save = _G[SAVE]
   _G[SAVE] = nil
   if save == nil then return end
   local why = self:WhyNotRestored(save)
   if why then return LogEvent("DROPPED", nil, "saved work", nil, why) end
   local away = GetServerTime() - save.Saved
   local ok, parts = pcall(ReadSave, save, Now(), away)
   if not ok then return LogEvent("DROPPED", nil, "saved work", nil, "unreadable") end
   for _, name in ipairs({ "Heard", "Holders", "Wants", "Hashes", "Requests" }) do
      local live = self[name:lower()]
      for key, value in pairs(parts[name]) do live[key] = value end
   end
   local progress, source = KeptSummary(parts)
   LogEvent("RESTORED", progress, source, nil, ("saved %d s ago"):format(away))
   for _, job in ipairs(parts.Transfers) do
      self:EnqueueScan(job.Scanner, job.Local, job.Time, job.Class, job.Channel, job.Target)
   end
   if next(self.requests) then self:SendRequested() end
end

---------------------------------------------------------------------------
-- /nite sync
---------------------------------------------------------------------------

function Exchange:PrintStatus()
   if not self.isEnabled then return self:Print("off (/nite sync on)") end
   local scans, heard = #self:ScanData():GetScans(self.houseKey, self:WindowStart()), 0
   for _ in pairs(self.heard) do heard = heard + 1 end
   self:Print("on - house", self.houseKey or "?", "- scans held", scans, "- scans heard from scanners", heard)
   self:Print("queued", #self.control, "control,", #self.data, "scan transfers")
   self:Print("sent", self.stats.Sent, "messages - received", self.stats.Received, "points, stored",
      self.stats.Merged, "- rejected copies", self.stats.Rejected)
end

-- WARN: owned by the Sync module, not the Exchange component, so "/nite sync on" works while Exchange is off.
nite:RegisterCommand("sync", function(arg)
   arg = (arg or ""):lower()
   if arg == "now" then
      if not Exchange:Announce() then Exchange:Print("off, or not in a guild or group.") end
   elseif arg == "on" or arg == "off" then
      local ok, reason
      if arg == "on" then
         ok, reason = nite:EnableComponent(Exchange)
      else
         ok, reason = nite:DisableComponent(Exchange)
      end
      Exchange:Print(ok and arg or tostring(reason))
   else
      Exchange:PrintStatus()
   end
end, "sync [now | on | off]", Exchange.module)
