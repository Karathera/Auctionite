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
local min, random = math.min, math.random

local Module = nite:RegisterModule(addonName, { description = "Peer-to-peer sync of scan data" })

local Exchange = Module:NewComponent("Exchange", {
   deps = { "Auctions.ScanData" },
   toggleable = true,
   description = "Peer-to-peer sync of scan data with guild and group members",
   defaults = {
      Guild            = true,
      Group            = true,
      AnnounceInterval = 900,
      MaxSessions      = 3,
      MaxQueue         = 2000,
   },
})

local SESSION_TIMEOUT    = 300
local HELLO_REPLY_WINDOW = 120
local MAX_FUTURE_SKEW    = 300
local BURST, RATE        = 8, 1
local MAX_RETRIES        = 5
local PUMP_INTERVAL      = 0.25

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

Exchange.sessions = {}
Exchange.control  = {}
Exchange.data     = {}
Exchange.pending  = {}
Exchange.tokens   = BURST
Exchange.stats    = { Sent = 0, Received = 0, Merged = 0 }

local function Now()
   return GetTime()
end

local function PlayerRealm()
   return (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName() or ""):gsub("[%s%-]", "")
end

-- WARN: senders on the player's own realm arrive without "-Realm"; compare full names only.
local function FullName(name)
   if name and not name:find("-", 1, true) then
      name = name .. "-" .. PlayerRealm()
   end
   return name
end

---------------------------------------------------------------------------
-- Index
---------------------------------------------------------------------------

function Exchange:ScanData()
   return nite.Module.Auctions.ScanData
end

function Exchange:GetIndex()
   if not self.index or self.indexDirty then
      local timer = nite:StartTimer("Sync.Exchange.BuildIndex")
      self.view = self:ScanData():GetNewestAll(self.houseKey)
      self.index = P.BuildIndex(self.view)
      timer:Stop()
      self.indexDirty = false
   end
   return self.index
end

-- WARN: Sync's own merges update the index incrementally and fire with source addonName; ignore those.
function Exchange:OnScanDataUpdated(houseKey, _, source)
   if source == addonName or houseKey ~= self.houseKey then return end
   self.indexDirty = true
   self:ScheduleAnnounce(60)
end

---------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------

function Exchange:HasSession(peer)
   local expires = self.sessions[peer]
   return expires ~= nil and expires > Now()
end

function Exchange:ActiveSessions()
   local count, now = 0, Now()
   for peer, expires in pairs(self.sessions) do
      if expires > now then
         count = count + 1
      else
         self.sessions[peer] = nil
      end
   end
   return count
end

function Exchange:OpenSession(peer)
   if not self:HasSession(peer) and self:ActiveSessions() >= self.config.MaxSessions then
      return false
   end
   self.sessions[peer] = Now() + SESSION_TIMEOUT
   return true
end

---------------------------------------------------------------------------
-- Send queue
---------------------------------------------------------------------------

