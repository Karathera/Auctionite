local addonName = ...
local nite = Auctionite

local Enums = {
   -- WARN: durations are luaIndex values (1-3); the labels are the client's AUCTION_DURATION_* strings.
   AuctionDuration = { Short = 1, Medium = 2, Long = 3 },
   AuctionHouseBackend = { Modern = 1, Legacy = 2 },
   AuctionHouse = { Shared = 1, Alliance = 2, Horde = 3, Neutral = 4, Commodity = 5 },
}
nite:AddEnums(Enums)

local Auctions = nite:RegisterModule(addonName, {
   description = "Auction House: API wrappers, AuctionFrame overlay, tab containers, scan data",
})

---@class Auctionite.AH : Auctionite.Component
---@field Backend integer Enums.AuctionHouseBackend
---@field ModernAPI table? C_AuctionHouse on the Modern backend
---@field SplitHouses boolean the client splits the Auction House by faction
---@field RegionCommodities boolean commodities trade on one house per region
local AH = Auctions:NewComponent("AH", { description = "Auction House API wrappers and helpers" })

-- WARN: the backend follows the game type, not the presence of C_AuctionHouse: Classic Era and TBC Anniversary
-- use the legacy AuctionFrame API whatever part of C_AuctionHouse they carry. Only an unknown game type falls
-- back to the presence check. The Legacy backend is not implemented yet; there every wrapper errors.
local GameClient = nite.Enums.GameClient
-- INFO: Cata Classic was a Modern client here; its support is removed until Blizzard provides the client again.
local MODERN_CLIENTS = { [GameClient.Mainline] = true, [GameClient.Forever] = true, [GameClient.Mists] = true }
local client = nite.API.Client
local modern = C_AuctionHouse ~= nil and (client == nil or MODERN_CLIENTS[client] == true)
AH.Backend = modern and Enums.AuctionHouseBackend.Modern or Enums.AuctionHouseBackend.Legacy
-- WARN: nil on the Legacy backend, so components that need the Modern API name it in requires.
AH.ModernAPI = modern and C_AuctionHouse or nil

-- WARN: which clients split the Auction House by faction is not in the dumps. TBC Anniversary and Forever have
-- Alliance, Horde and neutral houses (checked in game); Classic Era has them too (player guides). Mists Classic is
-- assumed to, as the original expansion did; verify in game. Retail has been cross-faction since Warlords of Draenor.
-- INFO: Cata Classic was listed here too (assumed split); restore it with Cata support.
local SPLIT_CLIENTS = { [GameClient.Vanilla] = true, [GameClient.TBC] = true, [GameClient.Forever] = true,
                        [GameClient.Mists] = true }
AH.SplitHouses = SPLIT_CLIENTS[client] == true

-- WARN: Retail commodities (stackable goods) trade on one Auction House per region since patch 9.2.7 (Wowhead;
-- verify in game), so they get a region key; gear and pets stay per connected realm. Forever is keyed by region
-- already (Util.GetRealmKey), so only Retail has a separate commodity house.
local REGION_COMMODITY_CLIENTS = { [GameClient.Mainline] = true }
AH.RegionCommodities = REGION_COMMODITY_CLIENTS[client] == true

local HOUSE_BY_FACTION = { Alliance = Enums.AuctionHouse.Alliance, Horde = Enums.AuctionHouse.Horde }

-- WARN: UnitFactionGroup("npc") returns nil for a goblin auctioneer (checked in game on TBC Anniversary and
-- Forever), so any auctioneer without the Alliance or Horde faction is the neutral house.
---@param unit string
---@return integer # Enums.AuctionHouse
local function FactionHouse(unit)
   return HOUSE_BY_FACTION[(UnitFactionGroup(unit))] or Enums.AuctionHouse.Neutral
end

