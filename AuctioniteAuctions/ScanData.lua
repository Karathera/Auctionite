local addonName = ...
local nite = Auctionite
local Auctions = nite.Module.Auctions

local DB_VERSION = 1

local ScanData = Auctions:NewComponent("ScanData", {
   deps = { "AH" },
   description = "Scan data storage in AuctioniteDB (Scan and Stats will build on it)",
})

ScanData.Migrations = {}

-- WARN: AuctioniteDB belongs to this module's toc, so it only exists once AuctioniteAuctions has loaded.
function ScanData:OnInitialize()
   self.db = nite:InitSavedVariable("AuctioniteDB", DB_VERSION, { ScanData = {} }, self.Migrations)
end

-- WARN: data is kept per house key (realm and house, see AH:GetHouseKey); old data under a bare realm key is
-- left in place and no longer read.
function ScanData:Get(houseKey)
   houseKey = houseKey or Auctions.AH:GetHouseKey()
   local all = self.db.ScanData
   all[houseKey] = all[houseKey] or {}
   return all[houseKey], houseKey
end

function ScanData.IsNewer(current, time, price, quantity)
   if not current then return true end
   if time ~= current.Time then return time > current.Time end
   if price ~= current.Price then return price > current.Price end
   return quantity > current.Quantity
end

function ScanData:Merge(houseKey, itemKey, time, price, quantity)
   local data = self:Get(houseKey)
   local current = data[itemKey]
   if not ScanData.IsNewer(current, time, price, quantity) then return false end
   local previous
   if current then
      previous = { Time = current.Time, Price = current.Price, Quantity = current.Quantity }
      current.Time, current.Price, current.Quantity = time, price, quantity
   else
      data[itemKey] = { Time = time, Price = price, Quantity = quantity }
   end
   return true, previous
end

function ScanData:NotifyUpdated(houseKey, count, source)
   nite:SendMessage("ScanDataUpdated", houseKey, count, source or addonName)
end
