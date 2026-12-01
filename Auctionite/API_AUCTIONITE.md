# API_AUCTIONITE

Reference for every Auctionite-specific global, table, function, method and variable. Blizzard APIs are documented separately in [API_BLIZZARD.md](API_BLIZZARD.md); design rationale is in [DESIGN.md](DESIGN.md); planned work is in [TODO.md](TODO.md).

## Conventions

- **Types** are Lua types. `T?` means the value may be `nil`; `T[]` is an array of `T`; `table<K, V>` is a map. Structure types such as `ItemKey` or `AuctionHouseSortOrder` are Blizzard's, listed in [API_BLIZZARD.md](API_BLIZZARD.md#3-c_auctionhouse).
- **Calling style:** stateful namespaces (`Auctionite`, modules) use a colon (`AH:Browse()`); stateless helpers (`Auctionite.Util`, `Auctionite.SafeCall`) use a dot.
- **Examples** are complete and minimal. The `local` lines at the top of each example are the only setup needed; everything else is available once the addon has loaded. Examples that touch the Auction House need it to be open.
- **Namespaces:** every module is a plain table at `Auctionite.Module.<ModuleName>`. See [the module object](#3-the-module-object-and-lifecycle).
- **Addons:** the core `Auctionite` holds the module system, `Util`, `Widgets` and `Gallery`. Every other addon whose folder name starts with `Auctionite` is an **addon module**: `AuctioniteAuctions` (`AH`, `Frame`, `Tabs`, `Debug`, load-on-demand), `AuctioniteConfig` (`Config`, load-on-demand), `AuctioniteCharts` (`Charts`, load-on-demand) and `AuctioniteSync` (`Sync`, always loaded when enabled). A module of a load-on-demand addon is `nil` until the core has loaded that addon (see [Addon modules](#24-addon-modules)); load one by hand with `/nite load <AddonName>`.
- **Saved variable keys** are PascalCase (`ShowLoginMessage`, `Layout.Top`); the `version` field of each saved variable is lowercase.

## 1. Globals

| Global | Type | Defined in | Purpose |
|---|---|---|---|
| `Auctionite` | `table` | `Auctionite/Core.lua` | The core's addon namespace (aliased `Nite` inside the core). Everything Auctionite provides lives under it. |
| `AuctioniteDB` | `table` | saved variable (`Auctionite.toc`) | Saved scan data. See [SavedVariables](#14-savedvariables). |
| `AuctioniteCFG` | `table` | saved variable (`Auctionite.toc`) | Saved configuration, grouped by module. See [SavedVariables](#14-savedvariables). |
| `AuctioniteMainWindow` | `Frame?` | `Core.lua` (`Auctionite:GetMainWindow`) | The Auctionite window; created the first time it is shown. |
| `AuctioniteGallery` | `Frame?` | `Modules/Widgets.lua` | The widget gallery window; created the first time it is shown. |
| `AuctioniteFrame` | `Frame?` | `AuctioniteAuctions/Frames/AuctioniteFrame.xml` | The base frame that overlays `AuctionHouseFrame`. Children: `BuyTab`, `SellTab`, `AuctionsTab`. `nil` until `AuctioniteAuctions` has loaded. |
| `AuctioniteFrameBuyTab`, `AuctioniteFrameSellTab`, `AuctioniteFrameAuctionsTab` | `Frame?` | `AuctioniteAuctions/Frames/AuctioniteFrame.xml` | The three tab containers (same objects as `AuctioniteFrame.BuyTab`, ...). |
| `SLASH_AUCTIONITE1`, `SLASH_AUCTIONITE2` | `string` | `Core.lua` | `/auctionite` and `/nite`. |
| `SlashCmdList.AUCTIONITE` | `fun(msg: string)` | `Core.lua` | Slash handler; dispatches to commands registered with `Auctionite:RegisterCommand`. |
| `StaticPopupDialogs.AUCTIONITE_CONFIRM` | `table` | `Modules/Widgets.lua` | Dialog used by `Widgets:Confirm`. |
| `Auctionite*Template` | XML templates | see [XML templates](#15-xml-templates) | Virtual templates; also `AuctioniteConfigPanelTemplate` and `AuctioniteChartTemplate`. |

```lua
print(Auctionite.Version, AuctioniteDB.version, AuctioniteCFG.version)
if AuctioniteFrame then print(AuctioniteFrameBuyTab == AuctioniteFrame.BuyTab) end
```

## 2. Auctionite (root table)

Defined in `Auctionite/Core.lua`.

### 2.1 Fields

| Field | Type | Meaning |
|---|---|---|
| `Name` | `string` | The core's folder name, `"Auctionite"`. |
| `Version` | `string` | The `## Version` toc field, or `"dev"`. |
| `ModulePrefix` | `string` | `"Auctionite"`: addons starting with it (other than the core) are addon modules. |
| `ConfigAddOn` | `string` | `"AuctioniteConfig"`. |
| `LoadOnField` | `string` | `"X-Auctionite-LoadOn"`, the toc field holding an addon module's load triggers. |
| `Enums` | `table<string, table>` | Every loaded enum. See [Enums](#13-enums). |
| `Module` | `table<string, Module>` | Registered modules by name. |
| `ModuleOrder` | `Module[]` | Registration order until the first initialization, dependency order afterwards. |
| `AddOns` | `table<string, AddOnEntry>` | Discovered addon modules. See [Addon modules](#24-addon-modules). |
| `Util` | `table` | [Util](#4-auctioniteutil). |
| `DB` | `table?` | `AuctioniteDB`; `nil` until the core's `ADDON_LOADED`. |
| `Config` | `table` | `AuctioniteCFG` once loaded (before that, `nil`). `Config.Auctionite` holds the core's settings, `Config[moduleName]` each module's. |
| `Defaults` | `{ DB: table, Config: table }` | Defaults merged into `AuctioniteDB` and `AuctioniteCFG.Auctionite`. |
| `Migrations` | `{ DB: table<number, function>, CFG: table<number, function> }` | Upgrade steps by from-version. Empty in version 1. |
| `SettingsCanvas` | `Frame?` | Empty canvas registered as the "Auctionite" Settings category; `AuctioniteConfig` fills it. |
| `SettingsCategory` | `table?` | The Settings category object. |
| `MainWindow` | `Frame?` | `AuctioniteMainWindow` once created. |
| `LoggedIn` | `boolean?` | `true` from `PLAYER_LOGIN` on. |

```lua
local A = Auctionite
print(A.Name, A.Version, A.Config.Auctionite.LogLevel)
for name, module in pairs(A.Module) do print(name, module.isEnabled) end
```

### 2.2 Functions

#### Enums

| Function | Description |
|---|---|
| `Auctionite:AddEnums(enums)` | Appends `enums` (`table<string, table>`) to `Auctionite.Enums`. Asserts if a name is already taken by a different table. Called at the top of every file that defines enums. |
| `Auctionite:GetEnumKey(enum, value)` | Returns the key whose value is `value`, or `nil`. |
| `Auctionite:IsEnumValue(enum, value)` | `true` if `value` is a member of `enum`. |

```lua
local A = Auctionite
A:AddEnums({ PriceSource = { Scan = 1, Sync = 2 } })
print(A:GetEnumKey(A.Enums.PriceSource, 2))  --> Sync
```

#### Logging

| Function | Description |
|---|---|
| `Auctionite.SafeCall(fn, ...)` | Calls `fn(...)` in `pcall`; reports errors through `geterrorhandler()`. Returns `true` when `fn` did not error. |
| `Auctionite:Print(...)` | Prints to chat with the `Auctionite:` prefix (`tostringall`). |
| `Auctionite:Log(level, ...)` | Prints `[Level] ...` when `level` (an `Enums.LogLevel`) is at least `Config.Auctionite.LogLevel`. |
| `Auctionite:Debug(...)`, `:Warn(...)`, `:Error(...)` | `Log` at `Debug`, `Warning`, `Error`. |

```lua
local A = Auctionite
A:Warn("price looks wrong:", 12345)
Auctionite.SafeCall(error, "reported, not thrown")
```

#### Saved variables and configuration

| Function | Description |
|---|---|
| `Auctionite:InitializeSavedVariables()` | Creates `AuctioniteDB` / `AuctioniteCFG`, runs migrations, merges defaults. Idempotent; called on the core's `ADDON_LOADED`. |
| `Auctionite:GetConfig(group?)` | Returns `AuctioniteCFG[group]`; `group` defaults to `"Auctionite"` (core settings). |
| `Auctionite:ResetConfig(group?)` | Wipes the group in place and re-applies its defaults; a module keeps its `Enabled` flag. Fires `ConfigReset`. Returns `false` for an unknown group. |

```lua
local A = Auctionite
A:GetConfig().ShowLoginMessage = false
A:ResetConfig("Frame")
```

> **WARN:** `ResetConfig` keeps the same table, so `module.config` references stay valid. Never replace `AuctioniteCFG[group]` with a new table.

#### Scan data

Scan data lives in `AuctioniteDB.ScanData[realmKey][itemKey] = { Time, Price, Quantity }`. See [TODO.md](TODO.md) for the planned provenance and category timestamps.

| Function | Description |
|---|---|
| `Auctionite:GetRealmKey()` | Key of the connected-realm group: the alphabetically first realm of `GetNormalizedRealmName()` and `GetAutoCompleteRealms()`, without spaces or hyphens. |
| `Auctionite:GetScanData(realmKey?)` | Returns the realm's table (created if needed) and the realm key. |
| `Auctionite.IsNewerScanEntry(current, time, price, quantity)` | Last-writer-wins rule: newer `time`, then higher `price`, then higher `quantity`. `true` if `current` is `nil`. |
| `Auctionite:MergeScanEntry(realmKey, itemKey, time, price, quantity)` | Stores the observation if it is newer. Returns `changed` and a copy of the replaced entry (or `nil`). |

```lua
local A = Auctionite
local changed = A:MergeScanEntry(A:GetRealmKey(), "2589", GetServerTime(), 1250, 20)
if changed then A:Fire("ScanDataUpdated", A:GetRealmKey(), 1, "MyScanner") end
```

#### Callbacks and events

| Function | Description |
|---|---|
| `Auctionite:RegisterEvent(event)` | Registers a WoW event on the shared event frame through `pcall`; returns whether the client knows it. |
| `Auctionite:RegisterCallback(event, fn, owner?)` | ALL_CAPS names are WoW events (registered automatically); anything else is an Auctionite event. With `owner`, `fn(owner, ...)` is called, else `fn(...)`. |
| `Auctionite:UnregisterCallback(event, fnOrOwner)` | Removes every callback for `event` with that function or owner. |
| `Auctionite:Fire(event, ...)` | Calls the callbacks of `event` through `SafeCall`, over a snapshot of the list. |

```lua
local A = Auctionite
local Watcher = {}
function Watcher:OnShow() A:Print("auction house open") end
A:RegisterCallback("AUCTION_HOUSE_SHOW", Watcher.OnShow, Watcher)
```

> **WARN:** Callbacks receive the event arguments only, not the event name.

#### Modules

| Function | Description |
|---|---|
| `Auctionite:NewModule(name, opts?)` | Registers a module at `Auctionite.Module[name]` and returns it. See [the module object](#3-the-module-object-and-lifecycle). Asserts if the name is taken or is `"Auctionite"`. |
| `Auctionite:GetModule(name)` | `Auctionite.Module[name]`. |
| `Auctionite:IsModuleEnabled(name)` | `true` if registered and enabled. |
| `Auctionite:EnableModule(name)` | Enables after checking `deps`; saves `Enabled = true` for toggleable modules; fires `ModuleEnabled`. Returns `ok, reason?`. |
| `Auctionite:DisableModule(name)` | Toggleable modules only. Disables dependants first, saves `Enabled = false`, calls `OnDisable`, fires `ModuleDisabled`. Returns `ok, reason?`. |
| `Auctionite:InitializeModules()` | Initializes modules not initialized yet (config, `OnInitialize`); enables them when logged in. Idempotent. |
| `Auctionite:EnablePendingModules()` | Enables each initialized module once, honouring saved `Enabled` / `enabledByDefault`. Runs at `PLAYER_LOGIN` and after later initializations. |

```lua
local A = Auctionite
local ok, reason = A:DisableModule("Gallery")
print(ok, reason, A:IsModuleEnabled("Gallery"))
```

#### Addon modules

| Function | Description |
|---|---|
| `Auctionite:IsAddOnModuleName(name)` | `true` for names starting with `Auctionite`, except the core. |
| `Auctionite:GetAddonState(name)` | `Enums.ModuleState` for any addon, independent of client version (see [DESIGN.md](DESIGN.md#7-client-version-independence)). |
| `Auctionite:GetAddOnModuleState(name)` | Like `GetAddonState`, but keeps `Loading` / `Failed` while the core tracks them. |
| `Auctionite:LoadIfPossible(name)` | Calls `LoadAddOn` only for an enabled, not yet loaded load-on-demand addon. Returns `boolean`. |
| `Auctionite:ScanAddOnModules()` | Discovers addon modules and their load triggers into `Auctionite.AddOns`. |
| `Auctionite:LoadAddOnModule(name)` | Loads an addon module. Returns `loaded, state`. |
| `Auctionite:AddOnModuleLoaded(name)` | Marks it loaded, initializes its modules, fires `AddOnModuleLoaded`. Idempotent. |
| `Auctionite:RegisterAddOnTriggers()` | Registers the event triggers found by `ScanAddOnModules`. |
| `Auctionite:LoadTriggeredAddOnModules()` | Loads addon modules whose trigger addon was already loaded before the core initialized. |

```lua
local A = Auctionite
local loaded, state = A:LoadAddOnModule("AuctioniteCharts")
print(loaded, A:GetEnumKey(A.Enums.ModuleState, state))
```

#### Settings window and main window

| Function | Description |
|---|---|
| `Auctionite:RegisterSettingsCategory()` | Registers the empty `SettingsCanvas` as the "Auctionite" category. |
| `Auctionite:HookSettingsPanel()` | Loads `AuctioniteConfig` whenever Blizzard's `SettingsPanel` is shown. |
| `Auctionite:LoadConfig()` | Loads `AuctioniteConfig`; prints an error if it cannot. Returns `boolean`. |
| `Auctionite:OpenConfig()` | Loads it and opens the Settings window on the Auctionite category. |
| `Auctionite:GetMainWindow()` | Creates (once) and returns `AuctioniteMainWindow`, a `Widgets` `Window`; its position is saved in `Config.Auctionite.MainWindow`, and showing it loads `AuctioniteConfig`. |
| `Auctionite:ToggleMainWindow()` | Shows or hides it (`/nite show`). |

```lua
Auctionite:ToggleMainWindow()
```

#### Commands

| Function | Description |
|---|---|
| `Auctionite:RegisterCommand(name, handler, help, moduleName?)` | Adds `/nite <name>`; `handler(arg)` gets the rest of the line. With `moduleName`, the command only exists while that module is enabled. Registering an existing name replaces it. |
| `Auctionite:RunCommand(name, arg)` | Runs a command as if typed; returns `false` if it does not exist or is gated off. |

Built-in commands (`/auctionite` or `/nite`): `help`, `modules`, `config`, `show`, `load <addon>`, `enable <module>`, `disable <module>`, `toggle <module>`. Modules add `layout` (Frame), `state` (Debug), `gallery` (Gallery), `sync` (Sync); `AuctioniteConfig` replaces `config` with its option commands when it loads.

```lua
Auctionite:RegisterCommand("hello", function(arg) Auctionite:Print("hello", arg) end, "hello <name>")
```

#### Lifecycle (called by the core)

`Auctionite:Initialize()` (core `ADDON_LOADED`: saved variables, modules, addon discovery, triggers, Settings category, `Initialized`) and `Auctionite:OnLogin()` (`PLAYER_LOGIN`: enable modules, login message).

### 2.3 Auctionite events

| Event | Arguments | Fired by |
|---|---|---|
| `Initialized` | - | `Auctionite:Initialize()` |
| `AddOnModuleLoaded` | `addonName` | `Auctionite:AddOnModuleLoaded` |
| `ModuleEnabled` | `name` | `Auctionite:EnableModule` |
| `ModuleDisabled` | `name` | `Auctionite:DisableModule` |
| `ConfigChanged` | `group, keyPath, value` | `AuctioniteConfig` (panel and `/nite config`) |
| `ConfigReset` | `group` | `Auctionite:ResetConfig` |
| `ScanDataUpdated` | `realmKey, changedCount, source` | writers of scan data (`AuctioniteSync` with source `"AuctioniteSync"`) |
| `Attached` | `frame, blizzardFrame` | `Frame:TryAttach()` (AuctioniteAuctions) |
| `TabShown` | `key, container, previousKey?` | `Frame:ActivateTab` |
| `TabHidden` | `key, container` | `Frame:ActivateTab` |

```lua
Auctionite:RegisterCallback("ConfigChanged", function(group, key, value) print(group, key, value) end)
```

### 2.4 Addon modules

Any installed addon whose folder name starts with `Auctionite` (other than the core) is an addon module. Its toc needs `## Dependencies: Auctionite`; its files register modules with `Auctionite:NewModule`.

| `AddOnEntry` field | Type | Meaning |
|---|---|---|
| `Name`, `Title`, `Notes` | `string` | From the addon list. |
| `LoadOnDemand` | `boolean` | `## LoadOnDemand: 1`. |
| `State` | `Enums.ModuleState` | Current state. |
| `LoadOn` | `{ Events: string[], AddOns: string[] }` | Load triggers. |
| `Loaded` | `boolean?` | Set once its modules are initialized. |

**Load triggers** come from the toc field `## X-Auctionite-LoadOn:` (comma separated). ALL_CAPS tokens are WoW events; other tokens are addon names whose `ADDON_LOADED` triggers the load. A load-on-demand addon module without the field follows `Config.Auctionite.ModuleLoadPolicy` (`OnLogin` = `PLAYER_LOGIN`, `OnAuctionHouseShow` = `AUCTION_HOUSE_SHOW`, `Manual` = none), except `AuctioniteConfig`, which the core loads itself.

```
## X-Auctionite-LoadOn: AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI
```

> **WARN:** The policy and triggers are read when the core initializes; a change takes effect after `/reload`.

> **WARN:** An addon loaded from inside its triggering event misses that dispatch for callbacks its modules register. `AH:OnInitialize` reads the Auction House state for this reason.

> **WARN:** A core module cannot list a module of a load-on-demand addon in `deps`; initialization asserts on unknown dependencies. Addon modules may depend on core modules and on modules of addons loaded before them.

> **WARN:** A failed load is reported once and not retried automatically; `/nite load <addon>` retries it.

## 3. The module object and lifecycle

`Auctionite:NewModule(name, opts)` returns a plain table at `Auctionite.Module[name]`.

| `opts` field | Type | Meaning |
|---|---|---|
| `deps` | `string[]?` | Modules that must be enabled first. |
| `toggleable` | `boolean?` | The user can disable it. Default `false` (always on). |
| `enabledByDefault` | `boolean?` | Initial state of a toggleable module. Default `true`. |
| `defaults` | `table?` | Merged into `AuctioniteCFG[name]`. |
| `description` | `string?` | Shown by `/nite modules`. |

| Module field | Type | Meaning |
|---|---|---|
| `name`, `deps`, `toggleable`, `enabledByDefault`, `defaults`, `description` | | From `opts`. |
| `isEnabled` | `boolean` | Current state. |
| `initialized` | `boolean?` | Set before `OnInitialize` runs. |
| `enableAttempted` | `boolean?` | Set once the core has applied the saved state. |
| `config` | `table` | `AuctioniteCFG[name]` with `defaults` merged; toggleable modules also store `Enabled` here. |

| Optional method | Called |
|---|---|
| `module:OnInitialize()` | once, after the saved variables loaded |
| `module:OnEnable()` | when enabled; never before `PLAYER_LOGIN` |
| `module:OnDisable()` | when disabled |

```lua
local A = Auctionite
local Example = A:NewModule("Example", {
    deps = { "AH" },
    toggleable = true,
    defaults = { Greeting = "hello" },
    description = "Greets when the auction house opens",
})

function Example:OnEnable()
    A:RegisterCallback("AUCTION_HOUSE_SHOW", self.OnShow, self)
end

function Example:OnDisable()
    A:UnregisterCallback("AUCTION_HOUSE_SHOW", self)
end

function Example:OnShow()
    A:Print(self.config.Greeting)
end
```

> **WARN:** `Enabled` is a reserved key in a toggleable module's config group.

## 4. Auctionite.Util

Stateless helpers; call with a dot. Defined in `Auctionite/Core.lua`.

#### `Util.CopyDefaults(target, defaults)`

Recursively fills missing keys of `target` from `defaults`; existing values are kept.

| Parameter | Type | Description |
|---|---|---|
| `target` | `table` | Table to fill. |
| `defaults` | `table` | Default values. |

**Returns:** `table`: `target`.

```lua
local Util = Auctionite.Util
local db = Util.CopyDefaults({ a = 1 }, { a = 5, b = { c = 2 } })
print(db.a, db.b.c)  --> 1  2
```

#### `Util.ShallowCopy(list)`

Copies the array part of a table.

| Parameter | Type | Description |
|---|---|---|
| `list` | `any[]` | Array to copy. |

**Returns:** `any[]`

```lua
local Util = Auctionite.Util
local copy = Util.ShallowCopy({ 1, 2, 3 })
print(#copy)
```

#### `Util.SplitMoney(copper)`

Splits copper into gold, silver and copper.

| Parameter | Type | Description |
|---|---|---|
| `copper` | `number` | Amount in copper (floored). |

**Returns:** `number, number, number`: gold, silver, copper.

```lua
local Util = Auctionite.Util
local gold, silver, copper = Util.SplitMoney(123456)
print(gold, silver, copper)  --> 12  34  56
```

#### `Util.FormatMoney(copper, plain)`

Formats copper. By default uses Blizzard's coin-texture string; `plain = true` gives `"12g 34s 56c"` with zero parts omitted.

| Parameter | Type | Description |
|---|---|---|
| `copper` | `number` | Amount in copper. |
| `plain` | `boolean?` | Plain text instead of inline coin textures. |

**Returns:** `string`

```lua
local Util = Auctionite.Util
print(Util.FormatMoney(123456, true))  --> 12g 34s 56c
print(Util.FormatMoney(123456))
```

#### `Util.ParseMoney(text)`

Parses `"12g 5s 3c"`, `"1.5g"`, `"250s"`; a bare number is gold. Numbers pass through unchanged.

| Parameter | Type | Description |
|---|---|---|
| `text` | `string\|number` | Text or an amount in copper. |

**Returns:** `number?`: copper, or `nil` when nothing could be parsed.

```lua
local Util = Auctionite.Util
print(Util.ParseMoney("1g 5s"))  --> 10500
print(Util.ParseMoney("hello"))  --> nil
```

#### `Util.QualityColor(quality)`

Returns the item quality color via `C_Item.GetItemQualityColor`.

| Parameter | Type | Description |
|---|---|---|
| `quality` | `number?` | `Enum.ItemQuality` value; defaults to `Common`. |

**Returns:** `number, number, number`: r, g, b.

```lua
local Util = Auctionite.Util
local r, g, b = Util.QualityColor(Enum.ItemQuality.Epic)
print(r, g, b)
```

#### `Util.Debounce(delay, fn)`

Returns a function that calls `fn(...)` `delay` seconds after its last call; earlier calls are dropped.

| Parameter | Type | Description |
|---|---|---|
| `delay` | `number` | Seconds. |
| `fn` | `function` | Function to call. |

**Returns:** `function`

```lua
local Util = Auctionite.Util
local search = Util.Debounce(0.3, function(text) print("search", text) end)
search("a"); search("ab")  -- prints once: search ab
```

## 5. Auctionite.Module.AH

Auction House wrappers. Defined in `AuctioniteAuctions/Modules/AuctionHouse.lua`, no dependencies, always enabled once `AuctioniteAuctions` has loaded (`Auctionite.Module.AH` is `nil` before). Every wrapper forwards to the `C_AuctionHouse` function named in its entry; argument and return types of those functions are in [API_BLIZZARD.md](API_BLIZZARD.md#3-c_auctionhouse). Wrappers that need the Auction House to be open fail on the Blizzard side when it is not.

### 5.1 Structure types used by AH

| Type | Shape |
|---|---|
| `BrowseOptions` | `{ text: string?, minLevel: number?, maxLevel: number?, filters: number[]?, categories: AuctionHouseItemClassFilter[]?, sorts: AuctionHouseSortType[]? }`. `filters` are `AH.Filter` values. |
| `SearchOptions` | `{ sorts: AuctionHouseSortType[]?, separateOwnerItems: boolean?, minLevel: number?, maxLevel: number? }` |
| `AuctionHouseSortType` | `{ sortOrder: number, reverseSort: boolean }`; build with `AH:MakeSort` |
| `SellableItem` | `{ bag: number, slot: number, location: ItemLocation, itemID: number, link: string, icon: number, count: number, quality: number, name: string, status: number, valid: boolean }` |
| `CategoryNode` | `{ key: string, text: string, data: AuctionCategory, children: CategoryNode[]? }` (`data` is Blizzard's category object, see [API_BLIZZARD.md](API_BLIZZARD.md#25-related-globals)) |

### 5.2 Constants and fields

#### `AH.SortOrder` : `table`

`Enum.AuctionHouseSortOrder`: `Price`, `Name`, `Level`, `Bid`, `Buyout`, `TimeRemaining`.

```lua
local AH = Auctionite.Module.AH
local sorts = { AH:MakeSort(AH.SortOrder.Name, false) }
```

#### `AH.Filter` : `table`

`Enum.AuctionHouseFilter` (usable only, uncollected only, quality filters, ...).

```lua
local AH = Auctionite.Module.AH
AH:Browse({ filters = { AH.Filter.UsableOnly } })
```

#### `AH.TimeLeftBand` : `table`

`Enum.AuctionHouseTimeLeftBand`: `Short`, `Medium`, `Long`, `VeryLong`.

```lua
local AH = Auctionite.Module.AH
print(AH.TimeLeftText(AH.TimeLeftBand.Long))
```

#### `AH.ItemCommodityStatus` : `table`

`Enum.ItemCommodityStatus`: `Unknown`, `Item`, `Commodity`.

```lua
local AH = Auctionite.Module.AH
print(AH.ItemCommodityStatus.Commodity)
```

#### `AH.Error` : `table`

`Enum.AuctionHouseError` values, as received in `AUCTION_HOUSE_SHOW_ERROR`.

```lua
local AH = Auctionite.Module.AH
print(AH.Error.DatabaseError)
```

#### `AH.Duration` : `table<string, number>`

Post durations as `luaIndex` values: `Short = 1`, `Medium = 2`, `Long = 3`. The same table as `Auctionite.Enums.AuctionDuration` (defined at the top of `AuctionHouse.lua`). Use `AH:GetDurationText` for the localized label.

```lua
local AH = Auctionite.Module.AH
print(AH.Duration.Long)
```

#### `AH.isOpen` : `boolean`

Tracks `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`; initialized from `C_PlayerInteractionManager.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Auctioneer)`. Read it with `AH:IsOpen()`.

```lua
local AH = Auctionite.Module.AH
print(AH.isOpen)
```

### 5.3 State

#### `AH:OnInitialize()`

Module lifecycle hook: sets `AH.isOpen` from the client's current interaction state, then registers the `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED` callbacks that maintain it.

> **WARN:** The initial state is queried because this addon is normally loaded by the `AUCTION_HOUSE_SHOW` event itself, which the callback below never sees.

> **WARN:** Calling it again registers the callbacks twice.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
-- Called by the core (Core.lua).
AH:OnInitialize()
```

#### `AH:IsOpen()`

True while the Auction House is open.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:IsOpen())
```

#### `AH:Close()`

Closes the Auction House.

Wraps `C_AuctionHouse.CloseAuctionHouse`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:Close()
```

#### `AH:IsReady()`

Whether the throttled message system can take another query.

Wraps `C_AuctionHouse.IsThrottledMessageSystemReady`.

> **WARN:** When it is `false` a query is queued or dropped by the server throttle; wait for `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
if AH:IsReady() then AH:Browse() end
```

#### `AH:SupportsCopper()`

Whether auction prices may carry copper.

Wraps `C_AuctionHouse.SupportsCopperValues`.

> **WARN:** When `false`, Blizzard rounds deposits up to a whole silver before showing them.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:SupportsCopper())
```

#### `AH:ShouldAutoPopulatePrice()`

Whether the sell UI pre-fills a default price.

Wraps `C_AuctionHouse.ShouldAutoPopulatePrice`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:ShouldAutoPopulatePrice())
```

#### `AH:GetDurationText(duration)`

Localized label for a post duration.

| Parameter | Type | Description |
|---|---|---|
| `duration` | `number` | `AH.Duration` value (1-3). |

**Returns:** `string`

```lua
local AH = Auctionite.Module.AH
print(AH:GetDurationText(AH.Duration.Medium))
```

#### `AH.TimeLeftText(band)`

Maps an `Enum.AuctionHouseTimeLeftBand` value to the client's `TIME_LEFT_*` string. Stateless: call with a dot.

| Parameter | Type | Description |
|---|---|---|
| `band` | `number` | `AH.TimeLeftBand` value. |

**Returns:** `string`: empty when unknown.

```lua
local AH = Auctionite.Module.AH
print(AH.TimeLeftText(AH.TimeLeftBand.Short))
```

### 5.4 Item keys

#### `AH.ItemKeyToString(itemKey)`

Builds `"itemID:itemLevel:itemSuffix:battlePetSpeciesID"`, handy as a cache key. Stateless: call with a dot.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.AH
print(AH.ItemKeyToString({ itemID = 6948, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }))  --> 6948:0:0:0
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
local info = AH:GetItemKeyInfo(AH:MakeItemKey(6948))
print(info and info.itemName)
```

#### `AH:GetItemKeyFromItem(itemLocation)`

Item key of an item in your bags.

Wraps `C_AuctionHouse.GetItemKeyFromItem`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `ItemKey`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:GetItemKeyRequiredLevel(AH:MakeItemKey(6948)))
```

#### `AH:GetItemKeySampleLink(itemKey)`

A link for an item in the key's results with player-applied enchants and gems stripped.

Wraps `C_AuctionHouse.GetItemKeySampleLink`.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.AH
print(AH:GetItemKeySampleLink(AH:MakeItemKey(6948)))
```

#### `AH:IsCommodity(itemKey)`

True when the key is a stackable commodity.

> **WARN:** Returns `false` while item data is still loading; the result-reading wrappers below depend on it.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:IsCommodity(AH:MakeItemKey(2589)))
```

### 5.5 Browsing

#### `AH:MakeSort(sortOrder, reverse)`

Builds a `AuctionHouseSortType`.

| Parameter | Type | Description |
|---|---|---|
| `sortOrder` | `number` | `AH.SortOrder` value. |
| `reverse` | `boolean?` | Descending when `true`. |

**Returns:** `AuctionHouseSortType`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:Browse({ text = "linen", sorts = { AH:MakeSort(AH.SortOrder.Price, false) } })
```

#### `AH:BrowseMore()`

Requests the next page of browse results (`AUCTION_HOUSE_BROWSE_RESULTS_ADDED`).

Wraps `C_AuctionHouse.RequestMoreBrowseResults`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
if not AH:HasFullBrowseResults() then AH:BrowseMore() end
```

#### `AH:HasFullBrowseResults()`

True when every browse result has been received.

Wraps `C_AuctionHouse.HasFullBrowseResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:HasFullBrowseResults())
```

#### `AH:GetBrowseResults()`

Current browse results.

Wraps `C_AuctionHouse.GetBrowseResults`.

**Returns:** `BrowseResultInfo[]`

```lua
local AH = Auctionite.Module.AH
for _, result in ipairs(AH:GetBrowseResults()) do print(result.minPrice) end
```

#### `AH:SearchFavorites(sorts)`

Browses your favorite items.

Wraps `C_AuctionHouse.SearchForFavorites`.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:SearchItemKeys({ AH:MakeItemKey(6948) })
```

### 5.6 Results for one item key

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
local AH = Auctionite.Module.AH
AH:SearchItem(AH:MakeItemKey(2589), { sorts = { AH:MakeSort(AH.SortOrder.Price, false) } })
```

#### `AH:SearchItemForSell(itemKey, sorts, separateOwnerItems)`

Sell-side search that can separate your own auctions.

Wraps `C_AuctionHouse.SendSellSearchQuery`.

> **WARN:** Blizzard expects `itemLevel` and `itemSuffix` to be cleared on the key before a sell search.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |
| `separateOwnerItems` | `boolean?` | Default `false`. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:GetResultsQuantity(AH:MakeItemKey(2589)))
```

#### `AH:GetResults(itemKey)`

All results as an array.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `table[], boolean`: results and whether the key is a commodity.

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:GetAuctionInfo(1))
```

### 5.7 Buying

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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:ConfirmCommodityPurchase(2589, 20)
```

#### `AH:CancelCommodityPurchase()`

Cancels the open quote.

Wraps `C_AuctionHouse.CancelCommoditiesPurchase`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:CancelCommodityPurchase()
```

#### `AH:GetQuoteDurationRemaining()`

Seconds left on the current quote.

Wraps `C_AuctionHouse.GetQuoteDurationRemaining`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.AH
print(AH:GetQuoteDurationRemaining())
```

### 5.8 Selling

#### `AH:GetItemCommodityStatus(itemLocation)`

Whether an item posts as a commodity or a single item.

Wraps `C_AuctionHouse.GetItemCommodityStatus`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `number`: an `AH.ItemCommodityStatus` value.

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:IsSellItemValid(ItemLocation:CreateFromBagAndSlot(0, 1), false))
```

#### `AH:GetAvailablePostCount(itemLocation)`

How many of this item you can still post.

Wraps `C_AuctionHouse.GetAvailablePostCount`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |

**Returns:** `number`

```lua
local AH = Auctionite.Module.AH
print(AH:GetAvailablePostCount(ItemLocation:CreateFromBagAndSlot(0, 1)))
```

#### `AH:GetDeposit(itemLocation, duration, quantity)`

Deposit in copper; chooses the commodity or item calculation for you.

Wraps `C_AuctionHouse.CalculateCommodityDeposit` / `CalculateItemDeposit`.

| Parameter | Type | Description |
|---|---|---|
| `itemLocation` | `ItemLocation` | Location of the item to post (bag and slot). |
| `duration` | `number` | `AH.Duration` value. |
| `quantity` | `number` | Stack count to post. |

**Returns:** `number?`: `nil` while item data loads.

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:ConfirmPostCommodity(ItemLocation:CreateFromBagAndSlot(0, 1), AH.Duration.Long, 20, 100)
```

#### `AH:CancelSell()`

Aborts the pending post.

Wraps `C_AuctionHouse.CancelSell`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:CancelSell()
```

#### `AH:GetSellableItems(includeInvalid)`

Lists bag items that can be auctioned (`IsSellItemValid`).

> **WARN:** Walks bags `0` through `NUM_TOTAL_EQUIPPED_BAG_SLOTS`, so the reagent bag is included.

| Parameter | Type | Description |
|---|---|---|
| `includeInvalid` | `boolean?` | Also return items that cannot be posted (`valid = false`). |

**Returns:** `SellableItem[]`

```lua
local AH = Auctionite.Module.AH
for _, item in ipairs(AH:GetSellableItems()) do print(item.name, item.count) end
```

### 5.9 Your auctions and bids

#### `AH:QueryOwnedAuctions(sorts)`

Requests your auctions; results arrive with `OWNED_AUCTIONS_UPDATED`.

Wraps `C_AuctionHouse.QueryOwnedAuctions`.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:QueryOwnedAuctions()
```

#### `AH:GetOwnedAuctions()`

Your auctions.

Wraps `C_AuctionHouse.GetOwnedAuctions`.

**Returns:** `OwnedAuctionInfo[]`

```lua
local AH = Auctionite.Module.AH
for _, auction in ipairs(AH:GetOwnedAuctions()) do print(auction.auctionID) end
```

#### `AH:GetNumOwnedAuctions()`

Number of your auctions.

Wraps `C_AuctionHouse.GetNumOwnedAuctions`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.AH
print(AH:GetNumOwnedAuctions())
```

#### `AH:GetOwnedAuctionInfo(index)`

One of your auctions by 1-based index.

Wraps `C_AuctionHouse.GetOwnedAuctionInfo`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** `OwnedAuctionInfo?`

```lua
local AH = Auctionite.Module.AH
print(AH:GetOwnedAuctionInfo(1))
```

#### `AH:HasFullOwnedAuctionResults()`

True when all of your auctions were received.

Wraps `C_AuctionHouse.HasFullOwnedAuctionResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:CanCancelAuction(1))
```

#### `AH:CancelAuction(ownedAuctionID)`

Cancels one of your auctions.

Wraps `C_AuctionHouse.CancelAuction`.

> **WARN:** Restricted; call it from a click.

| Parameter | Type | Description |
|---|---|---|
| `ownedAuctionID` | `number` | Auction id. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:RequestOwnedAuctionBidderInfo(1)
```

#### `AH:QueryBids(sorts, auctionIDs)`

Requests your bids; results arrive with `BIDS_UPDATED`.

Wraps `C_AuctionHouse.QueryBids`.

> **WARN:** Blizzard requires both arguments, so the wrapper always sends a list.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |
| `auctionIDs` | `number[]?` | Auctions you already track; default `{}`. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:QueryBids()
```

#### `AH:GetBids()`

Your bids.

Wraps `C_AuctionHouse.GetBids`.

**Returns:** `BidInfo[]`

```lua
local AH = Auctionite.Module.AH
for _, bid in ipairs(AH:GetBids()) do print(bid.auctionID) end
```

#### `AH:GetNumBids()`

Number of your bids.

Wraps `C_AuctionHouse.GetNumBids`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:GetBidInfo(1))
```

#### `AH:HasFullBidResults()`

True when all bids were received.

Wraps `C_AuctionHouse.HasFullBidResults`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:HasFullBidResults())
```

### 5.10 Favorites

#### `AH:FavoritesAvailable()`

Whether favorites are available.

Wraps `C_AuctionHouse.FavoritesAreAvailable`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:FavoritesAvailable())
```

#### `AH:HasFavorites()`

True when you have at least one favorite.

Wraps `C_AuctionHouse.HasFavorites`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
print(AH:HasFavorites())
```

#### `AH:HasMaxFavorites()`

True when the favorite limit is reached.

Wraps `C_AuctionHouse.HasMaxFavorites`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
AH:SetFavorite(AH:MakeItemKey(2589), true)
```

### 5.11 Full scan

#### `AH:ReplicateItems()`

Requests the whole auction house; results arrive with `REPLICATE_ITEM_LIST_UPDATE`.

Wraps `C_AuctionHouse.ReplicateItems`.

**Returns:** `nil`

```lua
local AH = Auctionite.Module.AH
AH:ReplicateItems()
```

#### `AH:GetNumReplicateItems()`

Number of scanned items.

Wraps `C_AuctionHouse.GetNumReplicateItems`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.AH
print(AH:GetNumReplicateItems())
```

#### `AH:GetReplicateItemInfo(index)`

Raw multi-value info of one scanned item; see `GetReplicateItemInfo` in [API_BLIZZARD.md](API_BLIZZARD.md#31-functions).

Wraps `C_AuctionHouse.GetReplicateItemInfo`.

| Parameter | Type | Description |
|---|---|---|
| `index` | `number` | 1-based index. |

**Returns:** multiple values as documented by Blizzard.

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
print(AH:GetReplicateItemTimeLeft(1))
```

### 5.12 Categories

#### `AH:GetCategoryTree()`

Converts Blizzard's `AuctionCategories` into nodes a `TreeGroup` accepts.

> **WARN:** `AuctionCategories` is created by the load-on-demand Blizzard addon; retry from the `Attached` callback.

**Returns:** `CategoryNode[]?`: `nil` before the Auction House UI has loaded.

```lua
local AH = Auctionite.Module.AH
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
local AH = Auctionite.Module.AH
local nodes = AH:GetCategoryTree()
local categories, filters = AH:CategoryToBrowseArgs(nodes[1])
AH:Browse({ categories = categories, filters = filters })
```

## 6. Auctionite.Module.Widgets

Widget toolkit. Defined in `Modules/Widgets.lua`; no dependencies; always enabled. Structure (frames, textures, font strings) is declared in `Frames/Templates.xml`; the Lua only adds behaviour. None of these widgets are used by the three tab containers; they are for you to assemble.

### 6.1 Module functions and fields

#### `Widgets.registry` : `table<string, function>`

Constructor per widget name.

```lua
local W = Auctionite.Module.Widgets
print(W.registry.Button ~= nil)
```

#### `Widgets.order` : `string[]`

Widget names in registration order.

```lua
local W = Auctionite.Module.Widgets
print(W.order[1])
```

#### `Widgets.counter` : `number`

Counter behind `NextName`.

```lua
local W = Auctionite.Module.Widgets
print(W.counter)
```

#### `Widgets.Mixin` : `table`

Methods mixed into every widget: `On`, `Emit`, `SetHoverTooltip`, `SetEnabledState` (see [6.2](#62-methods-every-widget-has)).

```lua
local W = Auctionite.Module.Widgets
print(W.Mixin.On ~= nil)
```

#### `Widgets:NextName(prefix)`

Returns a unique global frame name `"Auctionite" .. prefix .. n`.

> **WARN:** Templates with `$parent`-named children (search box, money input, check button, item button, slider, tabs) collide on global names when created anonymously, so each gets a unique name.

| Parameter | Type | Description |
|---|---|---|
| `prefix` | `string` | Name part. |

**Returns:** `string`

```lua
local W = Auctionite.Module.Widgets
print(W:NextName("Thing"))
```

#### `Widgets:Register(name, constructor)`

Registers a widget constructor. Constructors receive `(parent, opts)` and must return a frame, ideally through `Widgets.Finish`.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string` | Widget name. |
| `constructor` | `fun(parent: Frame, opts: table): Frame` | Constructor. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Widgets
local Frame = Auctionite.Module.Frame
W:Register("Spacer", function(parent, opts)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(opts.width or 10, opts.height or 10)
    return W.Finish(frame, opts)
end)
```

#### `Widgets:Create(name, parent, opts)`

Creates a registered widget and sets `widget.widgetType = name`.

> **WARN:** Raises an error for unknown names.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string` | Widget name. |
| `parent` | `Frame` | Parent frame. |
| `opts` | `table?` | Widget options. |

**Returns:** `Frame`

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("Button", UIParent, { text = "Hi", point = { "CENTER" } })
```

#### `Widgets:List()`

Names of all registered widgets.

**Returns:** `string[]`

```lua
local W = Auctionite.Module.Widgets
print(table.concat(W:List(), ", "))
```

#### `Widgets.Finish(frame, opts, skipSize)`

Applies the common options to a widget frame: mixes in `Widgets.Mixin`, sets `width` / `height` (unless `skipSize`), `point`, `tooltip`, and binds `opts.on` and `opts.onXxx` handlers.

> **WARN:** `opts.onThing` becomes the handler for event `"Thing"`; any function-valued option whose name matches `on` + uppercase letter is bound.

| Parameter | Type | Description |
|---|---|---|
| `frame` | `Frame` | Widget frame. |
| `opts` | `table` | Options table. |
| `skipSize` | `boolean?` | Do not apply `opts.width` / `opts.height` (for widgets that size themselves). |

**Returns:** `Frame`: `frame`.

```lua
local W = Auctionite.Module.Widgets
local Frame = Auctionite.Module.Frame
local frame = CreateFrame("Frame", nil, UIParent)
W.Finish(frame, { width = 100, height = 20, point = { "CENTER" }, onThing = function() end })
```

#### `Widgets.CreateScrollList(parent, rowHeight, rowTemplate, initializer)`

Builds a virtualized list: a container holding a `WowScrollBoxList` and a `MinimalScrollBar`. Used by `ScrollTable` and `TreeGroup`.

> **WARN:** The initializer runs for reused rows, so one-time setup must be guarded (both built-in widgets use a `built` flag on the row).

| Parameter | Type | Description |
|---|---|---|
| `parent` | `Frame` | Parent. |
| `rowHeight` | `number` | Fixed row height. |
| `rowTemplate` | `string` | XML template for rows (`AuctioniteRowTemplate` or `AuctioniteTreeRowTemplate`). |
| `initializer` | `fun(row: Button, elementData: any)` | Runs every time a pooled row is (re)used. |

**Returns:** `Frame`: container with `ScrollBox`, `ScrollBar` and `SetData(array, retainScroll)`.

```lua
local W = Auctionite.Module.Widgets
local list = W.CreateScrollList(UIParent, 20, "AuctioniteRowTemplate", function(row, data)
    if not row.built then
        row.built = true
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.text:SetPoint("LEFT", 4, 0)
    end
    row.text:SetText(data.name)
end)
list:SetSize(200, 300)
list:SetPoint("CENTER")
list:SetData({ { name = "one" }, { name = "two" } })
```

#### `Widgets:Confirm(text, onAccept, onCancel)`

Shows a confirm popup (`AUCTIONITE_CONFIRM`) with Accept and Cancel.

| Parameter | Type | Description |
|---|---|---|
| `text` | `string` | Message. |
| `onAccept` | `function?` | Run on Accept. |
| `onCancel` | `function?` | Run on Cancel. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Widgets
W:Confirm("Buy 20 for 5g?", function() print("bought") end, function() print("cancelled") end)
```

### 6.2 Methods every widget has

Mixed in by `Widgets.Finish`.

#### `widget:On(event, handler)`

Adds a handler for a widget event. Handlers are called as `handler(widget, ...)`.

| Parameter | Type | Description |
|---|---|---|
| `event` | `string` | Event name (see each widget). |
| `handler` | `fun(widget: Frame, ...)` | Handler. |

**Returns:** `Frame`: the widget, for chaining.

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("Button", UIParent, { text = "Go", point = { "CENTER" } })
button:On("Click", function(self, mouseButton) print(mouseButton) end)
```

#### `widget:Emit(event, ...)`

Calls the widget's handlers for `event`. Widgets call it themselves; use it for custom events.

| Parameter | Type | Description |
|---|---|---|
| `event` | `string` | Event name. |
| `...` | `any` | Passed after the widget. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Widgets
local label = W:Create("Label", UIParent, { text = "x" })
label:On("Ping", function(self, n) print(n) end)
label:Emit("Ping", 1)
```

#### `widget:SetHoverTooltip(title, text)`

Shows a `GameTooltip` while the mouse is over the widget. `title` may be a function `fun(widget): title, text`; a single string argument is the body text.

| Parameter | Type | Description |
|---|---|---|
| `title` | `string\|function\|nil` | Title, body (when `text` is omitted) or provider function. |
| `text` | `string?` | Body text. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("Button", UIParent, { text = "Hover", point = { "CENTER" } })
button:SetHoverTooltip("Title", "Body text")
```

#### `widget:SetEnabledState(enabled)`

Calls `SetEnabled` when the frame has it, otherwise dims the widget to alpha 0.5.

| Parameter | Type | Description |
|---|---|---|
| `enabled` | `boolean` | New state. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("Button", UIParent, { text = "Off", point = { "CENTER" } })
button:SetEnabledState(false)
```

### 6.3 Common options

Every widget accepts these (some widgets size themselves and ignore `width` / `height`; noted per widget).

| Option | Type | Description |
|---|---|---|
| `width`, `height` | `number?` | Frame size. |
| `point` | `table?` | Arguments for `SetPoint`, for example `{ "TOPLEFT", parent, "TOPLEFT", 10, -10 }`. |
| `tooltip` | `string|table?` | `"text"` or `{ "title", "text" }` for `SetHoverTooltip`. |
| `on` | `table<string, function>?` | Event handlers by event name. |
| `onXxx` | `function?` | Shorthand for `on = { Xxx = fn }` (`onClick`, `onChanged`, ...). |

### 6.4 Widgets

All examples create the widget on `UIParent`; use your tab container as the parent in practice. The example for each widget calls every method and binds every event the widget has.

#### `Panel`

Container with an optional title. `style = "inset"` wraps Blizzard's `InsetFrameTemplate`; `"flat"` is a translucent black background.

| Option | Type | Default | Description |
|---|---|---|---|
| `style` | `"inset"\|"flat"` | `"inset"` | Visual style. |
| `title` | `string?` | - | Shows `panel.Title` and moves `panel.Content` down. |
| `width` | `number` | 200 |  |
| `height` | `number` | 100 |  |

| Method | Description |
|---|---|
| `panel.Title` | `FontString`, hidden until `title` is set |
| `panel.Content` | `Frame` inset 6px inside the panel; parent your widgets to it |

```lua
local W = Auctionite.Module.Widgets
local panel = W:Create("Panel", UIParent, { title = "Filters", width = 220, height = 120, point = { "CENTER" } })
W:Create("Label", panel.Content, { text = "inside", point = { "TOPLEFT" } })
```

#### `Label`

Text label that sizes itself to its text (or wraps at `width`).

> **WARN:** `height` is ignored because the label sizes itself.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string?` | - | Initial text. |
| `font` | `string?` | `GameFontHighlight` | Font object name. |
| `justify` | `"LEFT"\|"CENTER"\|"RIGHT"` | `"LEFT"` | Horizontal justification. |
| `color` | `number[]?` | - | `{ r, g, b, a? }`. |
| `width` | `number?` | - | Fixes the width and enables wrapping. |

| Method | Description |
|---|---|
| `SetText(text)` | Sets the text and resizes the frame. |
| `GetText()` | Returns the text. |
| `SetTextColor(r, g, b, a?)` | Sets the color. |

```lua
local W = Auctionite.Module.Widgets
local label = W:Create("Label", UIParent, { text = "Hello", point = { "CENTER" } })
label:SetText("Hello world")
label:SetTextColor(1, 0.82, 0)
print(label:GetText())
```

#### `Divider`

Thin horizontal line.

| Option | Type | Default | Description |
|---|---|---|---|
| `thickness` | `number` | 1 | Height in pixels. |
| `width` | `number` | 100 |  |

```lua
local W = Auctionite.Module.Widgets
W:Create("Divider", UIParent, { width = 200, thickness = 2, point = { "CENTER" } })
```

#### `StatusBar`

Progress bar with centered text.

| Option | Type | Default | Description |
|---|---|---|---|
| `min` | `number` | 0 |  |
| `max` | `number` | 1 |  |
| `value` | `number` | 0 |  |
| `color` | `number[]` | `{ 0.2, 0.6, 1 }` | `{ r, g, b }`. |
| `width` | `number` | 200 |  |
| `height` | `number` | 16 |  |

| Method | Description |
|---|---|
| `SetProgress(value, max?, text?)` | Sets value, optionally a new max and the centered text. |

```lua
local W = Auctionite.Module.Widgets
local bar = W:Create("StatusBar", UIParent, { point = { "CENTER" } })
bar:SetProgress(0.6, 1, "60%")
```

#### `MoneyDisplay`

Coin-icon money text.

| Option | Type | Default | Description |
|---|---|---|---|
| `copper` | `number` | 0 | Initial amount. |
| `font` | `string?` | `GameFontHighlight` |  |
| `justify` | `"LEFT"\|"CENTER"\|"RIGHT"` | `"LEFT"` |  |
| `width` | `number?` | fits text | Fixes the width. |
| `height` | `number` | 16 |  |

| Method | Description |
|---|---|
| `SetCopper(copper)` | Sets and renders the amount. |
| `GetCopper()` | Returns the amount. |

```lua
local W = Auctionite.Module.Widgets
local money = W:Create("MoneyDisplay", UIParent, { copper = 123456, point = { "CENTER" } })
money:SetCopper(987654321)
print(money:GetCopper())
```

#### `Button`

Blizzard panel button.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string` | `""` |  |
| `width` | `number` | 120 |  |
| `height` | `number` | 24 |  |

| Event | Arguments | Fired when |
|---|---|---|
| `Click` | `mouseButton: string` | left or right mouse button released |

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("Button", UIParent, { text = "Go", point = { "CENTER" } })
button:On("Click", function(self, mouseButton) print("clicked", mouseButton) end)
```

#### `CheckButton`

Check box with a label.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string` | `""` | Label text (`widget.Text`). |
| `checked` | `boolean` | `false` | Initial state. |

| Method | Description |
|---|---|
| `SetChecked(checked) / GetChecked()` | Blizzard `CheckButton` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `checked: boolean` | the user clicks it |

```lua
local W = Auctionite.Module.Widgets
local check = W:Create("CheckButton", UIParent, { text = "Only mine", point = { "CENTER" } })
check:On("Changed", function(self, checked) print(checked) end)
check:SetChecked(true)
print(check:GetChecked())
```

#### `ItemButton`

Blizzard `ItemButton` (native frame type) with an item tooltip on hover.

> **WARN:** `SetItem`, `Reset`, `SetItemButtonCount` and the other `ItemButtonMixin` methods are Blizzard's and keep their names; only `SetItemKey` is Auctionite's. `SetItemKey` does nothing visible until the item data is cached.

| Option | Type | Default | Description |
|---|---|---|---|
| `size` | `number?` | 37 | Width and height. |

| Method | Description |
|---|---|
| `SetItemKey(itemKey, count?)` | Resets the button and shows the icon, quality border and count for an auction `ItemKey` (via `AH:GetItemKeyInfo`). Errors when `AuctioniteAuctions` is not loaded, because `Auctionite.Module.AH` is resolved at call time. |
| `SetItem(itemIDOrLink)` | Blizzard `ItemButtonMixin`: shows an item by id or link. |
| `Reset()` | Blizzard `ItemButtonMixin`: clears the button. |

| Event | Arguments | Fired when |
|---|---|---|
| `Click` | `mouseButton: string` | clicked |

```lua
local W = Auctionite.Module.Widgets
local button = W:Create("ItemButton", UIParent, { point = { "CENTER" } })
button:SetItem(6948)
button:SetItemKey(Auctionite.Module.AH:MakeItemKey(6948), 5)
button:On("Click", function(self, mouseButton) print(mouseButton) end)
button:Reset()
```

#### `EditBox`

Single-line input.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string?` | - | Initial text. |
| `numeric` | `boolean` | `false` | Digits only. |
| `maxLetters` | `number?` | - |  |
| `width` | `number` | 150 |  |
| `height` | `number` | 22 |  |

| Method | Description |
|---|---|
| `GetText() / SetText(text)` | Blizzard `EditBox` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `text: string, userInput: boolean` | text changes |
| `Enter` | `text: string` | Enter is pressed |

```lua
local W = Auctionite.Module.Widgets
local edit = W:Create("EditBox", UIParent, { text = "abc", point = { "CENTER" } })
edit:On("Changed", function(self, text, userInput) print(text, userInput) end)
edit:On("Enter", function(self, text) print("enter", text) end)
edit:SetText("xyz")
print(edit:GetText())
```

#### `SearchBox`

Search input with a clear button and placeholder; debounced.

> **WARN:** Auctionite uses `HookScript` on the box so the template's own scripts (clear button, placeholder) keep working; never replace its scripts with `SetScript`.

| Option | Type | Default | Description |
|---|---|---|---|
| `placeholder` | `string?` | `SEARCH` | Placeholder text (`widget.Instructions`). |
| `delay` | `number` | 0.35 | Seconds of typing pause before `Search` fires; `0` = Enter only. |
| `width` | `number` | 200 |  |
| `height` | `number` | 22 |  |

| Method | Description |
|---|---|
| `Search()` | Fires `Search` now with the current text. |
| `GetText() / SetText(text)` | Blizzard `EditBox` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Search` | `text: string` | Enter is pressed, typing pauses, or the box is cleared with the X button |

```lua
local W = Auctionite.Module.Widgets
local search = W:Create("SearchBox", UIParent, { placeholder = "Item name", point = { "CENTER" } })
search:On("Search", function(self, text) print("search", text) end)
search:SetText("linen")
search:Search()
```

#### `MoneyInput`

Gold, silver and copper boxes.

| Option | Type | Default | Description |
|---|---|---|---|
| `copper` | `number?` | - | Initial amount. |

| Method | Description |
|---|---|
| `SetCopper(copper)` | Sets the amount. |
| `GetCopper()` | Returns the total in copper. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `copper: number` | a value changes |

```lua
local W = Auctionite.Module.Widgets
local money = W:Create("MoneyInput", UIParent, { copper = 123456, point = { "CENTER" } })
money:On("Changed", function(self, copper) print(copper) end)
money:SetCopper(5000)
print(money:GetCopper())
```

#### `Dropdown`

Blizzard dropdown button with radio options.

| Option | Type | Default | Description |
|---|---|---|---|
| `options` | `(string\|{text: string, value: any})[]?` | `{}` | Plain strings use the string as text and value. |
| `value` | `any?` | - | Initial selection (no event). |
| `placeholder` | `string` | `""` | Text shown when nothing is selected. |
| `width` | `number` | 160 |  |

| Method | Description |
|---|---|
| `SetOptions(list)` | Replaces the options. |
| `SetValue(value, silent?)` | Selects a value; `silent` skips the event. |
| `GetValue()` | Current value. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `value: any, option: table?` | a value is selected (by the user or `SetValue`) |

```lua
local A = Auctionite
local W = Auctionite.Module.Widgets
local dropdown = W:Create("Dropdown", UIParent, {
    options = { { text = "Price", value = "price" }, "Name" },
    placeholder = "Sort by",
    point = { "CENTER" },
})
dropdown:On("Changed", function(self, value, option) print(value, option and option.text) end)
dropdown:SetOptions({ "A", "B" })
dropdown:SetValue("B")
print(dropdown:GetValue())
```

#### `Slider`

Horizontal slider with low/high labels and a value title.

| Option | Type | Default | Description |
|---|---|---|---|
| `min` | `number` | 0 |  |
| `max` | `number` | 100 |  |
| `step` | `number` | 1 |  |
| `value` | `number` | `min` |  |
| `text` | `string?` | - | Title prefix. |
| `format` | `fun(value: number): string` | 2-decimal rounding | Title value formatter. |
| `width` | `number` | 180 |  |

| Method | Description |
|---|---|
| `GetValue() / SetValue(value)` | Blizzard `Slider` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `value: number` | the value changes |

```lua
local W = Auctionite.Module.Widgets
local slider = W:Create("Slider", UIParent, { min = 1, max = 20, value = 5, text = "Qty", point = { "CENTER" } })
slider:On("Changed", function(self, value) print(value) end)
slider:SetValue(10)
print(slider:GetValue())
```

#### `Window`

Draggable, ESC-closable top-level window, hidden until shown.

| Option | Type | Default | Description |
|---|---|---|---|
| `name` | `string?` | - | Global frame name; required for ESC to close it. |
| `title` | `string?` | - | Title text. |
| `width` | `number` | 400 |  |
| `height` | `number` | 300 |  |
| `shown` | `boolean` | `false` | Show on creation. |

| Method | Description |
|---|---|
| `SetTitle(text)` | Sets the title. |
| `window.Content` | `Frame` inside the inset; parent your widgets to it |
| `window.TitleText / window.CloseButton` | Blizzard parent keys from `BasicFrameTemplate` |

```lua
local W = Auctionite.Module.Widgets
local window = W:Create("Window", UIParent, { name = "MyAuctioniteWindow", title = "Hello", point = { "CENTER" } })
window:SetTitle("Hello again")
W:Create("Label", window.Content, { text = "content", point = { "TOPLEFT" } })
window:Show()
```

#### `TabGroup`

Row of Blizzard tabs; optionally shows and hides a content frame per tab.

| Option | Type | Default | Description |
|---|---|---|---|
| `tabs` | `{ key: string?, text: string, content: Frame? }[]?` | - | `key` defaults to `text`. |
| `selected` | `string?` | first tab | Initially selected key. |
| `width` | `number` | 300 |  |
| `height` | `number` | 32 |  |

| Method | Description |
|---|---|
| `SetTabs(tabs)` | Replaces the tabs. |
| `SelectTab(key, silent?)` | Selects a tab; `silent` skips the event. |
| `GetSelected()` | Selected key. |

| Event | Arguments | Fired when |
|---|---|---|
| `Selected` | `key: string` | a tab is selected by the user or `SelectTab` |

```lua
local A = Auctionite
local W = Auctionite.Module.Widgets
local Frame = Auctionite.Module.Frame
local pageA, pageB = CreateFrame("Frame", nil, UIParent), CreateFrame("Frame", nil, UIParent)
local tabs = W:Create("TabGroup", UIParent, {
    tabs = { { key = "a", text = "A", content = pageA }, { key = "b", text = "B", content = pageB } },
    point = { "CENTER" },
})
tabs:On("Selected", function(self, key) print(key) end)
tabs:SelectTab("b")
print(tabs:GetSelected())
tabs:SetTabs({ { text = "Only" } })
```

#### `ScrollFrame`

Blizzard scroll frame with a scroll child. For long lists of rows use `ScrollTable` or `TreeGroup` instead.

> **WARN:** The template creates its own scroll bar next to the frame; leave room for it.

| Option | Type | Default | Description |
|---|---|---|---|
| `width` | `number` | 300 |  |
| `height` | `number` | 200 |  |
| `contentHeight` | `number` | 1 | Initial scroll child height. |

| Method | Description |
|---|---|
| `scrollFrame.content` | `Frame` scroll child; its width follows the frame |
| `SetContentHeight(height)` | Sets the scroll child height. |

```lua
local W = Auctionite.Module.Widgets
local scroll = W:Create("ScrollFrame", UIParent, { width = 200, height = 150, point = { "CENTER" } })
scroll:SetContentHeight(600)
W:Create("Label", scroll.content, { text = "long content", point = { "TOPLEFT" } })
```

#### `Stack`

Vertical or horizontal layout container.

> **WARN:** Call `Layout()` yourself after changing a child's size.

| Option | Type | Default | Description |
|---|---|---|---|
| `direction` | `"vertical"\|"horizontal"` | `"vertical"` |  |
| `spacing` | `number` | 4 |  |
| `padding` | `number` | 0 |  |
| `width` | `number` | 200 |  |
| `height` | `number` | 200 |  |

| Method | Description |
|---|---|
| `Add(widget, itemOpts)` | Parents and lays out a child. `itemOpts`: `{ size: number?, grow: number?, stretch: boolean? }`; fixed `size` (default: the widget's current size) or `grow` weight for leftover space; `stretch` (default `true`) fills the cross axis. |
| `Clear()` | Hides and removes all children. |
| `Layout()` | Re-runs the layout (also runs on resize). |

```lua
local W = Auctionite.Module.Widgets
local stack = W:Create("Stack", UIParent, { direction = "vertical", spacing = 6, width = 200, height = 120, point = { "CENTER" } })
stack:Add(W:Create("Button", stack, { text = "Fixed" }), { size = 24 })
stack:Add(W:Create("Panel", stack, {}), { grow = 1 })
stack:Layout()
stack:Clear()
```

#### `ScrollTable`

Virtualized, sortable, column-based table.

> **WARN:** Sorting is stable and `nil` values always sort last. Rows are used as list elements by reference, so mutate and call `Refresh`. Column width comes from the scroll box; before the first layout it falls back to the table width minus the scroll-bar gutter.

| Option | Type | Default | Description |
|---|---|---|---|
| `columns` | `Column[]?` | - | See the column table below. |
| `data` | `table[]?` | - | Row tables. |
| `rowHeight` | `number` | 22 |  |
| `headerHeight` | `number` | 22 |  |
| `showHeader` | `boolean` | `true` |  |
| `selectable` | `boolean` | `true` | Left click selects a row. |
| `sortable` | `boolean` | `true` | Header clicks sort. |
| `manualSort` | `boolean` | `false` | Only emit `SortChanged`; you sort the data. |
| `emptyText` | `string?` | - | Shown when there are no rows. |
| `width` | `number` | 400 |  |
| `height` | `number` | 300 |  |

| Method | Description |
|---|---|
| `SetColumns(columns)` | Sets the columns and re-renders. |
| `SetData(rows, retainScroll?)` | Sets the rows. |
| `GetData()` | Rows as given. |
| `Refresh(retainScroll?)` | Re-sorts and re-renders. |
| `SetSort(id, ascending?)` | Sorts by a column id. |
| `GetSelected()` | Selected row table. |
| `SetSelected(row, silent?)` | Selects a row. |
| `ClearSelection()` | Clears the selection. |
| `SetRowTooltip(fn)` | `fn(tooltip, row)` fills `GameTooltip` on hover. |
| `ScrollToTop()` | Scrolls to the first row. |
| `ScrollToRow(row)` | Scrolls a row into view. |
| `GetColumn(id)` | Column by id. |
| `Layout()` | Recomputes column widths (runs on resize). |

| Event | Arguments | Fired when |
|---|---|---|
| `RowClick` | `row: table, mouseButton: string, rowFrame: Button` | a row is clicked |
| `RowDoubleClick` | `row, mouseButton, rowFrame` | a row is double clicked |
| `RowEnter` | `row, rowFrame` | mouse enters a row |
| `RowLeave` | `row, rowFrame` | mouse leaves a row |
| `SelectionChanged` | `row: table?` | the selection changes |
| `SortChanged` | `columnId: string, ascending: boolean` | a header is clicked |
| `ScrolledToEnd` | `-` | scrolled to 97% or more (once per `Refresh`) |

```lua
local W = Auctionite.Module.Widgets
local grid = W:Create("ScrollTable", UIParent, {
    width = 420, height = 240, point = { "CENTER" }, emptyText = "No rows",
    columns = {
        { key = "name", title = "Item", type = "item", flex = 2 },
        { key = "qty", title = "Qty", width = 60, align = "RIGHT" },
        { key = "price", title = "Price", type = "money", width = 140 },
    },
    data = { { name = "Linen Cloth", icon = 132889, quality = 1, qty = 20, price = 1200 } },
})
grid:On("RowClick", function(self, row, mouseButton, rowFrame) print(row.name) end)
grid:On("RowDoubleClick", function(self, row) print("double", row.name) end)
grid:On("RowEnter", function(self, row) end)
grid:On("RowLeave", function(self, row) end)
grid:On("SelectionChanged", function(self, row) print(row and row.name) end)
grid:On("SortChanged", function(self, id, ascending) print(id, ascending) end)
grid:On("ScrolledToEnd", function(self) print("end") end)
grid:SetRowTooltip(function(tooltip, row) tooltip:AddLine(row.name) end)
grid:SetColumns(grid.columns)
grid:SetData({ { name = "Mageroyal", icon = 134400, quality = 1, qty = 5, price = 300 } }, true)
grid:SetSort("price", false)
grid:SetSelected(grid:GetData()[1])
print(grid:GetSelected().name, grid:GetColumn("price").title)
grid:ClearSelection()
grid:Refresh(true)
grid:Layout()
grid:ScrollToTop()
grid:ScrollToRow(grid:GetData()[1])
```

##### ScrollTable column fields

| Field | Type | Description |
|---|---|---|
| `key` | `string?` | Row field to show and sort by. |
| `getter` | `fun(row): any` | Alternative to `key`. |
| `id` | `string?` | Column id for `SetSort` / `SortChanged`; defaults to `key`, then `"columnN"`. |
| `title` | `string?` | Header text. |
| `width` | `number?` | Fixed pixel width. |
| `flex` | `number?` | Share of leftover width when `width` is absent (default 1). |
| `minWidth` | `number?` | Minimum width for flex columns (default 30). |
| `align` | `"LEFT"|"CENTER"|"RIGHT"` | Text alignment (default `"RIGHT"` for `money`, else `"LEFT"`). |
| `type` | `"text"|"money"|"icon"|"item"` | `money` formats copper; `icon` shows `row[key]` as a texture; `item` shows `row[iconKey]` and the name colored by `row[qualityKey]`. |
| `iconKey`, `qualityKey` | `string?` | Row fields for `item` columns (defaults `"icon"`, `"quality"`). |
| `format` | `fun(value, row): string` | Text formatter for `text` and `item` columns. |
| `render` | `fun(cell, value, row)` | Full control: `cell` is a frame with `Text` and `Icon`. Replaces the type logic. |
| `font` | `string?` | Font object for the cell text. |
| `sortable` | `boolean?` | `false` disables sorting this column. |
| `sortValue` | `fun(row): any` | Value used for sorting instead of the shown one. |
| `defaultDescending` | `boolean?` | First header click sorts descending. |

##### ScrollTable internal methods

Used by the widget itself; call them only when extending it.

| Method | Purpose |
|---|---|
| `ApplySort()` | Builds `displayData` from `data` according to `sortId` / `sortAscending` (no-op with `manualSort`). |
| `UpdateHeaders()` | Shows and flips the sort arrow on the sorted column header. |
| `OnHeaderClick(column)` | Header click handler: toggles or sets the sort and fires `SortChanged`. |
| `LayoutRow(row)` | Anchors a row's cells to the computed column slots. |
| `InitRow(row, data)` | List initializer: wires scripts once, fills cells, applies layout and selection. |
| `UpdateRowSelection(row)` | Shows or hides the selection highlight on a row. |

```lua
local grid = W:Create("ScrollTable", UIParent, { columns = { { key = "name", title = "Name" } }, data = { { name = "a" } } })
grid.sortId, grid.sortAscending = "name", false
grid:ApplySort()
grid:UpdateHeaders()
grid:OnHeaderClick(grid:GetColumn("name"))
grid.list.ScrollBox:ForEachFrame(function(row, data)
    grid:InitRow(row, data)
    grid:LayoutRow(row)
    grid:UpdateRowSelection(row)
end)
```

#### `TreeGroup`

Collapsible tree (virtualized).

> **WARN:** Only expanded branches are flattened into the list, but every node is indexed by `key`, so `Select` works on collapsed branches. A missing `key` falls back to `text`, then a path-based key.

| Option | Type | Default | Description |
|---|---|---|---|
| `nodes` | `TreeNode[]?` | - | Root nodes. |
| `rowHeight` | `number` | 20 |  |
| `indent` | `number` | 14 | Pixels per depth level. |
| `toggleOnClick` | `boolean` | `true` | Clicking a parent toggles it. |
| `width` | `number` | 200 |  |
| `height` | `number` | 300 |  |

| Method | Description |
|---|---|
| `SetNodes(nodes)` | Replaces the tree and indexes every node by key. |
| `GetNode(key)` | Node by key. |
| `GetSelected()` | Selected node. |
| `Select(key, silent?)` | Selects a node and expands its ancestors. |
| `Expand(key) / Collapse(key) / Toggle(key)` | Change one node. |
| `SetExpanded(key, expanded)` | Set one node. |
| `ExpandAll() / CollapseAll()` | Change every node. |
| `Refresh(retainScroll?)` | Re-flattens and renders. |

| Event | Arguments | Fired when |
|---|---|---|
| `Selected` | `node: TreeNode` | a node is selected |
| `Toggled` | `node: TreeNode` | a node is expanded or collapsed |

```lua
local W = Auctionite.Module.Widgets
local tree = W:Create("TreeGroup", UIParent, {
    width = 200, height = 220, point = { "CENTER" },
    nodes = { { key = "a", text = "Parent", children = { { key = "b", text = "Child" } } } },
})
tree:On("Selected", function(self, node) print(node.key) end)
tree:On("Toggled", function(self, node) print(node.key, node.expanded) end)
tree:SetNodes({ { key = "x", text = "X", children = { { key = "y", text = "Y" } } } })
tree:Select("y")
tree:Collapse("x"); tree:Expand("x"); tree:Toggle("x"); tree:SetExpanded("x", true)
tree:CollapseAll(); tree:ExpandAll()
print(tree:GetNode("x").text, tree:GetSelected().key)
tree:Refresh(true)
```

##### TreeGroup internal methods

| Method | Purpose |
|---|---|
| `Index(list, parentNode)` | Assigns missing keys and fills `nodesByKey` and `parents` recursively. |
| `Flatten(list, depth)` | Appends the visible (expanded) nodes to `flat` as `{ node, depth }`. |
| `UpdateRowSelection(row)` | Shows or hides the selection highlight on a row. |
| `InitRow(row, entry)` | List initializer: wires the click script once, positions toggle, icon and label. |

```lua
local tree = W:Create("TreeGroup", UIParent, { nodes = { { key = "a", text = "A", children = { { key = "b", text = "B" } } } } })
wipe(tree.nodesByKey); wipe(tree.parents)
tree:Index(tree.nodes)
wipe(tree.flat)
tree:Flatten(tree.nodes, 0)
tree.list.ScrollBox:ForEachFrame(function(row, entry)
    tree:InitRow(row, entry)
    tree:UpdateRowSelection(row)
end)
```

`TreeNode`: `{ key: string?, text: string?, icon: string|number?, data: any?, expanded: boolean?, children: TreeNode[]? }`. `AH:GetCategoryTree()` returns nodes of this shape.

## 7. Auctionite.Module.Frame

Defined in `AuctioniteAuctions/Modules/Frame.lua`. Toggleable (`/nite disable Frame`), enabled by default, no dependencies. It attaches `AuctioniteFrame` to Blizzard's `AuctionHouseFrame`, hides Blizzard's tab content and shows one container per tab.

Saved settings (`Frame.config` = `AuctioniteCFG.Frame`, defaults): `HideBlizzardContent = true`, `Layout = { Left = 4, Right = 4, Top = 29, Bottom = 27 }`.

Command (only while enabled): `/nite layout [<left|right|top|bottom> <pixels>]` prints or changes the insets.

### 7.1 Fields

#### `Frame.tabKeys` : `string[]`

`{ "buy", "sell", "auctions" }`. The index equals the Blizzard tab index.

```lua
local Frame = Auctionite.Module.Frame
print(Frame.tabKeys[2])  --> sell
```

#### `Frame.tabs` : `table<string, Frame>`

Tab containers by key (the XML children `BuyTab`, `SellTab`, `AuctionsTab` of `AuctioniteFrame`). Filled in `OnInitialize`.

```lua
local Frame = Auctionite.Module.Frame
print(Frame.tabs.buy:GetName())
```

#### `Frame.frame` : `Frame`

`AuctioniteFrame`.

```lua
local Frame = Auctionite.Module.Frame
print(Frame.frame == AuctioniteFrame)
```

#### `Frame.blizzard` : `Frame?`

`AuctionHouseFrame` once attached, else `nil`.

```lua
local Frame = Auctionite.Module.Frame
print(Frame.blizzard ~= nil)
```

#### `Frame.activeTab` : `string?`

Key of the tab shown now.

```lua
local Frame = Auctionite.Module.Frame
print(Frame.activeTab)
```

#### `Frame.hooked` : `boolean?`

`true` after `InstallHooks` ran (hooks are installed once).

```lua
local Frame = Auctionite.Module.Frame
print(Frame.hooked)
```

### 7.2 Methods

#### `Frame:OnInitialize()`

Lifecycle hook: binds `Frame.frame` and `Frame.tabs` and registers the callbacks that call `TryAttach` (`ADDON_LOADED` for `Blizzard_AuctionHouseUI`, `AUCTION_HOUSE_SHOW`).

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
-- Called by the core (Core.lua).
Frame:OnInitialize()
```

#### `Frame:OnEnable()`

Lifecycle hook: tries to attach (the Auction House UI may already be loaded).

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:OnEnable()
```

#### `Frame:OnDisable()`

Lifecycle hook: hides `AuctioniteFrame` and restores Blizzard's content.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:OnDisable()
```

#### `Frame:GetFrame()`

Returns `AuctioniteFrame`.

**Returns:** `Frame`

```lua
local Frame = Auctionite.Module.Frame
print(Frame:GetFrame():GetName())
```

#### `Frame:GetBlizzardFrame()`

Returns `AuctionHouseFrame`, or `nil` before it exists.

**Returns:** `Frame?`

```lua
local Frame = Auctionite.Module.Frame
print(Frame:GetBlizzardFrame())
```

#### `Frame:GetTab(key)`

Returns a tab container.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `Frame?`

```lua
local Frame = Auctionite.Module.Frame
local container = Frame:GetTab("buy")
```

#### `Frame:GetActiveTab()`

Returns the shown tab's key and container.

**Returns:** `string?, Frame?`

```lua
local Frame = Auctionite.Module.Frame
local key, container = Frame:GetActiveTab()
```

#### `Frame:TryAttach()`

Attaches to `AuctionHouseFrame` when the module is enabled, the frame exists and nothing is attached yet: re-parents `AuctioniteFrame`, anchors it, installs hooks and refreshes.

> **WARN:** `Blizzard_AuctionHouseUI` is load-on-demand, so the frame does not exist before the first Auction House visit. Safe to call any time.

**Returns:** `nil`

**Fires:** `Attached(frame, blizzardFrame)`

```lua
local Frame = Auctionite.Module.Frame
Frame:TryAttach()
```

#### `Frame:Layout()`

Anchors `AuctioniteFrame` inside `AuctionHouseFrame` using `Frame.config.Layout`.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:Layout()
```

#### `Frame:SetLayout(side, pixels)`

Changes one inset and re-anchors.

| Parameter | Type | Description |
|---|---|---|
| `side` | `"Left"\|"Right"\|"Top"\|"Bottom"` | Inset to change (a key of `config.Layout`). |
| `pixels` | `number` | Inset in pixels. |

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:SetLayout("Top", 30)
```

#### `Frame:InstallHooks()`

Installs, once: a post-hook on `AuctionHouseFrame:SetDisplayMode`, an `OnShow` hook on the frame, and an `OnShow` hook on every content frame named in `AuctionHouseFrameDisplayMode`.

> **WARN:** `SetDisplayMode` returns early when the mode did not change, but post-hooks still run, so `Refresh` runs on every call. Only `hooksecurefunc` and `HookScript` are used; never replace Blizzard methods.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:InstallHooks()
```

#### `Frame:IsHidingBlizzard()`

True when the module is enabled, attached, and `config.HideBlizzardContent` is set.

**Returns:** `boolean`

```lua
local Frame = Auctionite.Module.Frame
print(Frame:IsHidingBlizzard())
```

#### `Frame:HideBlizzardContent()`

Hides every content frame of every display mode (`AuctionHouseFrameDisplayMode`).

> **WARN:** `BuyDialog` and the popups are not content frames and are never hidden.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:HideBlizzardContent()
```

#### `Frame:RestoreBlizzard()`

Shows the frames of Blizzard's current display mode again.

> **WARN:** Calling `SetDisplayMode` with the current mode would do nothing, so the frames are shown directly.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:RestoreBlizzard()
```

#### `Frame:ResolveTab()`

Key of the tab Blizzard has selected (`PanelTemplates_GetSelectedTab`, default Buy).

> **WARN:** `ItemBuy` and `CommoditiesBuy` are not in Blizzard's `tabsForDisplayMode`, but the Buy tab stays selected for them, so the selected tab index is the reliable source.

**Returns:** `string`

```lua
local Frame = Auctionite.Module.Frame
print(Frame:ResolveTab())
```

#### `Frame:ActivateTab(key)`

Shows one container and hides the others.

> **WARN:** This only switches Auctionite's containers. To change Blizzard's tab use `SelectTab`.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `nil`

**Fires:** `TabHidden(key, container)`, `TabShown(key, container, previousKey)`

```lua
local Frame = Auctionite.Module.Frame
Frame:ActivateTab("sell")
```

#### `Frame:SelectTab(key)`

Clicks Blizzard's tab button; the `SetDisplayMode` hook then switches the container.

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:SelectTab("auctions")
```

#### `Frame:Refresh()`

Re-syncs with Blizzard: shows `AuctioniteFrame`, hides Blizzard content (if enabled in settings) and activates the matching container. No-op unless enabled and attached.

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:Refresh()
```

#### `Frame:OnTabInit(key, builder)`

Runs `builder(container, Frame)` for a tab container, at most once per container and builder.

> **WARN:** Containers exist from XML load, so builders run immediately, even before the Auction House UI loads. Use the `Attached` callback for anything that needs Blizzard data (for example categories).

| Parameter | Type | Description |
|---|---|---|
| `key` | `"buy"\|"sell"\|"auctions"` | Tab key. |
| `builder` | `fun(container: Frame, frame: table)` | Builds your UI. |

**Returns:** `nil`

```lua
local Frame = Auctionite.Module.Frame
Frame:OnTabInit("buy", function(container)
    local W = Auctionite.Module.Widgets
    W:Create("Label", container, { text = "Buy tab", point = { "TOPLEFT", 8, -8 } })
end)
```

## 8. Auctionite.Module.Tabs

Defined in `AuctioniteAuctions/Modules/Frame.lua`. Toggleable, depends on `Frame`. This is where you build your own UI: the three builder functions are empty on purpose. On enable, `Tabs:OnEnable()` hands each builder to `Frame:OnTabInit`, so each runs once per container.

#### `Tabs.Buy(container, frame)`

Builder for the buy tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `container` | `Frame` | The tab container (`AuctioniteFrameBuyTab`, ...). |
| `frame` | `table` | The `Frame` module. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Tabs
function Tabs.Buy(container, frame)
    Auctionite.Module.Widgets:Create("SearchBox", container, { width = 260, point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs.Sell(container, frame)`

Builder for the sell tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `container` | `Frame` | The tab container (`AuctioniteFrameBuyTab`, ...). |
| `frame` | `table` | The `Frame` module. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Tabs
function Tabs.Sell(container, frame)
    Auctionite.Module.Widgets:Create("Label", container, { text = "Sell", point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs.Auctions(container, frame)`

Builder for the auctions tab. Empty by default.

| Parameter | Type | Description |
|---|---|---|
| `container` | `Frame` | The tab container (`AuctioniteFrameBuyTab`, ...). |
| `frame` | `table` | The `Frame` module. |

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Tabs
function Tabs.Auctions(container, frame)
    Auctionite.Module.Widgets:Create("Label", container, { text = "Auctions", point = { "TOPLEFT", 8, -8 } })
end
```

#### `Tabs:OnEnable()`

Lifecycle hook: registers the three builders with `Frame:OnTabInit`.

> **WARN:** Builders are tracked by function identity: replacing `Tabs.Buy` after the tab was built and then re-enabling the module builds a second UI on top of the first.

**Returns:** `nil`

```lua
local Tabs = Auctionite.Module.Tabs
Tabs:OnEnable()
```

## 9. Auctionite.Module.Debug and Auctionite.Module.Gallery

`Debug` is defined in `AuctioniteAuctions/Modules/Frame.lua` (it exists only while `AuctioniteAuctions` is loaded); `Gallery` is defined at the end of `Modules/Widgets.lua` in the core. Both are self-contained and toggleable.

### 9.1 Debug

Depends on `Frame`; **disabled by default**. Enabling it tints the three tab containers (blue buy, green sell, orange auctions) so you can see their bounds. Command (while enabled): `/nite state` prints the active tab, Blizzard's selected tab and whether the Auction House is open.

#### `Debug:SetTint(shown)`

Shows or hides the tint on every container.

| Parameter | Type | Description |
|---|---|---|
| `shown` | `boolean` | Tint on or off. |

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Debug
Debug:SetTint(true)
```

#### `Debug:OnEnable()`

Lifecycle hook: `SetTint(true)`.

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Debug
Debug:OnEnable()
```

#### `Debug:OnDisable()`

Lifecycle hook: `SetTint(false)`.

**Returns:** `nil`

```lua
local Debug = Auctionite.Module.Debug
Debug:OnDisable()
```

### 9.2 Gallery

Depends on `Widgets` only; enabled by default. A standalone window showing every widget with sample data, useful to check that each widget works on your client and as copy-paste reference. Command (while enabled): `/nite gallery`.

> **WARN:** The category tree and the time-left column use `AH` only when `AuctioniteAuctions` is loaded; otherwise the tree shows a placeholder node and the column shows the raw number.

#### `Gallery.window` : `Frame?`

The gallery window once built.

```lua
local Gallery = Auctionite.Module.Gallery
print(Gallery.window)
```

#### `Gallery.tree` : `Frame?`

The gallery's `TreeGroup` (refreshed on `Attached` so real categories appear once `AuctioniteAuctions` is loaded and attached).

```lua
local Gallery = Auctionite.Module.Gallery
print(Gallery.tree)
```

#### `Gallery:Build()`

Creates the gallery window (hidden).

**Returns:** `Frame`: the window.

```lua
local Gallery = Auctionite.Module.Gallery
local window = Gallery:Build()
window:Show()
```

#### `Gallery:Toggle()`

Builds the window on first use, then toggles it.

**Returns:** `nil`

```lua
local Gallery = Auctionite.Module.Gallery
Gallery:Toggle()
```

#### `Gallery:OnInitialize()`

Lifecycle hook: registers the `Attached` callback that fills the tree with real categories (when `Auctionite.Module.AH` exists).

**Returns:** `nil`

```lua
local Gallery = Auctionite.Module.Gallery
Gallery:OnInitialize()
```

#### `Gallery:OnDisable()`

Lifecycle hook: hides the window.

**Returns:** `nil`

```lua
local Gallery = Auctionite.Module.Gallery
Gallery:OnDisable()
```


## 10. Auctionite.Module.Config

Defined in `AuctioniteConfig/Config.lua` (load-on-demand). The core loads it when Blizzard's Settings window opens, when the Auctionite Settings page or `AuctioniteMainWindow` is shown, and on `/nite config`. Not toggleable.

| Member | Description |
|---|---|
| `Config.Panel` | The panel (`AuctioniteConfigPanelTemplate`) filling `Auctionite.SettingsCanvas`. |
| `Config.EnumOptions` | `table<group, table<keyPath, enumName>>`: options shown and set by enum key name. The core's `LogLevel` and `ModuleLoadPolicy` are registered. |
| `Config:RegisterEnumOption(group, keyPath, enumName)` | Lets `/nite config` accept enum key names for an option. |
| `Config:CreatePanel()` | Builds the panel (show login message, log level, module load policy, reset). |
| `Config:Refresh()` | Syncs the panel with `Config.Auctionite`. |
| `Config:Open()` | `Auctionite:OpenConfig()`. |

`/nite config` (registered when the addon loads; before that the core's bootstrap loads it and forwards the command):

| Command | Action |
|---|---|
| `/nite config` | Open the Settings window. |
| `/nite config list` | List config groups (`Auctionite` and each module). |
| `/nite config <group>` | Print every option of a group (nested keys as `Layout.Top`). |
| `/nite config <group> <key>` | Print one option. |
| `/nite config <group> <key> <value>` | Set an existing option. Booleans accept `true/false/on/off/1/0`; enum options accept key names. Setting `Enabled` of a toggleable module enables or disables it. Fires `ConfigChanged`. |
| `/nite config reset [group]` | Reset a group (default `Auctionite`). |

```lua
local Config = Auctionite.Module.Config
Config:RegisterEnumOption("Charts", "Style", "ChartStyle")
```

## 11. Auctionite.Module.Charts

Defined in `AuctioniteCharts/Charts.lua` and `Braille.lua` (load-on-demand). Saved settings: `AuctioniteCFG.Charts.FontSize` (default `12`). A braille chart widget that fills its parent container.

| Member | Description |
|---|---|
| `Charts:Create(parent, style?)` | Creates a chart from `AuctioniteChartTemplate` filling `parent`. |
| `Charts:Attach(frame)` | Applies `ChartMixin` to a template instance (called by the template's `OnLoad`). |
| `Charts.ChartMixin` | Methods of every chart (below). |
| `Charts.Braille` | The braille canvas library (below). |
| `Charts.FontPath` | Path of the bundled braille font. |
| `Charts.Palette` | Default series colours (`"RRGGBB"`). |

| Chart method | Description |
|---|---|
| `SetSeries(index, values, color?)` | Sets a series; lower indexes draw first. `values.n` allows `nil` gaps. `color`: `"RRGGBB"`, `"AARRGGBB"`, a `ColorMixin`, `{ r, g, b }` or `{ r =, g =, b = }`. |
| `SetData(values, color?)` | Replaces all series with one. |
| `RemoveSeries(index)`, `ClearSeries()` | Remove data. |
| `SetStyle(style)` | `Enums.ChartStyle`; asserts on invalid values. |
| `SetRange(min?, max?)` | Fix the value range; `nil` bounds come from the data (bar charts start at 0). |
| `GetRange()` | The range in use. |
| `SetFontSize(size)` | Larger font, fewer cells. |
| `GetGridSize()` | `cols, rows, pixelWidth, pixelHeight`. |
| `Layout()`, `Draw()`, `MeasureCell()`, `ApplyFont()`, `Init()` | Internal; `Layout` runs on `OnSizeChanged` and `OnShow`. |

```lua
local Charts = Auctionite.Module.Charts
local chart = Charts:Create(container, Auctionite.Enums.ChartStyle.Line)
chart:SetSeries(1, { 10, 12, 9, 15 })
chart:SetSeries(2, { 11, 11, 11, 11 }, "FFCC33")
```

```xml
<Frame parentKey="Chart" inherits="AuctioniteChartTemplate"/>
```

**Braille** (`Charts.Braille`, plain Lua): `Braille.Encode(mask)`, `Braille.Glyphs[0..255]`, `Braille.Blank`, `Braille.Full`, `Braille.NewCanvas(cols, rows)`. Canvas methods: `Resize(cols, rows)`, `Clear()`, `SetDot(x, y, color?)`, `Line(x0, y0, x1, y1, color?)`, `VLine(x, y0, y1, color?)`, `Render(colorize)`, `ScaleX(i, n)`, `ScaleY(value, min, max)`, `PlotLine`, `PlotPoints`, `PlotBars` (all `(values, n, min, max, color)`). Fields `Cols`, `Rows`, `Width` (= cols x 2), `Height` (= rows x 4), `Bits`, `Owner`.

```lua
local Braille = Auctionite.Module.Charts.Braille
local canvas = Braille.NewCanvas(20, 5)
canvas:PlotLine({ 1, 3, 2, 5, 4 }, 5, 1, 5)
print(canvas:Render(false))
```

## 12. Auctionite.Module.Sync

Defined in `AuctioniteSync/Protocol.lua` and `Sync.lua`; not load-on-demand, so it loads at login when enabled in the addon list. Toggleable (`/nite sync on|off`, `/nite disable Sync`). Protocol and behaviour: [DESIGN.md](DESIGN.md#10-auctionitesync).

Saved settings (`AuctioniteCFG.Sync`): `Guild = true`, `Group = true`, `AnnounceInterval = 900`, `MaxSessions = 3`, `MaxQueue = 2000`, plus `Enabled`.

| Member | Description |
|---|---|
| `Sync:Announce()` | Queues a Hello on GUILD and PARTY/RAID as configured; returns whether anything was queued. |
| `Sync:ScheduleAnnounce(delay)` | Announces after `delay` seconds; repeated calls merge. |
| `Sync:PrintStatus()` | `/nite sync`. |
| `Sync:GetIndex()` | Checksum index of this realm's scan data. |
| `Sync:CanSend()` | `false` in combat, in an instance, or during chat messaging lockdown. |
| `Sync.Stats` | `{ Sent, Received, Merged }`. |
| `Sync.Sessions`, `Sync.Control`, `Sync.Data`, `Sync.Pending` | Internal state. |
| `OnHello`, `OnLeaves`, `OnRequest`, `OnData`, `Pump`, `Enqueue`, `EnqueueData`, `OpenSession`, `HasSession`, `ActiveSessions`, `NextMessage` | Internal. |

| Command | Action |
|---|---|
| `/nite sync` | Status. |
| `/nite sync now` | Announce now. |
| `/nite sync on` / `off` | Enable or disable the module. |

```lua
local Sync = Auctionite.Module.Sync
if Sync and Sync.isEnabled then Sync:Announce() end
```

The protocol library (`Protocol.lua`) is private to the addon (`ns.Protocol`): `Hash`, `LeafOf`, `EntryHash`, `ToBase36`, `FromBase36`, `IsValidKey`, `BuildIndex`, `EncodeHello`, `EncodeLeaves`, `EncodeRequest`, `EncodeData`, `Decode`, `Diff`.

## 13. Enums

Enums are defined at the top of the file that uses them and appended to `Auctionite.Enums` with `Auctionite:AddEnums` when that file loads, so an addon module's enums exist only while it is loaded.

| Enum | Values | Defined in |
|---|---|---|
| `LogLevel` | `Debug` 1, `Info` 2, `Warning` 3, `Error` 4, `None` 5 | `Auctionite/Core.lua` |
| `ModuleState` | `Missing` 0, `Disabled` 1, `Loaded` 2, `Unloaded` 3, `LoadOnDemand` 4, `Loading` 5, `Failed` 6 | `Auctionite/Core.lua` |
| `ModuleLoadPolicy` | `Manual` 0, `OnLogin` 1, `OnAuctionHouseShow` 2 | `Auctionite/Core.lua` |
| `AuctionDuration` | `Short` 1, `Medium` 2, `Long` 3 (also `AH.Duration`) | `AuctioniteAuctions/Modules/AuctionHouse.lua` |
| `ChartStyle` | `Line` 0, `Scatter` 1, `Bar` 2 | `AuctioniteCharts/Charts.lua` |
| `SyncMessage` | `Hello` 1, `Leaves` 2, `Request` 3, `Data` 4 | `AuctioniteSync/Protocol.lua` |
| `SyncSendResult` | `Sent` 0, `Throttled` 1, `Failed` 2 | `AuctioniteSync/Sync.lua` |

`ModuleState`: `Unloaded` means enabled but not loaded (failed dependency or pending `/reload`); `LoadOnDemand` means enabled and loadable now; `Loading` and `Failed` are only set by the core.

```lua
local Enums = Auctionite.Enums
print(Enums.LogLevel.Warning, Auctionite:GetEnumKey(Enums.ModuleState, 4))  --> 3  LoadOnDemand
```

## 14. SavedVariables

Both are declared in `Auctionite.toc` (`## SavedVariables: AuctioniteDB, AuctioniteCFG`), so they are available at login even though `AuctioniteConfig` is load-on-demand. Each has a positive integer `version` (currently `1`); `Auctionite.Migrations` holds upgrade steps.

**`AuctioniteDB`** (scan data):

| Key | Type | Meaning |
|---|---|---|
| `version` | `number` | Schema version, `1`. |
| `ScanData` | `table<realmKey, table<itemKey, { Time: number, Price: number, Quantity: number }>>` | Observations; `Time` from `GetServerTime()`, `Price` in copper. |

**`AuctioniteCFG`** (configuration, one group per module):

| Key | Type | Meaning |
|---|---|---|
| `version` | `number` | Schema version, `1`. |
| `Auctionite` | `{ ShowLoginMessage, LogLevel, ModuleLoadPolicy, MainWindow = { Point, X, Y } }` | Core settings. |
| `Gallery` | `{ Enabled }` | Toggle state. |
| `Frame` | `{ HideBlizzardContent, Layout = { Left, Right, Top, Bottom }, Enabled }` | After `AuctioniteAuctions` loaded once. |
| `Tabs`, `Debug` | `{ Enabled }` | Toggle state. |
| `Charts` | `{ FontSize }` | |
| `Sync` | `{ Guild, Group, AnnounceInterval, MaxSessions, MaxQueue, Enabled }` | |
| `Widgets`, `AH`, `Config` | `{}` | Always-on modules without settings. |

```lua
print(AuctioniteDB.version, AuctioniteCFG.version, AuctioniteCFG.Frame.Layout.Top)
```

> **WARN:** Saved variables are written to disk only on logout, `/reload` or a normal exit.

## 15. XML templates

All templates are `virtual="true"`. Wrappers inherit a Blizzard template (listed in [API_BLIZZARD.md](API_BLIZZARD.md#6-xml-templates-and-frame-types)); the rest are Auctionite's own. Parent keys are the contract the Lua relies on.

| Template | File | Frame type | Inherits | Parent keys / notes |
|---|---|---|---|---|
| `AuctioniteButtonTemplate` | `Auctionite/Frames/Templates.xml` | `Button` | `UIPanelButtonTemplate` | - |
| `AuctioniteCheckButtonTemplate` | same | `CheckButton` | `UICheckButtonTemplate` | `Text` |
| `AuctioniteEditBoxTemplate` | same | `EditBox` | `InputBoxTemplate` | `autoFocus="false"` |
| `AuctioniteSearchBoxTemplate` | same | `EditBox` | `SearchBoxTemplate` | `Instructions` |
| `AuctioniteDropdownTemplate` | same | `DropdownButton` | `WowStyle1DropdownTemplate` | - |
| `AuctioniteSliderTemplate` | same | `Slider` | `OptionsSliderTemplate` | `Low`, `High`, `Text` |
| `AuctioniteMoneyInputTemplate` | same | `Frame` | `MoneyInputFrameTemplate` | needs a frame name |
| `AuctioniteTabButtonTemplate` | same | `Button` | `PanelTabButtonTemplate` | `Text` |
| `AuctioniteScrollFrameTemplate` | same | `ScrollFrame` | `ScrollFrameTemplate` | `ScrollBar` |
| `AuctioniteItemButtonTemplate` | same | `ItemButton` | - (native type) | 37x37; needs a frame name |
| `AuctioniteWindowTemplate` | same | `Frame` | `BasicFrameTemplateWithInset` | `Content`, `TitleText`, `CloseButton`; hidden, movable, `DIALOG` strata. Used by `AuctioniteMainWindow` and the gallery. |
| `AuctionitePanelBaseTemplate` | same | `Frame` | - | `Title` (hidden), `Content` |
| `AuctionitePanelTemplate` | same | `Frame` | `InsetFrameTemplate`, `AuctionitePanelBaseTemplate` | |
| `AuctioniteFlatPanelTemplate` | same | `Frame` | `AuctionitePanelBaseTemplate` | `Background` |
| `AuctioniteLabelTemplate` | same | `Frame` | - | `Text` |
| `AuctioniteMoneyDisplayTemplate` | same | `Frame` | - | `Text` |
| `AuctioniteDividerTemplate` | same | `Frame` | - | `Line`; 100x1 |
| `AuctioniteStatusBarTemplate` | same | `StatusBar` | - | `Background`, `Text`; 200x16 |
| `AuctioniteRowTemplate` | same | `Button` | - | `SelectedTexture` (hidden), `HoverTexture` |
| `AuctioniteTreeRowTemplate` | same | `Button` | `AuctioniteRowTemplate` | adds `ToggleTexture`, `Icon`, `Label` |
| `AuctioniteTableCellTemplate` | same | `Frame` | - | `Icon`, `Text` |
| `AuctioniteColumnHeaderTemplate` | same | `Button` | - | `Label`, `Arrow`, `Underline`, `HoverTexture` |
| `AuctioniteTabContainerTemplate` | `AuctioniteAuctions/Frames/AuctioniteFrame.xml` | `Frame` | - | `DebugBackground`; hidden |
| `AuctioniteConfigPanelTemplate` | `AuctioniteConfig/Frames/ConfigPanel.xml` | `Frame` | - | `Title`, `Version`, `ShowLoginMessage` (`UICheckButtonTemplate`), `LogLevelLabel`, `LogLevelDropdown`, `LoadPolicyLabel`, `LoadPolicyDropdown` (`WowStyle1DropdownTemplate`), `ResetButton` (`UIPanelButtonTemplate`) |
| `AuctioniteChartTemplate` | `AuctioniteCharts/Frames/Chart.xml` | `Frame` | - | `setAllPoints`; `Text`, `Measure` (alpha 0); `OnLoad` calls `Auctionite.Module.Charts:Attach(self)` |

`AuctioniteAuctions/Frames/AuctioniteFrame.xml` also defines the frame `AuctioniteFrame` (parent `UIParent`, hidden) with the children `$parentBuyTab` (`BuyTab`), `$parentSellTab` (`SellTab`) and `$parentAuctionsTab` (`AuctionsTab`). The parent keys must match `CONTAINER_KEYS` in `AuctioniteAuctions/Modules/Frame.lua`.