---@param name string a C_AuctionHouse function
---@param ... any
---@return any ...
local function call(name, ...)
   if not AH.ModernAPI then
      error("Auctionite: the legacy Auction House backend is not implemented yet (AH:" .. name .. ")", 2)
   end
   return AH.ModernAPI[name](...)
end

-- WARN: these Blizzard enums are nil on clients without C_AuctionHouse.
AH.SortOrder = Enum.AuctionHouseSortOrder
AH.Filter = Enum.AuctionHouseFilter
AH.TimeLeftBand = Enum.AuctionHouseTimeLeftBand
AH.ItemCommodityStatus = Enum.ItemCommodityStatus
AH.Error = Enum.AuctionHouseError
AH.Duration = Enums.AuctionDuration

---@return boolean # the Modern backend is in use
function AH:IsSupported()
   return self.Backend == Enums.AuctionHouseBackend.Modern
end

-- WARN: this module is normally loaded BY the AUCTION_HOUSE_SHOW event, so that event has already been
-- dispatched when OnInitialize runs and the callback below never sees it. The initial state is queried instead.
function AH:OnInitialize()
   local interaction = C_PlayerInteractionManager
   local open = interaction and Enum.PlayerInteractionType
      and interaction.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Auctioneer) or false
   self:SetState("IsOpen", open and true or false)
   if open then self:SetState("House", self:DetectHouse()) end
   nite:RegisterEvent("AUCTION_HOUSE_SHOW", function()
      self:SetState("House", self:DetectHouse())
      self:SetState("IsOpen", true)
   end)
   nite:RegisterEvent("AUCTION_HOUSE_CLOSED", function() self:SetState("IsOpen", false) end)
   if not self:IsSupported() then
      nite:Warn("AuctioniteAuctions: this client has the legacy Auction House; AH wrappers are not available yet")
   end
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

---@return boolean
function AH:IsOpen() return self.state.IsOpen == true end

---------------------------------------------------------------------------
-- House key: scan data and Sync are kept per realm and house
---------------------------------------------------------------------------

-- WARN: only meaningful while the Auction House is open; the "npc" unit is the auctioneer.
---@return integer # Enums.AuctionHouse of the open house
function AH:DetectHouse()
   if not self.SplitHouses then return Enums.AuctionHouse.Shared end
   return FactionHouse("npc")
end

---@return integer # Enums.AuctionHouse
function AH:GetHomeHouse()
   if not self.SplitHouses then return Enums.AuctionHouse.Shared end
   return FactionHouse("player")
end

---@param house integer Enums.AuctionHouse
---@return string # as Realm-Alliance
function AH:MakeHouseKey(house)
   return nite.Util.GetRealmKey() .. "-" .. nite:GetEnumKey(Enums.AuctionHouse, house)
end

-- WARN: the house last opened this session, else the player's home house; State is not saved, so a /reload
-- falls back to the home house until the Auction House opens again.
---@return string
function AH:GetHouseKey()
   return self:MakeHouseKey(self.state.House or self:GetHomeHouse())
end

---@return string
function AH:GetHomeHouseKey()
   return self:MakeHouseKey(self:GetHomeHouse())
end

--- The region commodity house, as in US-Commodity; nil on clients without one.
---@return string?
function AH:GetCommodityHouseKey()
   if not self.RegionCommodities then return nil end
   return GetCurrentRegionName() .. "-" .. nite:GetEnumKey(Enums.AuctionHouse, Enums.AuctionHouse.Commodity)
end

-- WARN: nil while the client has no data for the item, since a commodity cannot be told from gear before then;
-- scan code waits for ITEM_KEY_ITEM_INFO_RECEIVED instead of guessing a house.
---@param itemKey ItemKey
---@return string?
function AH:GetItemHouseKey(itemKey)
   if not self.RegionCommodities then return self:GetHouseKey() end
   local commodity = self:IsCommodity(itemKey)
   if commodity == nil then return nil end
   return commodity and self:GetCommodityHouseKey() or self:GetHouseKey()