function Exchange:Enqueue(text, channel, target)
   self.control[#self.control + 1] = { Text = text, Channel = channel, Target = target, Retries = 0 }
end

-- WARN: messages are encoded when the transfer reaches the front of the queue, so they carry current data.
function Exchange:EnqueueData(peer, leaf)
   local key = peer .. ":" .. leaf
   if self.pending[key] or #self.data >= self.config.MaxQueue then return end
   if not next(self:GetIndex().members[leaf]) then return end
   self.pending[key] = true
   self.data[#self.data + 1] = { Peer = peer, Leaf = leaf, Key = key, Retries = 0 }
end

-- WARN: newer clients restrict addon communication in instances and during chat lockdown; sends wait.
function Exchange:CanSend()
   if InCombatLockdown() then return false end
   if IsInInstance() then return false end
   if InChatMessagingLockdown and InChatMessagingLockdown() then return false end
   return true
end

local function DropJob(self, index)
   local job = table.remove(self.data, index)
   self.pending[job.Key] = nil
end

function Exchange:NextMessage()
   local item = self.control[1]
   if item then
      return item, item.Text, item.Channel, item.Target
   end

   while self.data[1] do
      local job = self.data[1]
      if not self:HasSession(job.Peer) then
         DropJob(self, 1)
      else
         if not job.Messages then
            local index = self:GetIndex()
            local timer = nite:StartTimer("Sync.Exchange.EncodeData")
            job.Messages = P.EncodeData(self.houseKey, job.Leaf, self.view, index.members[job.Leaf])
            timer:Stop()
            job.Next = 1
         end
         local text = job.Messages[job.Next]
         if text then
            return job, text, "WHISPER", job.Peer
         end
         DropJob(self, 1)
      end
   end
end

local function DropItem(self, item)
   if item == self.control[1] then table.remove(self.control, 1) else DropJob(self, 1) end
end

local function Advance(self, item)
   if item == self.control[1] then
      table.remove(self.control, 1)
   else
      item.Next = item.Next + 1
      item.Retries = 0
      if item.Next > #item.Messages then DropJob(self, 1) end
   end
end

function Exchange:Pump()
   local now = Now()
   self.tokens = min(BURST, self.tokens + (now - (self.lastPump or now)) * RATE)
   self.lastPump = now
   if not self.isEnabled or not self:CanSend() then return end

   while self.tokens >= 1 do
      local item, text, channel, target = self:NextMessage()
      if not item then return end

      local result = Send(text, channel, target)
      if result == Enums.SyncSendResult.Sent then
         self.tokens = self.tokens - 1
         self.stats.Sent = self.stats.Sent + 1
         if item.Peer then self:OpenSession(item.Peer) end
         Advance(self, item)
      elseif result == Enums.SyncSendResult.Throttled then
         self.tokens = 0
         item.Retries = item.Retries + 1
         if item.Retries > MAX_RETRIES then DropItem(self, item) end
         return
      else
         nite:Debug("AuctioniteSync: send failed on", channel, target or "")
         DropItem(self, item)
      end
   end
end

---------------------------------------------------------------------------
-- Announcing (Hello)
---------------------------------------------------------------------------

function Exchange:Announce()
   if not self.isEnabled or not self.houseKey then return false end
   local text = P.EncodeHello(self.houseKey, self:GetIndex():BucketSums())
   local sent = false
   if self.config.Guild and IsInGuild() then
      self:Enqueue(text, "GUILD")
      sent = true
   end
   if self.config.Group then
      if IsInRaid(HOME) then
         self:Enqueue(text, "RAID")
         sent = true
      elseif IsInGroup(HOME) then
         self:Enqueue(text, "PARTY")
         sent = true
      end
   end
   if sent then self.lastAnnounce = Now() end
   return sent
end

function Exchange:ScheduleAnnounce(delay)
   if self.announceTimer or not self.isEnabled then return end
   self.announceTimer = self:After(delay, function()
      self.announceTimer = nil
      self:Announce()
   end)
end

---------------------------------------------------------------------------
-- Message handlers
---------------------------------------------------------------------------

local BroadcastChannels = {
   GUILD = "Guild",
   PARTY = "Group",
   RAID  = "Group",
}

function Exchange:OnHello(peer, message, channel)
   local setting = BroadcastChannels[channel]
   if not setting or not self.config[setting] then return end

   local index = self:GetIndex()
   local differ = P.Diff(index:BucketSums(), message.BucketSums, P.Buckets)
   if #differ == 0 or not self:OpenSession(peer) then return end

   for _, bucket in ipairs(differ) do
      self:Enqueue(P.EncodeLeaves(self.houseKey, bucket, index:LeafSums(bucket)), "WHISPER", peer)
   end
end

-- WARN: Leaves are only trusted shortly after our own Hello; anything else needs an open session.
function Exchange:OnLeaves(peer, message)
   if not self:HasSession(peer) then
      if not self.lastAnnounce or Now() - self.lastAnnounce > HELLO_REPLY_WINDOW then return end
      if not self:OpenSession(peer) then return end
   end

   local first = message.Bucket * P.LeavesPerBucket
   local differ = P.Diff(self:GetIndex():LeafSums(message.Bucket), message.LeafSums, P.LeavesPerBucket)
   if #differ == 0 then return end

   local leaves = {}
   for i, offset in ipairs(differ) do
      leaves[i] = first + offset
      self:EnqueueData(peer, first + offset)
   end
   for _, text in ipairs(P.EncodeRequest(self.houseKey, leaves)) do
      self:Enqueue(text, "WHISPER", peer)
   end
end

function Exchange:OnRequest(peer, message)
   if not self:HasSession(peer) then return end
   for _, leaf in ipairs(message.Leaves) do
      if leaf >= 0 and leaf < P.Leaves then self:EnqueueData(peer, leaf) end
   end
end

-- WARN: entries stamped in the future would win every later merge, so they are dropped.
function Exchange:OnData(peer, message)
   if not self:HasSession(peer) then return end
   self:OpenSession(peer)

   local index = self:GetIndex()
   local timer = nite:StartTimer("Sync.Exchange.OnData")
   local limit = GetServerTime() + MAX_FUTURE_SKEW
   local changed = 0
   for _, e in ipairs(message.Entries) do
      self.stats.Received = self.stats.Received + 1
      if e.Time <= limit then
         local stored, newest, previous, point = self:ScanData():AddRemote(self.houseKey, e.Key, peer, e)
         if stored then changed = changed + 1 end
         if newest then
            self.view[e.Key] = point
            index:Update(e.Key, previous, point)
         end
      end
   end
   timer:Stop()

   if changed > 0 then
      self.stats.Merged = self.stats.Merged + changed
      self:ScanData():NotifyUpdated(self.houseKey, changed, addonName)
   end
end

local Handlers = {
   [SyncMessage.Leaves]  = Exchange.OnLeaves,
   [SyncMessage.Request] = Exchange.OnRequest,
   [SyncMessage.Data]    = Exchange.OnData,
}

function Exchange:CHAT_MSG_ADDON(prefix, text, channel, sender)
   if prefix ~= P.Prefix then return end

   local peer = FullName(sender)
   if peer == self.playerName then return end

   local message = P.Decode(text)
   if not message or message.Version ~= P.Version or message.House ~= self.houseKey then return end

   if message.Type == SyncMessage.Hello then
      if channel ~= "WHISPER" then self:OnHello(peer, message, channel) end
   elseif channel == "WHISPER" then
      Handlers[message.Type](self, peer, message)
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
   self.indexDirty = true

   if not self.prefixRegistered then
      RegisterAddonMessagePrefix(P.Prefix)
      self.prefixRegistered = true
   end
   for _, event in ipairs(EVENTS) do
      self:RegisterEvent(event, self[event])
   end
   self:RegisterMessage("ScanDataUpdated", self.OnScanDataUpdated)

   self:NewTicker(PUMP_INTERVAL, self.Pump)
   self.announceTicker = self:NewTicker(self.config.AnnounceInterval, self.Announce)
   -- WARN: random first delay so a guild logging in together does not announce at once.
   self:ScheduleAnnounce(15 + random() * 30)
end

function Exchange:ApplyConfig()
   self.announceTicker:Cancel()
   self.announceTicker = self:NewTicker(self.config.AnnounceInterval, self.Announce)
end

-- WARN: an addon message prefix cannot be unregistered; a disabled module just ignores its messages.
function Exchange:OnDisable()
   self.announceTicker, self.announceTimer = nil, nil
   wipe(self.control)
   wipe(self.data)
   wipe(self.pending)
   wipe(self.sessions)
end

---------------------------------------------------------------------------
-- /nite sync
---------------------------------------------------------------------------

function Exchange:PrintStatus()
   if not self.isEnabled then return nite:Print("Sync is off (/nite sync on)") end
   local index = self:GetIndex()
   nite:Print("Sync on - house", self.houseKey or "?", "- entries", index.count)
   nite:Print("Sessions", self:ActiveSessions(), "- queued", #self.control, "control,", #self.data, "leaf transfers")
   nite:Print("Sent", self.stats.Sent, "messages - received", self.stats.Received,
      "entries, merged", self.stats.Merged)
end

-- WARN: owned by the Sync module, not the Exchange component, so "/nite sync on" works while Exchange is off.
nite:RegisterCommand("sync", function(arg)
   arg = (arg or ""):lower()
   if arg == "now" then
      if not Exchange:Announce() then nite:Print("Sync: off, or not in a guild or group.") end
   elseif arg == "on" or arg == "off" then
      local ok, reason
      if arg == "on" then
         ok, reason = nite:EnableComponent(Exchange)
      else
         ok, reason = nite:DisableComponent(Exchange)
      end
      nite:Print("Sync", ok and arg or tostring(reason))
   else
      Exchange:PrintStatus()
   end
end, "sync [now | on | off]", Exchange.module)
