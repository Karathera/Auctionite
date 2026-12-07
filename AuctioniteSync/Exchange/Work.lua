local _, ns = ...

local nite = Auctionite
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type fun(status: string, progress: string?, source: string?, hash: string?, reason: string?)
local LogEvent = ns.LogEvent

-- WARN: SHA-256 over a 7,000-point scan took about 336 ms in one frame on Forever (in game, 2026-12-05), a freeze
-- the player feels. Hashing, encoding and storing scans run in one queue instead, within the core's max frame time
-- (nite:GetMaxFrameTime) and at most WORK_BATCH items across all jobs per frame, so a frame stays short even when
-- the clock shows no time passing.
local WORK_BATCH = 200

---------------------------------------------------------------------------
-- Work spread over frames
---------------------------------------------------------------------------

--- Queues a job that runs a few items per frame, sharing one budget with the other jobs. load() runs when the job
--- reaches the front and returns the items; each(item) runs once per item, in order; done(self, ms, frames) runs
--- after the last item.
---@param label string the timer label
---@param load fun(): any[]
---@param each fun(item: any)
---@param done fun(self: Auctionite.Exchange, ms: number, frames: integer)
function Exchange:QueueWork(label, load, each, done)
   self.workJobs[#self.workJobs + 1] = { Label = label, Load = load, Each = each, Done = done, Next = 1 }
   self:ScheduleWorkStep()
end

function Exchange:ScheduleWorkStep()
   if self.workTimer then return end
   self.workTimer = self:After(0, function()
      self.workTimer = nil
      self:WorkStep()
   end)
end

-- WARN: in combat no work runs and no timer is kept; PLAYER_REGEN_ENABLED starts it again where it stopped.
function Exchange:WorkStep()
   if InCombatLockdown() then
      if not self.workPaused then
         self.workPaused = true
         LogEvent("PAUSED", ("%d jobs"):format(#self.workJobs), "work queue", nil, "in combat")
      end
      return
   end
   local frame = nite:StartTimer("Sync.Exchange.WorkFrame")
   local count, touched, budget = 0, nil, nite:GetMaxFrameTime()
   while self.workJobs[1] and count < WORK_BATCH and frame:Elapsed() < budget do
      local job = self.workJobs[1]
      if touched ~= job then
         touched = job
         job.Frames = (job.Frames or 0) + 1
      end
      if not job.Items then
         job.Timer = nite:StartTimer(job.Label)
         job.Items = job.Load()
      end
      local item = job.Items[job.Next]
      if item ~= nil then
         job.Next = job.Next + 1
         count = count + 1
         job.Each(item)
      else
         table.remove(self.workJobs, 1)
         job.Done(self, job.Timer:Stop(), job.Frames)
      end
   end
   frame:Stop()
   if self.workJobs[1] then self:ScheduleWorkStep() end
end

function Exchange:PLAYER_REGEN_ENABLED()
   if not self.workPaused then return end
   self.workPaused = nil
   LogEvent("RESUMED", ("%d jobs"):format(#self.workJobs), "work queue")
   self:ScheduleWorkStep()
end
