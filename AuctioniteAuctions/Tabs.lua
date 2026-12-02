local nite = Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame = Auctions.AuctionFrame

local Tabs = Auctions:NewComponent("Tabs", {
    deps = { "AuctionFrame" },
    toggleable = true,
    description = "Builders for the buy, sell and auctions tab containers",
})

function Tabs.Buy(container, frame)
end

function Tabs.Sell(container, frame)
end

function Tabs.Auctions(container, frame)
end

function Tabs:OnEnable()
    AuctionFrame:OnTabInit("buy", self.Buy)
    AuctionFrame:OnTabInit("sell", self.Sell)
    AuctionFrame:OnTabInit("auctions", self.Auctions)
end
