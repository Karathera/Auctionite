local addonName = ...
local nite = Auctionite
local Auctions = nite.Module.Auctions

local DB_VERSION = 2
local DAY = 86400
local WEEK = 7 * DAY
local PRUNE_BATCH = 500

local Enums = {
   ScanRetention = { Tiered = 1, All = 2 },
}
nite:AddEnums(Enums)

local ScanData = Auctions:NewComponent("ScanData", {
   deps = { "AH" },
   description = "Scan data storage in AuctioniteDB (Scan and Stats will build on it)",
   defaults = { Retention = Enums.ScanRetention.Tiered, RawDays = 7, DailyDays = 90 },
})

-- WARN: no data migrations before 1.0. Version 1 kept one newest-wins entry per item with no sender; it is dropped.
ScanData.Migrations = {
   [1] = function(saved) saved.ScanData = {} end,
}

-- WARN: AuctioniteDB belongs to this module's toc, so it only exists once AuctioniteAuctions has loaded.
function ScanData:OnInitialize()
   self.db = nite:InitSavedVariable("AuctioniteDB", DB_VERSION, { ScanData = {} }, self.Migrations)
end

-- Data is kept per house key (realm and house, see AH:GetHouseKey). Local holds the player's own scans and is
-- written only by AddLocal; Remote[itemKey][sender] holds received points and is written only by AddRemote.
function ScanData:Get(houseKey)
   houseKey = houseKey or Auctions.AH:GetHouseKey()
   local all = self.db.ScanData
   local house = all[houseKey]
   if not house then
      house = { Local = {}, Remote = {} }
      all[houseKey] = house
   end
   return house, houseKey
end

---------------------------------------------------------------------------
-- Series: one array per field, the same index in each is one point
---------------------------------------------------------------------------

ScanData.PointFields = { "Time", "MinPrice", "MedianPrice", "Quantity", "Auctions" }
local FIELDS = ScanData.PointFields

local function NewSeries()
   local series = {}
   for _, field in ipairs(FIELDS) do series[field] = {} end
   return series
end

local function IsPoint(point)
   if type(point) ~= "table" then return false end
   for _, field in ipairs(FIELDS) do
      if type(point[field]) ~= "number" then return false end
   end
   return true
end

local function CopyPoint(point)
   local copy = {}
   for _, field in ipairs(FIELDS) do copy[field] = point[field] end
   return copy
end

function ScanData.GetPoint(series, i)
   if not series or not series.Time[i] then return nil end
   local point = {}
   for _, field in ipairs(FIELDS) do point[field] = series[field][i] end
   return point
end

