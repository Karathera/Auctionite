local addonName = ...
local nite = Auctionite

local Enums = {
   Backend = { Modern = 1, Legacy = 2 },
}
nite:AddEnums(Enums)

---@class Auctionite.DataModule : Auctionite.Module
---@field Backend integer Enums.Backend, set once when the module loads
---@field ModernAPI table? C_AuctionHouse on the Modern backend, nil on Legacy
local Data = nite:RegisterModule(addonName, {
   description = "Auction House API wrappers and scan data",
})
---@cast Data Auctionite.DataModule

-- WARN: the backend follows the game type, not the presence of C_AuctionHouse: Classic Era and TBC Anniversary
-- use the legacy AuctionFrame API whatever part of C_AuctionHouse they carry. Only an unknown game type falls
-- back to the presence check, and a client without C_AuctionHouse is Legacy whatever its game type. The Legacy
-- backend is not implemented yet; there every AH wrapper errors.
-- INFO: Cata Classic is not listed while its support is removed; it reads as an unknown game type.
local GameClient = nite.Enums.GameClient
local CLIENT_BACKENDS = {
   [GameClient.Mainline] = Enums.Backend.Modern,
   [GameClient.Forever]  = Enums.Backend.Modern,
   [GameClient.Mists]    = Enums.Backend.Modern,
   [GameClient.TBC]      = Enums.Backend.Legacy,
   [GameClient.Vanilla]  = Enums.Backend.Legacy,
}

---@return integer # Enums.Backend
local function DetectBackend()
   if not C_AuctionHouse or CLIENT_BACKENDS[nite.API.Client] == Enums.Backend.Legacy then
      return Enums.Backend.Legacy
   end
   return Enums.Backend.Modern
end

Data.Backend = DetectBackend()
Data.ModernAPI = Data.Backend == Enums.Backend.Modern and C_AuctionHouse or nil

---@param backend integer Enums.Backend
---@return boolean
function Data:IsBackend(backend)
   return self.Backend == backend
end
