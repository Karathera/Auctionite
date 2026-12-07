local _, ns = ...

local nite = Auctionite
local P = ns.Protocol
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type fun(status: string, progress: string?, source: string?, hash: string?, reason: string?)
local LogEvent = ns.LogEvent
---@type fun(scanner: string, time: integer, class: integer): string
local ClassName = ns.ClassName
---@type fun(peers: table<string, any>): string
local FromPeers = ns.FromPeers
---@type fun(): number
local Now = ns.Now
---@type fun(scanner: string, time: integer): string
local ScanName = ns.ScanName
---@type fun(scanKey: string, class: integer): string
local ClassKey = ns.ClassKey

local WANT_DELAY       = 5
local WANT_TIMEOUT     = 120
local INCOMING_TIMEOUT = 300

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
         local scanner, timeText, classText = key:match("^(.+)~(%d+)~(%-?%d+)$")
         local time, class = tonumber(timeText) --[[@as integer]], tonumber(classText) --[[@as integer]]
         LogEvent("GAVE_UP", ("%d/%d points"):format(incoming.N, incoming.Count),
            ClassName(scanner, time, class) .. FromPeers(incoming.Peers),
            self:HashOf(false, scanner, time, class, incoming.Count),
            ("incomplete after %d s"):format(INCOMING_TIMEOUT))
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
            if self:WantsClass(class) and self.complete[classKey] ~= count and self.verifying[classKey] ~= count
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
      LogEvent("ASKED", ("%d classes"):format(#ask.Classes),
         ("%s classes %s from %s on %s"):format(ScanName(ask.Scanner, ask.Time), table.concat(ask.Classes, " "),
            ask.Holder, ask.Channel), nil, ask.Previous and ("no answer from " .. ask.Previous))
      for _, text in ipairs(P.EncodeWant(self.houseKey, ask.Holder, ask.Scanner, wants)) do
         self:Enqueue(text, ask.Channel)
      end
   end
end
