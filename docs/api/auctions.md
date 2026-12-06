# Auctionite API: AuctioniteAuctions

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteAuctions (`Auctionite.Module.Auctions`)

Load-on-demand. `## Dependencies: Auctionite, AuctioniteFrame`; `## SavedVariables: AuctioniteDB, AuctioniteDebugDB`; `## X-Auctionite-LoadOn: AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI`; `## X-Auctionite-Commands: layout, state, dump`; `## X-Auctionite-Messages: Attached, TabShown, TabHidden, ScanDataUpdated`. Files (one per component): `Frames/AuctionFrame.xml`, `AH.lua`, `AuctionFrame.lua`, `Tabs.lua`, `Debug.lua`, `ScanData.lua`; Scan and Stats will add `Scan.lua` and `Stats.lua`.

| Component | Toggleable | Depends on | Command |
|---|---|---|---|
| `AH` | no | - | - |
| `AuctionFrame` | yes (on) | - | `/nite layout` |
| `Tabs` | yes (on) | `AuctionFrame` | - |
| `Debug` | yes (**off**) | `AuctionFrame` | `/nite state`, `/nite dump` |
| `ScanData` | no | `AH` | - |

## 1.1 Component AH (`Auctionite.Module.Auctions.AH`)

Auction House wrappers. Defined in `AuctioniteAuctions/AH.lua`; no dependencies; not toggleable; exists once the AuctioniteAuctions module has loaded. `AH.Backend` (`Enums.AuctionHouseBackend`) is chosen once at load from the game type ([DESIGN.md](../../DESIGN.md#3-one-codebase-for-every-client)): `Modern` on Retail, Forever and Mists Classic, `Legacy` on Classic Era and TBC Anniversary. On `Legacy` every wrapper errors until the legacy backend exists. `AH.ModernAPI` is the `C_AuctionHouse` table on the Modern backend and `nil` on Legacy; components that need the Modern API name `Auctionite.Module.Auctions.AH.ModernAPI` in `requires`. `AH:IsSupported()` returns whether the backend is `Modern`. Every wrapper forwards to the `C_AuctionHouse` function named in its entry; argument and return types of those functions are in [blizzard-api.md](../blizzard-api.md#3-c_auctionhouse). Wrappers that need the Auction House to be open fail on the Blizzard side when it is not.

### 1.1.1 Structure types used by AH

| Type | Shape |
|---|---|
| `BrowseOptions` | `{ text: string?, minLevel: number?, maxLevel: number?, filters: number[]?, categories: AuctionHouseItemClassFilter[]?, sorts: AuctionHouseSortType[]? }`. `filters` are `AH.Filter` values. |
| `SearchOptions` | `{ sorts: AuctionHouseSortType[]?, separateOwnerItems: boolean?, minLevel: number?, maxLevel: number? }` |
| `AuctionHouseSortType` | `{ sortOrder: number, reverseSort: boolean }`; build with `AH:MakeSort` |
| `SellableItem` | `{ bag: number, slot: number, location: ItemLocation, itemID: number, link: string, icon: number, count: number, quality: number, name: string, status: number, valid: boolean }` |
| `CategoryNode` | `{ key: string, text: string, data: AuctionCategory, children: CategoryNode[]? }` (`data` is Blizzard's category object, see [blizzard-api.md](../blizzard-api.md#25-related-globals)) |

### 1.1.2 Constants and fields

#### `AH.SortOrder` : `table`

`Enum.AuctionHouseSortOrder`: `Price`, `Name`, `Level`, `Bid`, `Buyout`, `TimeRemaining`.

```lua
local AH = Auctionite.Module.Auctions.AH
local sorts = { AH:MakeSort(AH.SortOrder.Name, false) }
```

#### `AH.Filter` : `table`

`Enum.AuctionHouseFilter` (usable only, uncollected only, quality filters, ...).

```lua
local AH = Auctionite.Module.Auctions.AH
AH:Browse({ filters = { AH.Filter.UsableOnly } })
```

#### `AH.TimeLeftBand` : `table`

`Enum.AuctionHouseTimeLeftBand`: `Short`, `Medium`, `Long`, `VeryLong`.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.TimeLeftText(AH.TimeLeftBand.Long))
```

#### `AH.ItemCommodityStatus` : `table`

`Enum.ItemCommodityStatus`: `Unknown`, `Item`, `Commodity`.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.ItemCommodityStatus.Commodity)
```

#### `AH.Error` : `table`

`Enum.AuctionHouseError` values, as received in `AUCTION_HOUSE_SHOW_ERROR`.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.Error.DatabaseError)
```

#### `AH.Duration` : `table<string, number>`

Post durations as `luaIndex` values: `Short = 1`, `Medium = 2`, `Long = 3`. The same table as `Auctionite.Enums.AuctionDuration` (defined at the top of `AH.lua`). Use `AH:GetDurationText` for the localized label.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.Duration.Long)
```

#### State `Auctions.AH.House` : `Enums.AuctionHouse?`

The house of the Auction House last opened this session, set from `AH:DetectHouse()` on `AUCTION_HOUSE_SHOW` and in `OnInitialize` when the Auction House is already open. It stays after the Auction House closes; `nil` until the first open.

```lua
print(Auctionite:GetState("Auctions.AH.House"))
```

#### State `Auctions.AH.IsOpen` : `boolean`

Tracks `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`; initialized from `C_PlayerInteractionManager.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Auctioneer)` when that API exists. Read it with `AH:IsOpen()` or `AH.state.IsOpen`.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.state.IsOpen, Auctionite:GetState("Auctions.AH.IsOpen"))
```

### 1.1.3 State

#### `AH:OnInitialize()`

Component lifecycle hook: sets the `Auctions.AH.IsOpen` state (and `Auctions.AH.House` when open) from the client's current interaction state, then registers the `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED` event handlers that maintain it.

> **WARN:** The initial state is queried because this addon is normally loaded by the `AUCTION_HOUSE_SHOW` event itself, which the handler below never sees.

> **WARN:** Calling it again registers the handlers twice.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
-- Called by the core (Core.lua).
AH:OnInitialize()
```

#### `AH:IsOpen()`

True while the Auction House is open.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:IsOpen())
```

#### House key

`AH.SplitHouses` is `true` on clients whose Auction Houses are split by faction (`Enums.GameClient` `Vanilla`, `TBC`, `Forever`, `Mists`; Mists **verify in game**). A house key is `Util.GetRealmKey()` and the house name, as in `Firemaw-Horde`, `Draenor-Shared` or, on Forever, `US-Alliance`. `AH.RegionCommodities` is `true` on Retail, where commodities trade on one house per region (since patch 9.2.7, **verify in game**): their key is the region and `Commodity`, as in `US-Commodity`. Design: [DESIGN.md](../../DESIGN.md#83-scandata-scan-and-stats).

| Member | Returns |
|---|---|
| `AH:DetectHouse()` | `Enums.AuctionHouse` of the open Auction House: `Shared` unless `SplitHouses`, else the auctioneer's faction, or `Neutral` when the auctioneer has none. Only meaningful while the Auction House is open. |
| `AH:GetHomeHouse()` | `Enums.AuctionHouse` of the player's own faction, or `Shared` unless `SplitHouses`. |
| `AH:MakeHouseKey(house)` | `string`: the house key for an `Enums.AuctionHouse` value. |
| `AH:GetHouseKey()` | `string`: the key of the house last opened this session, else the home house. |
| `AH:GetHomeHouseKey()` | `string`: the key of the home house. |
| `AH:GetCommodityHouseKey()` | `string?`: the region commodity house (`GetCurrentRegionName()` and `Commodity`), `nil` unless `RegionCommodities`. |
| `AH:GetItemHouseKey(itemKey)` | `string?`: the house key for a Blizzard `ItemKey`: the commodity house for a commodity when `RegionCommodities`, else `GetHouseKey()`. `nil` while `IsCommodity` cannot tell yet; wait for `ITEM_KEY_ITEM_INFO_RECEIVED`. |

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetHouseKey(), AH:GetHomeHouseKey(), AH:GetItemHouseKey(AH:MakeItemKey(2589)))
```

