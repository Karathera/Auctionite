# Blizzard API

Reference for every Blizzard API, frame, template and global that Auctionite touches. Auctionite's own APIs are in [core.md](api/core.md); design decisions are in [DESIGN.md](../DESIGN.md).

## 0. Source of truth and conventions

- **Source:** `BlizzardInterfaceCode_forever_1_60_1_71037.zip`, extracted from `_forever_/BlizzardInterfaceCode/Interface/Addons`: WoW Forever game version **1.60.1**, build **71037**, Interface **16001**. Every statement below was checked against those files. Paths are relative to the dump root, for example `Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseFrame.lua`.
- **Generated tables:** the `C_AuctionHouse` function, event, structure and enumeration tables in section 3 are generated from `Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua`, `AuctionHouseEnumsDocumentation.lua` and `AuctionHouseConstantsDocumentation.lua`, so they match the client's own API documentation exactly. Type notation: `?` = nilable, `= x` = default value, `T<U>` = array or table of `U`.
- **Not covered:** UI internals that Auctionite does not read or hook (for example the browse result table builders).
- **Other clients:** Auctionite is one codebase for Retail, WoW Forever, TBC Anniversary, MoP Classic and Classic Era (Interface `11509, 16001, 20506, 50500, 120107`); Cata Classic is not supported. Dumps for every client are in `tools/` (`tools/check-dumps.sh` checks the code against them). Entries below were written against the Forever dump only; what the dumps cannot prove is **verify in game**. APIs that differ are resolved at load time behind wrappers (see section 7 and [DESIGN.md](../DESIGN.md#3-one-codebase-for-every-client)).
- **Terms:** the **core** is the `Auctionite` addon, a **module** is an `Auctionite<Name>` addon, a **component** is a piece inside a module.

## 1. Client facts that affect Auctionite

| Fact | Where it comes from |
|---|---|
| WoW Forever is the `camelot` game type: `WOW_PROJECT_CAMELOT = 18` and `WOW_PROJECT_ID = WOW_PROJECT_CAMELOT`. | `Blizzard_ProjectConstants/Camelot/ProjectConstants.lua` |
| Toc files load files per game type with the tokens `Shared\`, `[Family]\`, `[Game]\` and the flags `[AllowLoadGameType ...]` / `[ExcludeLoadGameType ...]`. For the addons Auctionite depends on, the dump contains only `Shared` and `Mainline` folders (plus `Camelot` overrides), so the `Mainline` files are the ones to read. `Blizzard_AuctionHouseUI` additionally has a `Classic` folder. | `*/*.toc` in the dump |
| `Blizzard_AuctionHouseUI` is **load-on-demand** (`## LoadOnDemand: 1`) and is loaded by `AuctionHouseFrame_LoadUI()` when the player interacts with an auctioneer. `AuctionHouseFrame` does not exist before that. | `Blizzard_AuctionHouseUI/Blizzard_AuctionHouseUI.toc`, `Shared/Blizzard_AuctionHouseUI_Bootstrap.lua` |
| **Verified in game:** Forever loads the addon and the overlay attaches. That same toc declares `## AllowLoadGameType: mainline, cata, mists` (no `camelot`), yet it also loads `[Game]\Blizzard_AuctionData.lua` for `camelot` and excludes `[Family]\Blizzard_AuctionData.lua` for `camelot`. The dump alone does not show that the client loads this addon on Forever. Auctionite therefore never assumes the frame exists; it attaches only when `AuctionHouseFrame` appears. | same toc |
| Camelot overrides `AuctionHouse_ShouldUseRequiredLevel()` to return `true`, and defines the weapon and armor sub-categories in `AuctionCategories`. | `Blizzard_AuctionHouseUI/Camelot/Blizzard_AuctionData.lua` |

## 2. AuctionHouseFrame

Defined in `Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseFrame.xml` and `.lua`.

```xml
<Frame name="AuctionHouseFrame" toplevel="true" enableMouse="true" parent="UIParent"
       mixin="AuctionHouseFrameMixin" inherits="PortraitFrameTemplate" hidden="true">
```

### 2.1 Showing and hiding

- `Blizzard_AuctionHouseUI_Bootstrap.lua` registers the frame with `RegisterPlayerInteraction(Enum.PlayerInteractionType.Auctioneer, { frame = "AuctionHouseFrame", loadFunc = AuctionHouseFrame_LoadUI, showFunc = ShowAuctionHouseFrame, hideFunc = HideAuctionHouseFrame })`.
- `ShowAuctionHouseFrame()` loads the addon, then calls `ShowUIPanel(AuctionHouseFrame)`.
- `UIPanelWindows["AuctionHouseFrame"] = { area = "doublewide", pushable = 0, xoffset = 20, yoffset = -0, showFailedFunc = C_AuctionHouse.CloseAuctionHouse }`.
- `AuctionHouseFrameMixin:OnShow()` registers `AUCTION_HOUSE_FRAME_EVENTS` and calls `self:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)`.

### 2.2 Child frames (parent keys)

Kept visible by Auctionite (chrome):

| Key | Template / notes |
|---|---|
| `BuyTab`, `SellTab`, `AuctionsTab` | `AuctionHouseFrameDisplayModeTabTemplate`. KeyValue `displayMode` = `AuctionHouseFrameDisplayMode.Buy`, `.ItemSell`, `.Auctions`. |
| `Tabs` | Array of the three tab buttons (`parentArray="Tabs"` in `Classic/Blizzard_AuctionHouseTab.xml`); `AuctionHouseFrameMixin:OnLoad` iterates `#self.Tabs`. |
| `MoneyFrameInset`, `MoneyFrameBorder`, `MoneyFrame` | Player money display at the bottom of the frame. |
| `DialogOverlay`, `BuyDialog`, `DummyMoneyDisplayFrame` | Overlay and buy dialog; `BuyDialog` is not part of any display mode. |

Hidden by Auctionite (tab content, all referenced by name from `AuctionHouseFrameDisplayMode`):

| Key | Template |
|---|---|
| `SearchBar` | `AuctionHouseSearchBarTemplate` |
| `CategoriesList` | `AuctionHouseCategoriesListTemplate` |
| `BrowseResultsFrame` | `AuctionHouseBrowseResultsFrameTemplate` |
| `WoWTokenResults` | `BrowseWowTokenResultsTemplate` (no `hidden` attribute in XML) |
| `CommoditiesBuyFrame` | `AuctionHouseCommoditiesBuyFrameTemplate` |
| `ItemBuyFrame` | `AuctionHouseItemBuyFrameTemplate` |
| `ItemSellFrame`, `ItemSellList` | `AuctionHouseItemSellFrameTemplate`, `AuctionHouseItemListTemplate` |
| `CommoditiesSellFrame`, `CommoditiesSellList` | `AuctionHouseCommoditiesSellFrameTemplate`, `AuctionHouseCommoditiesSellListTemplate` |
| `WoWTokenSellFrame` | `WoWTokenSellFrameTemplate` (no `hidden` attribute in XML) |
| `AuctionsFrame` | `AuctionHouseAuctionsFrameTemplate` |

### 2.3 Display modes

`AuctionHouseFrameDisplayMode` is a **global** table; each value is an array of child keys that the mode shows.

| Mode | Frames shown | Tab |
|---|---|---|
| `Buy` | `CategoriesList`, `SearchBar`, `BrowseResultsFrame` | Buy |
| `WoWTokenBuy` | `CategoriesList`, `SearchBar`, `WoWTokenResults` | Buy |
| `CommoditiesBuy` | `CategoriesList`, `SearchBar`, `CommoditiesBuyFrame` | Buy (not in `tabsForDisplayMode`) |
| `ItemBuy` | `CategoriesList`, `SearchBar`, `ItemBuyFrame` | Buy (not in `tabsForDisplayMode`) |
| `CommoditiesSell` | `CommoditiesSellFrame`, `CommoditiesSellList` | Sell |
| `ItemSell` | `ItemSellFrame`, `ItemSellList` | Sell |
| `WoWTokenSell` | `WoWTokenSellFrame` | Sell |
| `Auctions` | `AuctionsFrame` | Auctions |

`AuctionHouseFrameDialogs = { "BuyDialog" }` and `AuctionHouseFramePopups = { "BID_AUCTION", "BUYOUT_AUCTION", "CANCEL_AUCTION", "TOKEN_AUCTIONABLE_TOKEN_OWNED", "TOKEN_NONE_FOR_SALE" }` are hidden on every mode change.

### 2.4 Methods and behaviour relied on

- `AuctionHouseFrameMixin:SetDisplayMode(displayMode)`:
  - First remaps `ItemSell`, `CommoditiesSell` and `WoWTokenSell` to whichever sell frame currently holds a post item, and `Buy` to `WoWTokenBuy` when the token category is selected.
  - **Returns early when `self.displayMode == displayMode`.**
  - Otherwise stores `self.displayMode`, hides every frame of the other modes, shows `self[name]` for each name in the new mode, calls `PanelTemplates_SetTab(self, tab)` and `UpdateTitle()` only when `self.tabsForDisplayMode[displayMode]` exists, then hides the dialogs and popups.
- `AuctionHouseFrameMixin:GetDisplayMode()` returns `self.displayMode`.
- `AuctionHouseFrameMixin:OnLoad()` builds `self.tabsForDisplayMode`: each tab's `displayMode` maps to its index; additionally `CommoditiesSell` and `WoWTokenSell` map to the Sell tab and `WoWTokenBuy` to the Buy tab.
- `AuctionHouseFrameDisplayModeTabMixin:OnClick()` calls `CallMethodOnNearestAncestor(self, "SetDisplayMode", self.displayMode)`, so clicking a tab (or `tab:Click()`) goes through `SetDisplayMode`.
- `AuctionHouseFrameMixin:OnLoad()` registers `ADDON_LOADED`, `AUCTION_HOUSE_POST_WARNING` and `AUCTION_HOUSE_POST_ERROR`.

### 2.5 Related globals

| Global | Notes |
|---|---|
| `AuctionCategories` | Created by `Blizzard_AuctionData.lua` (`AuctionCategories = {}`) and filled by `AuctionCategoryMixin` methods. Array of category objects with `name`, optional `subCategories` (same shape, nested up to three levels), `filters` (array of `{ classID, subClassID, inventoryType }`), optional `implicitFilter` (`Enum.AuctionHouseFilter`), `sortIndex` and `parent`. `AuctionHouseCategoriesListMixin:GetCategoryFilterData()` returns `categoryData.filters, categoryData.implicitFilter`. Does not exist until the addon has loaded. |
| `AuctionHouse_ShouldUseRequiredLevel()` | Returns `true` on Camelot. |
| `AuctionHouseUtil` | Helper table in `Shared/Blizzard_AuctionHouseUtil.lua` (for example `GetTimeLeftBandText`); available only after the addon loads. Auctionite does not depend on it. |

### 2.6 Copper values

`C_AuctionHouse.SupportsCopperValues()` is used by Blizzard's own UI to size the price columns and, when it returns `false`, to round the shown deposit **up to a whole silver**: `math.ceil(depositCost / COPPER_PER_SILVER) * COPPER_PER_SILVER` (`Shared/Blizzard_AuctionHouseSellFrame.lua`, `AuctionHouseSellFrameMixin:UpdateDeposit`). `C_AuctionHouse.ShouldAutoPopulatePrice()` controls whether the sell frames pre-fill a default price.

## 3. C_AuctionHouse

Environment `All`, system `AuctionHouse`, 86 functions, 47 events, 13 structures. Functions marked *restricted* carry `HasRestrictions = true` in the documentation (Auctionite's wrappers around them are meant to be called from a click).

### 3.1 Functions

| Function | Arguments | Returns | Notes |
|---|---|---|---|
| `CalculateCommodityDeposit` | `itemID: number, duration: luaIndex, quantity: number` | `depositCost: number?` |  |
| `CalculateItemDeposit` | `item: ItemLocation, duration: luaIndex, quantity: number` | `depositCost: number?` |  |
| `CanCancelAuction` | `ownedAuctionID: number` | `canCancelAuction: bool` |  |
| `CancelAuction` | `ownedAuctionID: number` | `-` | restricted (`HasRestrictions`) |
| `CancelCommoditiesPurchase` | `-` | `-` |  |
| `CancelSell` | `-` | `-` |  |
| `CloseAuctionHouse` | `-` | `-` |  |
| `ConfirmCommoditiesPurchase` | `itemID: number, quantity: number` | `-` |  |
| `ConfirmPostCommodity` | `item: ItemLocation, duration: luaIndex, quantity: number, unitPrice: BigUInteger` | `-` | restricted (`HasRestrictions`) |
| `ConfirmPostItem` | `item: ItemLocation, duration: luaIndex, quantity: number, bid: BigUInteger?, buyout: BigUInteger?` | `-` | restricted (`HasRestrictions`) |
| `FavoritesAreAvailable` | `-` | `favoritesAreAvailable: bool` |  |
| `GetAuctionInfoByID` | `auctionID: number` | `priceInfo: AuctionInfo?` |  |
| `GetAuctionItemSubClasses` | `classID: number` | `subClasses: table<number>` |  |
| `GetAvailablePostCount` | `item: ItemLocation` | `listCount: number` |  |
| `GetBidInfo` | `bidIndex: luaIndex` | `bid: BidInfo?` |  |
| `GetBidType` | `bidTypeIndex: luaIndex` | `typeItemKey: ItemKey?` |  |
| `GetBids` | `-` | `bids: table<BidInfo>` |  |
| `GetBrowseResults` | `-` | `browseResults: table<BrowseResultInfo>` |  |
| `GetCancelCost` | `ownedAuctionID: number` | `cancelCost: BigUInteger` |  |
| `GetCommoditySearchResultInfo` | `itemID: number, commoditySearchResultIndex: luaIndex` | `result: CommoditySearchResultInfo?` |  |
| `GetCommoditySearchResultsQuantity` | `itemID: number` | `totalQuantity: number` |  |
| `GetExtraBrowseInfo` | `itemKey: ItemKey` | `extraInfo: number` | may return nothing |
| `GetFilterGroups` | `-` | `filterGroups: table<AuctionHouseFilterGroup>` |  |
| `GetItemCommodityStatus` | `item: ItemLocation` | `isCommodity: ItemCommodityStatus` |  |
| `GetItemKeyFromItem` | `item: ItemLocation` | `itemKey: ItemKey` |  |
| `GetItemKeyInfo` | `itemKey: ItemKey, restrictQualityToFilter: bool = False` | `itemKeyInfo: ItemKeyInfo?` |  |
| `GetItemKeyRequiredLevel` | `itemKey: ItemKey` | `requiredLevel: number` | may return nothing |
| `GetItemKeySampleLink` | `itemKey: ItemKey` | `sampleItemLink: string?` | Returns a link for an item in this key's results with player-applied enchants, gems and reforges stripped |
| `GetItemSearchResultInfo` | `itemKey: ItemKey, itemSearchResultIndex: luaIndex` | `result: ItemSearchResultInfo?` |  |
| `GetItemSearchResultsQuantity` | `itemKey: ItemKey` | `totalQuantity: number` |  |
| `GetMaxBidItemBid` | `-` | `maxBid: BigUInteger?` |  |
| `GetMaxBidItemBuyout` | `-` | `maxBuyout: BigUInteger?` |  |
| `GetMaxCommoditySearchResultPrice` | `itemID: number` | `maxUnitPrice: BigUInteger?` |  |
| `GetMaxItemSearchResultBid` | `itemKey: ItemKey` | `maxBid: BigUInteger?` |  |
| `GetMaxItemSearchResultBuyout` | `itemKey: ItemKey` | `maxBuyout: BigUInteger?` |  |
| `GetMaxOwnedAuctionBid` | `-` | `maxBid: BigUInteger?` |  |
| `GetMaxOwnedAuctionBuyout` | `-` | `maxBuyout: BigUInteger?` |  |
| `GetNumBidTypes` | `-` | `numBidTypes: number` |  |
| `GetNumBids` | `-` | `numBids: number` |  |
| `GetNumCommoditySearchResults` | `itemID: number` | `numSearchResults: number` |  |
| `GetNumItemSearchResults` | `itemKey: ItemKey` | `numItemSearchResults: number` |  |
| `GetNumOwnedAuctionTypes` | `-` | `numOwnedAuctionTypes: number` |  |
| `GetNumOwnedAuctions` | `-` | `numOwnedAuctions: number` |  |
| `GetNumReplicateItems` | `-` | `numReplicateItems: number` |  |
| `GetOwnedAuctionInfo` | `ownedAuctionIndex: luaIndex` | `ownedAuction: OwnedAuctionInfo?` |  |
| `GetOwnedAuctionType` | `ownedAuctionTypeIndex: luaIndex` | `typeItemKey: ItemKey?` |  |
| `GetOwnedAuctions` | `-` | `ownedAuctions: table<OwnedAuctionInfo>` |  |
| `GetQuoteDurationRemaining` | `-` | `quoteDurationSeconds: number` |  |
| `GetReplicateItemBattlePetInfo` | `index: number` | `creatureID: number, displayID: number` | may return nothing |
| `GetReplicateItemInfo` | `index: number` | `name: string?, texture: fileID?, count: number, qualityID: number, usable: bool?, level: number, levelType: string?, minBid: BigUInteger, minIncrement: BigUInteger, buyoutPrice: BigUInteger, bidAmount: BigUInteger, highBidder: string?, bidderFullName: string?, owner: string?, ownerFullName: string?, saleStatus: number, itemID: number, hasAllInfo: bool?` |  |
| `GetReplicateItemLink` | `index: number` | `itemLink: string?` |  |
| `GetReplicateItemTimeLeft` | `index: number` | `timeLeft: number` |  |
| `GetTimeLeftBandInfo` | `timeLeftBand: AuctionHouseTimeLeftBand` | `timeLeftMinSeconds: number, timeLeftMaxSeconds: number` |  |
| `HasFavorites` | `-` | `hasFavorites: bool` |  |
| `HasFullBidResults` | `-` | `hasFullBidResults: bool` |  |
| `HasFullBrowseResults` | `-` | `hasFullBrowseResults: bool` |  |
| `HasFullCommoditySearchResults` | `itemID: number` | `hasFullResults: bool` |  |
| `HasFullItemSearchResults` | `itemKey: ItemKey` | `hasFullResults: bool` |  |
| `HasFullOwnedAuctionResults` | `-` | `hasFullOwnedAuctionResults: bool` |  |
| `HasMaxFavorites` | `-` | `hasMaxFavorites: bool` |  |
| `HasSearchResults` | `itemKey: ItemKey` | `hasSearchResults: bool` |  |
| `IsFavoriteItem` | `itemKey: ItemKey` | `isFavorite: bool` |  |
| `IsSellItemValid` | `item: ItemLocation, displayError: bool = True` | `valid: bool` |  |
| `IsThrottledMessageSystemReady` | `-` | `canSendThrottledMessage: bool` |  |
| `MakeItemKey` | `itemID: number, itemLevel: number = 0, itemSuffix: number = 0, battlePetSpeciesID: number = 0` | `itemKey: ItemKey` |  |
| `PlaceBid` | `auctionID: number, bidAmount: BigUInteger` | `-` | restricted (`HasRestrictions`) |
| `PostCommodity` | `item: ItemLocation, duration: luaIndex, quantity: number, unitPrice: BigUInteger` | `needsConfirmation: bool` | restricted (`HasRestrictions`) |
| `PostItem` | `item: ItemLocation, duration: luaIndex, quantity: number, bid: BigUInteger?, buyout: BigUInteger?` | `needsConfirmation: bool` | restricted (`HasRestrictions`) |
| `QueryBids` | `sorts: table<AuctionHouseSortType>, auctionIDs: table<number>` | `-` |  |
| `QueryOwnedAuctions` | `sorts: table<AuctionHouseSortType>` | `-` |  |
| `RefreshCommoditySearchResults` | `itemID: number` | `-` |  |
| `RefreshItemSearchResults` | `itemKey: ItemKey, minLevelFilter: number?, maxLevelFilter: number?` | `-` |  |
| `ReplicateItems` | `-` | `-` | This function should be used in place of an 'allItem' QueryAuctionItems call to query the entire auction house. |
| `RequestMoreBrowseResults` | `-` | `-` |  |
| `RequestMoreCommoditySearchResults` | `itemID: number` | `hasFullResults: bool` |  |
| `RequestMoreItemSearchResults` | `itemKey: ItemKey` | `hasFullResults: bool` |  |
| `RequestOwnedAuctionBidderInfo` | `auctionID: number` | `bidderName: cstring` |  |
| `SearchForFavorites` | `sorts: table<AuctionHouseSortType>` | `-` |  |
| `SearchForItemKeys` | `itemKeys: table<ItemKey>, sorts: table<AuctionHouseSortType>` | `-` |  |
| `SendBrowseQuery` | `query: AuctionHouseBrowseQuery` | `-` |  |
| `SendSearchQuery` | `itemKey: ItemKey, sorts: table<AuctionHouseSortType>, separateOwnerItems: bool, minLevelFilter: number = 0, maxLevelFilter: number = 0` | `-` | Search queries are restricted to 100 calls per minute. These should not be used to query the entire auction house. See ReplicateItems |
| `SendSellSearchQuery` | `itemKey: ItemKey, sorts: table<AuctionHouseSortType>, separateOwnerItems: bool` | `-` | Search queries are restricted to 100 calls per minute. These should not be used to query the entire auction house. See ReplicateItems. ItemKey should have its iLVL and suffix cleared before calling. |
| `SetFavoriteItem` | `itemKey: ItemKey, setFavorite: bool` | `-` |  |
| `ShouldAutoPopulatePrice` | `-` | `shouldAutoPopulatePrice: bool` |  |
| `StartCommoditiesPurchase` | `itemID: number, quantity: number` | `-` | restricted (`HasRestrictions`) |
| `SupportsCopperValues` | `-` | `supportsCopperValues: bool` |  |

### 3.2 Events

| Event | Payload | Notes |
|---|---|---|
| `AUCTION_CANCELED` | `auctionID: number` |  |
| `AUCTION_HOUSE_AUCTIONS_EXPIRED` | `auctionID: number` |  |
| `AUCTION_HOUSE_AUCTION_CREATED` | `auctionID: number` | This signal is not used in the base UI but is included for AddOn ease-of-use. |
| `AUCTION_HOUSE_BROWSE_FAILURE` | `-` |  |
| `AUCTION_HOUSE_BROWSE_RESULTS_ADDED` | `addedBrowseResults: table<BrowseResultInfo>` |  |
| `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` | `-` |  |
| `AUCTION_HOUSE_CLOSED` | `-` |  |
| `AUCTION_HOUSE_DISABLED` | `-` |  |
| `AUCTION_HOUSE_FAVORITES_UPDATED` | `-` |  |
| `AUCTION_HOUSE_ITEM_DELIVERY_DELAY_UPDATE` | `purchasedItemDeliveryDelay: number, cancelledItemDeliveryDelay: number` |  |
| `AUCTION_HOUSE_NEW_BID_RECEIVED` | `auctionID: number` |  |
| `AUCTION_HOUSE_NEW_RESULTS_RECEIVED` | `itemKey: ItemKey?` | This signal is not used in the base UI but is included for AddOn ease-of-use. Payload is nil for browse queries. |
| `AUCTION_HOUSE_POST_ERROR` | `-` |  |
| `AUCTION_HOUSE_POST_WARNING` | `-` |  |
| `AUCTION_HOUSE_PURCHASE_COMPLETED` | `auctionID: number` |  |
| `AUCTION_HOUSE_SCRIPT_DEPRECATED` | `-` |  |
| `AUCTION_HOUSE_SHOW` | `-` |  |
| `AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION` | `commodityName: string, commodityQuantity: number` |  |
| `AUCTION_HOUSE_SHOW_ERROR` | `error: AuctionHouseError` |  |
| `AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION` | `notification: AuctionHouseNotification, text: string, auctionID: number?` |  |
| `AUCTION_HOUSE_SHOW_NOTIFICATION` | `notification: AuctionHouseNotification` |  |
| `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED` | `-` |  |
| `AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED` | `-` |  |
| `AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED` | `-` |  |
| `AUCTION_HOUSE_THROTTLED_MESSAGE_SENT` | `-` |  |
| `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` | `-` |  |
| `AUCTION_MULTISELL_FAILURE` | `-` |  |
| `AUCTION_MULTISELL_START` | `numRepetitions: number` |  |
| `AUCTION_MULTISELL_UPDATE` | `createdCount: number, totalToCreate: number` |  |
| `BIDS_UPDATED` | `-` |  |
| `BID_ADDED` | `bidID: number` |  |
| `COMMODITY_PRICE_UNAVAILABLE` | `-` |  |
| `COMMODITY_PRICE_UPDATED` | `updatedUnitPrice: BigUInteger, updatedTotalPrice: BigUInteger` |  |
| `COMMODITY_PURCHASED` | `itemID: number, quantity: number` |  |
| `COMMODITY_PURCHASE_FAILED` | `-` |  |
| `COMMODITY_PURCHASE_SUCCEEDED` | `-` |  |
| `COMMODITY_SEARCH_RESULTS_ADDED` | `itemID: number` |  |
| `COMMODITY_SEARCH_RESULTS_RECEIVED` | `-` | `UniqueEvent` |
| `COMMODITY_SEARCH_RESULTS_UPDATED` | `itemID: number` | `UniqueEvent` |
| `EXTRA_BROWSE_INFO_RECEIVED` | `itemID: number` |  |
| `ITEM_KEY_ITEM_INFO_RECEIVED` | `itemID: number` |  |
| `ITEM_PURCHASED` | `itemID: number` |  |
| `ITEM_SEARCH_RESULTS_ADDED` | `itemKey: ItemKey` |  |
| `ITEM_SEARCH_RESULTS_UPDATED` | `itemKey: ItemKey, newAuctionID: number?` | `UniqueEvent` |
| `OWNED_AUCTIONS_UPDATED` | `-` |  |
| `OWNED_AUCTION_BIDDER_INFO_RECEIVED` | `auctionID: number, bidderName: cstring` |  |
| `REPLICATE_ITEM_LIST_UPDATE` | `-` |  |

### 3.3 Structures

#### `AuctionHouseBrowseQuery`

| Field | Type |
|---|---|
| `searchString` | `string` |
| `sorts` | `table<AuctionHouseSortType>` |
| `minLevel` | `number?` |
| `maxLevel` | `number?` |
| `filters` | `table<AuctionHouseFilter>?` |
| `itemClassFilters` | `table<AuctionHouseItemClassFilter>?` |

#### `AuctionHouseFilterGroup`

| Field | Type |
|---|---|
| `category` | `AuctionHouseFilterCategory` |
| `filters` | `table<AuctionHouseFilter>` |

#### `AuctionHouseItemClassFilter`

| Field | Type |
|---|---|
| `classID` | `number` |
| `subClassID` | `number?` |
| `inventoryType` | `InventoryType?` |

#### `AuctionHouseSortType`

| Field | Type |
|---|---|
| `sortOrder` | `AuctionHouseSortOrder` |
| `reverseSort` | `bool` |

#### `AuctionInfo`

| Field | Type |
|---|---|
| `itemKey` | `ItemKey` |
| `itemLink` | `string?` |
| `minBid` | `WOWMONEY?` |
| `bidAmount` | `WOWMONEY?` |
| `buyoutAmount` | `WOWMONEY?` |
| `bidder` | `WOWGUID?` |

#### `BidInfo`

| Field | Type |
|---|---|
| `auctionID` | `number` |
| `itemKey` | `ItemKey` |
| `itemLink` | `string?` |
| `timeLeft` | `AuctionHouseTimeLeftBand` |
| `minBid` | `BigUInteger?` |
| `bidAmount` | `BigUInteger?` |
| `buyoutAmount` | `BigUInteger?` |
| `bidder` | `WOWGUID?` |

#### `BrowseResultInfo`

| Field | Type |
|---|---|
| `itemKey` | `ItemKey` |
| `appearanceLink` | `string?` |
| `totalQuantity` | `number` |
| `minPrice` | `BigUInteger` |
| `containsOwnerItem` | `bool` |

#### `CommoditySearchResultInfo`

| Field | Type |
|---|---|
| `itemID` | `number` |
| `quantity` | `number` |
| `unitPrice` | `BigUInteger` |
| `auctionID` | `number` |
| `owners` | `table<string>` |
| `totalNumberOfOwners` | `number` |
| `timeLeftSeconds` | `number?` |
| `numOwnerItems` | `number` |
| `containsOwnerItem` | `bool` |
| `containsAccountItem` | `bool` |

#### `ItemKey`

| Field | Type |
|---|---|
| `itemID` | `number` |
| `itemLevel` | `number` |
| `itemSuffix` | `number` |
| `battlePetSpeciesID` | `number` |

#### `ItemKeyInfo`

| Field | Type |
|---|---|
| `itemID` | `number` |
| `battlePetSpeciesID` | `number` |
| `itemName` | `string` |
| `battlePetLink` | `string?` |
| `appearanceLink` | `string?` |
| `quality` | `ItemQuality` |
| `iconFileID` | `number` |
| `isPet` | `bool` |
| `isCommodity` | `bool` |
| `isEquipment` | `bool` |

#### `ItemSearchResultInfo`

| Field | Type |
|---|---|
| `itemKey` | `ItemKey` |
| `owners` | `table<string>` |
| `totalNumberOfOwners` | `number` |
| `timeLeft` | `AuctionHouseTimeLeftBand` |
| `auctionID` | `number` |
| `quantity` | `number` |
| `itemLink` | `string?` |
| `containsOwnerItem` | `bool` |
| `containsAccountItem` | `bool` |
| `containsSocketedItem` | `bool` |
| `bidder` | `WOWGUID?` |
| `minBid` | `BigUInteger?` |
| `bidAmount` | `BigUInteger?` |
| `buyoutAmount` | `BigUInteger?` |
| `timeLeftSeconds` | `number?` |

#### `OwnedAuctionInfo`

| Field | Type |
|---|---|
| `auctionID` | `number` |
| `itemKey` | `ItemKey` |
| `itemLink` | `string?` |
| `status` | `AuctionStatus` |
| `quantity` | `number` |
| `timeLeftSeconds` | `number?` |
| `timeLeft` | `AuctionHouseTimeLeftBand?` |
| `bidAmount` | `BigUInteger?` |
| `buyoutAmount` | `BigUInteger?` |
| `bidder` | `string?` |

#### `ReplicateItemInfo`

| Field | Type |
|---|---|
| `name` | `string?` |
| `texture` | `fileID?` |
| `count` | `number` |
| `qualityID` | `number` |
| `usable` | `bool?` |
| `level` | `number` |
| `levelType` | `string?` |
| `minBid` | `BigUInteger` |
| `minIncrement` | `BigUInteger` |
| `buyoutPrice` | `BigUInteger` |
| `bidAmount` | `BigUInteger` |
| `highBidder` | `string?` |
| `bidderFullName` | `string?` |
| `owner` | `string?` |
| `ownerFullName` | `string?` |
| `saleStatus` | `number` |
| `itemID` | `number` |
| `hasAllInfo` | `bool?` |


### 3.4 Enumerations

- **`AuctionHouseFilterCategory`**: `Uncategorized` = 0, `Equipment` = 1, `Rarity` = 2
- **`AuctionStatus`**: `Active` = 0, `Sold` = 1
- **`ItemCommodityStatus`**: `Unknown` = 0, `Item` = 1, `Commodity` = 2
- **`AuctionHouseCommoditySortOrder`**: `UnitPrice` = 0, `Quantity` = 1
- **`AuctionHouseError`**: `NotEnoughMoney` = 0, `HigherBid` = 1, `BidIncrement` = 2, `BidOwn` = 3, `ItemNotFound` = 4, `RestrictedAccountTrial` = 5, `HasRestriction` = 6, `IsBusy` = 7, `Unavailable` = 8, `ItemHasQuote` = 9, `DatabaseError` = 10, `MinBid` = 11, `NotEnoughItems` = 12, `RepairItem` = 13, `UsedCharges` = 14, `QuestItem` = 15, `BoundItem` = 16, `ConjuredItem` = 17, `LimitedDurationItem` = 18, `IsBag` = 19, `EquippedBag` = 20, `WrappedItem` = 21, `LootItem` = 22, `DoubleBid` = 23, `FavoritesMaxed` = 24, `ItemNotAvailable` = 25, `ItemBoundToAccountUntilEquip` = 26
- **`AuctionHouseExtraColumn`**: `None` = 0, `Ilvl` = 1, `Slots` = 2, `Level` = 3, `Skill` = 4
- **`AuctionHouseFilter`**: `None` = 0, `UncollectedOnly` = 1, `UsableOnly` = 2, `CurrentExpansionOnly` = 3, `UpgradesOnly` = 4, `ExactMatch` = 5, `PoorQuality` = 6, `CommonQuality` = 7, `UncommonQuality` = 8, `RareQuality` = 9, `EpicQuality` = 10, `LegendaryQuality` = 11, `ArtifactQuality` = 12, `LegendaryCraftedItemOnly` = 13
- **`AuctionHouseItemSortOrder`**: `Bid` = 0, `Buyout` = 1
- **`AuctionHouseNotification`**: `BidPlaced` = 0, `AuctionRemoved` = 1, `AuctionWon` = 2, `AuctionOutbid` = 3, `AuctionSold` = 4, `AuctionExpired` = 5
- **`AuctionHouseSortOrder`**: `Price` = 0, `Name` = 1, `Level` = 2, `Bid` = 3, `Buyout` = 4, `TimeRemaining` = 5
- **`AuctionHouseTimeLeftBand`**: `Short` = 0, `Medium` = 1, `Long` = 2, `VeryLong` = 3

## 4. Other documented APIs used

| Function | Arguments | Returns |
|---|---|---|
| `C_Container.GetContainerItemInfo` | `containerIndex: BagIndex, slotIndex: luaIndex` | `containerInfo: ContainerItemInfo` |
| `C_Container.GetContainerNumSlots` | `containerIndex: BagIndex` | `numSlots: number` |
| `C_Item.GetItemID` | `itemLocation: ItemLocation` | `itemID: number` |
| `C_Item.GetItemQualityColor` | `quality: ItemQuality` | `colorRGBR: number, colorRGBG: number, colorRGBB: number, qualityString: cstring` |
| `C_AddOns.GetAddOnMetadata` | `name: uiAddon, variable: cstring` | `value: cstring` |
| `C_Timer.After` | `seconds: number, callback: TimerCallback` | `-` |

`C_Container.GetContainerItemInfo` returns a `ContainerItemInfo` (or `nil` for an empty slot):

| Field | Type |
|---|---|
| `iconFileID` | `fileID` |
| `stackCount` | `number` |
| `isLocked` | `bool` |
| `quality` | `ItemQuality?` |
| `isReadable` | `bool` |
| `hasLoot` | `bool` |
| `hyperlink` | `string` |
| `isFiltered` | `bool` |
| `hasNoValue` | `bool` |
| `itemID` | `number` |
| `isBound` | `bool` |
| `itemName` | `string` |

`Enum.ItemQuality`: `Poor` = 0, `Common` = 1, `Uncommon` = 2, `Rare` = 3, `Epic` = 4, `Legendary` = 5, `Artifact` = 6, `Heirloom` = 7, `WoWToken` = 8.

Other engine-provided globals used: `hooksecurefunc`, `geterrorhandler`, `strjoin`, `tostringall`, `wipe`, `tContains` (alias of `table.contains`, `Blizzard_SharedXMLBase/TableUtil.lua`), `unpack`, `CreateFrame`, `ItemLocation`, `GameTooltip`, `UIParent`, `DEFAULT_CHAT_FRAME`, `SlashCmdList`, `NUM_TOTAL_EQUIPPED_BAG_SLOTS`, and the localized strings `TIME_LEFT_SHORT`, `TIME_LEFT_MEDIUM`, `TIME_LEFT_LONG`, `TIME_LEFT_VERY_LONG`, `AUCTION_DURATION_ONE`, `AUCTION_DURATION_TWO`, `AUCTION_DURATION_THREE`, `ACCEPT`, `CANCEL` (strings come from the client, not from the interface code).

## 5. Lua framework APIs used

| API | Signature and behaviour | Source |
|---|---|---|
| `Mixin` | `Mixin(object, ...)` copies the fields of each mixin into `object`. | `Blizzard_SharedXML/MixinUtil.lua` |
| `PanelTemplates_GetSelectedTab` | `(frame)` returns `frame.selectedTab`. | `Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.lua` |
| `PanelTemplates_SelectTab` / `PanelTemplates_DeselectTab` | `(tab)`; select hides `Left`, `Middle`, `Right`, shows `LeftActive`, `MiddleActive`, `RightActive` and disables the tab; deselect is the reverse. | same |
| `PanelTemplates_TabResize` | `(tab, padding, absoluteSize, minWidth, maxWidth, absoluteTextSize)`; uses `tab.Text`. | same |
| `MoneyInputFrame_SetCopper` | `(moneyFrame, money)` | `Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua` (also `Shared/`) |
| `MoneyInputFrame_GetCopper` | `(moneyFrame)` returns the total copper; reads `moneyFrame.gold`, `.silver`, `.copper`. | `Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua` |
| `MoneyInputFrame_SetOnValueChangedFunc` | `(moneyFrame, func)` stores `moneyFrame.onValueChangedFunc`. | same |
| `GetMoneyString` | `(money, separateThousands, checkGoldThreshold, showZeroAsGold, color)` returns a string with inline coin textures (or text symbols in colorblind mode). | `Blizzard_SharedXML/FormattingUtil.lua` |
| `StaticPopup_Show` | `(which, text_arg1, text_arg2, data, insertedFrame, customOnHideScript)`; errors if `StaticPopupDialogs[which]` does not exist. Dialog callbacks `OnAccept(dialog, data)` receive `data`. | `Blizzard_StaticPopup/StaticPopup.lua` |
| `UISpecialFrames` | Global array of frame names closed by ESC. | `Blizzard_UIParentPanelManager/Shared/UIParentPanelManager.lua` |
| `CreateDataProvider` | `(tbl)` returns a `DataProviderMixin` object wrapping `tbl` (not a copy). | `Blizzard_SharedXML/DataProvider.lua` |
| `CreateScrollBoxListLinearView` | Returns a linear list view. `view:SetElementExtent(extent)` sets a fixed row height (minimum 1). `view:SetElementInitializer(frameTemplateOrFrameType, initializer)` sets the pooled row frame and `initializer(frame, elementData)`. | `Blizzard_SharedXML/Shared/Scroll/ScrollBoxLinearView.lua`, `ScrollBoxListView.lua` |
| `ScrollUtil.InitScrollBoxListWithScrollBar` | `(scrollBox, scrollBar, scrollBoxView)` | `Blizzard_SharedXML/Shared/Scroll/ScrollUtil.lua` |
| ScrollBox methods | `ScrollBoxListMixin:SetDataProvider(dataProvider, retainScrollPosition)`, `:ForEachFrame(func)` (`func(frame, elementData)`), `:ScrollToElementData(elementData, alignment, offset, noInterpolation)`; `ScrollBoxBaseMixin:ScrollToBegin(noInterpolation)`, `:HasScrollableExtent()`. | `Blizzard_SharedXML/Shared/Scroll/ScrollBox.lua` |
| `BaseScrollBoxEvents` | Table with `OnScroll`, `OnSizeChanged`, `OnAllowScrollChanged`, `OnLayout`; the list ScrollBox generates all four callback events. Register with `scrollBox:RegisterCallback(event, func, owner)`; `func` receives `owner` first, then the event arguments (`OnScroll`: scroll percentage first). | same |
| `DropdownButtonMixin` | `:SetupMenu(generator)` where `generator(dropdown, rootDescription)` (asserts a function), `:GenerateMenu()` re-runs the generator. | `Blizzard_Menu/DropdownButton.lua` |
| `DropdownSelectionTextMixin:SetDefaultText` | `(text)`; text shown when no radio is selected. Part of `WowStyle1DropdownMixin`. | `Blizzard_Menu/MenuTemplates.lua` |
| Menu root description | `rootDescription:CreateRadio(text, isSelected, setSelected, data)` (`MenuUtil.CreateRadio`). | `Blizzard_Menu/MenuUtil.lua` |
| `ItemButtonMixin` | `:SetItem(itemIDOrLinkOrName)`, `:SetItemLocation(itemLocation)`, `:Reset()`, `:GetItemLink()`, `:GetItem()`, `:SetItemButtonCount(count)`, and in the Mainline file `:SetItemButtonTexture(texture)`, `:SetItemButtonQuality(quality, itemIDOrLink, suppressOverlays, isBound, ignoreColorOverrides)`. | `Blizzard_ItemButton/Shared/ItemButtonTemplate.lua`, `Mainline/ItemButtonTemplate.lua` |
| `SearchBoxTemplate` | Enter runs `EditBox_ClearFocus` in the template; the placeholder is the `Instructions` FontString. | `Blizzard_SharedXML/Shared/InputBox/InputBoxTemplates.xml` |

## 6. XML templates and frame types

Auctionite never names these directly from Lua; each is wrapped in `Frames/Templates.xml` (see [DESIGN.md](../DESIGN.md)).

| Template / type | Parent keys Auctionite relies on | Source |
|---|---|---|
| `UIPanelButtonTemplate` | none (uses `SetText`) | `Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml` |
| `UICheckButtonTemplate` | `Text` | `Blizzard_SharedXML/Shared/Button/CheckButtonTemplates.xml` |
| `InputBoxTemplate` | none | `Blizzard_SharedXML/Shared/InputBox/InputBoxTemplates.xml` |
| `SearchBoxTemplate` | `Instructions` | same |
| `WowStyle1DropdownTemplate` (frame type `DropdownButton`, intrinsic) | none | `Blizzard_Menu/Mainline/MenuTemplates.xml`, `Blizzard_Menu/DropdownButton.xml` |
| `OptionsSliderTemplate` | `Low`, `High`, `Text` | `Blizzard_FrameXML/DeprecatedTemplates.xml` (inherits `UISliderTemplateWithLabels` in `SharedUIPanelTemplates.xml`) |
| `MoneyInputFrameTemplate` | `gold`, `silver`, `copper` (read by `MoneyInputFrame_GetCopper`); needs a frame name for its `$parent` children | `Blizzard_MoneyFrame/Mainline/MoneyInputFrame.xml` |
| `PanelTabButtonTemplate` | `Text`, `Left`, `Middle`, `Right`, `LeftActive`, `MiddleActive`, `RightActive` | `Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml` |
| `ScrollFrameTemplate` | `ScrollBar` (created by `ScrollFrame_OnLoad`) | `Blizzard_SharedXML/SecureUIPanelTemplates.xml` and `.lua` |
| `WowScrollBoxList`, `MinimalScrollBar` (frame type `EventFrame`) | none | `Blizzard_SharedXML/Shared/Scroll/` |
| `InsetFrameTemplate` | none | `Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml` |
| `BasicFrameTemplateWithInset` | `TitleText`, `CloseButton` | `Blizzard_UIPanelTemplates/Mainline/UIPanelTemplates.xml` |
| Frame type `ItemButton` (intrinsic, mixin `ItemButtonMixin`) | `icon`, `Count`, `IconBorder` (children named `$parentIconTexture`, `$parentCount`; give it a name) | `Blizzard_ItemButton/Shared/ItemButtonTemplate.xml` |
| Atlas `auctionhouse-ui-sortarrow` | n/a; Blizzard flips it with `SetTexCoord(0, 1, 1, 0)` for the reversed sort state | `Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseTableBuilder.xml` / `.lua` |
| Textures `Interface\Buttons\UI-PlusButton-Up`, `UI-MinusButton-Up`, `Interface\TargetingFrame\UI-StatusBar` | n/a | used by Blizzard's own XML and Lua |

`Blizzard_UIPanelTemplates` ships a Camelot override file (`Camelot/UIPanelTemplatesOverrides.xml`, defines `RoleCountLargeNoScriptsTemplate`) and `Blizzard_Menu` ships `Camelot/Menu.xml`; neither changes the templates above.

## 7. APIs used by the core, AuctioniteFrame, AuctioniteCharts and AuctioniteSync

Sections 2 to 6 cover what AuctioniteAuctions and AuctioniteFrame use; this section covers the rest. Signatures come from `Blizzard_APIDocumentationGenerated/*` unless another file is named.

### 7.1 Addons (`C_AddOns`, `AddOnsDocumentation.lua`)

| Function | Signature | Used by |
|---|---|---|
| `C_AddOns.GetNumAddOns()` | `-> number` | core `ScanModules` |
| `C_AddOns.GetAddOnInfo(name)` | `name: uiAddon -> name, title, notes, loadable, reason, security` | core `ScanModules` (name, title, notes only) |
| `C_AddOns.GetAddOnMetadata(name, variable)` | `-> value: cstring` | `Version`, `X-Auctionite-Module`, `X-Auctionite-LoadOn`, `X-Auctionite-Commands`. Read from addons that are not loaded yet; **verify in game** on every client. |
| `C_AddOns.DoesAddOnExist(name)` | `-> exists: bool` | `Auctionite.API.DoesAddOnExist` |
| `C_AddOns.IsAddOnLoaded(name)` | `-> loadedOrLoading: bool, loaded: bool` | `Auctionite.API.IsAddOnLoaded` (first value only) |
| `C_AddOns.GetAddOnEnableState(name, character = "0")` | `-> state: AddOnEnableState` (`None` 0, `Some` 1, `All` 2) | `Auctionite.API.IsAddOnDisabled` |
| `C_AddOns.IsAddOnLoadOnDemand(name)` | `-> bool` | core `GetAddOnState`, `ScanModules` |
| `C_AddOns.LoadAddOn(name)` | `-> loaded: bool?, value: string?` | core `LoadModule` (first value only) |

`uiAddon` accepts a name or an index. Legacy clients have the same functions as globals; `GetAddOnEnableState` then takes `(character, name)`.

### 7.2 Chat (`C_ChatInfo`, `ChatInfoDocumentation.lua`; enums in `ChatConstantsDocumentation.lua`)

| Function / event | Signature | Notes |
|---|---|---|
| `C_ChatInfo.RegisterAddonMessagePrefix(prefix)` | `-> result: RegisterAddonMessagePrefixResult` | `SecretArguments = AllowedWhenUntainted` |
| `C_ChatInfo.SendAddonMessage(prefix, message, chatType?, target?)` | `-> result: SendAddonMessageResult` | `chatType` defaults to `SLASH_CMD_PARTY`; `target` only for targeted channels; `SecretArguments = NotAllowed` |
| `C_ChatInfo.InChatMessagingLockdown()` | `-> isRestricted: bool` | "Returns true if API security restrictions regarding chat messaging are in effect." |
| `CHAT_MSG_ADDON` | `prefix, text, channel, sender, target, zoneChannelID, localID, name, instanceID` | |

`Enum.SendAddonMessageResult`: `Success` 0, `InvalidPrefix` 1, `InvalidMessage` 2, `AddonMessageThrottle` 3, `InvalidChatType` 4, `NotInGroup` 5, `TargetRequired` 6, `InvalidChannel` 7, `ChannelThrottle` 8, `GeneralError` 9, `NotInGuild` 10, `AddOnMessageLockdown` 11, `TargetOffline` 12.

The dump does not state the maximum message length; Sync assumes 255 bytes (**verify in game**).

### 7.3 Realm, time, group and state

| Function | Signature | Source |
|---|---|---|
| `GetNormalizedRealmName()` | `-> cstring` | `PlayerScriptDocumentation.lua` |
| `C_AutoComplete.GetAutoCompleteRealms()` | `-> string[]` | `AutoCompleteDocumentation.lua`; the global `GetAutoCompleteRealms` exists only in `Blizzard_DeprecatedAutoComplete/Deprecated_AutoComplete.lua` |
| `GetServerTime()`, `GetTime()` | `-> number` | `SystemTimeDocumentation.lua` |
| `IsInInstance()` | `-> isInInstance: bool, instanceType: cstring` | `InstanceDocumentation.lua` |
| `InCombatLockdown()` | `-> bool` | `RestrictedActionsDocumentation.lua` |
| `IsInGuild()`, `UnitName(unit)` | | `UnitDocumentation.lua` |
| `IsLoggedIn()` | `-> bool` | `VoiceChatDocumentation.lua` (listed there; Auctionite tracks `PLAYER_LOGIN` itself) |
| `IsInGroup(category?)`, `IsInRaid(category?)`, `GetNumGroupMembers(category?)`, `LE_PARTY_CATEGORY_HOME` | | **Not in the generated docs.** Used by Blizzard code (`Blizzard_RestrictedAddOnEnvironment/SecureGroupHeaders.lua`, `Blizzard_ChatFrame/Shared/VoiceChatTranscriptionFrame.lua`); the category argument is **verify in game**. |
| `C_Item.GetItemQualityColor(quality)` | `-> r, g, b, qualityString` | `ItemDocumentation.lua`; wrapped as `Auctionite.API.GetItemQualityColor` (falls back to the legacy global) |
| `C_Item.GetItemInfo(itemInfo)` | `-> itemName, itemLink, ...` | `ItemDocumentation.lua` (Retail, Forever and the classic tree); wrapped as `Auctionite.API.GetItemInfo` (falls back to the legacy global) |
| `SetItemButtonTexture(button, texture)`, `SetItemButtonQuality(button, quality, itemIDOrLink, ...)`, `SetItemButtonCount(button, count, abbreviate)` | | Globals in `Blizzard_ItemButton/*/ItemButtonTemplate.lua` on every client; on Retail and Forever they call the `ItemButtonMixin` method when the button has it |
| `NUM_BAG_SLOTS`, `NUM_TOTAL_EQUIPPED_BAG_SLOTS` | | `NUM_BAG_SLOTS` on every client; `NUM_TOTAL_EQUIPPED_BAG_SLOTS` (`NUM_BAG_SLOTS + NUM_REAGENTBAG_SLOTS`) only on Retail and Forever |
| `C_Timer.After`, `C_Timer.NewTimer`, `C_Timer.NewTicker` | | `UITimerDocumentation.lua`; tickers and timers have `:Cancel()` |

### 7.4 Settings window

| API | Source | Notes |
|---|---|---|
| `Settings.RegisterCanvasLayoutCategory(frame, name)` | `Blizzard_Settings_Shared/Blizzard_Settings.lua` | returns the category |
| `Settings.RegisterAddOnCategory(category)` | same | |
| `Settings.OpenToCategory(categoryID, scrollToElementName?)` | same | `category:GetID()` |

`Blizzard_Settings_Shared` has `## AllowLoad: Both` and no `LoadOnDemand`, so it loads before user addons. The separate `Blizzard_Settings` addon is load-on-demand and is not used by Auctionite. The core creates its Settings page on its own `Initialized` event, after this addon has loaded; on a client without `Settings` the page is skipped (**verify in game** on Classic Era).

### 7.5 Fonts and frames used by AuctioniteCharts

| API | Notes |
|---|---|
| `FontString:SetFont(path, height, flags)` | Loads the bundled `Fonts/DejaVuSansBraille.ttf`. Whether the client's own fonts contain braille glyphs is **verify in game**; Auctionite bundles a font so it does not depend on it. |
| `FontString:GetUnboundedStringWidth()`, `:GetStringWidth()`, `:GetStringHeight()`, `:SetSpacing()` | Cell measurement (`GetUnboundedStringWidth` appears in 19 files of the dump). |
| `Mixin(object, ...)` | Applies `ChartMixin`. |

