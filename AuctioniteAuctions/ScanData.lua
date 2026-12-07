local addonName = ...
local nite = Auctionite
local Auctions = nite.Module.Auctions

local DB_VERSION = 2
local DAY = 86400
local WEEK = 7 * DAY
local PRUNE_BATCH = 500
-- WARN: points stay in the arrays for a day, then Prune packs them, whatever RawDays is. Arrays cost about 139
-- bytes per point in game, so a raw week in arrays was most of the memory; a day keeps late points of today
-- (a second scan, a relayed point) from unpacking the series.
local SEAL_AGE = DAY

local Enums = {
   ScanRetention = { Tiered = 1, All = 2 },
}
nite:AddEnums(Enums)

---@class Auctionite.ScanData : Auctionite.Component
---@field db table AuctioniteDB
---@field PointFields string[] the fields of a point, in wire order
---@field scanIndex table? GetScanIndex per house key
local ScanData = Auctions:NewComponent("ScanData", {
   deps = { "AH" },
   description = "Scan data storage in AuctioniteDB (Scan and Stats will build on it)",
   defaults = { Retention = Enums.ScanRetention.Tiered, RawDays = 7, DailyDays = 90 },
})

-- WARN: no data migrations before 1.0. Version 1 kept one newest-wins entry per item with no source; it is dropped.
ScanData.Migrations = {
   [1] = function(saved) saved.ScanData = {} end,
}

-- WARN: AuctioniteDB belongs to this module's toc, so it only exists once AuctioniteAuctions has loaded.
function ScanData:OnInitialize()
   self.db = nite:InitSavedVariable("AuctioniteDB", DB_VERSION, { ScanData = {} }, self.Migrations)
end

--- Data is kept per house key (realm and house, see AH:GetHouseKey). Local holds the player's own scans and is
--- written only by AddLocal; Remote[itemKey][scanner] holds received points under the player who scanned them and
--- is written only by AddRemote.
---@param houseKey string? the current house when nil
---@return table # the house: { Local, Remote }
---@return string # the house key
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
-- Series: one array per field, the same index in each is one point; points older than a day are in Packed
---------------------------------------------------------------------------

---@class Auctionite.ScanPoint
---@field Time integer server time of the scan
---@field MinPrice number copper
---@field MedianPrice number copper
---@field Quantity number
---@field Auctions number
---@field ItemKey string? set by the scan readers

---@class Auctionite.Series
---@field Time integer[] ascending
---@field MinPrice number[]
---@field MedianPrice number[]
---@field Quantity number[]
---@field Auctions number[]
---@field Packed string? points older than a day, newest first

---@class Auctionite.Scan
---@field Scanner string? nil for the player's own scan
---@field Time integer
---@field Classes table<integer, integer> item class to points
---@field Hashes table<integer, string>? Sync: own scan hashes per class
---@field Key string? Sync: the scan key
---@field Points integer? Sync: points over every class

ScanData.PointFields = { "Time", "MinPrice", "MedianPrice", "Quantity", "Auctions" }
local FIELDS = ScanData.PointFields

---@return Auctionite.Series
local function NewSeries()
   local series = {}
   for _, field in ipairs(FIELDS) do series[field] = {} end
   return series
end

---@param point any
---@return boolean # a table with a number in every point field
local function IsPoint(point)
   if type(point) ~= "table" then return false end
   for _, field in ipairs(FIELDS) do
      if type(point[field]) ~= "number" then return false end
   end
   return true
end

---@param point Auctionite.ScanPoint
---@return Auctionite.ScanPoint
local function CopyPoint(point)
   local copy = {}
   for _, field in ipairs(FIELDS) do copy[field] = point[field] end
   return copy
end

--- Point i of the series' arrays (the points not packed).
---@param series Auctionite.Series?
---@param i integer
---@return Auctionite.ScanPoint?
function ScanData.GetPoint(series, i)
   if not series or not series.Time[i] then return nil end
   local point = {}
   for _, field in ipairs(FIELDS) do point[field] = series[field][i] end
   return point
end