#### `AH:Close()`

Closes the Auction House.

Wraps `C_AuctionHouse.CloseAuctionHouse`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:Close()
```

#### `AH:IsReady()`

Whether the throttled message system can take another query.

Wraps `C_AuctionHouse.IsThrottledMessageSystemReady`.

> **WARN:** When it is `false` a query is queued or dropped by the server throttle; wait for `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
if AH:IsReady() then AH:Browse() end
```

#### `AH:SupportsCopper()`

Whether auction prices may carry copper.

Wraps `C_AuctionHouse.SupportsCopperValues`.

> **WARN:** When `false`, Blizzard rounds deposits up to a whole silver before showing them.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:SupportsCopper())
```

#### `AH:ShouldAutoPopulatePrice()`

Whether the sell UI pre-fills a default price.

Wraps `C_AuctionHouse.ShouldAutoPopulatePrice`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:ShouldAutoPopulatePrice())
```

#### `AH:GetDurationText(duration)`

Localized label for a post duration.

| Parameter | Type | Description |
|---|---|---|
| `duration` | `number` | `AH.Duration` value (1-3). |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetDurationText(AH.Duration.Medium))
```

#### `AH.TimeLeftText(band)`

Maps an `Enum.AuctionHouseTimeLeftBand` value to the client's `TIME_LEFT_*` string. Stateless: call with a dot.

| Parameter | Type | Description |
|---|---|---|
| `band` | `number` | `AH.TimeLeftBand` value. |

**Returns:** `string`: empty when unknown.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.TimeLeftText(AH.TimeLeftBand.Short))
```

### 1.1.4 Item keys

#### `AH.ItemKeyToString(itemKey)`

Builds `"itemID:itemLevel:itemSuffix:battlePetSpeciesID"` with trailing zero fields dropped; missing fields count as 0. This string is the item key in scan data and Sync ([DESIGN.md](../../DESIGN.md#83-scandata-scan-and-stats)). Stateless: call with a dot.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.ItemKeyToString({ itemID = 6948, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }))  --> 6948
print(AH.ItemKeyToString({ itemID = 82800, battlePetSpeciesID = 39 }))  --> 82800:0:0:39
```

#### `AH.StringToItemKey(text)`

Parses an `AH.ItemKeyToString` string back into an `ItemKey` with all four fields. Stateless: call with a dot.

**Returns:** `ItemKey?`: `nil` for an empty string, a non-number field or more than four fields.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.StringToItemKey("15210:0:1185").itemSuffix)  --> 1185
```

#### `AH.ItemKeyFromLink(link)`

Builds an `ItemKey` from an item link for the legacy Auction House, which has no `ItemKey`: `itemID` from field 1 and `itemSuffix` from field 7 of `item:itemID:enchantID:gem1:gem2:gem3:gem4:suffixID`; empty fields count as 0. The link layout was checked in game on TBC Anniversary: `item:15550::::::693:...` (Thick Scale Crown of the Tiger) gives `15550:0:693`. Stateless: call with a dot.

> **WARN:** Legacy backend only. On Forever field 7 is empty and the random suffix is a bonus ID (checked in game), so every suffix of an item gives the same key; the `/nite dump` keys have that flaw. Use `AH.ItemKeyToString` on Blizzard's `ItemKey` with the Modern backend.

**Returns:** `ItemKey?`: `nil` when the text has no `item:` link or the itemID is 0.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.ItemKeyToString(AH.ItemKeyFromLink(link)))  --> 15210:0:1185
```

#### `AH:MakeItemKey(itemID, itemLevel, itemSuffix, battlePetSpeciesID)`

Builds an `ItemKey`; missing parts default to 0.

Wraps `C_AuctionHouse.MakeItemKey`.

| Parameter | Type | Description |
|---|---|---|
| `itemID` | `number` | Item id. |
| `itemLevel` | `number?` | Default 0. |
| `itemSuffix` | `number?` | Default 0. |
| `battlePetSpeciesID` | `number?` | Default 0. |

**Returns:** `ItemKey`

```lua
local AH = Auctionite.Module.Auctions.AH
local itemKey = AH:MakeItemKey(6948)
```

#### `AH:GetItemKeyInfo(itemKey, restrictQualityToFilter)`

Display info for a key (name, quality, icon, `isCommodity`, ...).

Wraps `C_AuctionHouse.GetItemKeyInfo`.

> **WARN:** Returns `nil` until the client has the item data (listen for `ITEM_KEY_ITEM_INFO_RECEIVED`).

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `restrictQualityToFilter` | `boolean?` | Default `false`. |

**Returns:** `ItemKeyInfo?`

```lua
local AH = Auctionite.Module.Auctions.AH
local info = AH:GetItemKeyInfo(AH:MakeItemKey(6948))
print(info and info.itemName)
```

#### `AH:GetItemKeyFromItem(itemLocation)`

Item key of an item in the player's bags.

Wraps `C_AuctionHouse.GetItemKeyFromItem`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `ItemKey`

```lua
local AH = Auctionite.Module.Auctions.AH
local itemKey = AH:GetItemKeyFromItem(ItemLocation:CreateFromBagAndSlot(0, 1))
```

#### `AH:GetItemKeyRequiredLevel(itemKey)`

Required level of the item behind a key.

Wraps `C_AuctionHouse.GetItemKeyRequiredLevel`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetItemKeyRequiredLevel(AH:MakeItemKey(6948)))
```

#### `AH:GetItemKeySampleLink(itemKey)`

A link for an item in the key's results with player-applied enchants and gems stripped.

Wraps `C_AuctionHouse.GetItemKeySampleLink`.

> **WARN:** Mists Classic has `C_AuctionHouse` without `GetItemKeySampleLink`. There it returns the item's base link (`Auctionite.API.GetItemInfo`): no suffix or bonus IDs, and `nil` until the client has the item data.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetItemKeySampleLink(AH:MakeItemKey(6948)))
```

#### `AH:IsCommodity(itemKey)`

True when the key is a stackable commodity, `false` when it is not, `nil` while the client has no data for the item (`GetItemKeyInfo` returns `nil` until `ITEM_KEY_ITEM_INFO_RECEIVED`).

> **WARN:** The result-reading wrappers below treat `nil` as not a commodity.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean?`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:IsCommodity(AH:MakeItemKey(2589)))
```

### 1.1.5 Browsing