end
function AH:Close() call("CloseAuctionHouse") end
-- WARN: false means a query now would be queued or dropped by the server throttle. AH has no queue: a caller
-- checks this before a query and otherwise waits for AUCTION_HOUSE_THROTTLED_SYSTEM_READY, as Blizzard's sell
-- frame does; Scan yields while the player is querying.
--- AUCTION_HOUSE_THROTTLED_SYSTEM_READY fires when it turns true.
---@return boolean
function AH:IsReady() return call("IsThrottledMessageSystemReady") end
-- WARN: when false, Blizzard rounds deposits up to a whole silver before showing them
-- (AuctionHouseSellFrame:UpdateDeposit).
---@return boolean
function AH:SupportsCopper() return call("SupportsCopperValues") end
---@return boolean
function AH:ShouldAutoPopulatePrice() return call("ShouldAutoPopulatePrice") end

-- WARN: the TIME_LEFT_* strings are client globals, so they are looked up at call time, not cached.
-- Enum.AuctionHouseTimeLeftBand does not exist without C_AuctionHouse, so the map stays empty there.
local TIME_LEFT_GLOBALS = {}
if Enum.AuctionHouseTimeLeftBand then
   local Band = Enum.AuctionHouseTimeLeftBand
   TIME_LEFT_GLOBALS[Band.Short] = "TIME_LEFT_SHORT"
   TIME_LEFT_GLOBALS[Band.Medium] = "TIME_LEFT_MEDIUM"
   TIME_LEFT_GLOBALS[Band.Long] = "TIME_LEFT_LONG"
   TIME_LEFT_GLOBALS[Band.VeryLong] = "TIME_LEFT_VERY_LONG"
end

---@param band integer Enum.AuctionHouseTimeLeftBand
---@return string # "" when unknown
function AH.TimeLeftText(band)
   local globalName = TIME_LEFT_GLOBALS[band]
   return globalName and _G[globalName] or ""
end

local ITEM_KEY_FIELDS = { "itemID", "itemLevel", "itemSuffix", "battlePetSpeciesID" }

-- WARN: this string is the item key in scan data and Sync on every client. Trailing zero fields are dropped
-- because most keys are a bare itemID and AuctioniteDB is kept lean.
---@param itemKey ItemKey|table
---@return string # as 12345 or 12345:400:0:7
function AH.ItemKeyToString(itemKey)
   local parts = {}
   for i, field in ipairs(ITEM_KEY_FIELDS) do parts[i] = itemKey[field] or 0 end
   local count = #parts
   while count > 1 and parts[count] == 0 do
      parts[count] = nil
      count = count - 1
   end
   return table.concat(parts, ":")
end

---@param text string
---@return table? # the four ItemKey fields, nil when malformed
function AH.StringToItemKey(text)
   local itemKey, count = {}, 0
   for part in text:gmatch("[^:]+") do
      count = count + 1
      local field, value = ITEM_KEY_FIELDS[count], tonumber(part)
      if not field or not value then return nil end
      itemKey[field] = value
   end
   if count == 0 then return nil end
   for _, field in ipairs(ITEM_KEY_FIELDS) do itemKey[field] = itemKey[field] or 0 end
   return itemKey
end

-- WARN: for the legacy Auction House, which has no ItemKey. The link layout item:itemID:enchantID:gem1:gem2:gem3:
-- gem4:suffixID is not in the dumps; checked in game on TBC Anniversary. Empty fields count as 0. On Forever field 7
-- is empty and the suffix is a bonus ID (checked in game), so Modern keys come from ItemKey, never from a link.
---@param link string?
---@return table? # the four ItemKey fields, nil without an item
function AH.ItemKeyFromLink(link)
   local fields = link and link:match("item:([%-%d:]+)")
   if not fields then return nil end
   local values, index = {}, 0
   for value in (fields .. ":"):gmatch("([^:]*):") do
      index = index + 1
      values[index] = tonumber(value) or 0
   end
   if values[1] == 0 then return nil end
   return { itemID = values[1], itemLevel = 0, itemSuffix = values[7] or 0, battlePetSpeciesID = 0 }
