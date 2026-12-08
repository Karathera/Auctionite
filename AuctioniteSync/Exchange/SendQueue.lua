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
---@type fun(status: string, progress: string?, source: string?, hash: string?, reason: string?)
local LogEvent = ns.LogEvent
---@type fun(scanner: string, time: integer, class: integer): string
local ClassName = ns.ClassName
---@type fun(scanner: string, time: integer): string
local ScanKey = ns.ScanKey
---@type fun(): number
local Now = ns.Now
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
      return LogEvent("DROPPED", nil, ClassName(scanner, time, class) .. " to " .. (target or channel), nil,
         ("queue full (MaxQueue %d)"):format(self.config.MaxQueue))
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
---@param item table a control message or a data job
---@return string
local function SendProgress(self, item)
   if item == self.control[1] then return "1 message" end
   return ("%d/%d messages"):format(item.Next - 1, #item.Messages)
end

---@param self Auctionite.Exchange
---@param item table a control message or a data job
---@return string
local function SendSource(self, item)
   local to = " to " .. (item.Target or item.Channel)
   if item == self.control[1] then return "control" .. to end
   return ClassName(item.Scanner, item.Time, item.Class) .. to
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
      job.Hash = self:HashOf(job.Local, job.Scanner, job.Time, job.Class, #records)
      if not job.Messages[1] then
         LogEvent("DROPPED", SendProgress(self, job), SendSource(self, job), job.Hash, "no points to send")
      end
   end)
end

--- The hash of one scan class: own hashes by point count, others as their scanner announced them.
---@param isLocal boolean
---@param scanner string
---@param time integer
---@param class integer
---@param count integer
---@return string?
function Exchange:HashOf(isLocal, scanner, time, class, count)
   if isLocal then return self.hashes[time .. "~" .. class .. "~" .. count] end
   local heard = self.heard[ScanKey(scanner, time)]
   return heard and heard.Hashes and heard.Hashes[class]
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
         LogEvent("SENT", ("%d/%d messages"):format(#item.Messages, #item.Messages),
            ClassName(item.Scanner, item.Time, item.Class) .. " to " .. (item.Target or item.Channel), item.Hash)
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
         LogEvent("PAUSED", ("%d queued"):format(#self.control + #self.data), "send queue", nil, reason)
      end
      return
   end
   if self.pausedFor then
      self.pausedFor = nil
      LogEvent("RESUMED", nil, "send queue")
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
            LogEvent("DROPPED", SendProgress(self, item), SendSource(self, item), item.Hash,
               ("throttled %d times"):format(MAX_RETRIES))
            DropItem(self, item)
         end
         return
      else
         LogEvent("FAILED", SendProgress(self, item), SendSource(self, item), item.Hash)
         DropItem(self, item)
      end
   end
end