#### `AH:MakeSort(sortOrder, reverse)`

Builds a `AuctionHouseSortType`.

| Parameter | Type | Description |
|---|---|---|
| `sortOrder` | `number` | `AH.SortOrder` value. |
| `reverse` | `boolean?` | Descending when `true`. |

**Returns:** `AuctionHouseSortType`

```lua
local AH = Auctionite.Module.Auctions.AH
local sort = AH:MakeSort(AH.SortOrder.Price, true)
```

#### `AH:Browse(opts)`

Starts a browse query; results arrive with `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`.

Wraps `C_AuctionHouse.SendBrowseQuery`.

| Parameter | Type | Description |
|---|---|---|
| `opts` | `BrowseOptions?` | Query options. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:Browse({ text = "linen", sorts = { AH:MakeSort(AH.SortOrder.Price, false) } })
```

#### `AH:BrowseMore()`

Requests the next page of browse results (`AUCTION_HOUSE_BROWSE_RESULTS_ADDED`).

Wraps `C_AuctionHouse.RequestMoreBrowseResults`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
if not AH:HasFullBrowseResults() then AH:BrowseMore() end
```

#### `AH:HasFullBrowseResults()`

True when every browse result has been received.

Wraps `C_AuctionHouse.HasFullBrowseResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasFullBrowseResults())
```

#### `AH:GetBrowseResults()`

Current browse results.

Wraps `C_AuctionHouse.GetBrowseResults`.

**Returns:** `BrowseResultInfo[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, result in ipairs(AH:GetBrowseResults()) do print(result.minPrice) end
```

#### `AH:ReplicateItems()`

Requests every auction of the open house at once. The results arrive with `REPLICATE_ITEM_LIST_UPDATE`. Blizzard may throttle the request; how often it is allowed on each client is **verify in game**.

Wraps `C_AuctionHouse.ReplicateItems`.

**Returns:** `nil`

#### `AH:GetNumReplicateItems()`

Number of auctions in the replicate list.

Wraps `C_AuctionHouse.GetNumReplicateItems`.

**Returns:** `number`

#### `AH:GetReplicateItemInfo(index)` / `AH:GetReplicateItemLink(index)`

One auction of the replicate list: `GetReplicateItemInfo` returns `name, texture, count, qualityID, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount, highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo`; `GetReplicateItemLink` the item link, `nil` until the item data has loaded.

> **WARN:** `index` counts from 0 to `GetNumReplicateItems() - 1`. The dump types it as `number`, not `luaIndex` as Blizzard's other lists.

Wraps `C_AuctionHouse.GetReplicateItemInfo` and `C_AuctionHouse.GetReplicateItemLink`.

```lua
local AH = Auctionite.Module.Auctions.AH
for i = 0, AH:GetNumReplicateItems() - 1 do print(AH:GetReplicateItemLink(i)) end
```

#### `AH:SearchFavorites(sorts)`

Browses the player's favorite items.

Wraps `C_AuctionHouse.SearchForFavorites`.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:SearchFavorites()
```

#### `AH:SearchItemKeys(itemKeys, sorts)`

Browses a specific list of item keys.

Wraps `C_AuctionHouse.SearchForItemKeys`.

| Parameter | Type | Description |
|---|---|---|
| `itemKeys` | `ItemKey[]` | Keys to look up. |
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:SearchItemKeys({ AH:MakeItemKey(6948) })
```

### 1.1.6 Results for one item key

Commodity and non-commodity keys use different Blizzard functions; these wrappers pick the right one with `AH:IsCommodity`.

#### `AH:SearchItem(itemKey, opts)`

Searches the auctions of one item key (buy side).

Wraps `C_AuctionHouse.SendSearchQuery`.

> **WARN:** The server limits search queries to 100 per minute and they must not be used to scan the whole house (use `ReplicateItems`).

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `opts` | `SearchOptions?` | Query options. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:SearchItem(AH:MakeItemKey(2589), { sorts = { AH:MakeSort(AH.SortOrder.Price, false) } })
```

#### `AH:SearchItemForSell(itemKey, sorts, separateOwnerItems)`

Sell-side search that can separate the player's own auctions.

Wraps `C_AuctionHouse.SendSellSearchQuery`.

> **WARN:** Blizzard expects `itemLevel` and `itemSuffix` to be cleared on the key before a sell search.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |
| `separateOwnerItems` | `boolean?` | Default `false`. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:SearchItemForSell(AH:MakeItemKey(2589), nil, true)
```

#### `AH:RefreshResults(itemKey, minLevel, maxLevel)`

Refreshes the results of an already searched key.

Wraps `C_AuctionHouse.RefreshCommoditySearchResults` / `RefreshItemSearchResults`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `minLevel` | `number?` | Items only. |
| `maxLevel` | `number?` | Items only. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:RefreshResults(AH:MakeItemKey(2589))
```

#### `AH:HasSearchResults(itemKey)`

True when results for the key were received.

Wraps `C_AuctionHouse.HasSearchResults`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasSearchResults(AH:MakeItemKey(2589)))
```

#### `AH:HasFullResults(itemKey)`

True when all results for the key were received.

Wraps `C_AuctionHouse.HasFullCommoditySearchResults` / `HasFullItemSearchResults`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasFullResults(AH:MakeItemKey(2589)))
```

#### `AH:RequestMoreResults(itemKey)`

Requests the next page of results for the key.

Wraps `C_AuctionHouse.RequestMoreCommoditySearchResults` / `RequestMoreItemSearchResults`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean`: `hasFullResults`.

```lua
local AH = Auctionite.Module.Auctions.AH
AH:RequestMoreResults(AH:MakeItemKey(2589))
```

#### `AH:GetNumResults(itemKey)`

Number of results for the key.

Wraps `C_AuctionHouse.GetNumCommoditySearchResults` / `GetNumItemSearchResults`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetNumResults(AH:MakeItemKey(2589)))
```

#### `AH:GetResult(itemKey, index)`

One result by 1-based index.

Wraps `C_AuctionHouse.GetCommoditySearchResultInfo` / `GetItemSearchResultInfo`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `index` | `number` | 1-based index. |

**Returns:** `CommoditySearchResultInfo|ItemSearchResultInfo?`

```lua
local AH = Auctionite.Module.Auctions.AH
local result = AH:GetResult(AH:MakeItemKey(2589), 1)
```

#### `AH:GetResultsQuantity(itemKey)`

Total quantity across the key's results.

Wraps `C_AuctionHouse.GetCommoditySearchResultsQuantity` / `GetItemSearchResultsQuantity`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetResultsQuantity(AH:MakeItemKey(2589)))
```

#### `AH:GetResults(itemKey)`

All results as an array.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `table[], boolean`: results and whether the key is a commodity.

```lua
local AH = Auctionite.Module.Auctions.AH
local results, isCommodity = AH:GetResults(AH:MakeItemKey(2589))
print(#results, isCommodity)
```

#### `AH:GetAuctionInfo(auctionID)`

Info for one auction.

Wraps `C_AuctionHouse.GetAuctionInfoByID`.

| Parameter | Type | Description |
|---|---|---|
| `auctionID` | `number` | Auction id from a result. |