end

---@param duration integer Enums.AuctionDuration
---@return string?
function AH:GetDurationText(duration)
   return _G["AUCTION_DURATION_" .. ({ "ONE", "TWO", "THREE" })[duration]]
end

---------------------------------------------------------------------------
-- Item keys
---------------------------------------------------------------------------

---@param itemID integer
---@param itemLevel integer?
---@param itemSuffix integer?
---@param battlePetSpeciesID integer?
---@return ItemKey
function AH:MakeItemKey(itemID, itemLevel, itemSuffix, battlePetSpeciesID)
   return call("MakeItemKey", itemID, itemLevel or 0, itemSuffix or 0, battlePetSpeciesID or 0)
end
---@param itemKey ItemKey
---@param restrictQualityToFilter boolean?
---@return ItemKeyInfo? # nil until the client has the item data
function AH:GetItemKeyInfo(itemKey, restrictQualityToFilter)
   return call("GetItemKeyInfo", itemKey, restrictQualityToFilter or false)
end
---@param itemLocation ItemLocation
---@return ItemKey
function AH:GetItemKeyFromItem(itemLocation) return call("GetItemKeyFromItem", itemLocation) end
---@param itemKey ItemKey
---@return number
function AH:GetItemKeyRequiredLevel(itemKey) return call("GetItemKeyRequiredLevel", itemKey) end
-- WARN: Mists Classic has C_AuctionHouse without GetItemKeySampleLink (Cata Classic did too). There the item's
-- base link is returned: it has no suffix or bonus IDs, and it is nil until the client has the item data.
---@param itemKey ItemKey
---@return string?
function AH:GetItemKeySampleLink(itemKey)
   if self.ModernAPI and not self.ModernAPI.GetItemKeySampleLink then
      return (select(2, nite.API.GetItemInfo(itemKey.itemID)))
   end
   return call("GetItemKeySampleLink", itemKey)
end

-- WARN: GetItemKeyInfo returns nil until the client has the item data (ITEM_KEY_ITEM_INFO_RECEIVED); then this
-- returns nil too, not false.
---@param itemKey ItemKey
---@return boolean? # nil until the client has the item data
function AH:IsCommodity(itemKey)
   local info = self:GetItemKeyInfo(itemKey)
   if not info then return nil end
   return info.isCommodity == true
end

---------------------------------------------------------------------------
-- Browsing
---------------------------------------------------------------------------

---@param sortOrder integer AH.SortOrder
---@param reverse boolean?
---@return AuctionHouseSortType
function AH:MakeSort(sortOrder, reverse)
   return { sortOrder = sortOrder, reverseSort = reverse and true or false }
end

---@return AuctionHouseSortType[] # price ascending
local function defaultSorts()
   return { AH:MakeSort(AH.SortOrder.Price, false) }
end

--- Results: AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, or AUCTION_HOUSE_BROWSE_FAILURE.
---@param opts table? text, minLevel, maxLevel, sorts, filters and categories (item class filters)
function AH:Browse(opts)
   opts = opts or {}
   call("SendBrowseQuery", {
      searchString = opts.text or "",
      minLevel = opts.minLevel,
      maxLevel = opts.maxLevel,
      sorts = opts.sorts or defaultSorts(),
      filters = opts.filters or {},
      itemClassFilters = opts.categories,
   })
end

--- Results: AUCTION_HOUSE_BROWSE_RESULTS_ADDED.
function AH:BrowseMore() call("RequestMoreBrowseResults") end
---@return boolean
function AH:HasFullBrowseResults() return call("HasFullBrowseResults") end
---@return BrowseResultInfo[]
function AH:GetBrowseResults() return call("GetBrowseResults") end

