local addonName, ns = ...

local nite = Auctionite
local P = ns.Protocol
local SyncMessage = nite.Enums.SyncMessage
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type integer
local HOME = ns.HOME
---@type fun(status: string, progress: string?, source: string?, hash: string?, reason: string?)
local LogEvent = ns.LogEvent
---@type fun(): number
local Now = ns.Now
---@type fun(scanner: string, time: integer): string
local ScanName = ns.ScanName
---@type fun(scanner: string, time: integer): string
local ScanKey = ns.ScanKey
---@type fun(scanKey: string, class: integer): string
local ClassKey = ns.ClassKey
---@type fun(scanner: string, time: integer, class: integer): string
local ClassName = ns.ClassName
---@type fun(peers: table<string, any>): string
local FromPeers = ns.FromPeers
---@type fun(name: string?): string?
local FullName = ns.FullName

local MAX_FUTURE_SKEW  = 300
local COLLECT_DELAY    = 3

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
   LogEvent("HEARD", ("%d scans"):format(#message.Scans),
      ("%s from %s on %s"):format(message.Scanner, peer, channel))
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
         LogEvent("REFUSED", nil, wanted .. " by " .. peer, nil, "outside the window or the caps")
      else
         LogEvent("WANTED", nil, ("%s classes %s by %s"):format(wanted,
            want.Classes and table.concat(want.Classes, " ") or "all", peer))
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
      LogEvent("SENDING", ("%d classes"):format(#classes),
         ScanName(request.Scanner, request.Time) .. " to " .. (target or channel))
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
      LogEvent("RECEIVING", ("0/%d points"):format(count),
         ClassName(heard.Scanner, heard.Time, message.Class) .. " from " .. peer, heard.Hashes[message.Class])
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
   local name = ClassName(heard.Scanner, heard.Time, class) .. FromPeers(incoming.Peers)
   LogEvent("CHECKING", ("%d/%d points"):format(incoming.N, incoming.Count), name, heard.Hashes[class])
   self:QueueHash("Sync.Exchange.VerifyScan", P.NewScanHash(self.houseKey, heard.Scanner, heard.Time, class),
      function()
         local keys = {}
         for itemKey in pairs(incoming.Points) do keys[#keys + 1] = itemKey end
         table.sort(keys)
         return keys, function(itemKey) return incoming.Points[itemKey] end
      end,
      function(_, hash, points, ms, frames)
         LogEvent("CHECKED", ("%d/%d points"):format(#points, incoming.Count), name, hash,
            ("%.0f ms over %d frames"):format(ms, frames))
         self:StoreScan(heard, class, incoming, points, hash)
      end)
end

--- Stores a whole copy, a few points per frame, if it hashes like the scanner announced; a bad copy from one peer
--- marks that peer. A copy with more points than announced cannot match, since every record is hashed. The class
--- stays in verifying until it is stored, so copies arriving meanwhile are ignored.
---@param heard table
---@param class integer
---@param incoming table
---@param points Auctionite.ScanPoint[]
---@param hash string
function Exchange:StoreScan(heard, class, incoming, points, hash)
   local classKey = ClassKey(ScanKey(heard.Scanner, heard.Time), class)
   if hash ~= heard.Hashes[class] then
      self.verifying[classKey] = nil
      self.stats.Rejected = self.stats.Rejected + 1
      local peer = next(incoming.Peers)
      local alone = peer and not next(incoming.Peers, peer) and peer ~= heard.Scanner
      if alone then self.rejected[peer] = true end
      LogEvent("REJECTED", ("%d/%d points"):format(#points, incoming.Count),
         ClassName(heard.Scanner, heard.Time, class) .. FromPeers(incoming.Peers), hash,
         "hash does not match" .. (alone and (", %s is not asked again this session"):format(peer) or ""))
      return
   end
   local sd, changed = self:ScanData(), 0
   self:QueueWork("Sync.Exchange.StoreScan", function() return points end, function(point)
      -- WARN: a scanner blocked mid-store may already be purged; storing the rest would bring its data back.
      if not self:IsBlocked(heard.Scanner) and self:KeepPoint(point.ItemKey, class)
         and sd:AddRemote(self.houseKey, point.ItemKey, heard.Scanner, point) then
         changed = changed + 1
      end
   end, function()
      self.verifying[classKey] = nil
      self.complete[classKey] = incoming.Count
      self.wants[classKey] = nil
      LogEvent("STORED", ("%d/%d points"):format(changed, #points),
         ClassName(heard.Scanner, heard.Time, class) .. FromPeers(incoming.Peers), hash)
      if changed > 0 then
         self.stats.Merged = self.stats.Merged + changed
         sd:NotifyUpdated(self.houseKey, changed, addonName)
      end
   end)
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
         LogEvent("BLOCKED", nil, peer, nil, "messages ignored")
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
