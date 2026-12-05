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
-- written only by SetLocal; Remote[itemKey][sender] holds received records and is written only by MergeRemote.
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

function ScanData.IsNewer(current, time, price, quantity)
   if not current then return true end
   if time ~= current.Time then return time > current.Time end
   if price ~= current.Price then return price > current.Price end
   return quantity > current.Quantity
end

function ScanData:SetLocal(houseKey, itemKey, time, price, quantity)
   local record = { Time = time, Price = price, Quantity = quantity }
   self:Get(houseKey).Local[itemKey] = record
   return record
end

local function Newest(house, itemKey)
   local best = house.Local[itemKey]
   for _, record in pairs(house.Remote[itemKey] or {}) do
      if ScanData.IsNewer(best, record.Time, record.Price, record.Quantity) then best = record end
   end
   return best
end

function ScanData:GetNewest(houseKey, itemKey)
   return Newest(self:Get(houseKey), itemKey)
end

-- WARN: the newest view picks by time alone, never Local first, so every peer computes the same view and Sync
-- converges. Preferring local data is for Stats.
function ScanData:GetNewestAll(houseKey)
   local house = self:Get(houseKey)
   local view = {}
   for itemKey, record in pairs(house.Local) do view[itemKey] = record end
   for itemKey, senders in pairs(house.Remote) do
      for _, record in pairs(senders) do
         if ScanData.IsNewer(view[itemKey], record.Time, record.Price, record.Quantity) then view[itemKey] = record end
      end
   end
   return view
end

-- WARN: records are replaced, never changed in place, so the returned previous newest record stays valid.
function ScanData:MergeRemote(houseKey, itemKey, sender, time, price, quantity)
   local house = self:Get(houseKey)
   local senders = house.Remote[itemKey]
   if not ScanData.IsNewer(senders and senders[sender], time, price, quantity) then return false, false end
   local previous = Newest(house, itemKey)
   if not senders then
      senders = {}
      house.Remote[itemKey] = senders
   end
   local record = { Time = time, Price = price, Quantity = quantity }
   senders[sender] = record
   if ScanData.IsNewer(previous, time, price, quantity) then return true, true, previous, record end
   return true, false
end

function ScanData:NotifyUpdated(houseKey, count, source)
   nite:SendMessage("ScanDataUpdated", houseKey, count, source or addonName)
end
