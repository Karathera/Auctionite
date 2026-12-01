# Auctionite — Design

Auctionite is the **core addon** of the Auctionite suite. Every other addon whose
folder name starts with `Auctionite` is an **Auctionite Module**: a child addon
that depends on the core and registers itself with it. The core does not use Ace3
or any other framework library.

## Files

| File | Purpose |
|---|---|
| `Auctionite.toc` | Addon metadata, `## SavedVariables: AuctioniteDB`, load order. |
| `Enums.lua` | Lua-styled enums (`Nite.Enum.*`) and enum helpers. Loaded first. |
| `Core.lua` | Main file: globals, saved variables, events, module system, Settings integration, slash commands, main window logic. |
| `Frames/MainFrame.xml` | Virtual frame template `AuctioniteMainFrameTemplate` (layout only). |

Load order (from the TOC): `Enums.lua` → `Core.lua` → `Frames/MainFrame.xml`.
The XML template is only instantiated lazily (`Nite:GetMainFrame()`), long after
every file has loaded, so Lua can come before XML here.

Reference: [TOC format](https://warcraft.wiki.gg/wiki/TOC_format).

## Globals and namespace

The addon only defines the globals it needs:

| Global | Kind | Description |
|---|---|---|
| `Auctionite` | Lua table | The private addon namespace, exposed globally. |
| `AuctioniteDB` | SavedVariable | Persistent account-wide data. |
| `SLASH_AUCTIONITE1/2`, `SlashCmdList.AUCTIONITE` | Required by WoW | Slash command registration; WoW only reads these from globals. |

Every addon file receives `(addonName, namespace)` through `...`. Core files
alias the namespace as `Nite`:

```lua
local addonName, Nite = ...
_G.Auctionite = Nite
```

Modules have their own namespace, so they reach the core through the global:
`local Nite = Auctionite`.

Frames are created **unnamed** from **virtual** XML templates, so they never add
globals. Template names live in the template registry, not in `_G`.

References:
[Using the AddOn namespace](https://warcraft.wiki.gg/wiki/Using_the_AddOn_namespace),
[Creating a slash command](https://warcraft.wiki.gg/wiki/Creating_a_slash_command).

## Saved variables and `Nite.Config`

`AuctioniteDB` layout:

```lua
AuctioniteDB = {
    Version = 1,              -- schema version, see Nite:MigrateDB
    Config  = { ... },        -- core settings (Nite.Config)
    Modules = { [name] = {} },-- per-module settings (Nite:GetModuleConfig)
    ScanData = { [realmKey] = { [itemKey] = { Time, Price, Quantity } } },
}
```

- `Nite.Defaults` holds the default layout. `ApplyDefaults` fills in missing
  keys recursively and never overwrites existing values.
- `Nite:InitializeDB()` runs on the core's `ADDON_LOADED`. It is idempotent and
  also called lazily by `GetModuleConfig`, so a module can safely ask for its
  config at file-load time.
- **`Nite.Config` is the same table as `AuctioniteDB.Config`** (reference
  assignment). Any write to `Auctionite.Config.X` is saved. Before
  `ADDON_LOADED`, `Nite.Config` holds a copy of the defaults.
- `Nite:ResetConfig()` wipes and refills the table in place so existing
  references stay valid.
- `Nite:MigrateDB(db)` is the hook for future schema changes; bump `DB_VERSION`
  and add a step.

Core settings (`Nite.Config`):

| Key | Type | Default |
|---|---|---|
| `ShowLoginMessage` | boolean | `true` |
| `LogLevel` | `Enum.LogLevel` | `Info` |
| `ModuleLoadPolicy` | `Enum.ModuleLoadPolicy` | `OnAuctionHouseShow` |
| `MainFrame` | `{ Point, X, Y }` | centered |

SavedVariables are only available once the addon's own `ADDON_LOADED` fires.

References:
[Saving variables between game sessions](https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions),
[ADDON_LOADED](https://warcraft.wiki.gg/wiki/ADDON_LOADED),
[CopyTable](https://warcraft.wiki.gg/wiki/API_CopyTable).

## Scan data

`AuctioniteDB.ScanData` holds auction observations, shared by every module
(a scanner writes it, AuctioniteSync exchanges it, charts read it):

```lua
AuctioniteDB.ScanData[realmKey][itemKey] = {
    Time     = 1732999999, -- server time the price was seen (GetServerTime)
    Price    = 125000,     -- lowest buyout, copper
    Quantity = 12,
}
```

- **`realmKey`** — `Nite:GetRealmKey()`: the alphabetically first realm of the
  player's connected-realm group (from `GetNormalizedRealmName` and
  `GetAutoCompleteRealms`), so every character sharing an auction house uses the
  same key.
- **`itemKey`** — a string matching `^[%w:%-]+$`, e.g. `"12345"`.
- **Merge rule** — each entry is a last-writer-wins register:
  `Nite.IsNewerScanEntry(current, time, price, quantity)` prefers the newer
  `Time`, then the higher `Price`, then the higher `Quantity`. Because ties are
  broken the same way everywhere, data merged from any source in any order ends
  up identical.
- **Writing** — call `Nite:MergeScanEntry(realmKey, itemKey, time, price, quantity)`
  per item (returns `changed, previousCopy`), then fire
  `SCAN_DATA_UPDATED (realmKey, changedCount, source)` once per batch.
- **Reading** — `Nite:GetScanData([realmKey])` returns the realm's table and key.

References:
[GetServerTime](https://warcraft.wiki.gg/wiki/API_GetServerTime),
[GetNormalizedRealmName](https://warcraft.wiki.gg/wiki/API_GetNormalizedRealmName),
[GetAutoCompleteRealms](https://warcraft.wiki.gg/wiki/API_GetAutoCompleteRealms).

## Enums

Enums follow the style of Blizzard's global `Enum` table: a table of
`Key = integer`. Booleans are used only for true on/off settings.

| Enum | Values |
|---|---|
| `Nite.Enum.LogLevel` | `Debug`=1, `Info`=2, `Warning`=3, `Error`=4, `None`=5 |
| `Nite.Enum.ModuleState` | `Missing`=0, `Disabled`=1, `Loaded`=2, `Unloaded`=3, `LoadOnDemand`=4, `Loading`=5, `Failed`=6 |
| `Nite.Enum.ModuleLoadPolicy` | `Manual`=0, `OnLogin`=1, `OnAuctionHouseShow`=2 |

Helpers: `Nite:GetEnumKey(enum, value)` (reverse lookup) and
`Nite:IsEnumValue(enum, value)`.

Inside `Core.lua` the enum table is aliased as `NiteEnum`, not `Enum`, so it
never shadows Blizzard's global `Enum`.

## Addon API, independent of client version

Retail 10.2 moved the AddOn functions into the `C_AddOns` namespace; older
clients (and Classic builds of that era) only have globals. The core resolves
each function **once**:

```lua
local A = C_AddOns or _G
local IsLoaded, IsLoD, EnableState, LoadAddOn = A.IsAddOnLoaded, A.IsAddOnLoadOnDemand, A.GetAddOnEnableState, A.LoadAddOn
local Exists = (C_AddOns and C_AddOns.DoesAddOnExist)
    or function(name) return (GetAddOnInfo(name)) ~= nil end
```

Differences between clients that the code handles:

| API | Difference | Handling |
|---|---|---|
| `GetAddOnEnableState` | `C_AddOns` takes `(name, character)`; the legacy global takes `(character, name)`. | `IsDisabled()` branches on `C_AddOns`. `0` = disabled, `1`/`2` = enabled for some/all characters. |
| `DoesAddOnExist` | New clients only. | Falls back to `GetAddOnInfo(name)` returning a `nil` name. |
| `IsAddOnLoaded` | New clients return a second value (`finished`). | Only the first value is used: `(IsLoaded(name))`. |
| `LoadAddOn` | Return values vary slightly. | Only the first value (`loaded`) is tested. |
| `GetAddOnMetadata`, `GetNumAddOns`, `GetAddOnInfo`, `IsAddOnLoadOnDemand` | Namespaced on new clients. | Resolved through `A`. |

`Nite:GetAddonState(name)` checks in a fixed order:

1. Doesn't exist → `Missing`
2. Loaded → `Loaded` (checked first: `IsAddOnLoaded` is false for both disabled
   and unloaded load-on-demand addons)
3. Disabled → `Disabled` (checked before load-on-demand, so a disabled
   load-on-demand addon isn't reported as loadable)
4. Load-on-demand → `LoadOnDemand`
5. Otherwise → `Unloaded` (enabled but not loaded: failed dependency or pending `/reload`)

`Nite:LoadIfPossible(name)` only calls `LoadAddOn` when the state is
`LoadOnDemand`.

References:
[C_AddOns.GetAddOnEnableState](https://warcraft.wiki.gg/wiki/API_C_AddOns.GetAddOnEnableState),
[C_AddOns.DoesAddOnExist](https://warcraft.wiki.gg/wiki/API_C_AddOns.DoesAddOnExist),
[C_AddOns.IsAddOnLoaded](https://warcraft.wiki.gg/wiki/API_C_AddOns.IsAddOnLoaded),
[C_AddOns.IsAddOnLoadOnDemand](https://warcraft.wiki.gg/wiki/API_C_AddOns.IsAddOnLoadOnDemand),
[C_AddOns.LoadAddOn](https://warcraft.wiki.gg/wiki/API_C_AddOns.LoadAddOn),
[C_AddOns.GetAddOnInfo](https://warcraft.wiki.gg/wiki/API_C_AddOns.GetAddOnInfo),
[C_AddOns.GetAddOnMetadata](https://warcraft.wiki.gg/wiki/API_C_AddOns.GetAddOnMetadata),
[C_AddOns.GetNumAddOns](https://warcraft.wiki.gg/wiki/API_C_AddOns.GetNumAddOns),
[UnitName](https://warcraft.wiki.gg/wiki/API_UnitName),
[Patch 10.2.0/API changes](https://warcraft.wiki.gg/wiki/Patch_10.2.0/API_changes).

## Module system

A module is any addon where `Nite:IsModuleName(name)` is true: the name starts
with `Auctionite` and isn't the core.

### Writing a module

```
## Dependencies: Auctionite
## LoadOnDemand: 1   -- optional
```

```lua
local addonName = ...
local Nite = Auctionite
local MyModule = Nite:NewModule(addonName)

function MyModule:OnInitialize()  -- after this module's ADDON_LOADED
    self.Config = Nite:GetModuleConfig(addonName, { Enabled = true })
end

function MyModule:OnEnable()      -- at PLAYER_LOGIN, or right away if loaded later
end
```

### Registry

`Nite.Modules[name]` holds an entry per module:

| Field | Meaning |
|---|---|
| `Name`, `Title`, `Notes` | From the addon list. |
| `LoadOnDemand` | `IsAddOnLoadOnDemand(name)`. |
| `State` | `Nite.Enum.ModuleState`. |
| `Object` | The table returned by `NewModule`, once registered. |
| `Initialized`, `Enabled` | Lifecycle flags so hooks run once. |

### Lifecycle

```
core files load → AuctioniteDB available → ADDON_LOADED(Auctionite)
    InitializeDB, ScanModules, RegisterSettingsCategory, HookSettingsPanel
module files load → Nite:NewModule() → ADDON_LOADED(module)
    OnInitialize(); OnEnable() too if already logged in
PLAYER_LOGIN
    OnInitialize()/OnEnable() for loaded modules not yet run
    apply ModuleLoadPolicy (OnLogin → LoadAllModules, OnAuctionHouseShow → wait for AUCTION_HOUSE_SHOW)
```

- `Nite:LoadModule(name)` returns `loaded, state`. It sets `Loading` while
  `LoadAddOn` runs and `Failed` if it fails; a failed module isn't retried until
  the UI reloads.
- `Nite:LoadAllModules()` loads every `LoadOnDemand` module except
  AuctioniteConfig, which has its own triggers.
- Lifecycle hooks run through `securecallfunction`, so an error in one module
  doesn't stop the others.

References:
[ADDON_LOADED](https://warcraft.wiki.gg/wiki/ADDON_LOADED),
[PLAYER_LOGIN](https://warcraft.wiki.gg/wiki/PLAYER_LOGIN),
[AUCTION_HOUSE_SHOW](https://warcraft.wiki.gg/wiki/AUCTION_HOUSE_SHOW),
[IsLoggedIn](https://warcraft.wiki.gg/wiki/API_IsLoggedIn),
[securecallfunction](https://warcraft.wiki.gg/wiki/API_securecallfunction).

## Events and internal messages

**Game events:** one hidden frame (`CreateFrame("Frame")`) dispatches events.
`Nite:RegisterEvent(event[, handler])` defaults to the method named after the
event (`Nite:ADDON_LOADED`, ...). `Nite:UnregisterEvent(event)` removes it.

**Internal messages:** a small callback bus between the core and modules,
separate from game events.

| Message | Arguments |
|---|---|
| `CORE_LOADED` | — |
| `MODULE_LOADED` | `name, module` |
| `MODULE_ENABLED` | `name, module` |
| `CONFIG_CHANGED` | `key, value` (fired by AuctioniteConfig) |
| `CONFIG_RESET` | — |
| `SCAN_DATA_UPDATED` | `realmKey, changedCount, source` (source = addon or scanner name) |

API: `Nite:RegisterCallback(message, owner[, func])`,
`Nite:UnregisterCallback(message, owner)`, `Nite:Fire(message, ...)`.

References:
[CreateFrame](https://warcraft.wiki.gg/wiki/API_CreateFrame),
[Frame:RegisterEvent](https://warcraft.wiki.gg/wiki/API_Frame_RegisterEvent).

## Settings integration (loading AuctioniteConfig)

The core owns the Settings category so "Auctionite" is always listed, even
before the load-on-demand AuctioniteConfig addon has loaded:

1. `RegisterSettingsCategory()` creates an empty canvas frame and registers it
   with `Settings.RegisterCanvasLayoutCategory` + `Settings.RegisterAddOnCategory`.
2. `HookSettingsPanel()` hooks `SettingsPanel`'s `OnShow` to call
   `Nite:LoadConfig()`. If `Blizzard_Settings` loads after the core, both steps
   run again on its `ADDON_LOADED`.
3. The Auctionite main window's `OnShow` also calls `LoadConfig()`.
4. The canvas's own `OnShow` is a fallback.
5. `Nite:OpenConfig()` loads AuctioniteConfig and calls
   `Settings.OpenToCategory(category:GetID())`.

AuctioniteConfig then builds its panel inside `Nite.SettingsCanvas`.

References:
[Settings API](https://warcraft.wiki.gg/wiki/Settings_API),
[Settings.RegisterCanvasLayoutCategory](https://warcraft.wiki.gg/wiki/API_Settings.RegisterCanvasLayoutCategory),
[Settings.RegisterAddOnCategory](https://warcraft.wiki.gg/wiki/API_Settings.RegisterAddOnCategory),
[Settings.OpenToCategory](https://warcraft.wiki.gg/wiki/API_Settings.OpenToCategory),
[ScriptObject:HookScript](https://warcraft.wiki.gg/wiki/API_ScriptObject_HookScript).

## Main window

- `Frames/MainFrame.xml` defines `AuctioniteMainFrameTemplate`, a **virtual**
  frame inheriting `BasicFrameTemplateWithInset`, with `parentKey` children
  `Title` and `Content`. Its `OnLoad` calls `RegisterForDrag("LeftButton")`.
- `Nite:GetMainFrame()` creates one unnamed instance on first use, restores its
  position from `Config.MainFrame`, saves it on drag stop, and loads AuctioniteConfig
  on show.
- `Nite:ToggleMainFrame()` shows or hides it (`/nite show`).
- Because the frame is unnamed, it isn't added to `UISpecialFrames`, so Escape
  doesn't close it.

References:
[XML user interface](https://warcraft.wiki.gg/wiki/XML_user_interface),
[Frame:RegisterForDrag](https://warcraft.wiki.gg/wiki/API_Frame_RegisterForDrag),
[Frame:StartMoving](https://warcraft.wiki.gg/wiki/API_Frame_StartMoving).

## Slash commands

`/auctionite` and `/nite`:

| Command | Action |
|---|---|
| *(none)*, `config`, `options` | Open the Auctionite Settings page (`options` is an alias). |
| `show` | Toggle the main window. |
| `modules` | List installed modules and their state. |
| `load <Name>` | Load a module. |
| `help` | List commands. |

Modules add subcommands with `Nite:RegisterSlashCommand(command, handler, usage)`;
`handler(arg)` receives the rest of the line and `usage` is listed in `/nite help`.
AuctioniteSync adds `/nite sync`.

## Logging

`Nite:Print(...)` writes to chat with an `Auctionite:` prefix.
`Nite:Log(level, ...)` prints only when `level >= Config.LogLevel`; shortcuts
`Debug`, `Warn`, `Error`.

## Client compatibility

- `## Interface: 120000` — set to your client's build.
- The addon-loading code works on both `C_AddOns` and legacy clients.
- The Settings integration needs the Settings API (retail 10.0+).