function ScanData.GetLatest(series)
   return series and ScanData.GetPoint(series, #series.Time)
end

-- WARN: a series stays in time order with one point per time, so a point received twice is stored once and an
-- older point received later goes into its place in the history.
local function Insert(series, point)
   local times = series.Time
   local i = #times
   while i > 0 and times[i] > point.Time do i = i - 1 end
   if i > 0 and times[i] == point.Time then return false end
   for _, field in ipairs(FIELDS) do table.insert(series[field], i + 1, point[field]) end
   return true
end

-- Last-writer-wins order of points: newer Time, then the first field that differs, larger wins.
function ScanData.IsNewer(current, point)
   if not current then return true end
   for _, field in ipairs(FIELDS) do
      if point[field] ~= current[field] then return point[field] > current[field] end
   end
   return false
end

-- Index of the first point at or after time, by binary search; #Time + 1 if none.
local function FirstAtOrAfter(times, time)
   local lo, hi = 1, #times + 1
   while lo < hi do
      local mid = math.floor((lo + hi) / 2)
      if times[mid] < time then lo = mid + 1 else hi = mid end
   end
   return lo
end

-- A new series with the points of series whose Time is within [from, to]; nil bounds are open.
function ScanData.SliceSeries(series, from, to)
   local slice = NewSeries()
   if not series then return slice end
   local times = series.Time
   local i = from and FirstAtOrAfter(times, from) or 1
   while times[i] and (not to or times[i] <= to) do
      for _, field in ipairs(FIELDS) do slice[field][#slice[field] + 1] = series[field][i] end
      i = i + 1
   end
   return slice
end

---------------------------------------------------------------------------
-- Retention
---------------------------------------------------------------------------

-- WARN: thinning keeps real points only, never averages: outside the raw window a point stays if it is the last
-- of its day (or week, past DailyDays) among the points after it. A day still covered by a raw point keeps only
-- that point until it ages out.
function ScanData.ThinSeries(series, now, rawDays, dailyDays)
   local times = series.Time
   local rawFrom, dailyFrom = now - rawDays * DAY, now - dailyDays * DAY
   local keep, removed = {}, 0
   for i = 1, #times do
      local t = times[i]
      local width = t >= dailyFrom and DAY or WEEK
      local nextTime = times[i + 1]
      keep[i] = t >= rawFrom or not nextTime or math.floor(t / width) ~= math.floor(nextTime / width)
      if not keep[i] then removed = removed + 1 end
   end
   if removed == 0 then return 0 end
   for _, field in ipairs(FIELDS) do
      local old, new = series[field], {}
      for i = 1, #old do
         if keep[i] then new[#new + 1] = old[i] end
      end
      series[field] = new
   end
   return removed
end

function ScanData:Thin(series)
   local config = self.config
   if config.Retention ~= Enums.ScanRetention.Tiered then return 0 end
   return ScanData.ThinSeries(series, GetServerTime(), config.RawDays, config.DailyDays)
end

local function EachSeries(db, fn)
   for _, house in pairs(db.ScanData) do
      for _, series in pairs(house.Local) do fn(series) end
      for _, senders in pairs(house.Remote) do
         for _, series in pairs(senders) do fn(series) end
      end
   end
end

-- WARN: series that get no new points are only thinned here, so a long history is pruned over several frames
-- instead of in one login hitch.
function ScanData:Prune()
   local queue = {}
   EachSeries(self.db, function(series) queue[#queue + 1] = series end)
   local position = 1
   local total = nite:StartTimer("Auctions.ScanData.Prune")
   local function Step()
      local frame = nite:StartTimer("Auctions.ScanData.PruneFrame")
      local last = math.min(position + PRUNE_BATCH - 1, #queue)
      for i = position, last do self:Thin(queue[i]) end
      position = last + 1
      frame:Stop()
      if position <= #queue then self:After(0, Step) else total:Stop() end
   end
   Step()
end

function ScanData:OnEnable()
   self:Prune()
end

local function Newest(house, itemKey)
   local best = ScanData.GetLatest(house.Local[itemKey])
   for _, series in pairs(house.Remote[itemKey] or {}) do
      local latest = ScanData.GetLatest(series)
      if ScanData.IsNewer(best, latest) then best = latest end
   end
   return best
end

---------------------------------------------------------------------------
-- Writing and reading
---------------------------------------------------------------------------

function ScanData:AddLocal(houseKey, itemKey, point)
   assert(IsPoint(point), "AddLocal: point needs a number in every field of ScanData.PointFields")
   local own = self:Get(houseKey).Local
   local series = own[itemKey] or NewSeries()
   if not Insert(series, point) then return false end
   self:Thin(series)
   if series.Time[FirstAtOrAfter(series.Time, point.Time)] ~= point.Time then return false end
   own[itemKey] = series
   return true
end

-- WARN: returns copies, so the previous newest point stays valid after the series changes.
function ScanData:AddRemote(houseKey, itemKey, sender, point)
   if not IsPoint(point) then return false, false end
   local house = self:Get(houseKey)
   local previous = Newest(house, itemKey)
   local senders = house.Remote[itemKey] or {}
   local series = senders[sender] or NewSeries()
   if not Insert(series, point) then return false, false end
   -- WARN: a point the retention rule would drop at once is not stored, or a peer could resend it forever.
   self:Thin(series)
   if series.Time[FirstAtOrAfter(series.Time, point.Time)] ~= point.Time then return false, false end
   senders[sender] = series
   house.Remote[itemKey] = senders
   local added = CopyPoint(point)
   if ScanData.IsNewer(previous, added) then return true, true, previous, added end
   return true, false
end

function ScanData:GetPoints(houseKey, itemKey, from, to, sender)
   local house = self:Get(houseKey)
   local series
   if sender then
      series = house.Remote[itemKey] and house.Remote[itemKey][sender]
   else
      series = house.Local[itemKey]
   end
   return ScanData.SliceSeries(series, from, to)
end

function ScanData:GetNewest(houseKey, itemKey)
   return Newest(self:Get(houseKey), itemKey)
end

-- WARN: the newest view orders points by IsNewer alone, never Local first, so every peer computes the same view
-- and Sync converges. Preferring local data is for Stats.
function ScanData:GetNewestAll(houseKey)
   local house = self:Get(houseKey)
   local view = {}
   for itemKey, series in pairs(house.Local) do view[itemKey] = ScanData.GetLatest(series) end
   for itemKey, senders in pairs(house.Remote) do
      for _, series in pairs(senders) do
         local latest = ScanData.GetLatest(series)
         if ScanData.IsNewer(view[itemKey], latest) then view[itemKey] = latest end
      end
   end
   return view
end

function ScanData:NotifyUpdated(houseKey, count, source)
   nite:SendMessage("ScanDataUpdated", houseKey, count, source or addonName)
end