**Returns:** `AuctionInfo?`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetAuctionInfo(1))
```

### 1.1.7 Buying

#### `AH:PlaceBid(auctionID, bidAmount)`

Bids on an auction.

Wraps `C_AuctionHouse.PlaceBid`.

> **WARN:** Restricted function; call it from a click.

| Parameter | Type | Description |
|---|---|---|
| `auctionID` | `number` | Auction id. |
| `bidAmount` | `number` | Copper. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:PlaceBid(1, 10000)
```

#### `AH:Buyout(auctionID, buyoutAmount)`

Buys an auction out. Same Blizzard call as `PlaceBid`, with the buyout price.

Wraps `C_AuctionHouse.PlaceBid`.

> **WARN:** Blizzard's own buyout popup does exactly this; restricted, call it from a click.

| Parameter | Type | Description |
|---|---|---|
| `auctionID` | `number` | Auction id. |
| `buyoutAmount` | `number` | Copper, the auction's buyout. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:Buyout(1, 50000)
```

#### `AH:StartCommodityPurchase(itemID, quantity)`

Starts a commodity purchase quote.

Wraps `C_AuctionHouse.StartCommoditiesPurchase`.

> **WARN:** Takes no price; wait for `COMMODITY_PRICE_UPDATED` (or `COMMODITY_PRICE_UNAVAILABLE`) before confirming. Restricted.

| Parameter | Type | Description |
|---|---|---|
| `itemID` | `number` | Commodity item id. |
| `quantity` | `number` | Amount to buy. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:StartCommodityPurchase(2589, 20)
```

#### `AH:ConfirmCommodityPurchase(itemID, quantity)`

Confirms the quoted purchase.

Wraps `C_AuctionHouse.ConfirmCommoditiesPurchase`.

| Parameter | Type | Description |
|---|---|---|
| `itemID` | `number` | Commodity item id. |
| `quantity` | `number` | Same quantity as the quote. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:ConfirmCommodityPurchase(2589, 20)
```

#### `AH:CancelCommodityPurchase()`

Cancels the open quote.

Wraps `C_AuctionHouse.CancelCommoditiesPurchase`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:CancelCommodityPurchase()
```

#### `AH:GetQuoteDurationRemaining()`

Seconds left on the current quote.

Wraps `C_AuctionHouse.GetQuoteDurationRemaining`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetQuoteDurationRemaining())
```

### 1.1.8 Selling

#### `AH:GetItemCommodityStatus(itemLocation)`

Whether an item posts as a commodity or a single item.

Wraps `C_AuctionHouse.GetItemCommodityStatus`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `number`: an `AH.ItemCommodityStatus` value.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetItemCommodityStatus(ItemLocation:CreateFromBagAndSlot(0, 1)))
```

#### `AH:IsSellItemValid(itemLocation, displayError)`

Whether the item can be auctioned.

Wraps `C_AuctionHouse.IsSellItemValid`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `displayError` | `boolean?` | Show Blizzard's error message; default `true`. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:IsSellItemValid(ItemLocation:CreateFromBagAndSlot(0, 1), false))
```

#### `AH:GetAvailablePostCount(itemLocation)`

How many of this item the player can still post.

Wraps `C_AuctionHouse.GetAvailablePostCount`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetAvailablePostCount(ItemLocation:CreateFromBagAndSlot(0, 1)))
```

#### `AH:GetDeposit(itemLocation, duration, quantity)`

Deposit in copper; chooses the commodity or item calculation.

Wraps `C_AuctionHouse.CalculateCommodityDeposit` / `CalculateItemDeposit`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | `AH.Duration` value. |
| `quantity` | `number` | Stack count to post. |

**Returns:** `number?`: `nil` while item data loads.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetDeposit(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 1))
```

#### `AH:PostItem(itemLocation, duration, quantity, bid, buyout)`

Posts a non-commodity item.

Wraps `C_AuctionHouse.PostItem`.

> **WARN:** When it returns `true` nothing is posted until `ConfirmPostItem`; Blizzard signals this with `AUCTION_HOUSE_POST_WARNING`. Restricted.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | `AH.Duration` value. |
| `quantity` | `number` | Stack count. |
| `bid` | `number?` | Starting bid in copper. |
| `buyout` | `number?` | Buyout in copper. |

**Returns:** `boolean`: `needsConfirmation`.

```lua
local AH = Auctionite.Module.Auctions.AH
local needsConfirmation = AH:PostItem(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 1, nil, 50000)
```

#### `AH:PostCommodity(itemLocation, duration, quantity, unitPrice)`

Posts a commodity.

Wraps `C_AuctionHouse.PostCommodity`.

> **WARN:** Same confirmation rule as `PostItem`. Restricted.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | `AH.Duration` value. |
| `quantity` | `number` | Amount. |
| `unitPrice` | `number` | Copper per unit. |

**Returns:** `boolean`: `needsConfirmation`.

```lua
local AH = Auctionite.Module.Auctions.AH
local needsConfirmation = AH:PostCommodity(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 20, 100)
```

#### `AH:ConfirmPostItem(itemLocation, duration, quantity, bid, buyout)`

Posts an item after `PostItem` returned `true`. Arguments must match the original call.

Wraps `C_AuctionHouse.ConfirmPostItem`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | Same as posted. |
| `quantity` | `number` | Same as posted. |
| `bid` | `number?` | Same as posted. |
| `buyout` | `number?` | Same as posted. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:ConfirmPostItem(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 1, nil, 50000)
```

#### `AH:ConfirmPostCommodity(itemLocation, duration, quantity, unitPrice)`

Posts a commodity after `PostCommodity` returned `true`.

Wraps `C_AuctionHouse.ConfirmPostCommodity`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | Same as posted. |
| `quantity` | `number` | Same as posted. |
| `unitPrice` | `number` | Same as posted. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:ConfirmPostCommodity(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 20, 100)
```

#### `AH:CancelSell()`

Aborts the pending post.

Wraps `C_AuctionHouse.CancelSell`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:CancelSell()
```

#### `AH:GetSellableItems(includeInvalid)`

Lists bag items that can be auctioned (`IsSellItemValid`).

> **WARN:** Walks bags `0` through `NUM_TOTAL_EQUIPPED_BAG_SLOTS`, so the reagent bag is included; on clients without a reagent bag (no such constant) through `NUM_BAG_SLOTS`.

| Parameter | Type | Description |
|---|---|---|
| `includeInvalid` | `boolean?` | Also return items that cannot be posted (`valid = false`). |

**Returns:** `SellableItem[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, item in ipairs(AH:GetSellableItems()) do print(item.name, item.count) end
```

### 1.1.9 Owned auctions and bids

#### `AH:QueryOwnedAuctions(sorts)`

Requests the player's auctions; results arrive with `OWNED_AUCTIONS_UPDATED`.

