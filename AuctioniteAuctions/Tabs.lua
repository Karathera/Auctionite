local nite = Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame = Auctions.AuctionFrame

---@class Auctionite.Tabs : Auctionite.Component
local Tabs = Auctions:NewComponent("Tabs", {
   deps = { "AuctionFrame" },
   toggleable = true,
   description = "Builders for the buy, sell, auctions and auctionite tab containers",
})

---@param panel Frame
---@param frame Auctionite.AuctionFrame
function Tabs.Buy(panel, frame)
end

---@param panel Frame
---@param frame Auctionite.AuctionFrame
function Tabs.Sell(panel, frame)
end

---@param panel Frame
---@param frame Auctionite.AuctionFrame
function Tabs.Auctions(panel, frame)
end

---@param panel Frame
---@param frame Auctionite.AuctionFrame
function Tabs.Auctionite(panel, frame)
end

function Tabs:OnEnable()
   AuctionFrame:OnTabInit("buy", self.Buy, self)
   AuctionFrame:OnTabInit("sell", self.Sell, self)
   AuctionFrame:OnTabInit("auctions", self.Auctions, self)
   AuctionFrame:OnTabInit("auctionite", self.Auctionite, self)
end
