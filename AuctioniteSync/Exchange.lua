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

local SyncMessage = nite.Enums.SyncMessage
local floor, max, min = math.floor, math.max, math.min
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
local MAX_FUTURE_SKEW  = 300
local BURST, RATE      = 8, 1
local MAX_RETRIES      = 5
local PUMP_INTERVAL    = 0.25
local WANT_DELAY       = 5
local WANT_INTERVAL    = 30
local WANT_TIMEOUT     = 120
local COLLECT_DELAY    = 3
local INCOMING_TIMEOUT = 300
-- WARN: a scan may hold at most SCAN_POINTS_FACTOR times the item keys seen in the house, and never less than
-- MIN_SCAN_POINTS, so a first sync is not blocked. The floor is a guess, not measured on Retail.
local SCAN_POINTS_FACTOR = 1.5
local MIN_SCAN_POINTS    = 50000
-- WARN: SHA-256 over a 7,000-point scan took about 336 ms in one frame on Forever (in game, 2026-12-05), a freeze
-- the player feels. Hashing runs in a queue instead, about HASH_BUDGET_MS per frame and at most HASH_BATCH item keys,
-- so a frame stays short even when the clock shows no time passing.
local HASH_BUDGET_MS = 4
local HASH_BATCH     = 200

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
-- hashJobs: queue of { Label, ScanHash, Load, Done, Points, Next, Timer }, worked through by HashStep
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
Exchange.hashJobs   = {}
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

-- WARN: debug lines are one per action, never one per message; one Forever scan is about 600 messages.
---@param text string a format string
---@param ... any
local function Log(text, ...)
   Exchange:Debug(text:format(...))
end

---@param scanner string
---@param time integer
---@return string # for the debug log
local function ScanName(scanner, time)
   return scanner .. " " .. date("%m-%d %H:%M", time)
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

---------------------------------------------------------------------------
-- Filters
---------------------------------------------------------------------------

--- Classes: "2,4.1" syncs class 2 and subclass 1 of class 4; empty syncs everything.
---@param text string?
---@return table<integer, true|table<integer, true>>? # nil when every class is synced
function Exchange.ParseClasses(text)
   local classes, any = {}, false
   for token in (text or ""):gmatch("[^,%s]+") do
      local class, subclass = token:match("^(%-?%d+)%.?(%d*)$")
      class = tonumber(class)
      if class then
         any = true
         if subclass == "" then
            classes[class] = true
         elseif classes[class] ~= true then
            classes[class] = classes[class] or {}
            classes[class][tonumber(subclass)] = true
         end
      end
   end
   return any and classes or nil
end

---@param class integer
---@return boolean
function Exchange:WantsClass(class)
   return not self.classes or self.classes[class] ~= nil
end

-- WARN: subclass and item level narrow what is stored, never what is requested: a copy is checked against the
-- scanner's hash of the whole class, so it must arrive whole. An item the client does not know yet is kept.
---@param itemKey string
---@param class integer
---@return boolean
function Exchange:KeepPoint(itemKey, class)
   local itemID = tonumber(itemKey:match("^%d+"))
   local subclasses = self.classes and self.classes[class]
   if type(subclasses) == "table" then
      local subclass = select(7, nite.API.GetItemInfoInstant(itemID))
      if subclass and not subclasses[subclass] then return false end
   end
   local minLevel = self.config.MinItemLevel
   if minLevel > 0 then
      local level = tonumber(itemKey:match("^%d+:(%d+)"))
      if not level or level == 0 then level = select(4, nite.API.GetItemInfo(itemID)) end
      if level and level < minLevel then return false end
   end
   return true
end

---------------------------------------------------------------------------
-- Caps and blocked players
---------------------------------------------------------------------------

-- WARN: AuctioniteBlocklist is optional and loads at login, before Sync; without it, or with its Players component
-- off, no one is blocked.
---@param name string
---@return boolean
function Exchange:IsBlocked(name)
   local blocklist = nite.Module.Blocklist
   local players = blocklist and blocklist.Players
   return players ~= nil and players.isEnabled == true and players:IsBlocked(name)