--- Results: AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, as for Browse.
---@param sorts AuctionHouseSortType[]? price ascending when nil
function AH:SearchFavorites(sorts) call("SearchForFavorites", sorts or defaultSorts()) end
---@param itemKeys ItemKey[]
---@param sorts AuctionHouseSortType[]? price ascending when nil
function AH:SearchItemKeys(itemKeys, sorts) call("SearchForItemKeys", itemKeys, sorts or defaultSorts()) end

---------------------------------------------------------------------------
-- Results for one item key (commodity or not is detected)
---------------------------------------------------------------------------

-- WARN: the server allows 100 search queries per minute (see the API docs on SendSearchQuery).
--- Results: ITEM_SEARCH_RESULTS_UPDATED, or COMMODITY_SEARCH_RESULTS_UPDATED for a commodity.
---@param itemKey ItemKey
---@param opts { sorts: table?, separateOwnerItems: boolean?, minLevel: number?, maxLevel: number? }?
function AH:SearchItem(itemKey, opts)
   opts = opts or {}
   call("SendSearchQuery", itemKey, opts.sorts or defaultSorts(), opts.separateOwnerItems or false,
      opts.minLevel or 0, opts.maxLevel or 0)
end

-- WARN: Blizzard clears itemLevel and itemSuffix on the key before a sell search (see the API docs).
--- Results: ITEM_SEARCH_RESULTS_UPDATED, or COMMODITY_SEARCH_RESULTS_UPDATED for a commodity.
---@param itemKey ItemKey
---@param sorts AuctionHouseSortType[]? price ascending when nil
---@param separateOwnerItems boolean?
function AH:SearchItemForSell(itemKey, sorts, separateOwnerItems)
   call("SendSellSearchQuery", itemKey, sorts or defaultSorts(), separateOwnerItems or false)
end

--- Results: ITEM_SEARCH_RESULTS_UPDATED, or COMMODITY_SEARCH_RESULTS_UPDATED for a commodity.
---@param itemKey ItemKey
---@param minLevel number?
---@param maxLevel number?
function AH:RefreshResults(itemKey, minLevel, maxLevel)
   if self:IsCommodity(itemKey) then
      call("RefreshCommoditySearchResults", itemKey.itemID)
   else
      call("RefreshItemSearchResults", itemKey, minLevel, maxLevel)
   end
end

---@param itemKey ItemKey
---@return boolean
function AH:HasSearchResults(itemKey) return call("HasSearchResults", itemKey) end

---@param itemKey ItemKey
---@return boolean
function AH:HasFullResults(itemKey)
   if self:IsCommodity(itemKey) then return call("HasFullCommoditySearchResults", itemKey.itemID) end
   return call("HasFullItemSearchResults", itemKey)
end

--- Results: ITEM_SEARCH_RESULTS_ADDED, or COMMODITY_SEARCH_RESULTS_ADDED for a commodity.
---@param itemKey ItemKey
---@return boolean # has full results
function AH:RequestMoreResults(itemKey)
   if self:IsCommodity(itemKey) then return call("RequestMoreCommoditySearchResults", itemKey.itemID) end
   return call("RequestMoreItemSearchResults", itemKey)
end

---@param itemKey ItemKey
---@return number
function AH:GetNumResults(itemKey)
   if self:IsCommodity(itemKey) then return call("GetNumCommoditySearchResults", itemKey.itemID) end
   return call("GetNumItemSearchResults", itemKey)
end

---@param itemKey ItemKey
---@param index integer from 1
---@return CommoditySearchResultInfo|ItemSearchResultInfo|nil
function AH:GetResult(itemKey, index)
   if self:IsCommodity(itemKey) then return call("GetCommoditySearchResultInfo", itemKey.itemID, index) end
   return call("GetItemSearchResultInfo", itemKey, index)
end

---@param itemKey ItemKey
---@return number
function AH:GetResultsQuantity(itemKey)
   if self:IsCommodity(itemKey) then return call("GetCommoditySearchResultsQuantity", itemKey.itemID) end
   return call("GetItemSearchResultsQuantity", itemKey)
