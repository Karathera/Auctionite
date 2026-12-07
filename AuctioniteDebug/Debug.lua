local addonName = ...
local nite = Auctionite

---@class Auctionite.DebugModule : Auctionite.Module
---@field db table? AuctioniteDebugDB
local Debug = nite:RegisterModule(addonName, {
   description = "Self-test, overlay tools and the widget gallery; loaded by debug mode",
})

local DEBUG_DB_VERSION = 1

---@return table # AuctioniteDebugDB: Dumps (/nite dump), SelfTest (the last /nite selftest)
function Debug:GetDB()
   if not self.db then
      self.db = nite:InitSavedVariable("AuctioniteDebugDB", DEBUG_DB_VERSION, { Dumps = {} })
   end
   return self.db
end
