# API_AUCTIONITE

Reference for every Auctionite global, table, function, method and field. Blizzard APIs are in [API_BLIZZARD.md](API_BLIZZARD.md); design decisions in [DESIGN.md](DESIGN.md); planned work in [TODO.md](TODO.md).

## Terms

These three words are used strictly throughout the documentation and the code:

| Term | Meaning | Examples |
|---|---|---|
| **core** | The `Auctionite` addon. It creates the `Auctionite` global, loads modules, and runs the `/auctionite` command (alias `/nite`). It also holds the API wrappers and `Util` that more than one module uses, and the Auctionite settings (Settings page and `/nite config`). | `Auctionite/Core.lua`, `Auctionite/Config.lua` |
| **module** | An addon named `Auctionite<Name>` that the core loads if it is installed. It registers itself at `Auctionite.Module[Name]` and appends its commands to `/auctionite`. | AuctioniteFrame, AuctioniteAuctions, AuctioniteCharts, AuctioniteSync |
| **component** | A piece inside a module, at `Auctionite.Module[Name][Component]`, with optional dependencies, toggle, settings and lifecycle. | `Auctionite.Module.Auctions.AH`, `Auctionite.Module.Frame.Widgets` |

## Conventions

- **Types** are Lua types. `T?` means the value may be `nil`; `T[]` is an array of `T`; `table<K, V>` is a map. Blizzard structure types (`ItemKey`, ...) are in [API_BLIZZARD.md](API_BLIZZARD.md#3-c_auctionhouse).
- **Calling style:** the core and components use a colon (`AH:Browse()`); stateless helpers use a dot (`Auctionite.Util.FormatMoney()`, `Auctionite.SafeCall()`).
- **`nite`:** code that uses the `Auctionite` global often aliases it locally with `local nite = Auctionite`. Examples do the same.
- **Examples** are complete and minimal. Components of load-on-demand modules exist only once their module has loaded; load one with `/nite load <Name>`.
- **Saved variable keys** are PascalCase; each saved variable's `version` field is lowercase.

## 1. Globals

Besides the `Auctionite` table, the slash command and the saved variables, Auctionite's globals are frame names: **every frame Auctionite creates is named**, except the overlay that is hooked onto Blizzard's `AuctionHouseFrame` (and its tab containers and their panels).

| Global | Type | Defined in | Purpose |
|---|---|---|---|
| `Auctionite` | `table` | `Auctionite/Core.lua` | The core's table; modules register under `Auctionite.Module`. |
| `SLASH_AUCTIONITE1`, `SLASH_AUCTIONITE2`, `SlashCmdList.AUCTIONITE` | `string`, `function` | `Auctionite/Core.lua` | `/auctionite` and its alias `/nite`. |
| `AuctioniteCFG` | `table` | saved variable of the core | Configuration, grouped by module and component. |
| `AuctioniteDB` | `table?` | saved variable of AuctioniteAuctions | Scan data; exists once AuctioniteAuctions has loaded. |
| `AuctioniteEventFrame` | `Frame` | `Auctionite/Core.lua` | The core's event frame. |
| `AuctioniteSettingsPage` | `Frame` | `Auctionite/Config.lua` | The Settings page (children `$parentShowLoginMessage`, `$parentLogLevelDropdown`, ...). |
| `AuctioniteWindow`, `AuctioniteGallery` | `Frame` | `AuctioniteFrame/Window.lua`, `AuctioniteFrame/Gallery.lua` | The Auctionite window and the widget gallery, created on first use; Escape closes them. |
| `Auctionite<Prefix><n>` | `Frame` | `Auctionite.Util.NextFrameName` | Every other frame: widgets (`AuctioniteButton3`, `AuctioniteScrollTable7`, ...) and charts (`AuctioniteChart2`); template children get `$parent` names such as `AuctioniteWindowContent`. |

`StaticPopupDialogs.AUCTIONITE_CONFIRM` (used by `Widgets:Confirm`) is an entry in Blizzard's table, not a new global. Virtual XML template names (`Auctionite*Template`) live in the client's template registry, not in `_G`.

```lua
local nite = Auctionite
print(nite.Version, AuctioniteCFG.version, AuctioniteDB and AuctioniteDB.version)
```

## 2. Core (`Auctionite`)

Defined in `Auctionite/Core.lua`. The core is not a module: it has no entry in `Auctionite.Module`.

### 2.1 Fields

| Field | Type | Meaning |
|---|---|---|
| `Name` | `string` | `"Auctionite"`. |
| `Version` | `string` | The `## Version` toc field, or `"dev"`. |
| `ModulePrefix` | `string` | `"Auctionite"`: name prefix of every module. |
| `ModuleField` | `string` | `"X-Auctionite-Module"`: toc field; a module declares it with value `1`. |
| `LoadOnField` | `string` | `"X-Auctionite-LoadOn"`: toc field with a module's load triggers. |
| `CommandField` | `string` | `"X-Auctionite-Commands"`: toc field with the commands a load-on-demand module provides. |
| `MessageField` | `string` | `"X-Auctionite-Messages"`: toc field with the messages a module sends. |
| `Messages` | `table<string, string>` | Every declared message name and the module that declares it (`"Auctionite"` for the core's own). |
| `Enums` | `table<string, table>` | Every loaded enum ([Enums](#9-enums)). |
| `API` | `table` | Blizzard API wrappers ([2.2](#22-functions)). |
| `Util` | `table` | Shared helpers ([2.3](#23-util)). |
| `Module` | `table<string, Module>` | Registered modules by name (`Frame`, `Auctions`, ...). |
| `ComponentOrder` | `Component[]` | Every component, in dependency order after initialization. |
| `Available` | `table<string, ModuleInfo>` | Installed modules found by `ScanModules`, loaded or not ([2.5](#25-loading-modules)). |
| `Config` | `table?` | `AuctioniteCFG`; `Config.Auctionite` holds the core's settings, `Config[Module][Component]` a component's. |
| `Defaults` | `table` | Core settings defaults: `ShowLoginMessage = true`, `LogLevel = Info`, `ModuleLoadPolicy = OnAuctionHouseShow`. |
| `Migrations` | `table<number, function>` | `AuctioniteCFG` upgrade steps by from-version (empty in version 1). |
| `State` | `table` | Runtime state shared between modules, never saved ([State](#state)). `State.Auctionite.LoggedIn` is `true` from `PLAYER_LOGIN`. |

```lua
local nite = Auctionite
print(nite.Config.Auctionite.LogLevel)
for name, module in pairs(nite.Module) do print(name, module.addon) end
```

### 2.2 Functions

#### API wrappers (`Auctionite.API`)

One codebase runs on every client, so Blizzard functions that differ between clients and are used by more than one module are resolved once in the core. Module-specific wrappers live in their component (for example the chat wrappers in `Sync.Exchange`, the Auction House wrappers in `Auctions.AH`).

| Wrapper | Resolves to | Notes |
|---|---|---|
| `API.GetAddOnMetadata`, `API.GetNumAddOns`, `API.GetAddOnInfo`, `API.IsAddOnLoadOnDemand`, `API.LoadAddOn` | `C_AddOns.*`, else the legacy globals | |
| `API.IsAddOnLoaded(name)` | `IsAddOnLoaded` | Returns a single boolean (first return value). |
| `API.DoesAddOnExist(name)` | `C_AddOns.DoesAddOnExist`, else `GetAddOnInfo(name) ~= nil` | |
| `API.IsAddOnDisabled(name)` | `GetAddOnEnableState` | Handles the `(name, character)` vs `(character, name)` argument order. |
| `API.GetAutoCompleteRealms` | `C_AutoComplete.GetAutoCompleteRealms`, else the global | May be `nil`. |
| `API.GetItemQualityColor` | `C_Item.GetItemQualityColor`, else the global | |

```lua
local API = Auctionite.API
print(API.IsAddOnLoaded("AuctioniteAuctions"), API.IsAddOnDisabled("AuctioniteSync"))
```

#### Enums

| Function | Description |
|---|---|
| `Auctionite:AddEnums(enums)` | Appends `enums` (`table<string, table>`) to `Auctionite.Enums`; asserts if a name is taken by a different table. Called at the top of every file that defines enums. |
| `Auctionite:GetEnumKey(enum, value)` | The key whose value is `value`, or `nil`. |
| `Auctionite:IsEnumValue(enum, value)` | `true` if `value` belongs to `enum`. |

```lua
local nite = Auctionite
print(nite:GetEnumKey(nite.Enums.LogLevel, 3))  --> Warning
```

#### Logging

| Function | Description |
|---|---|
| `Auctionite.SafeCall(fn, ...)` | Calls `fn(...)` in `pcall`; reports errors through `geterrorhandler()`. Returns `true` when `fn` did not error. |
| `Auctionite:Print(...)` | Chat output with the `Auctionite:` prefix. |
| `Auctionite:Log(level, ...)` | Prints `[Level] ...` when `level` (`Enums.LogLevel`) is at least `Config.Auctionite.LogLevel`. |
| `Auctionite:Debug(...)`, `:Warn(...)`, `:Error(...)` | `Log` at `Debug`, `Warning`, `Error`. |

```lua
Auctionite:Warn("price looks wrong:", 12345)
```

#### Saved variables and configuration

| Function | Description |
|---|---|
| `Auctionite:InitSavedVariable(globalName, version, defaults?, migrations?)` | Creates the saved variable if needed, checks its `version` (a positive integer), runs `migrations[from]` steps up to `version`, merges `defaults`, and returns it. A newer version on disk is left untouched with a warning. Used by the core for `AuctioniteCFG` and by AuctioniteAuctions for `AuctioniteDB`. |
| `Auctionite:InitializeConfig()` | Initializes `AuctioniteCFG` and the core group `AuctioniteCFG.Auctionite`. Idempotent. |
| `Auctionite:GetConfig()` | `AuctioniteCFG.Auctionite` (the core's settings). |
| `Auctionite:ResetConfig(moduleName?, componentName?)` | Resets the core settings (no arguments), every component of a module, or one component. Tables are wiped in place; components keep `Enabled`. Calls each reset component's `ApplyConfig`, then sends `ConfigReset`. Returns `false` for an unknown name. |

```lua
local nite = Auctionite
nite:GetConfig().ShowLoginMessage = false
nite:ResetConfig("Auctions", "AuctionFrame")
```

> **WARN:** Never replace a config table with a new one; components hold references to theirs.

#### State

`Auctionite.State` holds runtime state that more than one module reads. It is never saved and is rebuilt every session; settings belong in `AuctioniteCFG`, private bookkeeping stays on the component. It has the same shape as `AuctioniteCFG`: `State.Auctionite` for the core, `State[Module]` per module (`module.state`) and `State[Module][Component]` per component (`component.state`). Keys are PascalCase.

| Function | Description |
|---|---|
| `Auctionite:GetState(path)` | Value at a dotted path such as `"Auctions.AH.IsOpen"`, or `nil`. |
| `Auctionite:SetState(path, value)` | Sets the value (creating intermediate tables) and sends `StateChanged (path, value, old)`. Returns `false` without sending when the value is unchanged. |

| Path | Type | Set by |
|---|---|---|
| `Auctionite.LoggedIn` | `boolean` | core, at `PLAYER_LOGIN` |
| `Auctions.AH.IsOpen` | `boolean` | `Auctions.AH` (Auction House interaction, `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`) |
| `Auctions.AuctionFrame.Attached` | `boolean?` | `Auctions.AuctionFrame:TryAttach` |
| `Auctions.AuctionFrame.ActiveTab` | `string?` | `Auctions.AuctionFrame:ActivateTab`; `nil` while the component is disabled |

```lua
local nite = Auctionite
nite:RegisterMessage("StateChanged", function(path, value)
    if path == "Auctions.AH.IsOpen" then nite:Print("auction house", value and "open" or "closed") end
end)
print(nite:GetState("Auctions.AuctionFrame.ActiveTab"))
```

> **WARN:** Write state only through `SetState`; a direct write skips `StateChanged`. Tables are compared by reference, so replace a table to signal a change.

#### Events and messages

Two channels: events are WoW's, sent by the client; messages are Auctionite's, sent with `SendMessage` and listed in [2.4](#24-messages).

| Function | Description |
|---|---|
| `Auctionite:RegisterEvent(event, fn, owner?)` | Calls `fn` on the WoW event. Registered on the core's event frame through `pcall`; returns `false` when this client does not have the event (the handler is kept either way). |
| `Auctionite:UnregisterEvent(event, fnOrOwner)` | Removes the matching handlers. |
| `Auctionite:RegisterMessage(name, fn, owner?)` | Calls `fn` on the message. Asserts if no one declared `name`. |
| `Auctionite:UnregisterMessage(name, fnOrOwner)` | Removes the matching handlers. |
| `Auctionite:SendMessage(name, ...)` | Calls the handlers through `SafeCall`, over a snapshot of the list. Asserts if no one declared `name`. |

With `owner` a handler is called as `fn(owner, ...)`, else as `fn(...)`. Handlers get the arguments only, not the event or message name.

```lua
local nite = Auctionite
local Watcher = {}
function Watcher:OnShow() nite:Print("auction house open") end
nite:RegisterEvent("AUCTION_HOUSE_SHOW", Watcher.OnShow, Watcher)
nite:RegisterMessage("ModuleLoaded", function(name) nite:Print("module loaded:", name) end)
```

> **WARN:** A message name is declared by the core or in the sending module's `## X-Auctionite-Messages`. A listener for a message of a module that may not be installed checks `Auctionite.Available[Name]` first, as Gallery does for `Attached`.

#### Modules and components

| Function | Description |
|---|---|
| `Auctionite:RegisterModule(addon, opts?)` | Called by a module's first file: registers `Auctionite.Module[Name]` (`Name` = `addon` without the `Auctionite` prefix) and returns the [module object](#3-the-module-object). `opts.description`. Asserts on a duplicate, on an addon name without the prefix, or on an addon without `## X-Auctionite-Module: 1`. |
| `Auctionite:IsModuleAddOn(addon)` | `true` when `addon` has the name prefix and `## X-Auctionite-Module: 1`. |
| `Auctionite:IsModuleName(name)`, `Auctionite:ModuleNameOf(addon)` | Name prefix test only, and `"AuctioniteSync"` -> `"Sync"`. |
| `Auctionite:GetComponent(fullName)` | Component by `"Module.Component"`. |
| `Auctionite:FindComponent(text)` | `"Module.Component"` or a component name unique across loaded modules; returns `nil, reason` when ambiguous. |
| `Auctionite:EnableComponent(componentOrName)` | Enables after checking dependencies; saves `Enabled = true` for toggleable components; sends `ComponentEnabled`; then re-enables dependants that were waiting for it (see `DisableComponent`). Returns `ok, reason?`. |
| `Auctionite:DisableComponent(componentOrName)` | Toggleable components only. Saves `Enabled = false`, switches its dependants off first (without saving: they get `waitingForDeps` and come back when it is enabled again), calls `OnDisable`, sends `ComponentDisabled`. Returns `ok, reason?`. |
| `Auctionite:ApplyComponentConfig(component)` | Calls `component:ApplyConfig()` if the component is enabled and defines it. Used after `ResetConfig` and `/nite config` changes. |
| `Auctionite:InitializeComponents()` | Gives new components their config and calls `OnInitialize`; enables them when logged in. Idempotent; runs whenever a module loads. |
| `Auctionite:EnablePendingComponents()` | Applies each component's saved state once. Runs at `PLAYER_LOGIN` and after later initializations. A component whose dependency is off waits (`waitingForDeps`) and is enabled when the dependency is. |

```lua
local nite = Auctionite
local ok, reason = nite:DisableComponent("Frame.Gallery")
print(ok, reason)
```

#### Loading modules

| Function | Description |
|---|---|
| `Auctionite:ScanModules()` | Fills `Auctionite.Available` from the installed addons and their toc fields. |
| `Auctionite:GetAddOnState(addon)` | `Enums.ModuleState` for any addon, independent of client version. |
| `Auctionite:LoadModule(nameOrAddon)` | Loads a load-on-demand module. Returns `loaded, state`. |
| `Auctionite:ModuleLoaded(addon)` | Marks a module loaded, initializes its components, sends `ModuleLoaded`. Idempotent. |
| `Auctionite:RegisterLoadTriggers()` | Registers the event triggers found by `ScanModules`. |
| `Auctionite:LoadTriggeredModules()` | Loads modules whose trigger addon was already loaded before the core initialized. |

```lua
local nite = Auctionite
local loaded, state = nite:LoadModule("Charts")
print(loaded, nite:GetEnumKey(nite.Enums.ModuleState, state))
```

#### Commands

| Function | Description |
|---|---|
| `Auctionite:RegisterCommand(name, handler, help, owner?)` | Adds `/auctionite <name>` (and `/nite <name>`); `handler(arg)` receives the rest of the line. With a component as `owner`, the command exists only while that component is enabled. A name can be registered once; a second registration asserts. |
| `Auctionite:RunCommand(name, arg)` | Runs a command as if typed. If no loaded module has it but a load-on-demand module lists it in `X-Auctionite-Commands`, that module is loaded first. If the command's owner component is off, prints `<Component> is off (/nite enable <Component>)` instead. Returns `false` if no such command exists. |

The core's own commands: `help`, `modules`, `config` ([2.6](#26-settings-and-nite-config)), `load <Module>`, `enable`/`disable`/`toggle <Component | Module.Component>`. Each module appends its own when it loads (see the module sections).

```lua
Auctionite:RegisterCommand("hello", function(arg) Auctionite:Print("hello", arg) end, "hello <name>")
```

#### Startup (called by the core)

`Auctionite:Initialize()` (core `ADDON_LOADED`: config, module scan, load triggers, `Initialized`, already-loaded triggers) and `Auctionite:OnLogin()` (`PLAYER_LOGIN`: enable components, login message).

### 2.3 Util

Stateless helpers used by more than one module; call with a dot. Defined in `Auctionite/Core.lua` (the core). `Util.GetRealmKey()` is listed with the core functions.

#### `Auctionite.Util.CopyDefaults(target, defaults)`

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

#### `Auctionite.Util.ShallowCopy(list)`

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

#### `Auctionite.Util.SplitMoney(copper)`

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

#### `Auctionite.Util.FormatMoney(copper, plain)`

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

#### `Auctionite.Util.ParseMoney(text)`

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

#### `Auctionite.Util.QualityColor(quality)`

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

#### `Auctionite.Util.Debounce(delay, fn)`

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

`Auctionite.Util.NextFrameName(prefix)` returns a unique frame name `"Auctionite" .. prefix .. n` (one counter for every module); every frame Auctionite creates is named with it or with a fixed name, except the Auction House overlay.

`Auctionite.Util.GetRealmKey()` returns the key of the player's connected-realm group: the alphabetically first realm of `GetNormalizedRealmName()` and `API.GetAutoCompleteRealms()`, without spaces or hyphens. AuctioniteAuctions and AuctioniteSync use it to key scan data.

```lua
print(Auctionite.Util.GetRealmKey())
```

### 2.4 Messages

The core declares the first seven; AuctioniteAuctions declares the rest in its toc.

| Message | Arguments | Sent by |
|---|---|---|
| `Initialized` | - | core, after its `ADDON_LOADED` |
| `ModuleLoaded` | `name` | core, after a module's components initialized |
| `ComponentEnabled` | `fullName` | `EnableComponent` |
| `ComponentDisabled` | `fullName` | `DisableComponent` |
| `ConfigChanged` | `path, value` | core settings page and `/nite config` (`path` like `"Auctions.AuctionFrame.Layout.Top"`) |
| `ConfigReset` | `moduleName, componentName?` | `ResetConfig` |
| `StateChanged` | `path, value, old` | `SetState` |
| `ScanDataUpdated` | `realmKey, changedCount, source` | `Auctions.ScanData:NotifyUpdated` |
| `Attached` | `frame, blizzardFrame` | `Auctions.AuctionFrame:TryAttach` |
| `TabShown` | `key, container, previousKey?` | `Auctions.AuctionFrame:ActivateTab` |
| `TabHidden` | `key, container` | `Auctions.AuctionFrame:ActivateTab` |

```lua
Auctionite:RegisterMessage("ModuleLoaded", function(name) print("module loaded:", name) end)
```

### 2.5 Loading modules

Every installed addon named `Auctionite<Name>` (other than the core) with `## X-Auctionite-Module: 1` in its toc is a module. `Auctionite.Available[Name]` describes it:

| `ModuleInfo` field | Type | Meaning |
|---|---|---|
| `Name`, `AddOn`, `Title`, `Notes` | `string` | `"Sync"`, `"AuctioniteSync"`, and the addon list texts. |
| `LoadOnDemand` | `boolean` | `## LoadOnDemand: 1`. |
| `State` | `Enums.ModuleState` | Current state. |
| `LoadOn` | `{ Events: string[], AddOns: string[] }` | Load triggers. |
| `Commands` | `string[]` | From `## X-Auctionite-Commands`. |
| `Messages` | `string[]` | From `## X-Auctionite-Messages`. |
| `Loaded` | `boolean?` | Set once its components are initialized. |

Toc fields a module may declare:

```
## Dependencies: Auctionite
## LoadOnDemand: 1
## X-Auctionite-Module: 1
## X-Auctionite-LoadOn: AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI
## X-Auctionite-Commands: layout, state
## X-Auctionite-Messages: Attached, TabShown, TabHidden, ScanDataUpdated
```

The core reads these fields from every installed module at login, loaded or not, so it knows what a module offers before the module's code runs.

- **`X-Auctionite-Module`:** required, value `1`. Without it the addon is not a module, even with the name prefix. Why: the prefix alone would let a foreign `Auctionite...` addon be loaded by the load triggers.
- **`X-Auctionite-LoadOn`:** ALL_CAPS tokens are WoW events; other tokens are addon names whose `ADDON_LOADED` triggers the load one frame later (so `LoadAddOn` calls are never nested). A load-on-demand module without the field follows `Config.Auctionite.ModuleLoadPolicy` (`OnLogin` = `PLAYER_LOGIN`, `OnAuctionHouseShow` = `AUCTION_HOUSE_SHOW`, `Manual` = none). Why: the triggers stay with the module, so adding a module never touches the core.
- **`X-Auctionite-Commands`:** typing one of these commands loads the module, which then registers and runs it. Why: a command of a module that is not loaded yet still works and is listed by `help`.
- **`X-Auctionite-Messages`:** the messages the module sends. Registering or sending a name no one declared asserts; a name declared by two modules is reported and the first is kept. Why: a listener can load before the sender, or without it (Gallery listens for AuctionFrame's `Attached`), so names declared in Lua would come too late to tell a typo from a message of a module that has not loaded.
- **Modules are always loaded by default.** Load-on-demand is used where it makes sense: AuctioniteFrame, AuctioniteAuctions, AuctioniteCharts and AuctioniteSync are load-on-demand.

> **WARN:** Triggers and the policy are read when the core initializes; changes take effect after `/reload`.

> **WARN:** A module loaded from inside its triggering event misses that dispatch for event handlers its components register (`AH:OnInitialize` reads the Auction House state for this reason).

> **WARN:** A failed load is reported once and not retried automatically; `/nite load <Name>` retries it. A disabled module is not reported.

### 2.6 Settings and `/nite config`

Defined in `Auctionite/Config.lua` and `Auctionite/Frames/ConfigPanel.xml` (core).

**Settings page:** on `Initialized` the core creates the "Auctionite" page in Blizzard's Settings window (show login message, log level, module load policy, reset). Clients without the Settings API get no page; `/nite config` still works.

| Member | Description |
|---|---|
| `Auctionite:CreateSettingsPage()` | Creates the page and registers the category (once). |
| `Auctionite:RefreshSettingsPage()` | Syncs the controls with `AuctioniteCFG.Auctionite`. |
| `Auctionite:OpenSettings()` | Opens the Settings window on the page. |
| `Auctionite.SettingsPage`, `Auctionite.SettingsCategory` | The page (`AuctioniteSettingsPage`, from `AuctioniteConfigPanelTemplate`) and its category. |

**`/nite config`:** paths are dotted and case-insensitive from the root of `AuctioniteCFG`, for example `Auctionite.LogLevel` or `Auctions.AuctionFrame.Layout.Top`.

| Command | Action |
|---|---|
| `/nite config` | Open the Settings page. |
| `/nite config list` | Print every saved option. |
| `/nite config <path>` | Print an option, or every option under a group. |
| `/nite config <path> <value>` | Set an existing option. Booleans accept `true/false/on/off/1/0`; enum options accept key names. `<Module>.<Component>.Enabled` enables or disables the component; other options of a component call its `ApplyConfig`. The root `version` key is not reachable. Sends `ConfigChanged`; changing `Auctionite.ModuleLoadPolicy` prints that it takes effect after `/reload`. |
| `/nite config reset [Module[.Component]]` | Reset the core settings, a module's components or one component. |

| Member | Description |
|---|---|
| `Auctionite.EnumOptions` | `table<path, enumName>`; `Auctionite.LogLevel` and `Auctionite.ModuleLoadPolicy` are registered. |
| `Auctionite:RegisterEnumOption(path, enumName)` | Lets `/nite config` show and accept enum key names for an option. |
| `Auctionite:RunConfigCommand(arg)` | The command handler. |

```lua
local nite = Auctionite
nite:RegisterEnumOption("Charts.Chart.Style", "ChartStyle")
nite:OpenSettings()
```

## 3. The module object

Returned by `Auctionite:RegisterModule(addon, opts)` and stored at `Auctionite.Module[Name]`.

| Field / method | Type | Meaning |
|---|---|---|
| `name` | `string` | `"Auctions"`. |
| `addon` | `string` | `"AuctioniteAuctions"`. |
| `description` | `string` | Shown by `/nite modules`. |
| `Components` | `table<string, Component>` | Its components. Each is also a field of the module: `module[ComponentName]`. |
| `config` | `table` | `AuctioniteCFG[Name]`; holds one table per component. |
| `state` | `table` | `Auctionite.State[Name]`; holds one table per component. |
| `module:NewComponent(name, opts?)` | | Registers a [component](#4-the-component-object). Asserts if `name` collides with a module field or method, or if `opts` breaks a rule below. |
| `module:GetComponent(name)` | | `module.Components[name]`. |

```lua
-- First file of a module addon named AuctioniteExample:
local addonName = ...
local nite = Auctionite
local Example = nite:RegisterModule(addonName, { description = "An example module" })
```

## 4. The component object

Returned by `module:NewComponent(name, opts)`; reachable as `Auctionite.Module[Name][Component]`.

| `opts` field | Type | Meaning |
|---|---|---|
| `deps` | `string[]?` | Components that must be enabled first: `"Component"` (same module) or `"Module.Component"`. |
| `toggleable` | `boolean?` | The user can disable it. Default `false`. |
| `enabledByDefault` | `boolean?` | Initial state when toggleable. Default `true`. |
| `defaults` | `table?` | Merged into `AuctioniteCFG[Module][Component]`. |
| `description` | `string?` | Shown by `/nite modules`. |

Option rules:

- `NewComponent` asserts on an unknown `opts` key (a typo such as `togglable`), on `enabledByDefault = false` without `toggleable`, and on an `Enabled` key in `defaults` (reserved for the toggle).
- A component that is not toggleable may not depend on a toggleable one: a cascade would switch it off anyway. This needs the dependency resolved, so it is reported once and the component is skipped (`broken`), like an unknown dependency.

| Field | Type | Meaning |
|---|---|---|
| `name`, `fullName` | `string` | `"Scan"`, `"Auctions.Scan"`. |
| `module` | `table` | Its module. |
| `deps` | `string[]` | Fully qualified (`"Auctions.AH"`). |
| `toggleable`, `enabledByDefault`, `defaults`, `description` | | From `opts`. |
| `isEnabled` | `boolean` | Current state. |
| `initialized`, `enableAttempted` | `boolean?` | Lifecycle bookkeeping. |
| `waitingForDeps` | `boolean?` | Off because a dependency is off; comes back with it. |
| `broken` | `string?` | Why the component is skipped (unknown or circular dependency, or always on with a toggleable dependency); `nil` when fine. |
| `config` | `table` | `AuctioniteCFG[Module][Component]`; toggleable components also store `Enabled` here. |
| `state` | `table` | `Auctionite.State[Module][Component]`; write with `Auctionite:SetState`. |
| `events`, `messages`, `timers` | `table` | Event handlers, message handlers and timers registered with the methods below; cleared on disable. |
| `frames` | `table` | Frames given to `OwnFrame`; the value is `true` while the core keeps the frame hidden. |
| `hooks` | `table` | Current handlers of `Hook` and `HookScript`, per target. |

| Method | Description |
|---|---|
| `component:RegisterEvent(event, fn)` | Like `Auctionite:RegisterEvent` with the component as owner: `fn(component, ...)`. Returns whether this client has the event. |
| `component:UnregisterEvent(event)` | Removes the component's handlers for `event`. |
| `component:RegisterMessage(name, fn)` | Like `Auctionite:RegisterMessage` with the component as owner: `fn(component, ...)`. |
| `component:UnregisterMessage(name)` | Removes the component's handlers for `name`. |
| `component:After(seconds, fn)` | Calls `fn(component)` once after `seconds`. Returns a handle with `:Cancel()`. |
| `component:NewTicker(seconds, fn, iterations?)` | Calls `fn(component)` every `seconds`, `iterations` times or until cancelled. Returns a handle with `:Cancel()`. |

These work only while the component is enabled, so call them from `OnEnable` or later; called earlier they assert. On disable the core removes every handler and cancels every timer registered with them, after `OnDisable`. `OnEnable` registers them again on the next enable.

| Method | Description |
|---|---|
| `component:OwnFrame(frame)` | Hands `frame` to the core and returns it. On disable the core hides it if shown; on enable, before `OnEnable`, it shows again the frames it hid. A frame owned while the component is off is hidden at once and left to the component to show. |
| `component:Hook(object, method, fn)` | `hooksecurefunc(object, method, ...)`; the handler runs as `fn(component, ...)` only while the component is enabled. |
| `component:HookScript(frame, script, fn)` | `frame:HookScript(script, ...)`, with the same rules as `Hook`. |

WoW cannot delete a frame or remove a hook before `/reload`; these make off mean hidden and inactive. Call them at any time. `Hook` and `HookScript` install one real hook per component and target; a later call for the same target replaces the handler, so calling them from `OnEnable` does not stack hooks.

| Optional method | Called |
|---|---|
| `component:OnInitialize()` | once, when its module has loaded |
| `component:OnEnable()` | when enabled; never before `PLAYER_LOGIN` |
| `component:OnDisable()` | when disabled |
| `component:ApplyConfig()` | after its settings were reset or changed with `/nite config`, while enabled (for components that cache settings; AuctionFrame re-anchors, Sync.Exchange restarts its announce timer) |

```lua
local nite = Auctionite
local Example = nite.Module.Example
local Greeter = Example:NewComponent("Greeter", {
    deps = { "Auctions.AH" },
    toggleable = true,
    defaults = { Greeting = "hello" },
})

function Greeter:OnEnable()
    self:RegisterEvent("AUCTION_HOUSE_SHOW", self.OnShow)
    self:NewTicker(60, function() nite:Debug("still enabled") end)
    self.frame = self.frame or self:OwnFrame(CreateFrame("Frame", "AuctioniteGreeter", UIParent))
    self:HookScript(GameTooltip, "OnHide", function() nite:Debug("tooltip hidden") end)
end

function Greeter:OnShow()
    nite:Print(self.config.Greeting)
end

nite:RegisterCommand("greet", function() Greeter:OnShow() end, "print the greeting", Greeter)
```

> **WARN:** `Enabled` is reserved in a toggleable component's config. `RegisterEvent`, `UnregisterEvent`, `RegisterMessage`, `UnregisterMessage`, `After`, `NewTicker`, `OwnFrame`, `Hook` and `HookScript` are component methods; a component must not define its own functions with these names.

> **WARN:** `component:UnregisterEvent(event)`, `component:UnregisterMessage(name)` and the cleanup on disable also remove handlers registered with `Auctionite:RegisterEvent(event, fn, component)` or `Auctionite:RegisterMessage(name, fn, component)`, because they match by owner.

> **WARN:** A component may depend on a component of another module only if that module is loaded first (list it in `## Dependencies`). A component with an unknown or circular dependency, or an always-on component with a toggleable dependency, is reported once and skipped (`broken`); the rest of its module still initializes, and it recovers if the dependency appears later.

## 5. Module AuctioniteFrame (`Auctionite.Module.Frame`)

Load-on-demand. `## Dependencies: Auctionite`; `## X-Auctionite-Commands: show, gallery`. Loaded by its dependants (AuctioniteAuctions), by the load policy, or by `/nite show` and `/nite gallery`. Files (one per component): `Frames/Templates.xml`, `Widgets.lua`, `Gallery.lua`, `Window.lua`.

| Component | Toggleable | Command |
|---|---|---|
| `Widgets` | no | - |
| `Gallery` | yes (on) | `/nite gallery` |
| `Window` | no | `/nite show` |

## 5.1 Component Widgets (`Auctionite.Module.Frame.Widgets`)

Widget toolkit. Defined in `AuctioniteFrame/Widgets.lua`; no dependencies; not toggleable. Structure (frames, textures, font strings) is declared in `AuctioniteFrame/Frames/Templates.xml`; the Lua only adds behaviour. None of these widgets are used by the three tab containers; they are for you to assemble.

### 5.1.1 Component functions and fields

#### `Widgets.registry` : `table<string, function>`

Constructor per widget name.

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.registry.Button ~= nil)
```

#### `Widgets.order` : `string[]`

Widget names in registration order.

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.order[1])
```

#### `Widgets.Mixin` : `table`

Methods mixed into every widget: `On`, `Emit`, `SetHoverTooltip`, `SetEnabledState` (see [6.2](#512-methods-every-widget-has)).

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.Mixin.On ~= nil)
```

#### `Widgets:NextName(prefix)`

Returns a unique frame name `"Auctionite" .. prefix .. n` from `Auctionite.Util.NextFrameName` (one counter shared by all modules). Every widget frame, and every frame a widget creates internally (scroll box, scroll bar, table header, cells), is named with it.

> **WARN:** Blizzard templates with `$parent`-named children (and their variants on older clients) need a named parent; naming every frame also makes `/fstack` and `/dump` useful. Rows of `ScrollTable` and `TreeGroup` are created by Blizzard's ScrollBox pool and are not named by Auctionite.

| Parameter | Type | Description |
|---|---|---|
| `prefix` | `string` | Name part. |

**Returns:** `string`

```lua
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Hi", point = { "CENTER" } })
```

#### `Widgets:List()`

Names of all registered widgets.

**Returns:** `string[]`

```lua
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
W:Confirm("Buy 20 for 5g?", function() print("bought") end, function() print("cancelled") end)
```

### 5.1.2 Methods every widget has

Mixed in by `Widgets.Finish`.

#### `widget:On(event, handler)`

Adds a handler for a widget event. Handlers are called as `handler(widget, ...)`.

| Parameter | Type | Description |
|---|---|---|
| `event` | `string` | Event name (see each widget). |
| `handler` | `fun(widget: Frame, ...)` | Handler. |

**Returns:** `Frame`: the widget, for chaining.

```lua
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Off", point = { "CENTER" } })
button:SetEnabledState(false)
```

### 5.1.3 Common options

Every widget accepts these (some widgets size themselves and ignore `width` / `height`; noted per widget).

| Option | Type | Description |
|---|---|---|
| `width`, `height` | `number?` | Frame size. |
| `point` | `table?` | Arguments for `SetPoint`, for example `{ "TOPLEFT", parent, "TOPLEFT", 10, -10 }`. |
| `tooltip` | `string|table?` | `"text"` or `{ "title", "text" }` for `SetHoverTooltip`. |
| `on` | `table<string, function>?` | Event handlers by event name. |
| `onXxx` | `function?` | Shorthand for `on = { Xxx = fn }` (`onClick`, `onChanged`, ...). |

### 5.1.4 Widgets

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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
| `SetItemKey(itemKey, count?)` | Resets the button and shows the icon, quality border and count for an auction `ItemKey` (via `AH:GetItemKeyInfo`). Errors when `AuctioniteAuctions` is not loaded, because `Auctionite.Module.Auctions.AH` is resolved at call time. |
| `SetItem(itemIDOrLink)` | Blizzard `ItemButtonMixin`: shows an item by id or link. |
| `Reset()` | Blizzard `ItemButtonMixin`: clears the button. |

| Event | Arguments | Fired when |
|---|---|---|
| `Click` | `mouseButton: string` | clicked |

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("ItemButton", UIParent, { point = { "CENTER" } })
button:SetItem(6948)
button:SetItemKey(Auctionite.Module.Auctions.AH:MakeItemKey(6948), 5)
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
local slider = W:Create("Slider", UIParent, { min = 1, max = 20, value = 5, text = "Qty", point = { "CENTER" } })
slider:On("Changed", function(self, value) print(value) end)
slider:SetValue(10)
print(slider:GetValue())
```

#### `Window`

Draggable top-level window, hidden until shown. Always named and added to `UISpecialFrames`, so Escape closes it.

| Option | Type | Default | Description |
|---|---|---|---|
| `name` | `string?` | `NextName("Window")` | Frame name. Auctionite's own windows use `AuctioniteWindow` and `AuctioniteGallery`. |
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
local W = Auctionite.Module.Frame.Widgets
local window = W:Create("Window", UIParent, { title = "Hello", point = { "CENTER" } })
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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
local W = Auctionite.Module.Frame.Widgets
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

## 5.2 Component Gallery (`Auctionite.Module.Frame.Gallery`)

Defined in `AuctioniteFrame/Gallery.lua`.

Depends on `Widgets` only; enabled by default. A standalone window showing every widget with sample data, useful to check that each widget works on your client and as copy-paste reference. Command (while enabled): `/nite gallery`.

> **WARN:** The category tree and the time-left column use `AH` only when `AuctioniteAuctions` is loaded; otherwise the tree shows a placeholder node and the column shows the raw number.

#### `Gallery.window` : `Frame?`

The gallery window (`AuctioniteGallery`) once built.

```lua
local Gallery = Auctionite.Module.Frame.Gallery
print(Gallery.window)
```

#### `Gallery.tree` : `Frame?`

The gallery's `TreeGroup` (refreshed on `Attached` so real categories appear once `AuctioniteAuctions` is loaded and attached).

```lua
local Gallery = Auctionite.Module.Frame.Gallery
print(Gallery.tree)
```

#### `Gallery:Build()`

Creates the gallery window (hidden).

**Returns:** `Frame`: the window.

```lua
local Gallery = Auctionite.Module.Frame.Gallery
local window = Gallery:Build()
window:Show()
```

#### `Gallery:Toggle()`

Builds the window on first use and hands it to the core with `OwnFrame`, then toggles it. Turning Gallery off hides the window; turning it on shows it again if it was open.

**Returns:** `nil`

```lua
local Gallery = Auctionite.Module.Frame.Gallery
Gallery:Toggle()
```

#### `Gallery:OnEnable()`

Lifecycle hook: when AuctioniteAuctions is installed (`Auctionite.Available.Auctions`), registers the `Attached` message that fills the tree with real categories. The core removes it on disable.

**Returns:** `nil`

## 5.3 Component Window (`Auctionite.Module.Frame.Window`)

Defined in `AuctioniteFrame/Window.lua`. Depends on `Widgets`. The Auctionite window: a `Widgets` `Window` named `AuctioniteWindow` (Escape closes it), created on first use; its position is saved in `AuctioniteCFG.Frame.Window` (`Point`, `X`, `Y`; defaults `"CENTER"`, `0`, `0`). Command: `/nite show`.

| Member | Description |
|---|---|
| `Window:Get()` | Creates (once) and returns the window frame. |
| `Window:Toggle()` | Shows or hides it. |
| `Window.frame` | The frame, once created. |

```lua
local Window = Auctionite.Module.Frame.Window
Window:Get().Content:SetAlpha(0.9)
Window:Toggle()
```

## 6. Module AuctioniteAuctions (`Auctionite.Module.Auctions`)

Load-on-demand. `## Dependencies: Auctionite, AuctioniteFrame`; `## SavedVariables: AuctioniteDB`; `## X-Auctionite-LoadOn: AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI`; `## X-Auctionite-Commands: layout, state`; `## X-Auctionite-Messages: Attached, TabShown, TabHidden, ScanDataUpdated`. Files (one per component): `Frames/AuctionFrame.xml`, `AH.lua`, `AuctionFrame.lua`, `Tabs.lua`, `Debug.lua`, `ScanData.lua`; Scan and Stats will add `Scan.lua` and `Stats.lua`.

| Component | Toggleable | Depends on | Command |
|---|---|---|---|
| `AH` | no | - | - |
| `AuctionFrame` | yes (on) | - | `/nite layout` |
| `Tabs` | yes (on) | `AuctionFrame` | - |
| `Debug` | yes (**off**) | `AuctionFrame` | `/nite state` |
| `ScanData` | no | - | - |

## 6.1 Component AH (`Auctionite.Module.Auctions.AH`)

Auction House wrappers. Defined in `AuctioniteAuctions/AH.lua`; no dependencies; not toggleable; exists once the AuctioniteAuctions module has loaded. `AH.Backend` (`Enums.AuctionHouseBackend`) is `Modern` when the client has `C_AuctionHouse` and `Legacy` otherwise (Classic Era and TBC Anniversary); on `Legacy` every wrapper errors until the legacy backend exists (see [TODO.md](TODO.md)). `AH:IsSupported()` returns whether the backend is `Modern`. Every wrapper forwards to the `C_AuctionHouse` function named in its entry; argument and return types of those functions are in [API_BLIZZARD.md](API_BLIZZARD.md#3-c_auctionhouse). Wrappers that need the Auction House to be open fail on the Blizzard side when it is not.

### 6.1.1 Structure types used by AH

| Type | Shape |
|---|---|
| `BrowseOptions` | `{ text: string?, minLevel: number?, maxLevel: number?, filters: number[]?, categories: AuctionHouseItemClassFilter[]?, sorts: AuctionHouseSortType[]? }`. `filters` are `AH.Filter` values. |
| `SearchOptions` | `{ sorts: AuctionHouseSortType[]?, separateOwnerItems: boolean?, minLevel: number?, maxLevel: number? }` |
| `AuctionHouseSortType` | `{ sortOrder: number, reverseSort: boolean }`; build with `AH:MakeSort` |
| `SellableItem` | `{ bag: number, slot: number, location: ItemLocation, itemID: number, link: string, icon: number, count: number, quality: number, name: string, status: number, valid: boolean }` |
| `CategoryNode` | `{ key: string, text: string, data: AuctionCategory, children: CategoryNode[]? }` (`data` is Blizzard's category object, see [API_BLIZZARD.md](API_BLIZZARD.md#25-related-globals)) |

### 6.1.2 Constants and fields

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

#### State `Auctions.AH.IsOpen` : `boolean`

Tracks `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`; initialized from `C_PlayerInteractionManager.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Auctioneer)` when that API exists. Read it with `AH:IsOpen()` or `AH.state.IsOpen`.

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH.state.IsOpen, Auctionite:GetState("Auctions.AH.IsOpen"))
```

### 6.1.3 State

#### `AH:OnInitialize()`

Component lifecycle hook: sets the `Auctions.AH.IsOpen` state from the client's current interaction state, then registers the `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED` event handlers that maintain it.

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

### 6.1.4 Item keys

#### `AH.ItemKeyToString(itemKey)`

Builds `"itemID:itemLevel:itemSuffix:battlePetSpeciesID"`, handy as a cache key. Stateless: call with a dot.

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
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

Item key of an item in your bags.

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

| Parameter | Type | Description |
|---|---|---|
| `itemKey` | `ItemKey` | Blizzard item key. |

**Returns:** `string`

```lua
local AH = Auctionite.Module.Auctions.AH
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
local AH = Auctionite.Module.Auctions.AH
print(AH:IsCommodity(AH:MakeItemKey(2589)))
```

### 6.1.5 Browsing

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

#### `AH:SearchFavorites(sorts)`

Browses your favorite items.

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

### 6.1.6 Results for one item key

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

### 6.1.7 Buying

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

### 6.1.8 Selling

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

How many of this item you can still post.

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

Deposit in copper; chooses the commodity or item calculation for you.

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

> **WARN:** Walks bags `0` through `NUM_TOTAL_EQUIPPED_BAG_SLOTS`, so the reagent bag is included.

| Parameter | Type | Description |
|---|---|---|
| `includeInvalid` | `boolean?` | Also return items that cannot be posted (`valid = false`). |

**Returns:** `SellableItem[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, item in ipairs(AH:GetSellableItems()) do print(item.name, item.count) end
```

### 6.1.9 Your auctions and bids

#### `AH:QueryOwnedAuctions(sorts)`

Requests your auctions; results arrive with `OWNED_AUCTIONS_UPDATED`.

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

Your auctions.

Wraps `C_AuctionHouse.GetOwnedAuctions`.

**Returns:** `OwnedAuctionInfo[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, auction in ipairs(AH:GetOwnedAuctions()) do print(auction.auctionID) end
```

#### `AH:GetNumOwnedAuctions()`

Number of your auctions.

Wraps `C_AuctionHouse.GetNumOwnedAuctions`.

**Returns:** `number`

```lua
local AH = Auctionite.Module.Auctions.AH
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
local AH = Auctionite.Module.Auctions.AH
print(AH:GetOwnedAuctionInfo(1))
```

#### `AH:HasFullOwnedAuctionResults()`

True when all of your auctions were received.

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

Cancels one of your auctions.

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

Requests your bids; results arrive with `BIDS_UPDATED`.

Wraps `C_AuctionHouse.QueryBids`.

> **WARN:** Blizzard requires both arguments, so the wrapper always sends a list.

| Parameter | Type | Description |
|---|---|---|
| `sorts` | `AuctionHouseSortType[]?` | Defaults to price ascending. |
| `auctionIDs` | `number[]?` | Auctions you already track; default `{}`. |

**Returns:** `nil`

```lua
local AH = Auctionite.Module.Auctions.AH
AH:QueryBids()
```

#### `AH:GetBids()`

Your bids.

Wraps `C_AuctionHouse.GetBids`.

**Returns:** `BidInfo[]`

```lua
local AH = Auctionite.Module.Auctions.AH
for _, bid in ipairs(AH:GetBids()) do print(bid.auctionID) end
```

#### `AH:GetNumBids()`

Number of your bids.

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

### 6.1.10 Favorites

#### `AH:FavoritesAvailable()`

Whether favorites are available.

Wraps `C_AuctionHouse.FavoritesAreAvailable`.

**Returns:** `boolean`

```lua
local AH = Auctionite.Module.Auctions.AH
print(AH:FavoritesAvailable())
```

#### `AH:HasFavorites()`

True when you have at least one favorite.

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

### 6.1.11 Full scan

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

Raw multi-value info of one scanned item; see `GetReplicateItemInfo` in [API_BLIZZARD.md](API_BLIZZARD.md#31-functions).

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

### 6.1.12 Categories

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

## 6.2 Component AuctionFrame (`Auctionite.Module.Auctions.AuctionFrame`)

Defined in `AuctioniteAuctions/AuctionFrame.lua`. Toggleable (`/nite disable AuctionFrame`), enabled by default, no dependencies. It attaches the overlay frame (an unnamed instance of `AuctioniteAuctionFrameTemplate`, `AuctionFrame.frame`) to Blizzard's `AuctionHouseFrame`, hides Blizzard's tab content and shows one container per tab.

Saved settings (`AuctionFrame.config` = `AuctioniteCFG.Auctions.AuctionFrame`, defaults): `HideBlizzardContent = true`, `Layout = { Left = 4, Right = 4, Top = 29, Bottom = 27 }`.

Command (only while enabled): `/nite layout [<left|right|top|bottom> <pixels>]` prints or changes the insets.

### 6.2.1 Fields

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

Key of the tab shown now (`nil` while the component is disabled), and whether the overlay is attached to `AuctionHouseFrame`. Both are set with `Auctionite:SetState`, so `StateChanged` is sent for them.

```lua
local AuctionFrame = Auctionite.Module.Auctions.AuctionFrame
print(AuctionFrame.state.ActiveTab, AuctionFrame.state.Attached)
```

### 6.2.2 Methods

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

Changes one inset and re-anchors.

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
| `builder` | `fun(panel: Frame, frame: table)` | Builds your UI into `panel`. |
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

## 6.3 Component Tabs (`Auctionite.Module.Auctions.Tabs`)

Defined in `AuctioniteAuctions/Tabs.lua`. Toggleable, depends on the `AuctionFrame` component. This is where you build your own UI: the three builder functions are empty on purpose. On enable, `Tabs:OnEnable()` hands each builder to `AuctionFrame:OnTabInit` with Tabs as owner, so each runs once, into a panel Tabs owns. Turning Tabs off hides the three panels.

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

## 6.4 Component Debug (`Auctionite.Module.Auctions.Debug`)

Defined in `AuctioniteAuctions/Debug.lua`.

Depends on `AuctionFrame`; **disabled by default**. Enabling it tints the three tab containers (blue buy, green sell, orange auctions) so you can see their bounds. Command (while enabled): `/nite state` prints the active tab, Blizzard's selected tab and whether the Auction House is open.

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

## 6.5 Component ScanData (`Auctionite.Module.Auctions.ScanData`)

Defined in `AuctioniteAuctions/ScanData.lua`. Not toggleable. Owns `AuctioniteDB` (`version` 1), initialized in `OnInitialize` with `Auctionite:InitSavedVariable`. The Scan and Stats components (see [TODO.md](TODO.md)) will build on it.

Data layout: `AuctioniteDB.ScanData[realmKey][itemKey] = { Time, Price, Quantity }` (`Time` from `GetServerTime()`, `Price` in copper).

| Member | Description |
|---|---|
| `ScanData.db` | `AuctioniteDB`. |
| `ScanData.Migrations` | `AuctioniteDB` upgrade steps by from-version (empty). |
| `ScanData:Get(realmKey?)` | The realm's table (created if needed) and the realm key; defaults to `Util.GetRealmKey()`. |
| `ScanData.IsNewer(current, time, price, quantity)` | Last-writer-wins rule: newer `time`, then higher `price`, then higher `quantity`. |
| `ScanData:Merge(realmKey, itemKey, time, price, quantity)` | Stores the observation if newer. Returns `changed` and a copy of the replaced entry. `realmKey` may be `nil`. |
| `ScanData:NotifyUpdated(realmKey, count, source?)` | Sends `ScanDataUpdated` once per batch. |

```lua
local ScanData = Auctionite.Module.Auctions.ScanData
if ScanData:Merge(nil, "2589", GetServerTime(), 1250, 20) then
    ScanData:NotifyUpdated(Auctionite.Util.GetRealmKey(), 1, "MyScan")
end
```

## 7. Module AuctioniteCharts (`Auctionite.Module.Charts`)

Load-on-demand; no `X-Auctionite-LoadOn`, so it loads with the load policy or as a dependency of another module. `## Dependencies: Auctionite`. Files: `Chart.lua` (component) with its helper library `Braille.lua`, `Frames/Chart.xml`, `Fonts/`.

### 7.1 Component Chart (`Auctionite.Module.Charts.Chart`)

A braille chart widget that fills its parent container. Settings: `AuctioniteCFG.Charts.Chart.FontSize` (default `12`).

| Member | Description |
|---|---|
| `Chart:Create(parent, style?)` | Creates a chart named `Auctionite.Util.NextFrameName("Chart")` from `AuctioniteChartTemplate`, filling `parent`. |
| `Chart:Attach(frame)` | Applies `ChartMixin` (called by the template's `OnLoad`). |
| `Chart.ChartMixin`, `Chart.Braille`, `Chart.FontPath`, `Chart.Palette` | Mixin, braille library, bundled font path, default colours (`"RRGGBB"`). |

| Chart method | Description |
|---|---|
| `SetSeries(index, values, color?)` | Sets a series; lower indexes draw first. `values.n` allows `nil` gaps. `color`: `"RRGGBB"`, `"AARRGGBB"`, a `ColorMixin`, `{ r, g, b }` or `{ r =, g =, b = }`. |
| `SetData(values, color?)` | Replaces all series with one. |
| `RemoveSeries(index)`, `ClearSeries()` | Remove data. |
| `SetStyle(style)` | `Enums.ChartStyle`; asserts on invalid values. |
| `SetRange(min?, max?)`, `GetRange()` | Fix or read the value range (bar charts start at 0 unless a minimum is fixed). |
| `SetFontSize(size)` | Larger font, fewer cells. |
| `GetGridSize()` | `cols, rows, pixelWidth, pixelHeight`. |
| `Layout()`, `Draw()`, `MeasureCell()`, `ApplyFont()`, `Init()` | Internal; `Layout` runs on `OnSizeChanged` and `OnShow`. |

```lua
local Chart = Auctionite.Module.Charts.Chart
local chart = Chart:Create(container, Auctionite.Enums.ChartStyle.Line)
chart:SetSeries(1, { 10, 12, 9, 15 })
chart:SetSeries(2, { 11, 11, 11, 11 }, "FFCC33")
```

```xml
<Frame parentKey="Chart" inherits="AuctioniteChartTemplate"/>
```

**Braille library** (`Chart.Braille`, plain Lua): `Encode(mask)`, `Glyphs[0..255]`, `Blank`, `Full`, `NewCanvas(cols, rows)`. Canvas methods: `Resize`, `Clear`, `SetDot(x, y, color?)`, `Line`, `VLine`, `Render(colorize)`, `ScaleX(i, n)`, `ScaleY(value, min, max)`, `PlotLine`, `PlotPoints`, `PlotBars` (`(values, n, min, max, color)`). Fields `Cols`, `Rows`, `Width` (cols x 2), `Height` (rows x 4).

```lua
local Braille = Auctionite.Module.Charts.Chart.Braille
local canvas = Braille.NewCanvas(20, 5)
canvas:PlotLine({ 1, 3, 2, 5, 4 }, 5, 1, 5)
print(canvas:Render(false))
```

## 8. Module AuctioniteSync (`Auctionite.Module.Sync`)

Load-on-demand; loads right after AuctioniteAuctions (`## Dependencies: Auctionite, AuctioniteAuctions`; `## X-Auctionite-LoadOn: AuctioniteAuctions`; `## X-Auctionite-Commands: sync`). Files: `Exchange.lua` (component) with its private helper library `Protocol.lua`. Behaviour and protocol: [DESIGN.md](DESIGN.md#10-auctionitesync).

### 8.1 Component Exchange (`Auctionite.Module.Sync.Exchange`)

Toggleable (on); depends on `Auctions.ScanData`. Settings (`AuctioniteCFG.Sync.Exchange`): `Guild = true`, `Group = true`, `AnnounceInterval = 900`, `MaxSessions = 3`, `MaxQueue = 2000`, plus `Enabled`.

| Member | Description |
|---|---|
| `Exchange:Announce()` | Queues a Hello on GUILD and PARTY/RAID as configured; returns whether anything was queued. |
| `Exchange:ScheduleAnnounce(delay)` | Announces after `delay` seconds; repeated calls merge. Does nothing while Exchange is disabled. |
| `Exchange:PrintStatus()` | `/nite sync`. |
| `Exchange:ScanData()` | `Auctionite.Module.Auctions.ScanData`. |
| `Exchange:GetIndex()` | Checksum index of this realm's scan data. |
| `Exchange:CanSend()` | `false` in combat, in an instance, or during chat messaging lockdown. |
| `Exchange.Stats` | `{ Sent, Received, Merged }`. |
| `Exchange.Sessions`, `.Control`, `.Data`, `.Pending`; `OnHello`, `OnLeaves`, `OnRequest`, `OnData`, `Pump`, `Enqueue`, `EnqueueData`, `OpenSession`, `HasSession`, `ActiveSessions`, `NextMessage` | Internal. |

| Command | Action |
|---|---|
| `/nite sync` | Status. |
| `/nite sync now` | Announce now. |
| `/nite sync on` / `off` | Enable or disable the Exchange component (works while it is off). |

```lua
local Exchange = Auctionite.Module.Sync and Auctionite.Module.Sync.Exchange
if Exchange and Exchange.isEnabled then Exchange:Announce() end
```

The protocol library (`ns.Protocol`, private to the module): `Hash`, `LeafOf`, `EntryHash`, `ToBase36`, `FromBase36`, `IsValidKey`, `BuildIndex`, `EncodeHello`, `EncodeLeaves`, `EncodeRequest`, `EncodeData`, `Decode`, `Diff`.

## 9. Enums

Each enum is defined at the top of the file that uses it and appended to `Auctionite.Enums` with `Auctionite:AddEnums` when that file loads, so a module's enums exist only while the module is loaded.

| Enum | Values | Defined in |
|---|---|---|
| `LogLevel` | `Debug` 1, `Info` 2, `Warning` 3, `Error` 4, `None` 5 | `Auctionite/Core.lua` |
| `ModuleState` | `Missing` 0, `Disabled` 1, `Loaded` 2, `Unloaded` 3, `LoadOnDemand` 4, `Loading` 5, `Failed` 6 | `Auctionite/Core.lua` |
| `ModuleLoadPolicy` | `Manual` 0, `OnLogin` 1, `OnAuctionHouseShow` 2 | `Auctionite/Core.lua` |
| `AuctionDuration` | `Short` 1, `Medium` 2, `Long` 3 (also `AH.Duration`) | `AuctioniteAuctions/AH.lua` |
| `AuctionHouseBackend` | `Modern` 1, `Legacy` 2 | `AuctioniteAuctions/AH.lua` |
| `ChartStyle` | `Line` 0, `Scatter` 1, `Bar` 2 | `AuctioniteCharts/Chart.lua` |
| `SyncMessage` | `Hello` 1, `Leaves` 2, `Request` 3, `Data` 4 | `AuctioniteSync/Protocol.lua` |
| `SyncSendResult` | `Sent` 0, `Throttled` 1, `Failed` 2 | `AuctioniteSync/Exchange.lua` |

`ModuleState`: `Unloaded` = enabled but not loaded (failed dependency or pending `/reload`); `LoadOnDemand` = enabled and loadable now; `Loading` and `Failed` are set only by the core.

```lua
local Enums = Auctionite.Enums
print(Enums.LogLevel.Warning, Auctionite:GetEnumKey(Enums.ModuleState, 4))  --> 3  LoadOnDemand
```

## 10. SavedVariables

Each saved variable has a positive integer `version` (currently `1`) and migration steps keyed by from-version.

**`AuctioniteCFG`** (declared by the core, available at login): configuration grouped by module, then component.

| Key | Contents |
|---|---|
| `version` | `1` |
| `Auctionite` | Core settings: `ShowLoginMessage`, `LogLevel`, `ModuleLoadPolicy`. |
| `Frame` | `Widgets = {}`, `Gallery = { Enabled }`, `Window = { Point, X, Y }` |
| `Auctions` | `AH = {}`, `AuctionFrame = { HideBlizzardContent, Layout = { Left, Right, Top, Bottom }, Enabled }`, `Tabs = { Enabled }`, `Debug = { Enabled }`, `ScanData = {}` |
| `Charts` | `Chart = { FontSize }` |
| `Sync` | `Exchange = { Guild, Group, AnnounceInterval, MaxSessions, MaxQueue, Enabled }` |

A module's group exists once the module has loaded at least once.

**`AuctioniteDB`** (declared by AuctioniteAuctions, so it exists once that module has loaded): `{ version = 1, ScanData = { [realmKey] = { [itemKey] = { Time, Price, Quantity } } } }`.

```lua
print(AuctioniteCFG.version, AuctioniteCFG.Auctions and AuctioniteCFG.Auctions.AuctionFrame.Layout.Top)
```

> **WARN:** Saved variables are written to disk only on logout, `/reload` or a normal exit.

## 11. XML templates

All templates are `virtual="true"`. Wrappers inherit a Blizzard template (sources in [API_BLIZZARD.md](API_BLIZZARD.md#6-xml-templates-and-frame-types)). Parent keys are the contract the Lua relies on.

| Template | Module file | Frame type | Inherits | Parent keys / notes |
|---|---|---|---|---|
| `AuctioniteButtonTemplate` | `AuctioniteFrame/Frames/Templates.xml` | `Button` | `UIPanelButtonTemplate` | - |
| `AuctioniteCheckButtonTemplate` | same | `CheckButton` | `UICheckButtonTemplate` | `Text` |
| `AuctioniteEditBoxTemplate` | same | `EditBox` | `InputBoxTemplate` | `autoFocus="false"` |
| `AuctioniteSearchBoxTemplate` | same | `EditBox` | `SearchBoxTemplate` | `Instructions` |
| `AuctioniteDropdownTemplate` | same | `DropdownButton` | `WowStyle1DropdownTemplate` | - |
| `AuctioniteSliderTemplate` | same | `Slider` | `OptionsSliderTemplate` | `Low`, `High`, `Text` |
| `AuctioniteMoneyInputTemplate` | same | `Frame` | `MoneyInputFrameTemplate` | needs a frame name |
| `AuctioniteTabButtonTemplate` | same | `Button` | `PanelTabButtonTemplate` | `Text` |
| `AuctioniteScrollFrameTemplate` | same | `ScrollFrame` | `ScrollFrameTemplate` | `ScrollBar` |
| `AuctioniteItemButtonTemplate` | same | `ItemButton` | - (native type) | 37x37; needs a frame name |
| `AuctioniteWindowTemplate` | same | `Frame` | `BasicFrameTemplateWithInset` | `Content`, `TitleText`, `CloseButton`; hidden, movable, `DIALOG` strata |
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
| `AuctioniteTabContainerTemplate` | `AuctioniteAuctions/Frames/AuctionFrame.xml` | `Frame` | - | `DebugBackground`; hidden |
| `AuctioniteAuctionFrameTemplate` | same | `Frame` | - | `BuyTab`, `SellTab`, `AuctionsTab` (each `AuctioniteTabContainerTemplate`, `setAllPoints`); must match `CONTAINER_KEYS` in `AuctionFrame.lua` |
| `AuctioniteConfigPanelTemplate` | `Auctionite/Frames/ConfigPanel.xml` (core) | `Frame` | - | `Title`, `Version`, `ShowLoginMessage`, `LogLevelLabel`, `LogLevelDropdown`, `LoadPolicyLabel`, `LoadPolicyDropdown`, `ResetButton` |
| `AuctioniteChartTemplate` | `AuctioniteCharts/Frames/Chart.xml` | `Frame` | - | `setAllPoints`; `Text`, `Measure` (alpha 0); `OnLoad` calls `Auctionite.Module.Charts.Chart:Attach(self)` |