end

---@param itemKey ItemKey
---@return table[] # the results
---@return boolean? # the item is a commodity
function AH:GetResults(itemKey)
   local results = {}
   for index = 1, self:GetNumResults(itemKey) do results[index] = self:GetResult(itemKey, index) end
   return results, self:IsCommodity(itemKey)
end

---@param auctionID number
---@return AuctionInfo?
function AH:GetAuctionInfo(auctionID) return call("GetAuctionInfoByID", auctionID) end

---------------------------------------------------------------------------
-- Buying
---------------------------------------------------------------------------

---@param auctionID number
---@param bidAmount number copper
function AH:PlaceBid(auctionID, bidAmount) call("PlaceBid", auctionID, bidAmount) end
-- WARN: a buyout is PlaceBid with the buyout amount (Blizzard's BUYOUT_AUCTION popup does the same).
--- Results: AUCTION_HOUSE_PURCHASE_COMPLETED, or AUCTION_HOUSE_SHOW_ERROR.
---@param auctionID number
---@param buyoutAmount number copper
function AH:Buyout(auctionID, buyoutAmount) call("PlaceBid", auctionID, buyoutAmount) end

-- WARN: StartCommoditiesPurchase takes no price; watch COMMODITY_PRICE_UPDATED / COMMODITY_PRICE_UNAVAILABLE
-- before ConfirmCommodityPurchase.
---@param itemID number
---@param quantity number
function AH:StartCommodityPurchase(itemID, quantity) call("StartCommoditiesPurchase", itemID, quantity) end
--- Results: COMMODITY_PURCHASE_SUCCEEDED, or COMMODITY_PURCHASE_FAILED.
---@param itemID number
---@param quantity number
function AH:ConfirmCommodityPurchase(itemID, quantity) call("ConfirmCommoditiesPurchase", itemID, quantity) end
function AH:CancelCommodityPurchase() call("CancelCommoditiesPurchase") end
---@return number # seconds
function AH:GetQuoteDurationRemaining() return call("GetQuoteDurationRemaining") end

---------------------------------------------------------------------------
-- Selling
---------------------------------------------------------------------------

---@param itemLocation ItemLocation
---@return integer # AH.ItemCommodityStatus
function AH:GetItemCommodityStatus(itemLocation) return call("GetItemCommodityStatus", itemLocation) end
---@param itemLocation ItemLocation
---@param displayError boolean? true when nil
---@return boolean
function AH:IsSellItemValid(itemLocation, displayError)
   return call("IsSellItemValid", itemLocation, displayError ~= false)
end
---@param itemLocation ItemLocation
---@return number
function AH:GetAvailablePostCount(itemLocation) return call("GetAvailablePostCount", itemLocation) end

---@param itemLocation ItemLocation
---@param duration integer Enums.AuctionDuration
---@param quantity number
---@return number? # copper
function AH:GetDeposit(itemLocation, duration, quantity)
   if self:GetItemCommodityStatus(itemLocation) == self.ItemCommodityStatus.Commodity then
      return call("CalculateCommodityDeposit", C_Item.GetItemID(itemLocation), duration, quantity)
   end
   return call("CalculateItemDeposit", itemLocation, duration, quantity)
end

-- WARN: both Post functions return needsConfirmation; when true, nothing is posted until the
-- matching Confirm* call (the AUCTION_HOUSE_POST_WARNING event is Blizzard's cue to ask the player).
--- Results: AUCTION_HOUSE_AUCTION_CREATED, or AUCTION_HOUSE_POST_WARNING when it needs confirmation.
---@param itemLocation ItemLocation
---@param duration integer Enums.AuctionDuration
---@param quantity number
---@param bid number?
---@param buyout number?
---@return boolean # needs confirmation
function AH:PostItem(itemLocation, duration, quantity, bid, buyout)
   return call("PostItem", itemLocation, duration, quantity, bid, buyout)
end
--- Results: AUCTION_HOUSE_AUCTION_CREATED, or AUCTION_HOUSE_POST_WARNING when it needs confirmation.
---@param itemLocation ItemLocation
---@param duration integer Enums.AuctionDuration
---@param quantity number
---@param unitPrice number
---@return boolean # needs confirmation
function AH:PostCommodity(itemLocation, duration, quantity, unitPrice)
   return call("PostCommodity", itemLocation, duration, quantity, unitPrice)
end
--- Results: AUCTION_HOUSE_AUCTION_CREATED.
---@param itemLocation ItemLocation
---@param duration integer Enums.AuctionDuration
---@param quantity number
---@param bid number?
---@param buyout number?
function AH:ConfirmPostItem(itemLocation, duration, quantity, bid, buyout)
   call("ConfirmPostItem", itemLocation, duration, quantity, bid, buyout)
end
--- Results: AUCTION_HOUSE_AUCTION_CREATED.
---@param itemLocation ItemLocation
---@param duration integer Enums.AuctionDuration
---@param quantity number
---@param unitPrice number
function AH:ConfirmPostCommodity(itemLocation, duration, quantity, unitPrice)
   call("ConfirmPostCommodity", itemLocation, duration, quantity, unitPrice)
end
function AH:CancelSell() call("CancelSell") end

-- WARN: NUM_TOTAL_EQUIPPED_BAG_SLOTS includes the reagent bag and exists only on clients that have one;
-- NUM_BAG_SLOTS exists on every client.
---@param includeInvalid boolean? also items the Auction House refuses
---@return table[] # bag, slot, location, itemID, link, icon, count, quality, name, status, valid
function AH:GetSellableItems(includeInvalid)
   local items = {}
   for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS do
      for slot = 1, C_Container.GetContainerNumSlots(bag) do
         local info = C_Container.GetContainerItemInfo(bag, slot)
         if info then
            local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
            local valid = self:IsSellItemValid(location, false)
            if valid or includeInvalid then
               items[#items + 1] = {
                  bag = bag, slot = slot, location = location, itemID = info.itemID,
                  link = info.hyperlink, icon = info.iconFileID, count = info.stackCount,
                  quality = info.quality, name = info.itemName,
                  status = self:GetItemCommodityStatus(location), valid = valid,
               }
            end
         end
      end
   end
   return items
end

---------------------------------------------------------------------------
-- Owned auctions and bids
---------------------------------------------------------------------------

--- Results: OWNED_AUCTIONS_UPDATED.
---@param sorts AuctionHouseSortType[]? price ascending when nil
function AH:QueryOwnedAuctions(sorts) call("QueryOwnedAuctions", sorts or defaultSorts()) end
---@return OwnedAuctionInfo[]
function AH:GetOwnedAuctions() return call("GetOwnedAuctions") end
---@return number
function AH:GetNumOwnedAuctions() return call("GetNumOwnedAuctions") end
---@param index integer from 1
---@return OwnedAuctionInfo?
function AH:GetOwnedAuctionInfo(index) return call("GetOwnedAuctionInfo", index) end
---@return boolean
function AH:HasFullOwnedAuctionResults() return call("HasFullOwnedAuctionResults") end
---@param ownedAuctionID number
---@return boolean
function AH:CanCancelAuction(ownedAuctionID) return call("CanCancelAuction", ownedAuctionID) end
--- Results: AUCTION_CANCELED.
---@param ownedAuctionID number
function AH:CancelAuction(ownedAuctionID) call("CancelAuction", ownedAuctionID) end
---@param ownedAuctionID number
---@return number # copper
function AH:GetCancelCost(ownedAuctionID) return call("GetCancelCost", ownedAuctionID) end
--- When it returns nil: OWNED_AUCTION_BIDDER_INFO_RECEIVED.
---@param auctionID number
---@return string # bidder name
function AH:RequestOwnedAuctionBidderInfo(auctionID) return call("RequestOwnedAuctionBidderInfo", auctionID) end

-- WARN: QueryBids requires the list of auction IDs the player already holds bids on ({} to ask for none).
--- Results: BIDS_UPDATED.
---@param sorts AuctionHouseSortType[]? price ascending when nil
---@param auctionIDs number[]? the auctions the player holds bids on
function AH:QueryBids(sorts, auctionIDs) call("QueryBids", sorts or defaultSorts(), auctionIDs or {}) end
---@return BidInfo[]
function AH:GetBids() return call("GetBids") end
---@return number
function AH:GetNumBids() return call("GetNumBids") end
---@param index integer from 1
---@return BidInfo?
function AH:GetBidInfo(index) return call("GetBidInfo", index) end
---@return boolean
function AH:HasFullBidResults() return call("HasFullBidResults") end

---------------------------------------------------------------------------
-- Favorites
---------------------------------------------------------------------------

---@return boolean
function AH:FavoritesAvailable() return call("FavoritesAreAvailable") end
---@return boolean
function AH:HasFavorites() return call("HasFavorites") end
---@return boolean
function AH:HasMaxFavorites() return call("HasMaxFavorites") end
---@param itemKey ItemKey
---@return boolean
function AH:IsFavorite(itemKey) return call("IsFavoriteItem", itemKey) end
---@param itemKey ItemKey
---@param isFavorite boolean?
function AH:SetFavorite(itemKey, isFavorite) call("SetFavoriteItem", itemKey, isFavorite and true or false) end

---------------------------------------------------------------------------
-- Full scan
---------------------------------------------------------------------------

-- WARN: the replicate list is indexed from 0 (the dump types index as number, not luaIndex like other lists).
--- Results: REPLICATE_ITEM_LIST_UPDATE.
function AH:ReplicateItems() call("ReplicateItems") end
---@return number
function AH:GetNumReplicateItems() return call("GetNumReplicateItems") end
---@param index integer from 0
---@return any ... C_AuctionHouse's values
function AH:GetReplicateItemInfo(index) return call("GetReplicateItemInfo", index) end
---@param index integer from 0
---@return string?
function AH:GetReplicateItemLink(index) return call("GetReplicateItemLink", index) end
---@param index integer from 0
---@return number
function AH:GetReplicateItemTimeLeft(index) return call("GetReplicateItemTimeLeft", index) end

---------------------------------------------------------------------------
-- Categories (feeds Widgets TreeGroup)
---------------------------------------------------------------------------

-- WARN: AuctionCategories is created by Blizzard_AuctionHouseUI, which is load-on-demand. Before the
-- first Auction House visit this returns nil; try again from the "Attached" callback.
-- Node: { key, text, data = <Blizzard category>, children = { node, ... } }
---@return table[]? # nodes, nil before Blizzard_AuctionHouseUI loads
function AH:GetCategoryTree()
   if not AuctionCategories then return nil end
   local function convert(categories, keyPrefix)
      local nodes = {}
      for index, category in ipairs(categories) do
         local node = { key = keyPrefix .. index, text = category.name, data = category }
         if category.subCategories then node.children = convert(category.subCategories, node.key .. ".") end
         nodes[#nodes + 1] = node
      end
      return nodes
   end
   return convert(AuctionCategories, "cat")
end

-- WARN: a category's implicitFilter is an AH.Filter value that Blizzard appends to the browse filters.
---@param node table? a node of GetCategoryTree
---@param extraFilters integer[]?
---@return table? # the category's item class filters
---@return integer[] # the filters, AH.Filter values
function AH:CategoryToBrowseArgs(node, extraFilters)
   local category = node and node.data
   local filters = {}
   for _, filter in ipairs(extraFilters or {}) do filters[#filters + 1] = filter end
   if category and category.implicitFilter then filters[#filters + 1] = category.implicitFilter end
   return category and category.filters, filters
end
