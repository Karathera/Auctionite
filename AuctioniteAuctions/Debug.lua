local nite = Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame = Auctions.AuctionFrame
local AH = Auctions.AH

local Debug = Auctions:NewComponent("Debug", {
    deps = { "AuctionFrame" },
    toggleable = true,
    enabledByDefault = false,
    description = "Tints tab containers; /nite state prints frame state",
})

local TINTS = {
    buy = { 0.2, 0.6, 1, 0.15 },
    sell = { 0.2, 1, 0.4, 0.15 },
    auctions = { 1, 0.6, 0.2, 0.15 },
}

function Debug:SetTint(shown)
    for key, container in pairs(AuctionFrame.tabs) do
        container.DebugBackground:SetColorTexture(unpack(TINTS[key]))
        container.DebugBackground:SetShown(shown)
    end
end

function Debug:OnEnable() self:SetTint(true) end
function Debug:OnDisable() self:SetTint(false) end

nite:RegisterCommand("state", function()
    local ah = AuctionFrame:GetBlizzardFrame()
    if not ah then return nite:Print("AuctionHouseFrame not attached yet") end
    nite:Print("active tab:", tostring(AuctionFrame:GetActiveTab()),
        "| Blizzard tab:", tostring(PanelTemplates_GetSelectedTab(ah)),
        "| AH open:", tostring(AH:IsOpen()))
end, "print attach and tab state", Debug)