---@param series Auctionite.Series?
---@return Auctionite.ScanPoint?
function ScanData.GetLatest(series)
   return series and ScanData.GetPoint(series, #series.Time)
end

-- WARN: a series stays in time order with one point per time, so a point received twice is stored once and an
-- older point received later goes into its place in the history.
---@param series Auctionite.Series
---@param point Auctionite.ScanPoint
---@return boolean # false when the time is taken
local function Insert(series, point)
   local times = series.Time
   local i = #times
   while i > 0 and times[i] > point.Time do i = i - 1 end
   if i > 0 and times[i] == point.Time then return false end
   for _, field in ipairs(FIELDS) do table.insert(series[field], i + 1, point[field]) end
   return true
end

--- Last-writer-wins order of points: newer Time, then the first field that differs, larger wins.
---@param current Auctionite.ScanPoint?
---@param point Auctionite.ScanPoint
---@return boolean # point wins
function ScanData.IsNewer(current, point)
   if not current then return true end
   for _, field in ipairs(FIELDS) do
      if point[field] ~= current[field] then return point[field] > current[field] end
   end
   return false
end

--- Index of the first point at or after time, by binary search; #Time + 1 if none.
---@param times integer[] sorted
---@param time integer
---@return integer
local function FirstAtOrAfter(times, time)
   local lo, hi = 1, #times + 1
   while lo < hi do
      local mid = math.floor((lo + hi) / 2)
      if times[mid] < time then lo = mid + 1 else hi = mid end
   end
   return lo
end

---------------------------------------------------------------------------
-- Packed blocks: one string per series, newest point first, each point base-36 differences from its neighbour
---------------------------------------------------------------------------

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local ONE, PAIR = {}, {}
for i = 0, 35 do ONE[i] = DIGITS:sub(i + 1, i + 1) end
for i = 0, 1295 do PAIR[i] = ONE[math.floor(i / 36)] .. ONE[i % 36] end
local POW6 = 36 ^ 6

---@param v integer not negative
---@return string
local function Unsigned36(v)
   if v < 36 then return ONE[v] end
   if v < 1296 then return PAIR[v] end
   local low = v % 1296
   return Unsigned36((v - low) / 1296) .. PAIR[low]
end

-- WARN: 0 is written as nothing; most differences between two points of an item are 0.
---@param v integer
---@return string # base 36, "" for 0
local function ToB36(v)
   if v == 0 then return "" end
   if v < 0 then return "-" .. Unsigned36(-v) end
   return Unsigned36(v)
end

-- WARN: Lua 5.1 tonumber(s, 36) goes through strtoul, which is 32 bits on Windows, so prices over 2^32 copper
-- are read six digits (under 2^32) at a time.
---@param text string base 36 digits
---@return number
local function Parse36(text)
   local n = #text
   if n <= 6 then return tonumber(text, 36) end
   return Parse36(text:sub(1, n - 6)) * POW6 + tonumber(text:sub(n - 5), 36)
end

---@param text string as ToB36 writes it
---@return number
local function FromB36(text)
   if text == "" then return 0 end
   if text:byte(1) == 45 then return -Parse36(text:sub(2)) end
   return Parse36(text)
end

ScanData.ToB36, ScanData.FromB36 = ToB36, FromB36

-- WARN: the record pattern and DecodeInto spell out the five PointFields for speed; change them together.
ScanData:Assert(#FIELDS == 5, "the packed record format expects five point fields")
local RECORD = "([^,;]*),([^,;]*),([^,;]*),([^,;]*),([^,;]*)"

-- WARN: a block is newest first: the first record is the newest packed point as it is, each later record the
-- next older point as differences from the record before it (newer minus older, so times stay positive). Recent
-- timeframes, which Stats reads for every item, decode only the start of the string.

--- Records for array points last down to first, the first of them absolute.
---@param series Auctionite.Series
---@param first integer
---@param last integer
---@return string[] # records
local function EncodeNewestFirst(series, first, last)
   local records = {}
   for i = last, first, -1 do
      local values = {}
      for f, field in ipairs(FIELDS) do
         local array = series[field]
         values[f] = ToB36(i == last and array[i] or array[i + 1] - array[i])
      end
      records[#records + 1] = table.concat(values, ",")
   end
   return records
end

--- Appends the packed points with Time within [from, to] to the arrays of out, oldest first.
---@param text string a packed block
---@param out Auctionite.Series
---@param from integer?
---@param to integer?
local function DecodeInto(text, out, from, to)
   local t1, t2, t3, t4, t5, n = {}, {}, {}, {}, {}, 0
   local v1, v2, v3, v4, v5
   for d1, d2, d3, d4, d5 in text:gmatch(RECORD) do
      if v1 then
         v1, v2, v3, v4, v5 = v1 - FromB36(d1), v2 - FromB36(d2), v3 - FromB36(d3), v4 - FromB36(d4), v5 - FromB36(d5)
      else
         v1, v2, v3, v4, v5 = FromB36(d1), FromB36(d2), FromB36(d3), FromB36(d4), FromB36(d5)
      end
      if from and v1 < from then break end
      if not to or v1 <= to then
         n = n + 1
         t1[n], t2[n], t3[n], t4[n], t5[n] = v1, v2, v3, v4, v5
      end
   end
   local f1, f2, f3, f4, f5 = out[FIELDS[1]], out[FIELDS[2]], out[FIELDS[3]], out[FIELDS[4]], out[FIELDS[5]]
   for i = n, 1, -1 do
      local k = #f1 + 1
      f1[k], f2[k], f3[k], f4[k], f5[k] = t1[i], t2[i], t3[i], t4[i], t5[i]
   end
end

---@param series Auctionite.Series a series with Packed
---@return number
local function NewestPackedTime(series)
   return FromB36(series.Packed:match("^[^,;]*"))
end

-- WARN: sealing puts the new points in front and rewrites only the old first record, which becomes differences
-- from the oldest new point; the rest of the string is kept as it is. The newest point always stays in the
-- arrays, so reading it never decodes.
---@param series Auctionite.Series
---@param before integer seal points with an earlier Time
---@return integer # the points sealed
local function Seal(series, before)
   local times = series.Time
   local last = math.min(FirstAtOrAfter(times, before) - 1, #times - 1)
   if last < 1 then return 0 end
   local records = EncodeNewestFirst(series, 1, last)
   local old = series.Packed
   if old then
      local first, rest = old:match("^([^;]*);?(.*)$")
      local newest = { first:match(RECORD) }
      local values = {}
      for f, field in ipairs(FIELDS) do values[f] = ToB36(series[field][1] - FromB36(newest[f])) end
      records[#records + 1] = table.concat(values, ",")
      if rest ~= "" then records[#records + 1] = rest end
   end
   series.Packed = table.concat(records, ";")
   for _, field in ipairs(FIELDS) do
      local array, kept = series[field], {}
      for i = last + 1, #array do kept[#kept + 1] = array[i] end
      series[field] = kept
   end
   return last
end

---@param series Auctionite.Series
local function Unpack(series)
   if not series.Packed then return end
   local full = NewSeries()
   DecodeInto(series.Packed, full)
   for _, field in ipairs(FIELDS) do
      local target = full[field]
      for _, v in ipairs(series[field]) do target[#target + 1] = v end
      series[field] = target
   end
   series.Packed = nil
end

ScanData.SealSeries, ScanData.UnpackSeries, ScanData.NewestPackedTime = Seal, Unpack, NewestPackedTime

--- A new series with the points of series whose Time is within [from, to]; nil bounds are open.
---@param series Auctionite.Series?
---@param from integer?
---@param to integer?
---@return Auctionite.Series
function ScanData.SliceSeries(series, from, to)
   local slice = NewSeries()
   if not series then return slice end
   local times = series.Time
   if series.Packed and (not from or from < times[1]) then DecodeInto(series.Packed, slice, from, to) end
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
-- that point until it ages out. Only the arrays are thinned; packed points wait for the weekly re-thin.
---@param series Auctionite.Series
---@param now integer server time
---@param rawDays number
---@param dailyDays number
---@return integer # the points removed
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

---@param series Auctionite.Series
---@return integer # the points removed
function ScanData:Thin(series)
   local config = self.config
   if config.Retention ~= Enums.ScanRetention.Tiered then return 0 end
   return ScanData.ThinSeries(series, GetServerTime(), config.RawDays, config.DailyDays)
end

---@param db table AuctioniteDB
---@param fn fun(series: Auctionite.Series)
local function EachSeries(db, fn)
   for _, house in pairs(db.ScanData) do
      for _, series in pairs(house.Local) do fn(series) end
      for _, scanners in pairs(house.Remote) do
         for _, series in pairs(scanners) do fn(series) end
      end
   end
end

--- Thins a series and seals its points older than SEAL_AGE; rethin first unpacks the block so packed points are
--- thinned to daily and weekly.
---@param series Auctionite.Series
---@param rethin boolean?
---@return integer # the points sealed
function ScanData:Compact(series, rethin)
   if rethin then Unpack(series) end
   self:Thin(series)
   return Seal(series, GetServerTime() - SEAL_AGE)
end

-- WARN: series that get no new points are only thinned here, so a long history is pruned over several frames
-- (at most PRUNE_BATCH series per frame, within the core's max frame time) instead of in one login hitch.
-- Unpacking costs a full decode and encode, so packed blocks are re-thinned once a week or after a retention
-- change, not at every login.
function ScanData:Prune()
   local db = self.db
   local now = GetServerTime()
   local rethin = self.config.Retention == Enums.ScanRetention.Tiered
      and (not db.ThinnedAt or now - db.ThinnedAt >= WEEK)
   local queue = {}
   EachSeries(db, function(series) queue[#queue + 1] = series end)
   local position = 1
   local total = nite:StartTimer("Auctions.ScanData.Prune")
   local function Step()
      local frame = nite:StartTimer("Auctions.ScanData.PruneFrame")
      local last, budget = math.min(position + PRUNE_BATCH - 1, #queue), nite:GetMaxFrameTime()
      while position <= last and frame:Elapsed() < budget do
         self:Compact(queue[position], rethin)
         position = position + 1
      end
      frame:Stop()
      if position <= #queue then return self:After(0, Step) end
      total:Stop()
      if rethin then db.ThinnedAt = now end
   end
   Step()
end

function ScanData:OnEnable()
   self:Prune()
end

function ScanData:ApplyConfig()
   self.db.ThinnedAt = nil
   self.scanIndex = nil
   self:Prune()
end

---@param house table
---@param itemKey string
---@return Auctionite.ScanPoint?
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

--- Inserts and thins; true if the point is stored. A point not newer than the newest packed point
--- unpacks the series, which stays unpacked until the next Prune.
---@param series Auctionite.Series
---@param point Auctionite.ScanPoint
---@return boolean
function ScanData:Store(series, point)
   if series.Packed and point.Time <= NewestPackedTime(series) then Unpack(series) end
   if not Insert(series, point) then return false end
   self:Thin(series)
   return series.Time[FirstAtOrAfter(series.Time, point.Time)] == point.Time
end

---@param houseKey string? the current house when nil
---@param itemKey string
---@param point Auctionite.ScanPoint
---@return boolean # the point is stored
function ScanData:AddLocal(houseKey, itemKey, point)
   self:Assert(IsPoint(point), "AddLocal: point needs a number in every field of PointFields")
   local house, key = self:Get(houseKey)
   local series = house.Local[itemKey] or NewSeries()
   if not self:Store(series, point) then return false end
   house.Local[itemKey] = series
   self:IndexPoint(key, nil, itemKey, point.Time)
   return true
end

-- WARN: returns copies, so the previous newest point stays valid after the series changes.
---@param houseKey string? the current house when nil
---@param itemKey string
---@param scanner string
---@param point Auctionite.ScanPoint
---@return boolean # the point is stored
---@return boolean # the point is the item's newest now
---@return Auctionite.ScanPoint? # the previous newest point, when newest
---@return Auctionite.ScanPoint? # a copy of point, when newest
function ScanData:AddRemote(houseKey, itemKey, scanner, point)
   if not IsPoint(point) then return false, false end
   local house, key = self:Get(houseKey)
   local previous = Newest(house, itemKey)
   local scanners = house.Remote[itemKey] or {}
   local series = scanners[scanner] or NewSeries()
   -- WARN: a point the retention rule would drop at once is not stored, or a peer could resend it forever.
   if not self:Store(series, point) then return false, false end
   scanners[scanner] = series
   house.Remote[itemKey] = scanners
   self:IndexPoint(key, scanner, itemKey, point.Time)
   local added = CopyPoint(point)
   if ScanData.IsNewer(previous, added) then return true, true, previous, added end
   return true, false
end

---@param houseKey string? the current house when nil
---@param itemKey string
---@param from integer?
---@param to integer?
---@param scanner string? nil for the player's own scans
---@return Auctionite.Series
function ScanData:GetPoints(houseKey, itemKey, from, to, scanner)
   local house = self:Get(houseKey)
   local series
   if scanner then
      series = house.Remote[itemKey] and house.Remote[itemKey][scanner]
   else
      series = house.Local[itemKey]
   end
   return ScanData.SliceSeries(series, from, to)
end

---@param houseKey string? the current house when nil
---@param itemKey string
---@return Auctionite.ScanPoint?
function ScanData:GetNewest(houseKey, itemKey)
   return Newest(self:Get(houseKey), itemKey)
end

-- WARN: the newest view orders points by IsNewer alone, never Local first, so every peer computes the same view
-- and Sync converges. Preferring local data is for Stats.
---@param houseKey string? the current house when nil
---@return table<string, Auctionite.ScanPoint> # item key to newest point
function ScanData:GetNewestAll(houseKey)
   local house = self:Get(houseKey)
   local view = {}
   for itemKey, series in pairs(house.Local) do view[itemKey] = ScanData.GetLatest(series) end
   for itemKey, scanners in pairs(house.Remote) do
      for _, series in pairs(scanners) do
         local latest = ScanData.GetLatest(series)
         if ScanData.IsNewer(view[itemKey], latest) then view[itemKey] = latest end
      end
   end
   return view
end

---------------------------------------------------------------------------
-- Scans: the points of one source that share a Time are one scan
---------------------------------------------------------------------------

-- WARN: the index key of the player's own scans; a scanner name is never empty.
local LOCAL = ""
local itemClasses = {}

--- Item class of an item key from the client's item database (no server query); -1 when the client does not
--- know the item.
---@param itemKey string
---@return integer
function ScanData.ItemClass(itemKey)
   local itemID = tonumber(itemKey:match("^%d+"))
   local class = itemID and itemClasses[itemID]
   if not class then
      class = itemID and select(6, nite.API.GetItemInfoInstant(itemID)) or -1
      if itemID then itemClasses[itemID] = class end
   end
   return class
end

---@param index table
---@param source string
---@param time integer
---@param class integer
local function Count(index, source, time, class)
   local times = index[source]
   if not times then times = {} index[source] = times end
   local classes = times[time]
   if not classes then classes = {} times[time] = classes end
   classes[class] = (classes[class] or 0) + 1
end

-- WARN: points younger than RawDays are never thinned, so a peer that holds a scan holds all of it and every copy
-- hashes alike. The index covers those points only; Sync's window cannot reach further.
---@param houseKey string? the current house when nil
---@return table<string, table<integer, table<integer, integer>>> # source, Time, class to points
function ScanData:GetScanIndex(houseKey)
   local house, key = self:Get(houseKey)
   self.scanIndex = self.scanIndex or {}
   local index = self.scanIndex[key]
   if index then return index end
   local timer = nite:StartTimer("Auctions.ScanData.BuildScanIndex")
   index = {}
   local from = GetServerTime() - self.config.RawDays * DAY
   for itemKey, series in pairs(house.Local) do
      local class = ScanData.ItemClass(itemKey)
      for _, time in ipairs(ScanData.SliceSeries(series, from).Time) do Count(index, LOCAL, time, class) end
   end
   for itemKey, scanners in pairs(house.Remote) do
      local class = ScanData.ItemClass(itemKey)
      for scanner, series in pairs(scanners) do
         for _, time in ipairs(ScanData.SliceSeries(series, from).Time) do Count(index, scanner, time, class) end
      end
   end
   self.scanIndex[key] = index
   timer:Stop()
   return index
end

--- Counts a stored point in the house's scan index, if the index has been built.
---@param houseKey string
---@param scanner string? nil for the player's own scans
---@param itemKey string
---@param time integer
function ScanData:IndexPoint(houseKey, scanner, itemKey, time)
   local index = self.scanIndex and self.scanIndex[houseKey]
   if index then Count(index, scanner or LOCAL, time, ScanData.ItemClass(itemKey)) end
end

--- Scans with Time at or after from, newest first: { Scanner = name, or nil for Local, Time, Classes = { [class] =
--- points } }.
---@param houseKey string? the current house when nil
---@param from integer?
---@return Auctionite.Scan[]
function ScanData:GetScans(houseKey, from)
   local scans = {}
   for source, times in pairs(self:GetScanIndex(houseKey)) do
      for time, classes in pairs(times) do
         if not from or time >= from then
            local copy = {}
            for class, count in pairs(classes) do copy[class] = count end
            scans[#scans + 1] = { Scanner = source ~= LOCAL and source or nil, Time = time, Classes = copy }
         end
      end
   end
   table.sort(scans, function(a, b)
      if a.Time ~= b.Time then return a.Time > b.Time end
      return (a.Scanner or "") < (b.Scanner or "")
   end)
   return scans
end

--- The item keys holding points of one source (scanner nil for Local) in one item class (nil for all), sorted.
--- With GetScanPoint, a scan can be read in parts.
---@param houseKey string? the current house when nil
---@param scanner string? nil for the player's own scans
---@param class integer? nil for every class
---@return string[]
function ScanData:GetScanKeys(houseKey, scanner, class)
   local house = self:Get(houseKey)
   local keys = {}
   local function Take(itemKey)
      if not class or ScanData.ItemClass(itemKey) == class then keys[#keys + 1] = itemKey end
   end
   if scanner then
      for itemKey, scanners in pairs(house.Remote) do
         if scanners[scanner] then Take(itemKey) end
      end
   else
      for itemKey in pairs(house.Local) do Take(itemKey) end
   end
   table.sort(keys)
   return keys
end

-- WARN: in game, allocation is what a read costs (garbage collection over the whole heap), so a point in the
-- arrays is read without building a slice.
--- The point of one scan (scanner nil for Local) at one item key, carrying its ItemKey; nil when the scan has none
--- there.
---@param houseKey string? the current house when nil
---@param scanner string? nil for the player's own scans
---@param itemKey string
---@param time integer
---@return Auctionite.ScanPoint?
function ScanData:GetScanPoint(houseKey, scanner, itemKey, time)
   local house = self:Get(houseKey)
   local series
   if scanner then
      series = house.Remote[itemKey] and house.Remote[itemKey][scanner]
   else
      series = house.Local[itemKey]
   end
   if not series then return nil end
   local times, point = series.Time, nil
   if series.Packed and time < times[1] then
      local slice = ScanData.SliceSeries(series, time, time)
      point = ScanData.GetPoint(slice, 1)
   else
      local i = FirstAtOrAfter(times, time)
      if times[i] == time then point = ScanData.GetPoint(series, i) end
   end
   if point then point.ItemKey = itemKey end
   return point
end

--- The points of one scan (scanner nil for Local) in one item class (nil for all), sorted by item key; each point
--- carries its ItemKey.
---@param houseKey string? the current house when nil
---@param scanner string? nil for the player's own scans
---@param time integer
---@param class integer? nil for every class
---@return Auctionite.ScanPoint[]
function ScanData:GetScanPoints(houseKey, scanner, time, class)
   local points = {}
   for _, itemKey in ipairs(self:GetScanKeys(houseKey, scanner, class)) do
      points[#points + 1] = self:GetScanPoint(houseKey, scanner, itemKey, time)
   end
   return points
end

---@param series Auctionite.Series
---@return integer
local function CountPoints(series)
   local n = #series.Time
   if series.Packed and series.Packed ~= "" then n = n + select(2, series.Packed:gsub(";", "")) + 1 end
   return n
end

--- Stored points per scanner across every house: { [scanner] = points }, packed points included.
---@return table<string, integer>
function ScanData:GetScannerPoints()
   local points = {}
   for _, house in pairs(self.db.ScanData) do
      for _, scanners in pairs(house.Remote) do
         for scanner, series in pairs(scanners) do points[scanner] = (points[scanner] or 0) + CountPoints(series) end
      end
   end
   return points
end

--- Removes every point of one scanner in every house. Local scans are never touched.
---@param scanner string
---@return integer # the points removed
function ScanData:DropScanner(scanner)
   local removed = 0
   for _, house in pairs(self.db.ScanData) do
      for itemKey, scanners in pairs(house.Remote) do
         local series = scanners[scanner]
         if series then
            removed = removed + CountPoints(series)
            scanners[scanner] = nil
            if not next(scanners) then house.Remote[itemKey] = nil end
         end
      end
   end
   if removed > 0 then self.scanIndex = nil end
   return removed
end

---@param houseKey string
---@param count integer
---@param source string? the sending addon
function ScanData:NotifyUpdated(houseKey, count, source)
   nite:SendMessage("ScanDataUpdated", houseKey, count, source or addonName)
end
