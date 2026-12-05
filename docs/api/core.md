# Auctionite API: core

Reference for the `Auctionite` global, the core, the module and component objects, enums, saved variables and XML templates. Each module has its own file: [frame.md](frame.md), [auctions.md](auctions.md), [charts.md](charts.md), [sync.md](sync.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md). Terms (core, module, component) and every design decision are in [DESIGN.md](../../DESIGN.md); this file only says how to use the API.

## Conventions

- **Types** are Lua types. `T?` means the value may be `nil`; `T[]` is an array of `T`; `table<K, V>` is a map. Blizzard structure types (`ItemKey`, ...) are in [blizzard-api.md](../blizzard-api.md#3-c_auctionhouse).
- **Calling style:** the core and components use a colon (`AH:Browse()`); stateless helpers use a dot (`Auctionite.Util.FormatMoney()`, `Auctionite.SafeCall()`).
- **`nite`:** code that uses the `Auctionite` global often aliases it locally with `local nite = Auctionite`. Examples do the same.
- **Examples** are complete and minimal. Components of load-on-demand modules exist only once their module has loaded; load one with `/nite load <Name>`.
- **Names** follow [DESIGN.md](../../DESIGN.md#12-conventions): methods, data keys and everything on `Auctionite` are PascalCase; an object's own fields are camelCase.

## 1. Globals

Besides the `Auctionite` table, the slash command and the saved variables, Auctionite's globals are frame names ([naming rule](../../DESIGN.md#51-the-global)).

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
| `Enums` | `table<string, table>` | Every loaded enum ([Enums](#5-enums)). |
| `API` | `table` | Blizzard API wrappers ([2.2](#22-functions)). |
| `Util` | `table` | Shared helpers ([2.3](#23-util)). |
| `Module` | `table<string, Module>` | Registered modules by name (`Frame`, `Auctions`, ...). |
| `ComponentOrder` | `Component[]` | Every component, in dependency order after initialization. |
| `Available` | `table<string, ModuleInfo>` | Installed modules found by `ScanModules`, loaded or not ([2.5](#25-loading-modules)). |
| `Config` | `table?` | `AuctioniteCFG`; `Config.Auctionite` holds the core's settings, `Config[Module][Component]` a component's. |
| `Defaults` | `table` | Core settings defaults: `ShowLoginMessage = true`, `Debug = false`, `LogLevel = Info`, `ModuleLoadPolicy = OnAuctionHouseShow`. |
| `Perf` | `table<string, table>` | Timings by label, recorded in debug mode: `{ Count, TotalMs, LastMs, PeakMs }`. |
| `Migrations` | `table<number, function>` | `AuctioniteCFG` upgrade steps by from-version (empty in version 1). |
| `State` | `table` | Runtime state shared between modules, never saved ([State](#state)). `State.Auctionite.LoggedIn` is `true` from `PLAYER_LOGIN`. |

```lua
local nite = Auctionite
print(nite.Config.Auctionite.LogLevel)
for name, module in pairs(nite.Module) do print(name, module.addon) end
```

### 2.2 Functions

#### API wrappers (`Auctionite.API`)

Blizzard functions that differ between clients, resolved once at load ([design](../../DESIGN.md#3-one-codebase-for-every-client)). Module-specific wrappers are documented with their component.

| Wrapper | Resolves to | Notes |
|---|---|---|
| `API.GetAddOnMetadata`, `API.GetNumAddOns`, `API.GetAddOnInfo`, `API.IsAddOnLoadOnDemand`, `API.LoadAddOn` | `C_AddOns.*`, else the legacy globals | |
| `API.UpdateAddOnMemoryUsage`, `API.GetAddOnMemoryUsage` | the globals | `GetAddOnMemoryUsage(addon)` returns KB after an update; the update walks every addon and can hitch. |
| `API.IsAddOnLoaded(name)` | `IsAddOnLoaded` | Returns a single boolean (first return value). |
| `API.DoesAddOnExist(name)` | `C_AddOns.DoesAddOnExist`, else `GetAddOnInfo(name) ~= nil` | |
| `API.IsAddOnDisabled(name)` | `GetAddOnEnableState` | Handles the `(name, character)` vs `(character, name)` argument order. |
| `API.GetAutoCompleteRealms` | `C_AutoComplete.GetAutoCompleteRealms`, else the global | May be `nil`. |
| `API.GetItemQualityColor` | `C_Item.GetItemQualityColor`, else the global | |
| `API.GetItemInfo` | `C_Item.GetItemInfo`, else the global | Returns nothing until the client has the item data. |
| `API.GetItemInfoInstant` | `C_Item.GetItemInfoInstant`, else the global | Reads the client's item database without a server query; returns nothing for an item the client does not know. |
| `API.IsIgnored` | `C_FriendList.IsIgnored`, else the global | `nil` when the client has neither. |
| `API.Client` | `Enums.GameClient` value from `WOW_PROJECT_ID` | `nil` for an unknown project. See [DESIGN.md](../../DESIGN.md#3-one-codebase-for-every-client). |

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
| `Auctionite:Log(level, ...)` | Prints `[Level] ...` when `level` (`Enums.LogLevel`) is at least `Config.Auctionite.LogLevel`, or at least `Debug` in debug mode. |
| `Auctionite:Debug(...)`, `:Warn(...)`, `:Error(...)` | `Log` at `Debug`, `Warning`, `Error`. |
| `Auctionite:IsDebug()` | Whether debug mode is on (`Config.Auctionite.Debug`). |
| `Auctionite:ApplyDebug(on)` | Enables or disables every toggleable component named `Debug`. Runs when `Auctionite.Debug` changes (`ConfigChanged`), and with `true` when a module loads in debug mode, so a `Debug` component enabled on its own is not switched off at login. |
| `Auctionite:StartTimer(label)` | A timer started now (`debugprofilestop`). `timer:Stop()` returns the elapsed milliseconds and, in debug mode, adds them to `Auctionite.Perf[label]`; `timer:Elapsed()` returns them without recording. Labels are `Module.Component.Section`. |
| `Auctionite:AddTiming(label, ms)` | Adds one measurement to `Auctionite.Perf[label]`; does nothing outside debug mode. |

```lua
Auctionite:Warn("price looks wrong:", 12345)
```

#### Saved variables and configuration

| Function | Description |
|---|---|
| `Auctionite:InitSavedVariable(globalName, version, defaults?, migrations?)` | Creates the saved variable if needed, checks its `version` (a positive integer), runs `migrations[from]` steps up to `version`, merges `defaults`, and returns it. A newer version on disk is left untouched with a warning. Used by the core for `AuctioniteCFG` and by AuctioniteAuctions for `AuctioniteDB`. |
| `Auctionite:InitializeConfig()` | Initializes `AuctioniteCFG` and the core group `AuctioniteCFG.Auctionite`. Idempotent. |
| `Auctionite:GetConfig(path?)` | Without `path`: `AuctioniteCFG.Auctionite` (the core's settings). With a dotted path from the root of `AuctioniteCFG` (`"Auctions.AuctionFrame.Layout.Top"`): that value, or `nil`. |
| `Auctionite:SetConfig(path, value)` | The one way to change a setting. The path must exist (defaults create every key) and is exact case; the value must keep the key's type (and be a valid value for enum options); a table is never set whole. Sends `ConfigChanged (path, value, old)` on a real change and runs the owning component's `ApplyConfig`. `<Module>.<Component>.Enabled` goes through `EnableComponent` / `DisableComponent`. Asserts on a mistake; returns `ok, reason?`. |
| `Auctionite:ResetConfig(moduleName?, componentName?)` | Resets the core settings (no arguments), every component of a module, or one component. Tables are wiped in place; components keep `Enabled`. Calls each reset component's `ApplyConfig`, then sends `ConfigReset`. Returns `false` for an unknown name. |

```lua
local nite = Auctionite
nite:SetConfig("Auctionite.ShowLoginMessage", false)
print(nite:GetConfig("Auctions.AuctionFrame.Layout.Top"))
nite:ResetConfig("Auctions", "AuctionFrame")
```

> **WARN:** Never replace a config table with a new one; components hold references to theirs. Write through `SetConfig`; a direct write skips `ConfigChanged` and `ApplyConfig`.

#### State

`Auctionite.State` is runtime state that more than one module reads, never saved, with the same shape as `AuctioniteCFG` ([design](../../DESIGN.md#6-saved-variables-state-and-enums)): `State[Module]` is `module.state`, `State[Module][Component]` is `component.state`.

| Function | Description |
|---|---|
| `Auctionite:GetState(path)` | Value at a dotted path such as `"Auctions.AH.IsOpen"` (exact case), or `nil`. |
| `Auctionite:SetState(path, value)` | Sets the value (creating intermediate tables) and sends `StateChanged (path, value, old)`. Returns `false` without sending when the value is unchanged. |

| Path | Type | Set by |
|---|---|---|
| `Auctionite.LoggedIn` | `boolean` | core, at `PLAYER_LOGIN` |
| `Auctions.AH.IsOpen` | `boolean` | `Auctions.AH` (Auction House interaction, `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`) |
| `Auctions.AH.House` | `Enums.AuctionHouse?` | `Auctions.AH`, when the Auction House opens; `nil` until then |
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

Events are WoW's, sent by the client; messages are Auctionite's, sent with `SendMessage` and listed in [2.4](#24-messages) ([design](../../DESIGN.md#55-events-and-messages)).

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
| `Auctionite:EnableComponent(componentOrName)` | Refuses a broken or unsupported component. Enables after checking dependencies; saves `Enabled = true` for toggleable components; sends `ComponentEnabled`; then re-enables dependants that were waiting for it (see `DisableComponent`). If `OnEnable` throws, the component is released, stays off with `failed` set, and the call returns `false, "failed: OnEnable error"`; a cascade does not retry it, an explicit call does. Returns `ok, reason?`. |
| `Auctionite:DisableComponent(componentOrName)` | Toggleable components only; refuses a broken or unsupported one. Saves `Enabled = false`, switches its dependants off first (without saving: they get `waitingForDeps` and come back when it is enabled again), calls `OnDisable`, sends `ComponentDisabled`. Returns `ok, reason?`. |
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
| `Auctionite:RegisterCommand(name, handler, help, owner?)` | Adds `/auctionite <name>` (and `/nite <name>`); `handler(arg)` receives the rest of the line. With a component as `owner`, the command works only while that component is enabled; with a module as `owner` it always works. `help` lists it under the owner's module, or under Core without an owner. A name can be registered once; a second registration asserts. |
| `Auctionite:RunCommand(name, arg)` | Runs a command as if typed. If no loaded module has it but a load-on-demand module lists it in `X-Auctionite-Commands`, that module is loaded first. If the command's owner component is off, prints `<Component> is off (/nite enable <Component>)` instead. Returns `false` if no such command exists. |

The core's own commands: `help`, `modules`, `config` ([2.6](#26-settings-and-nite-config)), `load <Module>`, `enable`/`disable`/`toggle <Component | Module.Component | debug>`, `perf [reset]`. Each module appends its own when it loads (see the module sections).

- `enable`/`disable`/`toggle` with `Module.Component` loads a load-on-demand module that is not loaded yet, then switches the component. A bare component name cannot tell which module to load, so for an unknown name the message lists the modules not loaded yet.
- `enable debug`, `disable debug`, `toggle debug` switch debug mode (`Auctionite.Debug`, the same as `/nite config Auctionite.Debug true`): `Debug` log messages are shown, timers are recorded, and every module's `Debug` component is switched with it. `debug` is a keyword, so the Auctions component is reached as `Auctions.Debug`.
- `perf` prints every recorded timing (count, total, last, peak) and the memory of the core and each loaded module; `perf reset` clears the timings.

- `help` lists commands grouped by module, Core first. A command whose component is off ends with `(off: /nite enable <Component>)`; a module that is not loaded yet lists its toc commands under `<Module> (not loaded)`.
- `modules` lists every module with its state and each component as `+ on`, `- off`, `x unsupported (reason)` or `! error (reason)` (sky blue, orange, grey, vermillion), with `(always on)` for components that are not toggleable. A command whose component is unsupported shows `(unsupported on this client)` in `help`.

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

`Auctionite.Util.GetRealmKey()` returns the key of the player's connected-realm group: the alphabetically first realm of `GetNormalizedRealmName()` and `API.GetAutoCompleteRealms()`, without spaces or hyphens. On a client without realms (Forever: empty realm name, realm ID 0) it returns the region from `GetCurrentRegionName()`, such as `US`. `Auctions.AH:MakeHouseKey` adds the house to it to key scan data and Sync.

`Auctionite.Util.IsIgnored(name)` is `true` when `name` (`Name-Realm`) is on the player's ignore list (`API.IsIgnored`). It also asks for the short name when the realm is the player's own, since whether the list matches `Name-Realm` for a same-realm player is not checked in game. Without the API it returns `false`.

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
| `ConfigChanged` | `path, value, old` | `SetConfig`, used by the settings page and `/nite config` (`path` like `"Auctions.AuctionFrame.Layout.Top"`) |
| `ConfigReset` | `moduleName, componentName?` | `ResetConfig` |
| `StateChanged` | `path, value, old` | `SetState` |
| `ScanDataUpdated` | `houseKey, changedCount, source` | `Auctions.ScanData:NotifyUpdated` |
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
## X-Auctionite-Commands: layout, state, dump
## X-Auctionite-Messages: Attached, TabShown, TabHidden, ScanDataUpdated
```

The core reads these fields from every installed module at login, loaded or not ([design](../../DESIGN.md#toc-fields)).

- **`X-Auctionite-Module`:** required, value `1`. Without it the addon is not a module, even with the name prefix.
- **`X-Auctionite-LoadOn`:** ALL_CAPS tokens are WoW events; other tokens are addon names whose `ADDON_LOADED` triggers the load one frame later (so `LoadAddOn` calls are never nested). A load-on-demand module without the field follows `Config.Auctionite.ModuleLoadPolicy` (`OnLogin` = `PLAYER_LOGIN`, `OnAuctionHouseShow` = `AUCTION_HOUSE_SHOW`, `Manual` = none).
- **`X-Auctionite-Commands`:** typing one of these commands loads the module, which then registers and runs it.
- **`X-Auctionite-Messages`:** the messages the module sends. Registering or sending a name no one declared asserts; a name declared by two modules is reported and the first is kept.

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

**`/nite config`:** paths are dotted from the root of `AuctioniteCFG`, for example `Auctionite.LogLevel` or `Auctions.AuctionFrame.Layout.Top`. Typed paths ignore case; the command then calls `SetConfig` with the exact path.

| Command | Action |
|---|---|
| `/nite config` | Open the Settings page. |
| `/nite config list` | Print every saved option. |
| `/nite config <path>` | Print an option, or every option under a group. |
| `/nite config <path> <value>` | Set an existing option. Booleans accept `true/false/on/off/1/0`; enum options accept key names. `<Module>.<Component>.Enabled` enables or disables the component, also one that was never toggled; other options of a component call its `ApplyConfig`. The root `version` key is not reachable. Goes through `SetConfig`; changing `Auctionite.ModuleLoadPolicy` prints that it takes effect after `/reload`. |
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
| `requires` | `string[]?` | Client globals the component needs, such as `"C_AuctionHouse"` or `"C_AuctionHouse.GetItemKeySampleLink"`. Checked once, when the component is created; a missing one makes it unsupported. Name client APIs only, never frames of Blizzard addons that load on demand. |

Option rules:

- `NewComponent` asserts on an unknown `opts` key (a typo such as `togglable`), on `enabledByDefault = false` without `toggleable`, and on an `Enabled` key in `defaults` (reserved for the toggle).
- A component that is not toggleable and depends on a toggleable one is reported once and skipped (`broken`), like an unknown dependency.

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
| `missing` | `string?` | The first `requires` entry the client lacks. |
| `unsupported` | `string?` | Why the component cannot run on this client (`"needs Auctionite.Module.Auctions.AH.ModernAPI"`, `"needs unsupported component Auctions.AuctionFrame"`); skipped like `broken`, but not reported as an error. |
| `failed` | `string?` | Set when `OnEnable` threw; the component is off. Cleared by the next enable. |
| `config` | `table` | `AuctioniteCFG[Module][Component]`; toggleable components also store `Enabled` here. |
| `state` | `table` | `Auctionite.State[Module][Component]`; write with `component:SetState`. |
| `events`, `messages`, `timers` | `table` | Event handlers, message handlers and timers registered with the methods below; cleared on disable. |
| `frames` | `table` | Frames given to `OwnFrame`; the value is `true` while the core keeps the frame hidden. |
| `hooks` | `table` | Current handlers of `Hook` and `HookScript`, per target. |

| Method | Description |
|---|---|
| `component:RegisterEvent(event, fn)` | Like `Auctionite:RegisterEvent` with the component as owner: `fn(component, ...)`. Returns whether this client has the event. |
| `component:UnregisterEvent(event)` | Removes the component's handlers for `event`. |
| `component:RegisterMessage(name, fn)` | Like `Auctionite:RegisterMessage` with the component as owner: `fn(component, ...)`. |
| `component:UnregisterMessage(name)` | Removes the component's handlers for `name`. |
| `component:GetState(key)`, `component:SetState(key, value)` | `Auctionite:GetState` / `SetState` with `key` relative to the component: `self:SetState("ActiveTab", "buy")` writes `Auctions.AuctionFrame.ActiveTab`. Work at any time. |
| `component:GetConfig(key)`, `component:SetConfig(key, value)` | `Auctionite:GetConfig` / `SetConfig` with `key` relative to the component: `self:SetConfig("Layout.Top", 30)`. Work at any time. |
| `component:After(seconds, fn)` | Calls `fn(component)` once after `seconds`. Returns a handle with `:Cancel()`. |
| `component:NewTicker(seconds, fn, iterations?)` | Calls `fn(component)` every `seconds`, `iterations` times or until cancelled. Returns a handle with `:Cancel()`. |

These work only while the component is enabled, so call them from `OnEnable` or later; called earlier they assert. On disable the core removes every handler and cancels every timer registered with them, after `OnDisable`. `OnEnable` registers them again on the next enable.

| Method | Description |
|---|---|
| `component:OwnFrame(frame)` | Hands `frame` to the core and returns it. On disable the core hides it if shown; on enable, before `OnEnable`, it shows again the frames it hid. A frame owned while the component is off is hidden at once and left to the component to show. |
| `component:Hook(object, method, fn)` | `hooksecurefunc(object, method, ...)`; the handler runs as `fn(component, ...)` only while the component is enabled. |
| `component:HookScript(frame, script, fn)` | `frame:HookScript(script, ...)`, with the same rules as `Hook`. |

Call them at any time ([why off means hidden](../../DESIGN.md#54-components)). `Hook` and `HookScript` install one real hook per component and target; a later call for the same target replaces the handler, so calling them from `OnEnable` does not stack hooks.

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

> **WARN:** `Enabled` is reserved in a toggleable component's config. `RegisterEvent`, `UnregisterEvent`, `RegisterMessage`, `UnregisterMessage`, `GetState`, `SetState`, `GetConfig`, `SetConfig`, `After`, `NewTicker`, `OwnFrame`, `Hook` and `HookScript` are component methods; a component must not define its own functions with these names.

> **WARN:** `component:UnregisterEvent(event)`, `component:UnregisterMessage(name)` and the cleanup on disable also remove handlers registered with `Auctionite:RegisterEvent(event, fn, component)` or `Auctionite:RegisterMessage(name, fn, component)`, because they match by owner.

> **WARN:** A component may depend on a component of another module only if that module is loaded first (list it in `## Dependencies`). A component with an unknown or circular dependency, or an always-on component with a toggleable dependency, is reported once and skipped (`broken`); the rest of its module still initializes, and it recovers if the dependency appears later. A component that depends on an unsupported one is unsupported too.

## 5. Enums

Enums are added with `Auctionite:AddEnums` when their file loads, so a module's enums exist only while the module is loaded.

| Enum | Values | Defined in |
|---|---|---|
| `LogLevel` | `Debug` 1, `Info` 2, `Warning` 3, `Error` 4, `None` 5 | `Auctionite/Core.lua` |
| `ModuleState` | `Missing` 0, `Disabled` 1, `Loaded` 2, `Unloaded` 3, `LoadOnDemand` 4, `Loading` 5, `Failed` 6 | `Auctionite/Core.lua` |
| `ModuleLoadPolicy` | `Manual` 0, `OnLogin` 1, `OnAuctionHouseShow` 2 | `Auctionite/Core.lua` |
| `GameClient` | `Mainline` 1, `Vanilla` 2, `TBC` 3, `Mists` 5, `Forever` 6 (4 unused, was Cata Classic) | `Auctionite/Core.lua` |
| `AuctionDuration` | `Short` 1, `Medium` 2, `Long` 3 (also `AH.Duration`) | `AuctioniteAuctions/AH.lua` |
| `AuctionHouseBackend` | `Modern` 1, `Legacy` 2 | `AuctioniteAuctions/AH.lua` |
| `AuctionHouse` | `Shared` 1, `Alliance` 2, `Horde` 3, `Neutral` 4 | `AuctioniteAuctions/AH.lua` |
| `ScanRetention` | `Tiered` 1, `All` 2 | `AuctioniteAuctions/ScanData.lua` |
| `ChartStyle` | `Line` 0, `Scatter` 1, `Bar` 2 | `AuctioniteCharts/Chart.lua` |
| `SyncMessage` | `Hello` 1, `Leaves` 2, `Request` 3, `Data` 4 | `AuctioniteSync/Protocol.lua` |
| `SyncSendResult` | `Sent` 0, `Throttled` 1, `Failed` 2 | `AuctioniteSync/Exchange.lua` |

`ModuleState`: `Unloaded` = enabled but not loaded (failed dependency or pending `/reload`); `LoadOnDemand` = enabled and loadable now; `Loading` and `Failed` are set only by the core.

```lua
local Enums = Auctionite.Enums
print(Enums.LogLevel.Warning, Auctionite:GetEnumKey(Enums.ModuleState, 4))  --> 3  LoadOnDemand
```

## 6. SavedVariables

Each saved variable has a positive integer `version` (currently `1`) and migration steps keyed by from-version.

**`AuctioniteCFG`** (declared by the core, available at login): configuration grouped by module, then component.

| Key | Contents |
|---|---|
| `version` | `1` |
| `Auctionite` | Core settings: `ShowLoginMessage`, `Debug`, `LogLevel`, `ModuleLoadPolicy`. |
| `Frame` | `Widgets = {}`, `Gallery = { Enabled }`, `Window = { Point, X, Y }` |
| `Auctions` | `AH = {}`, `AuctionFrame = { HideBlizzardContent, Layout = { Left, Right, Top, Bottom }, Enabled }`, `Tabs = { Enabled }`, `Debug = { Enabled }`, `ScanData = { Retention, RawDays, DailyDays }` |
| `Charts` | `Chart = { FontSize }` |
| `Sync` | `Exchange = { Guild, Group, AnnounceInterval, MaxQueue, WindowDays, Classes, MinItemLevel, MaxScansPerDay, Enabled }` |

A module's group exists once the module has loaded at least once.

**`AuctioniteDB`** (declared by AuctioniteAuctions, so it exists once that module has loaded): `{ version = 2, ThinnedAt?, ScanData = { [houseKey] = { Local = { [itemKey] = series }, Remote = { [itemKey] = { [scanner] = series } } } } }`, a series being parallel arrays `{ Time, MinPrice, MedianPrice, Quantity, Auctions }` plus `Packed`, a string with the points older than a day ([auctions.md](auctions.md#15-component-scandata-auctionitemoduleauctionsscandata)); the house and item keys are described in [DESIGN.md](../../DESIGN.md#83-scandata-scan-and-stats).

**`AuctioniteDebugDB`** (declared by AuctioniteAuctions, written by `/nite dump`): `{ version = 1, Dumps = { ... } }`; see [auctions.md](auctions.md#14-component-debug-auctionitemoduleauctionsdebug).

```lua
print(AuctioniteCFG.version, AuctioniteCFG.Auctions and AuctioniteCFG.Auctions.AuctionFrame.Layout.Top)
```

> **WARN:** Saved variables are written to disk only on logout, `/reload` or a normal exit.

## 7. XML templates

All templates are `virtual="true"`. Wrappers inherit a Blizzard template (sources in [blizzard-api.md](../blizzard-api.md#6-xml-templates-and-frame-types)). Parent keys are the contract the Lua relies on.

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
