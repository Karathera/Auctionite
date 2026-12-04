local nite = Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame = Auctions.AuctionFrame

local Tabs = Auctions:NewComponent("Tabs", {
    deps = { "AuctionFrame" },
    toggleable = true,
    description = "Builders for the buy, sell and auctions tab containers",
})

function Tabs.Buy(panel, frame)
end

function Tabs.Sell(panel, frame)
end

function Tabs.Auctions(panel, frame)
end

function Tabs:OnEnable()
    AuctionFrame:OnTabInit("buy", self.Buy, self)
    AuctionFrame:OnTabInit("sell", self.Sell, self)
    AuctionFrame:OnTabInit("auctions", self.Auctions, self)
end