end

--- Most points a scan may hold: item keys seen in the house times SCAN_POINTS_FACTOR, at least MIN_SCAN_POINTS.
---@return integer
function Exchange:ScanPointLimit()
   local house = self:ScanData():Get(self.houseKey)
   local keys = 0
   for _ in pairs(house.Local) do keys = keys + 1 end
   for itemKey in pairs(house.Remote) do
      if not house.Local[itemKey] then keys = keys + 1 end
   end
   return max(MIN_SCAN_POINTS, floor(keys * SCAN_POINTS_FACTOR))
end

--- scans: { { Key, Scanner, Time, Points } }. Returns the set of keys within the caps: no blocked scanner, no
--- more points than ScanPointLimit, and per scanner and server day the newest MaxScansPerDay scans.
---@param scans table[]
---@return table<string, true> # the scan keys allowed
function Exchange:WithinCaps(scans)
   local limit, groups, order = self:ScanPointLimit(), {}, {}
   for _, scan in ipairs(scans) do
      if scan.Points <= limit and not self:IsBlocked(scan.Scanner) then
         local group = scan.Scanner .. "~" .. floor(scan.Time / DAY)
         if not groups[group] then
            groups[group] = {}
            order[#order + 1] = group
         end
         table.insert(groups[group], scan)
      end
   end
   local allowed = {}
   for _, group in ipairs(order) do
      local list = groups[group]
      table.sort(list, function(a, b) return a.Time > b.Time end)
      for i = 1, min(#list, self.config.MaxScansPerDay) do allowed[list[i].Key] = true end
   end
   return allowed
end

---@param classes table<integer, integer>
---@return integer
local function Total(classes)
   local n = 0
   for _, count in pairs(classes) do n = n + count end
   return n
end

--- The heard scans within the caps; recomputed after an inventory changed what was heard.
---@return table<string, true> # the scan keys allowed
function Exchange:AllowedScans()
   if not self.allowed then
      local scans = {}
      for scanKey, heard in pairs(self.heard) do
         scans[#scans + 1] = { Key = scanKey, Scanner = heard.Scanner, Time = heard.Time, Points = Total(heard.Counts) }
      end
      self.allowed = self:WithinCaps(scans)
   end
   return self.allowed
end

---------------------------------------------------------------------------
-- Send queue
---------------------------------------------------------------------------

---@param text string
---@param channel string
---@param target string?
function Exchange:Enqueue(text, channel, target)
   self.control[#self.control + 1] = { Text = text, Channel = channel, Target = target, Retries = 0 }
end

-- WARN: messages are encoded when the job reaches the front of the queue, so they carry current data.
---@param scanner string
---@param isLocal boolean the player's own scan
---@param time integer
---@param class integer
---@param channel string
---@param target string?
function Exchange:EnqueueScan(scanner, isLocal, time, class, channel, target)
   local key = table.concat({ scanner, time, class, channel, target or "" }, "~")
   if self.pending[key] then return end
   if #self.data >= self.config.MaxQueue then
      return Log("queue full (MaxQueue %d), not sending %s class %s", self.config.MaxQueue, ScanName(scanner, time),
         class)
   end
   self.pending[key] = true
   self.data[#self.data + 1] = { Scanner = scanner, Local = isLocal, Time = time, Class = class, Channel = channel,
      Target = target, Key = key, Retries = 0 }
end

-- WARN: newer clients restrict addon communication in instances and during chat lockdown; sends wait.
---@return boolean
---@return string? # why not
function Exchange:CanSend()
   if InCombatLockdown() then return false, "in combat" end
   if IsInInstance() then return false, "in an instance" end
   if InChatMessagingLockdown and InChatMessagingLockdown() then return false, "chat messaging lockdown" end
   return true
end

---@param self Auctionite.Exchange
---@param index integer
local function DropJob(self, index)
   local job = table.remove(self.data, index)
   self.pending[job.Key] = nil
end

---@return table? # the queue item, nil when nothing is queued
---@return string? # text
---@return string? # channel
---@return string? # target
function Exchange:NextMessage()
   local item = self.control[1]
   if item then
      return item, item.Text, item.Channel, item.Target
   end

   while self.data[1] do
      local job = self.data[1]
      if not job.Messages then
         local timer = nite:StartTimer("Sync.Exchange.EncodeScan")
         local points = self:ScanData():GetScanPoints(self.houseKey, not job.Local and job.Scanner or nil, job.Time,
            job.Class)
         job.Messages = P.EncodeScan(self.houseKey, job.Scanner, job.Time, job.Class, points)
         timer:Stop()
         job.Next = 1
      end
      local text = job.Messages[job.Next]
      if text then
         return job, text, job.Channel, job.Target
      end
      DropJob(self, 1)
   end
end

---@param self Auctionite.Exchange
---@param item table
local function DropItem(self, item)
   if item == self.control[1] then table.remove(self.control, 1) else DropJob(self, 1) end
end

---@param self Auctionite.Exchange
---@param item table
local function Advance(self, item)
   if item == self.control[1] then
      table.remove(self.control, 1)
   else
      item.Next = item.Next + 1
      item.Retries = 0
      if item.Next > #item.Messages then
         Log("sent %s class %s in %d messages", ScanName(item.Scanner, item.Time), item.Class, #item.Messages)
         DropJob(self, 1)
      end
   end
end

function Exchange:Pump()
   local now = Now()
   self.tokens = min(BURST, self.tokens + (now - (self.lastPump or now)) * RATE)
   self.lastPump = now
   if not self.isEnabled then return end
   local canSend, reason = self:CanSend()
   if not canSend then
      if self.pausedFor ~= reason and (self.control[1] or self.data[1]) then
         self.pausedFor = reason
         Log("sending paused: %s", reason)
      end
      return
   end
   if self.pausedFor then
      self.pausedFor = nil
      Log("sending resumed")
   end

   while self.tokens >= 1 do
      local item, text, channel, target = self:NextMessage()
      if not item then return end

      local result = Send(text, channel, target)
      if result == Enums.SyncSendResult.Sent then
         self.tokens = self.tokens - 1
         self.stats.Sent = self.stats.Sent + 1
         Advance(self, item)
      elseif result == Enums.SyncSendResult.Throttled then
         self.tokens = 0
         item.Retries = item.Retries + 1
         if item.Retries > MAX_RETRIES then
            Log("dropped a message on %s%s after %d throttled tries", channel, target and (" to " .. target) or "",
               MAX_RETRIES)
            DropItem(self, item)
         end
         return
      else
         Log("send failed on %s%s", channel, target and (" to " .. target) or "")
         DropItem(self, item)
      end
   end
end

---------------------------------------------------------------------------
-- Announcing (Inventory)
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Hashing, spread over frames
---------------------------------------------------------------------------

--- Queues one scan class to hash. load() runs when the job reaches the front and returns the sorted item keys to
--- read and read(itemKey), which gives the point there or nil; points are read and hashed a few keys per frame.
--- done(self, hash, points, ms, frames) runs once all keys are read.
---@param label string the timer label
---@param scanHash Auctionite.ScanHash
---@param load fun(): string[], fun(itemKey: string): Auctionite.ScanPoint?
---@param done fun(self: Auctionite.Exchange, hash: string, points: Auctionite.ScanPoint[], ms: number, frames: integer)
function Exchange:QueueHash(label, scanHash, load, done)
   self.hashJobs[#self.hashJobs + 1] = { Label = label, ScanHash = scanHash, Load = load, Done = done, Next = 1 }
   self:ScheduleHashStep()
end

function Exchange:ScheduleHashStep()
   if self.hashTimer then return end
   self.hashTimer = self:After(0, function()
      self.hashTimer = nil
      self:HashStep()
   end)
end

function Exchange:HashStep()
   local frame = nite:StartTimer("Sync.Exchange.HashFrame")
   local records, touched = 0, nil
   while self.hashJobs[1] and records < HASH_BATCH and frame:Elapsed() < HASH_BUDGET_MS do
      local job = self.hashJobs[1]
      if touched ~= job then
         touched = job
         job.Frames = (job.Frames or 0) + 1
      end
      if not job.Keys then
         job.Timer = nite:StartTimer(job.Label)
         job.Keys, job.Read = job.Load()
         job.Points = {}
      end
      local itemKey = job.Keys[job.Next]
      if itemKey then
         job.Next = job.Next + 1
         records = records + 1
         local point = job.Read(itemKey)
         if point then
            job.ScanHash:Add(point)
            job.Points[#job.Points + 1] = point
         end
      else
         table.remove(self.hashJobs, 1)
         local hash = job.ScanHash:Final()
         job.Done(self, hash, job.Points, job.Timer:Stop(), job.Frames)
      end
   end
   frame:Stop()
   if self.hashJobs[1] then self:ScheduleHashStep() end
end

--- The hash of one class of an own scan, or nil while it is queued; once the last queued own hash is done, the
--- inventory is announced again. Hashes are cached per scan, class and point count, so a scan still being filled
--- is hashed again when it grows.
---@param time integer
---@param class integer
---@param count integer
---@return string? # nil while queued
function Exchange:OwnHash(time, class, count)
   local key = time .. "~" .. class .. "~" .. count
   local hash = self.hashes[key]
   if hash or self.hashingOwn[key] then return hash end
   self.hashingOwn[key] = true
   local houseKey, name = self.houseKey, ScanName(self.playerName, time)
   Log("hashing own scan %s class %s (%d points)", name, class, count)
   self:QueueHash("Sync.Exchange.HashScan", P.NewScanHash(houseKey, self.playerName, time, class),
      function()
         local sd = self:ScanData()
         return sd:GetScanKeys(houseKey, nil, class), function(itemKey)
            return sd:GetScanPoint(houseKey, nil, itemKey, time)
         end
      end,
      function(_, result, _, ms, frames)
         Log("hashed own scan %s class %s in %.0f ms over %d frames", name, class, ms, frames)
         self.hashingOwn[key] = nil
         self.hashes[key] = result
         if not next(self.hashingOwn) then self:ScheduleAnnounce(0) end
      end)
end

--- Own scans with their hashes, then the scans held of each other scanner within the caps, without hashes. Those
--- are the scans OnWant serves for others (Exchange.relayable). An own scan is left out until every class of it
--- is hashed. Returns the messages, then the numbers of own scans listed, own scans waiting for hashes and held
--- scans listed.
---@return string[] # messages
---@return integer # own scans listed
---@return integer # own scans waiting for hashes
---@return integer # held scans listed
function Exchange:BuildInventory()
   local own, others, held, scanners, waiting, heldCount = {}, {}, {}, {}, 0, 0
   for _, scan in ipairs(self:ScanData():GetScans(self.houseKey, self:WindowStart())) do
      if not scan.Scanner then
         local hashes, ready = {}, true
         for class, count in pairs(scan.Classes) do
            hashes[class] = self:OwnHash(scan.Time, class, count)
            ready = ready and hashes[class] ~= nil
         end
         if ready then
            scan.Hashes = hashes
            own[#own + 1] = scan
         else
            waiting = waiting + 1
         end
      elseif scan.Scanner ~= self.playerName then
         scan.Key, scan.Points = ScanKey(scan.Scanner, scan.Time), Total(scan.Classes)
         others[#others + 1] = scan
      end
   end
   self.relayable = self:WithinCaps(others)
   for _, scan in ipairs(others) do
      if self.relayable[scan.Key] then
         if not held[scan.Scanner] then
            held[scan.Scanner] = {}
            scanners[#scanners + 1] = scan.Scanner
         end
         table.insert(held[scan.Scanner], scan)
         heldCount = heldCount + 1
      end
   end
   table.sort(scanners)
   local messages = #own > 0 and P.EncodeInventory(self.houseKey, self.playerName, own) or {}
   for _, scanner in ipairs(scanners) do
      for _, text in ipairs(P.EncodeInventory(self.houseKey, scanner, held[scanner])) do
         messages[#messages + 1] = text
      end
   end
   return messages, #own, waiting, heldCount
end

---@return string[] # GUILD, RAID or PARTY
function Exchange:BroadcastChannels()
   local channels = {}
   if self.config.Guild and IsInGuild() then channels[#channels + 1] = "GUILD" end
   if self.config.Group then
      if IsInRaid(HOME) then
         channels[#channels + 1] = "RAID"
      elseif IsInGroup(HOME) then
         channels[#channels + 1] = "PARTY"
      end
   end
   return channels
end

--- False when Sync is off or there is no guild or group to announce to.
---@return boolean
function Exchange:Announce()
   if not self.isEnabled or not self.houseKey then return false end
   local channels = self:BroadcastChannels()
   if #channels == 0 then return false end
   local messages, own, waiting, held = self:BuildInventory()
   Log("announcing %d own and %d held scans in %d messages on %s%s", own, held, #messages, table.concat(channels, ", "),
      waiting > 0 and (", %d own scans wait for their hashes"):format(waiting) or "")
   for _, channel in ipairs(channels) do
      for _, text in ipairs(messages) do self:Enqueue(text, channel) end
   end
   self.lastAnnounce = Now()
   return true
end

---@param delay number seconds
function Exchange:ScheduleAnnounce(delay)
   if self.announceTimer or not self.isEnabled then return end
   self.announceTimer = self:After(delay, function()
      self.announceTimer = nil
      self:Announce()
   end)
end

-- WARN: Sync's own stores fire with source addonName; only a new scan of the player's own is announced.
---@param houseKey string
---@param _ integer count
---@param source string the sending addon
function Exchange:OnScanDataUpdated(houseKey, _, source)
   if source == addonName or houseKey ~= self.houseKey then return end
   self:ScheduleAnnounce(60)
end

---------------------------------------------------------------------------
-- Wanting missing scans
---------------------------------------------------------------------------

function Exchange:ScheduleWants()
   if self.wantTimer or not self.isEnabled then return end
   self.wantTimer = self:After(WANT_DELAY, function()
      self.wantTimer = nil
      self:WantMissing()
   end)
end

--- The scanner first, unless it did not answer last time, then the other holders of a whole copy by name.
---@param scanKey string
---@param scanner string
---@param class integer
---@param count integer
---@param previous string? the holder asked last time
---@return string?
function Exchange:PickHolder(scanKey, scanner, class, count, previous)
   local candidates = {}
   for peer, holder in pairs(self.holders[scanKey] or {}) do
      if holder.Counts[class] == count and not self.rejected[peer] then candidates[#candidates + 1] = peer end
   end
   table.sort(candidates, function(a, b)
      if (a == scanner) ~= (b == scanner) then return a == scanner end
      return a < b
   end)
   for _, peer in ipairs(candidates) do
      if peer ~= previous then return peer end
   end
   return candidates[1]
end

--- Points held of the scanner's scan in one class, from the scan index; covers copies stored before a reload.
---@param scanner string
---@param time integer
---@param class integer
---@return integer?
function Exchange:HeldCount(scanner, time, class)
   local times = self:ScanData():GetScanIndex(self.houseKey)[scanner]
   local classes = times and times[time]
   return classes and classes[class]
end

function Exchange:WantMissing()
   if not self.isEnabled then return end
   local now, from = Now(), self:WindowStart()
   for key, incoming in pairs(self.incoming) do
      if now - incoming.Since > INCOMING_TIMEOUT then
         Log("gave up on an incomplete copy %s (%d of %d points)", key, incoming.N, incoming.Count)
         self.incoming[key] = nil
      end
   end
   for scanKey, heard in pairs(self.heard) do
      if heard.Time < from then
         self.heard[scanKey], self.holders[scanKey] = nil, nil
      end
   end
   -- WARN: recomputed every run, so a change to who is blocked applies within WANT_INTERVAL.
   self.allowed = nil
   local allowed = self:AllowedScans()
   local asks, order = {}, {}
   for scanKey, heard in pairs(self.heard) do
      if allowed[scanKey] then
         for class, count in pairs(heard.Counts) do
            local classKey = ClassKey(scanKey, class)
            if self:WantsClass(class) and self.complete[classKey] ~= count
               and self:HeldCount(heard.Scanner, heard.Time, class) ~= count then
               local want = self.wants[classKey]
               if not want or now - want.Since > WANT_TIMEOUT then
                  local holder = self:PickHolder(scanKey, heard.Scanner, class, count, want and want.Holder)
                  if holder then
                     self.wants[classKey] = { Holder = holder, Since = now }
                     local askKey = holder .. "~" .. scanKey
                     local ask = asks[askKey]
                     if not ask then
                        ask = { Holder = holder, Scanner = heard.Scanner, Time = heard.Time, Classes = {},
                           Channel = self.holders[scanKey][holder].Channel, Previous = want and want.Holder }
                        asks[askKey] = ask
                        order[#order + 1] = askKey
                     end
                     ask.Classes[#ask.Classes + 1] = class
                  end
               end
            end
         end
      end
   end
   table.sort(order)
   for _, askKey in ipairs(order) do
      local ask = asks[askKey]
      table.sort(ask.Classes)
      local wants = { { Time = ask.Time, Classes = ask.Classes } }
      Log("asking %s for %s classes %s on %s%s", ask.Holder, ScanName(ask.Scanner, ask.Time),
         table.concat(ask.Classes, ","), ask.Channel,
         ask.Previous and (", no answer from %s"):format(ask.Previous) or "")
      for _, text in ipairs(P.EncodeWant(self.houseKey, ask.Holder, ask.Scanner, wants)) do
         self:Enqueue(text, ask.Channel)
      end
   end
end

---------------------------------------------------------------------------
-- Message handlers
---------------------------------------------------------------------------

local BroadcastSetting = {
   GUILD = "Guild",
   PARTY = "Group",
   RAID  = "Group",
}

-- WARN: hashes count only from the scanner itself (the server stamps the sender); a peer listing a scan it holds
-- only becomes a holder to ask. Points stamped in the future would win every later merge, so such scans are
-- not heard.
---@param peer string
---@param message Auctionite.SyncMessage
---@param channel string
function Exchange:OnInventory(peer, message, channel)
   if message.Scanner == self.playerName then return end
   Log("inventory from %s on %s: %d scans by %s", peer, channel, #message.Scans,
      message.Scanner == peer and "them" or message.Scanner)
   local from, limit = self:WindowStart(), GetServerTime() + MAX_FUTURE_SKEW
   for _, scan in ipairs(message.Scans) do
      if scan.Time >= from and scan.Time <= limit then
         local scanKey = ScanKey(message.Scanner, scan.Time)
         if message.Scanner == peer and next(scan.Hashes) then
            local heard = self.heard[scanKey]
            if not heard then
               heard = { Scanner = peer, Time = scan.Time, Counts = {}, Hashes = {} }
               self.heard[scanKey] = heard
            end
            for class, hash in pairs(scan.Hashes) do
               heard.Counts[class], heard.Hashes[class] = scan.Classes[class], hash
            end
            self.allowed = nil
         end
         local holders = self.holders[scanKey] or {}
         self.holders[scanKey] = holders
         local holder = holders[peer] or { Counts = {} }
         holders[peer] = holder
         holder.Channel = channel
         for class, count in pairs(scan.Classes) do holder.Counts[class] = count end
      end
   end
   self:ScheduleWants()
end

---@param peer string
---@param message Auctionite.SyncMessage
---@param channel string
function Exchange:OnWant(peer, message, channel)
   if message.Holder ~= self.playerName then return end
   local isLocal = message.Scanner == self.playerName
   local from = self:WindowStart()
   for _, want in ipairs(message.Wants) do
      local wanted = ScanName(message.Scanner, want.Time)
      if want.Time < from or not (isLocal or (self.relayable or {})[ScanKey(message.Scanner, want.Time)]) then
         Log("%s wants %s, not served: outside the window or the caps", peer, wanted)
      else
         Log("%s wants %s classes %s", peer, wanted, want.Classes and table.concat(want.Classes, ",") or "all")
         local scanKey = ScanKey(message.Scanner, want.Time)
         local request = self.requests[scanKey]
         if not request then
            request = { Scanner = message.Scanner, Local = isLocal, Time = want.Time, Classes = {}, Peers = {},
               Channel = channel }
            self.requests[scanKey] = request
         end
         request.Peers[peer] = true
         local classes = want.Classes
         if not classes then
            local times = self:ScanData():GetScanIndex(self.houseKey)[isLocal and "" or message.Scanner]
            classes = {}
            for class in pairs(times and times[want.Time] or {}) do classes[#classes + 1] = class end
         end
         for _, class in ipairs(classes) do request.Classes[class] = true end
      end
   end
   if not self.collectTimer then
      self.collectTimer = self:After(COLLECT_DELAY, function()
         self.collectTimer = nil
         self:SendRequested()
      end)
   end
end

-- WARN: a scan two or more peers want goes out once on the channel, so the others who want it read it too.
function Exchange:SendRequested()
   local keys = {}
   for scanKey in pairs(self.requests) do keys[#keys + 1] = scanKey end
   table.sort(keys)
   for _, scanKey in ipairs(keys) do
      local request = self.requests[scanKey]
      local peers = {}
      for peer in pairs(request.Peers) do peers[#peers + 1] = peer end
      local channel, target = request.Channel, nil
      if #peers == 1 then channel, target = "WHISPER", peers[1] end
      local classes = {}
      for class in pairs(request.Classes) do classes[#classes + 1] = class end
      table.sort(classes)
      Log("sending %s, %d classes, %s", ScanName(request.Scanner, request.Time), #classes,
         target and ("whispered to " .. target) or ("on " .. channel))
      for _, class in ipairs(classes) do
         self:EnqueueScan(request.Scanner, request.Local, request.Time, class, channel, target)
      end
   end
   wipe(self.requests)
end

-- WARN: a copy needs a hash heard from its scanner, and the player's own messages are never read, so copies of
-- the player's own scans are never stored. OnInventory hears no scan from the future, so none is stored.
---@param peer string
---@param message Auctionite.SyncMessage
function Exchange:OnScan(peer, message)
   local scanKey = ScanKey(message.Scanner, message.Time)
   local classKey = ClassKey(scanKey, message.Class)
   local heard = self.heard[scanKey]
   local count = heard and heard.Counts[message.Class]
   if not count or self.complete[classKey] == count or self.verifying[classKey] == count
      or not self:AllowedScans()[scanKey]
      or not self:WantsClass(message.Class) then
      return
   end
   local incoming = self.incoming[classKey]
   if not incoming or incoming.Count ~= count then
      incoming = { Points = {}, N = 0, Count = count, Peers = {}, Since = Now() }
      self.incoming[classKey] = incoming
      Log("receiving %s class %s from %s (%d points)", ScanName(heard.Scanner, heard.Time), message.Class, peer, count)
   end
   incoming.Peers[peer] = true
   for _, point in ipairs(message.Points) do
      self.stats.Received = self.stats.Received + 1
      if not incoming.Points[point.ItemKey] then
         incoming.Points[point.ItemKey] = point
         incoming.N = incoming.N + 1
      end
   end
   if incoming.N >= count then
      self.incoming[classKey] = nil
      self:VerifyScan(heard, message.Class, incoming)
   end
end

--- Queues the hash check of a whole copy; StoreScan runs when it is done. Copies of the same class arriving
--- meanwhile are ignored (OnScan checks verifying).
---@param heard table
---@param class integer
---@param incoming table
function Exchange:VerifyScan(heard, class, incoming)
   local classKey = ClassKey(ScanKey(heard.Scanner, heard.Time), class)
   self.verifying[classKey] = incoming.Count
   Log("checking the hash of %s class %s", ScanName(heard.Scanner, heard.Time), class)
   self:QueueHash("Sync.Exchange.VerifyScan", P.NewScanHash(self.houseKey, heard.Scanner, heard.Time, class),
      function()
         local keys = {}
         for itemKey in pairs(incoming.Points) do keys[#keys + 1] = itemKey end
         table.sort(keys)
         return keys, function(itemKey) return incoming.Points[itemKey] end
      end,
      function(_, hash, points, ms, frames)
         self.verifying[classKey] = nil
         Log("checked %s class %s in %.0f ms over %d frames", ScanName(heard.Scanner, heard.Time), class, ms, frames)
         self:StoreScan(heard, class, incoming, points, hash)
      end)
end

--- Stores a whole copy if it hashes like the scanner announced; a bad copy from one peer marks that peer. A copy
--- with more points than announced cannot match, since every record is hashed.
---@param heard table
---@param class integer
---@param incoming table
---@param points Auctionite.ScanPoint[]
---@param hash string
function Exchange:StoreScan(heard, class, incoming, points, hash)
   local classKey = ClassKey(ScanKey(heard.Scanner, heard.Time), class)
   if hash ~= heard.Hashes[class] then
      self.stats.Rejected = self.stats.Rejected + 1
      local peer = next(incoming.Peers)
      local alone = peer and not next(incoming.Peers, peer) and peer ~= heard.Scanner
      if alone then self.rejected[peer] = true end
      Log("rejected a copy of %s class %s: hash does not match%s", ScanName(heard.Scanner, heard.Time), class,
         alone and (", %s is not asked again this session"):format(peer) or "")
      return
   end
   local sd, changed = self:ScanData(), 0
   for _, point in ipairs(points) do
      if self:KeepPoint(point.ItemKey, class) and sd:AddRemote(self.houseKey, point.ItemKey, heard.Scanner, point) then
         changed = changed + 1
      end
   end
   self.complete[classKey] = incoming.Count
   self.wants[classKey] = nil
   Log("stored %d of %d points of %s class %s", changed, #points, ScanName(heard.Scanner, heard.Time), class)
   if changed > 0 then
      self.stats.Merged = self.stats.Merged + changed
      sd:NotifyUpdated(self.houseKey, changed, addonName)
   end
end

---@param prefix string
---@param text string
---@param channel string
---@param sender string
function Exchange:CHAT_MSG_ADDON(prefix, text, channel, sender)
   if prefix ~= P.Prefix then return end

   local peer = FullName(sender)
   if peer == self.playerName then return end
   if self:IsBlocked(peer) then
      if not self.blockedLogged[peer] then
         self.blockedLogged[peer] = true
         Log("ignoring messages from %s (blocked)", peer)
      end
      return
   end
   if channel ~= "WHISPER" then
      local setting = BroadcastSetting[channel]
      if not setting or not self.config[setting] then return end
   end

   local message = P.Decode(text)
   if not message or message.Version ~= P.Version or message.House ~= self.houseKey then return end

   if message.Type == SyncMessage.Scan then
      self:OnScan(peer, message)
   elseif channel ~= "WHISPER" then
      if message.Type == SyncMessage.Inventory then
         self:OnInventory(peer, message, channel)
      elseif message.Type == SyncMessage.Want then
         self:OnWant(peer, message, channel)
      end
   end
end

function Exchange:GROUP_ROSTER_UPDATE()
   local size = GetNumGroupMembers(HOME)
   if size > (self.groupSize or 0) and size > 1 then self:ScheduleAnnounce(30) end
   self.groupSize = size
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local EVENTS = { "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE" }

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
end

function Exchange:ApplyConfig()
   self.classes = Exchange.ParseClasses(self.config.Classes)
   self.announceTicker:Cancel()
   self.announceTicker = self:NewTicker(self.config.AnnounceInterval, self.Announce)
end

-- WARN: an addon message prefix cannot be unregistered; a disabled module just ignores its messages.
function Exchange:OnDisable()
   self.announceTicker, self.announceTimer, self.wantTimer, self.collectTimer = nil, nil, nil, nil
   self.hashTimer = nil
   for _, t in ipairs({ self.control, self.data, self.pending, self.wants, self.incoming, self.requests,
                        self.hashJobs, self.hashingOwn, self.verifying }) do
      wipe(t)
   end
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