Wraps `C_AuctionHouse.QueryOwnedAuctions`.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:QueryOwnedAuctions()
```

#### `AH:GetOwnedAuctions()`

The player's auctions.

Wraps `C_AuctionHouse.GetOwnedAuctions`.

**Returns:** `OwnedAuctionInfo[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, auction in ipairs(AH:GetOwnedAuctions()) do print(auction.auctionID) end
```

#### `AH:GetNumOwnedAuctions()`

Number of the player's auctions.

Wraps `C_AuctionHouse.GetNumOwnedAuctions`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetNumOwnedAuctions())
```

#### `AH:GetOwnedAuctionInfo(index)`

One of the player's auctions by 1-based index.

Wraps `C_AuctionHouse.GetOwnedAuctionInfo`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** `OwnedAuctionInfo?`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetOwnedAuctionInfo(1))
```

#### `AH:HasFullOwnedAuctionResults()`

True when all of the player's auctions were received.

Wraps `C_AuctionHouse.HasFullOwnedAuctionResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasFullOwnedAuctionResults())
```

#### `AH:CanCancelAuction(ownedAuctionID)`

Whether an owned auction can be cancelled.

Wraps `C_AuctionHouse.CanCancelAuction`.

| Parameter | Type | Description |
|---|---|---|
| `ownedAuctionID` | `number` | Auction id. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:CanCancelAuction(1))
```

#### `AH:CancelAuction(ownedAuctionID)`

Cancels one of the player's auctions.

Wraps `C_AuctionHouse.CancelAuction`.

> **WARN:** Restricted; call it from a click.

| Parameter | Type | Description |
|---|---|---|
| `ownedAuctionID` | `number` | Auction id. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:CancelAuction(1)
```

#### `AH:GetCancelCost(ownedAuctionID)`

Copper it costs to cancel.

Wraps `C_AuctionHouse.GetCancelCost`.

| Parameter | Type | Description |
|---|---|---|
| `ownedAuctionID` | `number` | Auction id. |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetCancelCost(1))
```

#### `AH:RequestOwnedAuctionBidderInfo(auctionID)`

Requests the bidder name of an owned auction.

Wraps `C_AuctionHouse.RequestOwnedAuctionBidderInfo`.

| Parameter | Type | Description |
|---|---|---|
| `auctionID` | `number` | Auction id. |

**Returns:** `string`: bidder name

```lua
local AH = Auctionite.Module.Auctions.AH
AH:RequestOwnedAuctionBidderInfo(1)
```

#### `AH:QueryBids(sorts, auctionIDs)`

Requests the player's bids; results arrive with `BIDS_UPDATED`.

Wraps `C_AuctionHouse.QueryBids`.

> **WARN:** Blizzard requires both arguments, so the wrapper always sends a list.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |
| `auctionIDs` | `number[]?` | Auctions the caller already tracks; default `{}`. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:QueryBids()
```

#### `AH:GetBids()`

The player's bids.

Wraps `C_AuctionHouse.GetBids`.

**Returns:** `BidInfo[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, bid in ipairs(AH:GetBids()) do print(bid.auctionID) end
```

#### `AH:GetNumBids()`

Number of the player's bids.

Wraps `C_AuctionHouse.GetNumBids`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetNumBids())
```

#### `AH:GetBidInfo(index)`

One bid by 1-based index.

Wraps `C_AuctionHouse.GetBidInfo`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** `BidInfo?`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetBidInfo(1))
```

#### `AH:HasFullBidResults()`

True when all bids were received.

Wraps `C_AuctionHouse.HasFullBidResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasFullBidResults())
```

### 1.1.10 Favorites

#### `AH:FavoritesAvailable()`

Whether favorites are available.

Wraps `C_AuctionHouse.FavoritesAreAvailable`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:FavoritesAvailable())
```

#### `AH:HasFavorites()`

True when the player has at least one favorite.

Wraps `C_AuctionHouse.HasFavorites`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasFavorites())
```

#### `AH:HasMaxFavorites()`

True when the favorite limit is reached.

Wraps `C_AuctionHouse.HasMaxFavorites`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:HasMaxFavorites())
```

#### `AH:IsFavorite(itemKey)`

Whether the key is a favorite.

Wraps `C_AuctionHouse.IsFavoriteItem`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:IsFavorite(AH:MakeItemKey(2589)))
```

#### `AH:SetFavorite(itemKey, isFavorite)`

Adds or removes a favorite.

Wraps `C_AuctionHouse.SetFavoriteItem`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `isFavorite` | `boolean` | New state. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:SetFavorite(AH:MakeItemKey(2589), true)
```

### 1.1.11 Full scan

#### `AH:ReplicateItems()`

Requests the whole auction house; results arrive with `REPLICATE_ITEM_LIST_UPDATE`.

Wraps `C_AuctionHouse.ReplicateItems`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:ReplicateItems()
```

#### `AH:GetNumReplicateItems()`

Number of scanned items.

Wraps `C_AuctionHouse.GetNumReplicateItems`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetNumReplicateItems())
```

#### `AH:GetReplicateItemInfo(index)`

Raw multi-value info of one scanned item; see `GetReplicateItemInfo` in [blizzard-api.md](../blizzard-api.md#31-functions).

Wraps `C_AuctionHouse.GetReplicateItemInfo`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** multiple values as documented by Blizzard.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetReplicateItemInfo(1))
```

#### `AH:GetReplicateItemLink(index)`

Item link of one scanned item.

Wraps `C_AuctionHouse.GetReplicateItemLink`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetReplicateItemLink(1))
```

#### `AH:GetReplicateItemTimeLeft(index)`

Time-left band of one scanned item.

Wraps `C_AuctionHouse.GetReplicateItemTimeLeft`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:GetReplicateItemTimeLeft(1))
```

### 1.1.12 Categories

#### `AH:GetCategoryTree()`

Converts Blizzard's `AuctionCategories` into nodes a `TreeGroup` accepts.

> **WARN:** `AuctionCategories` is created by the load-on-demand Blizzard addon; retry from the `Attached` message.

**Returns:** `CategoryNode[]?`: `nil` before the Auction House UI has loaded.

```lua
local AH = Auctionite.Module.Auctions.AH
local nodes = AH:GetCategoryTree()
print(nodes and #nodes)
```

#### `AH:CategoryToBrowseArgs(node, extraFilters)`

Turns a category node into the `categories` and `filters` options of `AH:Browse`.

> **WARN:** A category's `implicitFilter` is appended to `filters`, as Blizzard's own search bar does.

| Parameter | Type | Description |
|---|---|---|
| `node` | `CategoryNode?` | Node from `GetCategoryTree`. |
| `extraFilters` | `number[]?` | `AH.Filter` values to keep. |

**Returns:** `AuctionHouseItemClassFilter[]?, number[]`: categories and filters.

```lua
local AH = Auctionite.Module.Auctions.AH
local nodes = AH:GetCategoryTree()
local categories, filters = AH:CategoryToBrowseArgs(nodes[1])
AH:Browse({ categories = categories, filters = filters })
```

## 1.2 Component AuctionFrame (`Auctionite.Module.Auctions.AuctionFrame`)

Defined in `AuctioniteAuctions/AuctionFrame.lua`. Toggleable (`/nite disable AuctionFrame`), enabled by default, no dependencies. `requires = { "Auctionite.Module.Auctions.AH.ModernAPI" }`: on the Legacy backend (Classic Era and TBC Anniversary) it is unsupported, and so are Tabs and Debug, which depend on it. It attaches the overlay frame (an unnamed instance of `AuctioniteAuctionFrameTemplate`, `AuctionFrame.frame`) to Blizzard's `AuctionHouseFrame`, hides Blizzard's tab content and shows one container per tab.

Saved settings (`AuctionFrame.config` = `AuctioniteCFG.Auctions.AuctionFrame`, defaults): `HideBlizzardContent = true`, `Layout = { Left = 4, Right = 4, Top = 29, Bottom = 27 }`.

Command (only while enabled): `/nite layout [<left|right|top|bottom> <pixels>]` prints or changes the insets.

### 1.2.1 Fields

#### `AuctionFrame.tabKeys` : `string[]`

`{ "buy", "sell", "auctions" }`. The index equals the Blizzard tab index.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.tabKeys[2])  --> sell
```

#### `AuctionFrame.tabs` : `table<string, Frame>`

Tab containers by key (the children `BuyTab`, `SellTab`, `AuctionsTab` of the overlay frame). Filled in `OnInitialize`.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.tabs.buy:IsShown())
```

#### `AuctionFrame.frame` : `Frame`

The overlay frame (unnamed), created in `OnInitialize`.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.frame == AuctionFrame:GetFrame())
```

