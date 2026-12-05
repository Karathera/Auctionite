local addonName = ...
local nite = Auctionite
local Auctions = nite.Module.Auctions

local DB_VERSION = 2

local ScanData = Auctions:NewComponent("ScanData", {
   deps = { "AH" },
   description = "Scan data storage in AuctioniteDB (Scan and Stats will build on it)",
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
   senders[sender] = series
   house.Remote[itemKey] = senders
   local added = CopyPoint(point)
   if ScanData.IsNewer(previous, added) then return true, true, previous, added end
   return true, false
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
