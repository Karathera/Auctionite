local addonName, ns = ...

local nite = Auctionite
local P = ns.Protocol
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type integer
local HOME = ns.HOME
---@type fun(text: string, ...: any)
local Log = ns.Log
---@type fun(): number
local Now = ns.Now
---@type fun(scanner: string, time: integer): string
local ScanKey = ns.ScanKey
---@type fun(scanner: string, time: integer): string
local ScanName = ns.ScanName
---@type fun(classes: table<integer, integer>): integer
local Total = ns.Total

-- WARN: SHA-256 over a 7,000-point scan took about 336 ms in one frame on Forever (in game, 2026-12-05), a freeze
-- the player feels. Hashing runs in a queue instead, about HASH_BUDGET_MS per frame and at most HASH_BATCH item keys,
-- so a frame stays short even when the clock shows no time passing.
local HASH_BUDGET_MS = 4
local HASH_BATCH     = 200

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
