local _, ns = ...

local nite = Auctionite
local P = ns.Protocol
local Enums = nite.Enums
local min = math.min
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type fun(text: string, channel: string, target: string?): integer
local Send = ns.Send
---@type (fun(): boolean)?
local InChatMessagingLockdown = ns.InChatMessagingLockdown
---@type fun(text: string, ...: any)
local Log = ns.Log
---@type fun(): number
local Now = ns.Now
---@type fun(scanner: string, time: integer): string
local ScanName = ns.ScanName
---@type integer
local BURST = ns.BURST

local RATE             = 1
local MAX_RETRIES      = 5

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
         if not job.Encoding then self:EncodeJob(job) end
         return
      end
      local text = job.Messages[job.Next]
      if text then
         return job, text, job.Channel, job.Target
      end
      DropJob(self, 1)
   end
end

--- Queues the encoding of a data job's scan class, a few points per frame; the job is sent once it has messages.
---@param job table
function Exchange:EncodeJob(job)
   job.Encoding = true
   local sd, houseKey, scanner = self:ScanData(), self.houseKey, not job.Local and job.Scanner or nil
   local records = {}
   self:QueueWork("Sync.Exchange.EncodeScan", function()
      return sd:GetScanKeys(houseKey, scanner, job.Class)
   end, function(itemKey)
      local point = sd:GetScanPoint(houseKey, scanner, itemKey, job.Time)
      if point then records[#records + 1] = P.EncodeRecord(point) end
   end, function()
      job.Messages = P.PackScan(houseKey, job.Scanner, job.Time, job.Class, records)
      job.Next = 1
   end)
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
   -- WARN: resumes work paused for combat if PLAYER_REGEN_ENABLED came while InCombatLockdown() was still true.
   if self.workPaused and not InCombatLockdown() then self:PLAYER_REGEN_ENABLED() end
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