#### `AuctionFrame.blizzard` : `Frame?`

`AuctionHouseFrame` once attached, else `nil`.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.blizzard ~= nil)
```

#### State `Auctions.AuctionFrame.ActiveTab` : `string?` and `.Attached` : `boolean?`

Key of the tab shown now (`nil` while the component is disabled), and whether the overlay is attached to `AuctionHouseFrame`. Both are set with `self:SetState`, so `StateChanged` is sent for them.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.state.ActiveTab, AuctionFrame.state.Attached)
```

### 1.2.2 Methods

#### `AuctionFrame:OnInitialize()`

Lifecycle hook: creates `AuctionFrame.frame` and binds `AuctionFrame.tabs`.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
-- Called by the core (Core.lua).
AuctionFrame:OnInitialize()
```

#### `AuctionFrame:OnEnable()`

Lifecycle hook: registers the event handlers that call `TryAttach` (`ADDON_LOADED` for `Blizzard_AuctionHouseUI`, `AUCTION_HOUSE_SHOW`), then tries to attach (the Auction House UI may already be loaded) and refreshes, which matters on a re-enable: the frame is already attached, so Refresh hides Blizzard's content again. The core removes the handlers on disable.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:OnEnable()
```

#### `AuctionFrame:OnDisable()`

Lifecycle hook: restores Blizzard's content and clears the `ActiveTab` state. The overlay frame is owned (`OwnFrame`), so the core hides it.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:OnDisable()
```

#### `AuctionFrame:GetFrame()`

Returns the overlay frame.

**Returns:** `Frame`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame:GetFrame():IsShown())
```

#### `AuctionFrame:GetBlizzardFrame()`

Returns `AuctionHouseFrame`, or `nil` before it exists.

**Returns:** `Frame?`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame:GetBlizzardFrame())
```

#### `AuctionFrame:GetTab(key)`

Returns a tab container.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `Frame?`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
local container = AuctionFrame:GetTab("buy")
```

#### `AuctionFrame:GetActiveTab()`

Returns the shown tab's key and container.

**Returns:** `string?, Frame?`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
local key, container = AuctionFrame:GetActiveTab()
```

#### `AuctionFrame:TryAttach()`

Attaches to `AuctionHouseFrame` when the component is enabled, `AuctionHouseFrame` exists and nothing is attached yet: re-parents the overlay frame, anchors it, installs hooks and refreshes.

> **WARN:** `Blizzard_AuctionHouseUI` is load-on-demand, so the frame does not exist before the first Auction House visit. Safe to call any time.

**Returns:** `nil`

**Sends:** `Attached(frame, blizzardFrame)`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:TryAttach()
```

#### `AuctionFrame:Layout()`

Anchors the overlay frame inside `AuctionHouseFrame` using `AuctionFrame.config.Layout`.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:Layout()
```

#### `AuctionFrame:SetLayout(side, pixels)`

Changes one inset through `self:SetConfig("Layout." .. side, pixels)`, so `ConfigChanged` is sent and `ApplyConfig` re-anchors.

| Parameter | Type | Description |
|---|---|---|
| `side` | `"Left"\|"Right"\|"Top"\|"Bottom"` | Inset to change (a key of `config.Layout`). |
| `pixels` | `number` | Inset in pixels. |

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:SetLayout("Top", 30)
```

#### `AuctionFrame:InstallHooks()`

Installs, through `self:Hook` and `self:HookScript` (once per target, silent while the component is off): a post-hook on `AuctionHouseFrame:SetDisplayMode`, an `OnShow` hook on the frame, and an `OnShow` hook on every content frame named in `AuctionHouseFrameDisplayMode`.

> **WARN:** `SetDisplayMode` returns early when the mode did not change, but post-hooks still run, so `Refresh` runs on every call. Only `hooksecurefunc` and `HookScript` are used; never replace Blizzard methods.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:InstallHooks()
```

#### `AuctionFrame:IsHidingBlizzard()`

True when the component is enabled, attached, and `config.HideBlizzardContent` is set.

**Returns:** `boolean`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame:IsHidingBlizzard())
```

#### `AuctionFrame:HideBlizzardContent()`

Hides every content frame of every display mode (`AuctionHouseFrameDisplayMode`).

> **WARN:** `BuyDialog` and the popups are not content frames and are never hidden.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:HideBlizzardContent()
```

#### `AuctionFrame:RestoreBlizzard()`

Shows the frames of Blizzard's current display mode again.

> **WARN:** Calling `SetDisplayMode` with the current mode would do nothing, so the frames are shown directly.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:RestoreBlizzard()
```

#### `AuctionFrame:ResolveTab()`

Key of the tab Blizzard has selected (`PanelTemplates_GetSelectedTab`, default Buy).

> **WARN:** `ItemBuy` and `CommoditiesBuy` are not in Blizzard's `tabsForDisplayMode`, but the Buy tab stays selected for them, so the selected tab index is the reliable source.

**Returns:** `string`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame:ResolveTab())
```

#### `AuctionFrame:ActivateTab(key)`

Shows one container, hides the others and sets the `ActiveTab` state.

> **WARN:** This only switches Auctionite's containers. To change Blizzard's tab use `SelectTab`.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `nil`

**Sends:** `TabHidden(key, container)`, `TabShown(key, container, previousKey)`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:ActivateTab("sell")
```

#### `AuctionFrame:SelectTab(key)`

Clicks Blizzard's tab button; the `SetDisplayMode` hook then switches the container.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:SelectTab("auctions")
```

#### `AuctionFrame:Refresh()`

Re-syncs with Blizzard: shows the overlay frame, hides Blizzard content (if enabled in settings) and activates the matching container. No-op unless enabled and attached.

**Returns:** `nil`

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
AuctionFrame:Refresh()
```

#### `AuctionFrame:OnTabInit(key, builder, owner)`

Creates a panel that fills the tab container, hands it to `owner` with `OwnFrame`, and runs `builder(panel, AuctionFrame)`, at most once per container and builder. Turning `owner` off hides its panel and leaves the container and other components' panels alone.

> **WARN:** Containers exist from XML load, so builders run immediately, even before the Auction House UI loads. Use the `Attached` message for anything that needs Blizzard data (for example categories).

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |
| `builder` | `fun(panel: Frame, frame: table)` | Builds the tab's UI into `panel`. |
| `owner` | `table` | The component that owns the panel. |

**Returns:** `Frame` (the panel)

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
local Mine = Auctionite.Module.Example.Mine
AuctionFrame:OnTabInit("buy", function(panel)
    local W = Auctionite.Module.Frame.Widgets
    W:Create("Label", panel, { text = "Buy tab", point = { "TOPLEFT", 8, -8 } })
end, Mine)
```

## 1.3 Component Tabs (`Auctionite.Module.Auctions.Tabs`)

Defined in `AuctioniteAuctions/Tabs.lua`. Toggleable, depends on the `AuctionFrame` component. The tab UI is built here: the three builder functions are empty on purpose. On enable, `Tabs:OnEnable()` hands each builder to `AuctionFrame:OnTabInit` with Tabs as owner, so each runs once, into a panel Tabs owns. Turning Tabs off hides the three panels.

#### `Tabs.Buy(panel, frame)`

Builder for the buy tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `panel` | `Frame` | A panel that fills the tab container, owned by Tabs. |
| `frame` | `table` | The `AuctionFrame` component. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Auctions.Tabs
function Tabs.Buy(panel, frame)
    Auctionite.Module.Frame.Widgets:Create("SearchBox", panel, { width = 260, point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs.Sell(panel, frame)`

Builder for the sell tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `panel` | `Frame` | A panel that fills the tab container, owned by Tabs. |
| `frame` | `table` | The `AuctionFrame` component. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Auctions.Tabs
function Tabs.Sell(panel, frame)
    Auctionite.Module.Frame.Widgets:Create("Label", panel, { text = "Sell", point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs.Auctions(panel, frame)`

Builder for the auctions tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `panel` | `Frame` | A panel that fills the tab container, owned by Tabs. |
| `frame` | `table` | The `AuctionFrame` component. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Auctions.Tabs
function Tabs.Auctions(panel, frame)
    Auctionite.Module.Frame.Widgets:Create("Label", panel, { text = "Auctions", point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs:OnEnable()`

Lifecycle hook: registers the three builders with `AuctionFrame:OnTabInit`, with Tabs as owner.

> **WARN:** Builders are tracked by function identity: replacing `Tabs.Buy` after the tab was built and then re-enabling the component builds a second panel on top of the first.

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Auctions.Tabs
Tabs:OnEnable()
```

## 1.4 Component Debug (`Auctionite.Module.Auctions.Debug`)

Defined in `AuctioniteAuctions/Debug.lua`.

Depends on `AuctionFrame`; **disabled by default**. Enabling it tints the three tab containers (blue buy, green sell, orange auctions) to show their bounds. Commands (while enabled):

- `/nite state` prints the active tab, Blizzard's selected tab and whether the Auction House is open.
- `/nite dump` saves every auction of the open house to `AuctioniteDebugDB`, for measuring scan data size. It calls `AH:ReplicateItems`, waits until `REPLICATE_ITEM_LIST_UPDATE` has not fired for 2 seconds, then reads 1000 auctions per frame. With no event after 60 seconds (the request may be throttled) it stops. Needs the Modern backend and the open Auction House. The file is written on `/reload` or logout.
- `/nite dump list` lists the saved dumps; `/nite dump clear` removes them.

`AuctioniteDebugDB` (`version` 1): `{ Dumps = { { House, Time, Client, Total, NoLink, Events, Perf, Auctions = { "itemKey,count,buyout", ... } } } }`. `Perf` holds the dump's own measurements: `WaitMs` (request to first event), `EventsMs` (first event to reading), `ReadMs`, `Frames`, `PeakFrameMs` and `MemoryKB` (AuctioniteAuctions after the read). A second chat line prints them. In debug mode the phases are also recorded as `Auctions.Debug.Dump.Wait`, `.Events`, `.Read` and `.ReadFrame`. `itemKey` comes from the item link (`AH.ItemKeyFromLink`, so item ID and suffix only; on Forever no suffix, since it is a bonus ID there) or is the bare item ID when the link has not loaded (`NoLink` counts those). Owner and bidder names are not saved.

#### `Debug:SetTint(shown)`

Shows or hides the tint on every container.

| Parameter | Type | Description |
|---|---|---|
| `shown` | `boolean` | Tint on or off. |

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Auctions.Debug
Debug:SetTint(true)
```

#### `Debug:OnEnable()`

Lifecycle hook: `SetTint(true)`.

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Auctions.Debug
Debug:OnEnable()
```

#### `Debug:OnDisable()`

Lifecycle hook: `SetTint(false)`.

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Auctions.Debug
Debug:OnDisable()
```

## 1.5 Component ScanData (`Auctionite.Module.Auctions.ScanData`)

Defined in `AuctioniteAuctions/ScanData.lua`. Depends on `AH`. Not toggleable. Owns `AuctioniteDB` (`version` 2), initialized in `OnInitialize` with `Auctionite:InitSavedVariable`. The planned Scan and Stats components will build on it.

Settings (`AuctioniteCFG.Auctions.ScanData`): `Retention = Enums.ScanRetention.Tiered`, `RawDays = 7`, `DailyDays = 90`. With `Tiered`, every point younger than `RawDays` is kept; older points are thinned to the last point of each day up to `DailyDays`, then to the last point of each week. Only real scanned points are kept, never averages. With `All`, no point is removed. A series is thinned when a point is added to it, and every series by `Prune` at enable. Changing a setting runs `ApplyConfig`, which re-thins everything.

Data layout per house: `AuctioniteDB.ScanData[houseKey] = { Local = { [itemKey] = series }, Remote = { [itemKey] = { [scanner] = series } } }`, where `itemKey` is an `AH.ItemKeyToString` string and `scanner` a full character name (`Name-Realm`): the character that scanned the points (data stored by Sync protocol 2, version 0.4.3 and older, is keyed by the peer it came from). `Local` holds the player's own scans and is written only by `AddLocal`; `Remote` holds received points and is written only by `AddRemote`, so received data never replaces a local scan.

A scan is the points of one source (`Local` or one scanner) that share a `Time`. The scan index counts them per item class for the points younger than `RawDays`, which are never thinned, so every copy of such a scan holds the same points. It is built on first use, updated by `AddLocal` and `AddRemote`, and rebuilt after `ApplyConfig`. Sync announces and requests scans from it.

A series is a time series in parallel arrays, one per field of `ScanData.PointFields`; the same index in every array is one point. Points are kept in time order with one point per `Time`, and a point never changes once stored.

Points older than a day are sealed by `Prune` into `series.Packed`, one string per series, newest point first: points separated by `;`, each point its fields in `PointFields` order separated by `,`. The first point is written as it is; each later point is the base-36 difference from the point before it in the string (newer minus older). Negative numbers have a leading `-`, and 0 is written as nothing. Every packed point is older than every array point, and the newest point always stays in the arrays. `AuctioniteDB.ThinnedAt` is the server time of the last `Prune` that re-thinned packed points; it is cleared when a retention setting changes.

| Field | Meaning |
|---|---|
| `Time` | `GetServerTime()` of the scan. |
| `MinPrice` | Lowest unit buyout, in copper. |
| `MedianPrice` | Median unit buyout over all listed units, in copper (whole number). |
| `Quantity` | Units listed. |
| `Auctions` | Listings. |

```lua
Local["15550:0:693"] = {
    Packed      = "snlhds,2j1s,2kz8,6,5;1uo0,-5eg,-83o,2,2",   -- two points older than a day, newest first
    Time        = { 1733250000, 1733300000 },
    MinPrice    = { 118000, 121000 },
    MedianPrice = { 122000, 122000 },
    Quantity    = { 9, 7 },
    Auctions    = { 5, 4 },
}
```

| Member | Description |
|---|---|
| `ScanData.db` | `AuctioniteDB`. |
| `ScanData.Migrations` | `AuctioniteDB` upgrade steps by from-version. Before 1.0 the only step drops version 1 data (one entry per item, no scanner). |
| `ScanData.PointFields` | `{ "Time", "MinPrice", "MedianPrice", "Quantity", "Auctions" }`: the series arrays, and the order Sync sends and hashes them in. |
| `ScanData:Get(houseKey?)` | The house's table `{ Local, Remote }` (created if needed) and the house key; defaults to `AH:GetHouseKey()`. Every `houseKey` argument below may be `nil` for that default. |
| `ScanData.GetPoint(series, i)` | Point `i` of the series' arrays (packed points are not counted) as a table with every field, or `nil`. |
| `ScanData.GetLatest(series)` | The series' last point, or `nil`. It is never packed. |
| `ScanData.IsNewer(current, point)` | Last-writer-wins order: `true` if `current` is `nil`, else the first field of `PointFields` that differs decides, larger wins (newer `Time` first). |
| `ScanData:Store(series, point)` | Inserts `point` at its place and thins the series; returns `true` if the point is stored. A point not newer than the newest packed point unpacks the series first. Used by `AddLocal` and `AddRemote`. |
| `ScanData:AddLocal(houseKey, itemKey, point)` | Adds the player's own point to `Local`. Errors if a field is missing or not a number. Returns `false` if the series already has a point at that `Time`, or if the retention rule drops the point at once. |
| `ScanData:AddRemote(houseKey, itemKey, scanner, point)` | Adds a received point to `Remote[itemKey][scanner]` at its place in time order. Returns `stored` (`false` for a point already held, one missing a field, or one the retention rule drops at once), `newest` (it is now the newest point of the item), and when `newest`, copies of the previous newest point (or `nil`) and the new one. |
| `ScanData:GetPoints(houseKey, itemKey, from?, to?, scanner?)` | A new series with the item's points whose `Time` is within `[from, to]` (a missing bound is open): `Local` without `scanner`, else `Remote[itemKey][scanner]`. Empty arrays if there are none. |
| `ScanData.SliceSeries(series, from?, to?)` | The same for a series table; `series` may be `nil`. Decodes packed points only when the timeframe reaches them, from the newest packed point, and stops at `from`. |
| `ScanData.ThinSeries(series, now, rawDays, dailyDays)` | Applies the tiered rule to `series` in place and returns how many points it removed. |
| `ScanData:Thin(series)` | `ThinSeries` with the settings and `GetServerTime()`; does nothing with `Retention = All`. |
| `ScanData.SealSeries(series, before)` | Packs the array points with `Time` before `before` into the front of `series.Packed`, rewriting only the old first record; returns how many it packed. The newest point always stays in the arrays. |
| `ScanData.NewestPackedTime(series)` | `Time` of the newest packed point, read from the first record; the series must have `Packed`. |
| `ScanData.UnpackSeries(series)` | Moves every packed point back into the arrays and removes `Packed`. |
| `ScanData.ToB36(n)`, `ScanData.FromB36(text)` | The packed number format: base 36, `-` for negative, `""` for 0. `FromB36` reads values above 2^32 correctly where `tonumber(s, 36)` is 32 bits. |
| `ScanData:Compact(series, rethin)` | Unpacks first if `rethin`, thins, then seals the points older than a day. |
| `ScanData:GetScannerPoints()` | `{ [scanner] = points }`: the stored `Remote` points per scanner across every house, packed points included. |
| `ScanData:DropScanner(scanner)` | Removes every `Remote` series of `scanner` in every house and returns how many points it removed; resets the scan index when it removed any. Local scans are never touched. Used by AuctioniteBlocklist's purge. |
| `ScanData:Prune()` | Compacts every series of every house, at most `500` series and about `4` ms per frame, re-thinning packed points if `Retention` is `Tiered` and `ThinnedAt` is missing or a week old. Called by `OnEnable` and `ApplyConfig`. Timed as `Auctions.ScanData.Prune` (all frames) and `Auctions.ScanData.PruneFrame`. |
| `ScanData:ApplyConfig()` | Clears `ThinnedAt` and runs `Prune`, so a retention change applies to packed points at once. |
| `ScanData:GetNewest(houseKey, itemKey)` | A copy of the newest latest point of the item across `Local` and every scanner, by `IsNewer`; `nil` if none. |
| `ScanData:GetNewestAll(houseKey)` | A new table `itemKey -> newest point` across `Local` and every scanner, by `IsNewer`. Local points get no preference; preferring local data is for Stats. |
| `ScanData.ItemClass(itemKey)` | The item's class ID from `API.GetItemInfoInstant` (the client's item database, no server query), cached per item ID; `-1` when the client does not know the item. |
| `ScanData:GetScanIndex(houseKey)` | The house's scan index `{ [source] = { [Time] = { [class] = points } } }`, where `source` is `""` for `Local` or a scanner name. Built on first use from the points younger than `RawDays`; timed as `Auctions.ScanData.BuildScanIndex`. Callers must not change it. |
| `ScanData:IndexPoint(houseKey, scanner, itemKey, time)` | Counts a stored point in the index if the index is built (`scanner` `nil` for `Local`). Called by `AddLocal` and `AddRemote`. |
| `ScanData:GetScans(houseKey, from?)` | New tables `{ Scanner, Time, Classes = { [class] = points } }` for the scans with `Time` at or after `from`, newest first, `Local` (`Scanner` `nil`) before scanners at the same `Time`, then by name. |
| `ScanData:GetScanKeys(houseKey, scanner, class?)` | The item keys holding points of one source (`scanner` `nil` for `Local`) in one item class, or every class without `class`, sorted. |
| `ScanData:GetScanPoint(houseKey, scanner, itemKey, time)` | The point of one scan at one item key, with `ItemKey`, or `nil`. Reads packed points too. With `GetScanKeys`, a scan can be read over several frames. |
| `ScanData:GetScanPoints(houseKey, scanner, time, class?)` | The points of one scan (`scanner` `nil` for `Local`) in one item class, or every class without `class`, sorted by item key. Each point is a table with every field plus `ItemKey`. Reads packed points too. |
| `ScanData:NotifyUpdated(houseKey, count, source?)` | Sends `ScanDataUpdated` once per batch. |

```lua
local ScanData = Auctionite.Module.Auctions.ScanData
ScanData:AddLocal(nil, "2589", { Time = GetServerTime(), MinPrice = 1250, MedianPrice = 1300,
    Quantity = 20, Auctions = 4 })
ScanData:NotifyUpdated(Auctionite.Module.Auctions.AH:GetHouseKey(), 1, "MyScan")
```
