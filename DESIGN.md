# DESIGN

Design decisions for Auctionite: *why* it is built the way it is. API reference: [docs/api/](docs/api/core.md) (Auctionite, one file per module) and [docs/blizzard-api.md](docs/blizzard-api.md) (Blizzard). There is no README; this file is the entry point.

Priorities when decisions conflict, in order: **accuracy, readability, clarity, modularity**.

## 1. Terms

| Term | Meaning |
|---|---|
| **core** | The `Auctionite` addon. It creates the `Auctionite` global, loads modules and runs the `/auctionite` command (`/nite` is an alias). It also keeps the API wrappers and `Util` that more than one module uses, and the Auctionite settings (Settings page and `/nite config`). |
| **module** | An addon named `Auctionite<Name>`, loaded by the core if it is installed: AuctioniteFrame, AuctioniteAuctions, AuctioniteCharts, AuctioniteSync. It registers itself at `Auctionite.Module[Name]` and appends its commands to `/auctionite`. |
| **component** | A piece inside a module, at `Auctionite.Module[Name][Component]` (for example `Auctionite.Module.Auctions.Scan`). |

## 2. Purpose

Auctionite is a toolkit for building a custom Auction House UI:

1. **AuctioniteAuctions** hooks Blizzard's Auction House window and replaces the content of its three tabs (buy, sell, auctions) with containers that are **empty on purpose**: the UI is built into them. It also wraps the Auction House API and stores scan data; Scan and Stats will live there.
2. **AuctioniteFrame** ships the widget toolkit for that UI, a widget gallery, and the Auctionite window.
3. **AuctioniteCharts** and **AuctioniteSync** add braille charts and peer-to-peer price sharing.
4. The **core** loads all of them and provides the settings.

## 3. One codebase for every client

Auctionite runs unchanged on **Retail, WoW Forever, TBC Anniversary, MoP Classic and Classic Era**. There are no per-client copies of any file.

- **Client priority:** Retail, Forever and TBC Anniversary are built and tested first; MoP Classic and Classic Era follow. Cata Classic is not supported: its code is removed, and `INFO:` comments mark where it was. Why: Blizzard does not provide the Cata Classic client, so it cannot be tested, and the three main clients come first.

- **Wrappers:** Blizzard functions that differ between clients are resolved once, at file load, behind a wrapper. Wrappers that more than one module needs live in the core (`Auctionite.API`: addon functions, realm list, item quality colour); module-specific ones live in their component (chat in `Sync.Exchange`, the Auction House in `Auctions.AH`). There are no `pcall` chains around verified APIs.
- **Game type:** `Auctionite.API.Client` (`Enums.GameClient`) is resolved once at load from `WOW_PROJECT_ID`: 1 `Mainline` (Retail), 2 `Vanilla` (Classic Era), 5 `TBC` (TBC Anniversary), 18 `Forever` (`WOW_PROJECT_CAMELOT`), 19 `Mists`. Any other project, Cata Classic (14) included, leaves it `nil`. The numbers are the `WOW_PROJECT_*` values in the dumps and match the Warcraft Wiki's list. Why: the presence of a namespace does not say which system a client uses, since a client can carry part of a namespace it does not use; the game type does.
- **Backends:** where clients differ in whole systems, a component selects a backend from the game type. `Auctions.AH` uses `C_AuctionHouse` (`Modern`) on `Mainline`, `Forever` and `Mists`, and the legacy Auction House API (`Legacy`) on `Vanilla` and `TBC`. An unknown game type falls back to the presence of `C_AuctionHouse`. The Legacy backend and an overlay for Blizzard's legacy `AuctionFrame` are not written yet, so on Classic Era and TBC Anniversary AuctioniteAuctions loads, warns, and leaves Blizzard's Auction House alone.

```mermaid
flowchart TD
    P(["WOW_PROJECT_ID"]):::event --> C["API.Client, resolved at load"]:::core
    C --> D{"game type"}:::decision
    D -->|"Mainline, Forever, Mists"| H{"C_AuctionHouse exists"}:::decision
    D -->|"nil: unknown project"| H
    D -->|"Vanilla, TBC"| L["AH.Backend = Legacy<br/>AH.ModernAPI = nil"]:::planned
    H -->|"yes"| M["AH.Backend = Modern<br/>AH.ModernAPI = C_AuctionHouse"]:::toggle
    H -->|"no"| L
    M --> O[["AuctionFrame, Tabs, Debug supported"]]:::toggle
    L --> U["AuctionFrame, Tabs, Debug unsupported<br/>AH wrappers error"]:::error
    subgraph Legend
        L1(["client global"]):::event
        L2["core step"]:::core
        L3{"choice"}:::decision
        L4["Modern backend"]:::toggle
        L5["Legacy backend, not written yet"]:::planned
        L6["result on the Legacy backend"]:::error
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    style Legend fill:none
```

- **Missing APIs switch a component off, not the addon.** A component lists the client globals it needs in `requires` (`requires = { "C_AuctionHouse" }`, dotted paths allowed). The core checks them once, when the component is created. If one is missing, the component is unsupported: it is not initialized or enabled, cannot be toggled on that client, its dependants are unsupported too, and `/nite modules` shows `x unsupported (needs <path>)`. It is not reported as an error, because it is expected on that client. Small differences still go behind a wrapper with a fallback; `requires` is for a feature that cannot work without the API. AuctionFrame requires `Auctionite.Module.Auctions.AH.ModernAPI`, which AH sets only on the Modern backend, so on Classic Era and TBC Anniversary the overlay, Tabs and Debug are unsupported while AH and ScanData run. Why: a component that hits a missing API at runtime errors on every use, and each component checked for itself in its own way (AH warned, its wrappers threw); one declared list lets the core skip it cleanly and tell the player why.
- **Templates are checked before release, not at runtime.** Every Blizzard template Auctionite inherits must exist in every client's dump; `tools/check-dumps.sh` checks it. Why: the templates a client has are fixed by its build, so a check against each dump before release finds a missing one before a player does, at no cost at runtime. `C_XMLUtil.GetTemplateInfo` exists in every dump, so `requires` could check templates at runtime if a template ever differs between builds of one client.
- **A failing `OnEnable` switches its component off.** The core releases what it registered, keeps it off and shows `! error (OnEnable error)` in `/nite modules`; `/nite enable` or `/reload` tries again, a cascade does not. Why: the error was caught, but the component counted as on while half set up.
- **Load-time safety:** code that runs when a file loads must not touch an API that some client lacks (a test caught `Enum.AuctionHouseTimeLeftBand` being indexed at load on clients without `C_AuctionHouse`).
- **One toc per addon** with one comma-separated Interface line: `## Interface: 11509, 16001, 20506, 50500, 120107` (Classic Era, Forever, TBC Anniversary, MoP Classic, Retail). The Classic Era, Forever, TBC Anniversary and Retail numbers come from the dump versions (1.15.9, 1.60.1, 2.5.6, 12.1.7); Mists has no dump of its own and is **verify in game**. The line is updated when a client patches. Whether every client accepts a comma-separated line is **verify in game** (Blizzard's tocs in the dumps carry placeholder numbers); a client that does not only shows the addons as out of date. Why: one file per addon to maintain. Per-client tocs (`_Mainline`, `_TBC`, `_Classic`, as Blizzard uses) would repeat the same file list five times, and no client needs a different file list yet.
- **Source of truth:** Blizzard-facing code is checked against the dumps in `tools/dumps/`: Retail 12.1.7, Forever 1.60.1, Classic Era 1.15.9 and TBC Anniversary 2.5.6 (`tools/check-dumps.sh`). The Classic Era and TBC Anniversary dumps are one shared classic tree with Vanilla, TBC, Cata and Mists variants and no API documentation per flavor, so which classic client has an API is **verify in game**.

| Difference | Handling |
|---|---|
| `C_AddOns` vs legacy globals | `local AddOns = C_AddOns or _G`; each function bound once in `Auctionite.API`. |
| `GetAddOnEnableState` argument order `(name, character)` vs `(character, name)` | `API.IsAddOnDisabled`. |
| `DoesAddOnExist` only on newer clients | Falls back to `GetAddOnInfo(name)` returning a `nil` name. |
| `IsAddOnLoaded` returns `loadedOrLoading, loaded` on newer clients | `API.IsAddOnLoaded` returns the first value only. |
| `LoadAddOn` return values differ | Only the first value is tested. |
| `C_AutoComplete.GetAutoCompleteRealms` vs the deprecated global | `C_AutoComplete` first. |
| `C_Item.GetItemQualityColor` vs the global | `C_Item` first. |
| `C_Item.GetItemInfo` vs the global | `C_Item` first (`API.GetItemInfo`). |
| `NUM_TOTAL_EQUIPPED_BAG_SLOTS` (bags and reagent bag) only on clients with a reagent bag | `AH:GetSellableItems` falls back to `NUM_BAG_SLOTS`, which every client has. |
| `ItemButtonMixin:SetItemButtonTexture` and `:SetItemButtonQuality` only on Retail and Forever | The globals `SetItemButtonTexture`, `SetItemButtonQuality` and `SetItemButtonCount`, which every client has; on Retail they forward to the mixin. |
| `C_AuctionHouse.GetItemKeySampleLink` missing on Mists Classic | `AH:GetItemKeySampleLink` returns the item's base link there (no suffix or bonus IDs; `nil` until the item is cached). |
| `C_ChatInfo` vs globals; `SendAddonMessage` returns nothing, a boolean or `Enum.SendAddonMessageResult` | Normalized to `Enums.SyncSendResult` in `Sync.Exchange`. |
| `C_AuctionHouse` vs the legacy Auction House API | `Auctions.AH` backend switch by game type (`API.Client`). |

Addon state is decided in a fixed order: exists, loaded, disabled, load-on-demand, otherwise unloaded. `IsAddOnLoaded` is false for both disabled and unloaded load-on-demand addons, and a disabled load-on-demand addon must not be reported as loadable. `GetAddOnInfo` is not used for state because its return shape and reason strings changed across clients.

## 4. Layout

```
Auctionite/            core: Core.lua, Config.lua, Frames/ConfigPanel.xml; saved variable AuctioniteCFG
AuctioniteFrame/       module, load on demand: Frames/Templates.xml, Widgets.lua, Gallery.lua,
                       Window.lua
AuctioniteAuctions/    module, load on demand: Frames/AuctionFrame.xml, AH.lua, AuctionFrame.lua,
                       Tabs.lua, Debug.lua, ScanData.lua; saved variable AuctioniteDB
AuctioniteCharts/      module, load on demand: Braille.lua, Chart.lua,
                       Frames/Chart.xml, Fonts/
AuctioniteSync/        module, load on demand: Protocol.lua, Exchange.lua
docs/                  API reference: api/ (one file per module), blizzard-api.md (not shipped)
tests/                 plain Lua 5.1 tests with a WoW API mock (not shipped)
tools/                 build, dump-check and link scripts (not shipped)
```

Modules and components. A frame is a module (addon); an arrow from A to B means B needs A.

```mermaid
flowchart TD
    Core{{"Auctionite (core)"}}:::core
    subgraph Frame["AuctioniteFrame"]
        Widgets["Widgets"]:::fixed
        Window["Window"]:::fixed
        Gallery(["Gallery"]):::toggle
    end
    subgraph Auctions["AuctioniteAuctions"]
        AH["AH"]:::fixed
        ScanData["ScanData"]:::fixed
        AuctionFrame(["AuctionFrame<br/>requires AH.ModernAPI"]):::toggle
        Tabs(["Tabs"]):::toggle
        Debug(["Debug<br/>off by default"]):::toggle
    end
    subgraph Charts["AuctioniteCharts"]
        Chart["Chart"]:::fixed
    end
    subgraph Sync["AuctioniteSync"]
        Exchange(["Exchange"]):::toggle
    end
    Upgrades[/"AuctioniteUpgrades<br/>planned, needs Pawn"/]:::planned
    Core --> Frame & Charts & Upgrades
    Frame --> Auctions --> Sync
    Widgets --> Window & Gallery
    AuctionFrame --> Tabs & Debug
    AH --> ScanData --> Exchange
    subgraph Legend
        L1{{"core addon"}}:::core
        L2["always-on component"]:::fixed
        L3(["toggleable component"]):::toggle
        L4[/"planned module"/]:::planned
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    classDef note fill:none,stroke-dasharray:3 3
    style Frame fill:none
    style Auctions fill:none
    style Charts fill:none
    style Sync fill:none
    style Legend fill:none
```

Every module also needs the core (`## Dependencies: Auctionite`); the client loads a module's dependencies first. All four modules are load-on-demand.

- **The core is small:** the `Auctionite` global, the module and component system, the loader, the slash command, the shared API wrappers and `Util`, `AuctioniteCFG`, and the settings (`Config.lua`, `Frames/ConfigPanel.xml`). Settings live in the core so they exist without any module; every other frame lives in a module.
- **Optional features are leaves.** Nothing in Auctionite may require an optional feature. Code that uses one checks that it is loaded or enabled and works without it. A leaf is its own module when it is large, needs another addon (Upgrades needs Pawn) or uses the network (Sync), so it can be turned off in the addon list. Otherwise it is a toggleable component (`/nite disable`), like Scan and Stats. Shared code is always on: the core, AuctioniteFrame, and AuctioniteAuctions with AH and ScanData.
- **One file per component, flat.** Each component is one `.lua` file named after it, directly in its module folder (`AuctioniteAuctions/Tabs.lua` is the Tabs component). The first file in the module's toc registers the module. Helper libraries that are not components stay separate (`Braille.lua` for Chart, `Protocol.lua` for Exchange) so they can be tested in plain Lua.
- **Only XML and data are nested:** XML in `Frames/`, the font in `Fonts/`.
- **Documentation stays outside the addon folders,** so it is never shipped. `DESIGN.md` (decisions) is at the repo root, next to `LICENSE`. `docs/api/` has the Auctionite API, one file per module (`core.md`, `frame.md`, `auctions.md`, `charts.md`, `sync.md`); `docs/blizzard-api.md` the Blizzard APIs. Why: other programmers open only the file for the module they work on, and GitHub shows `docs/` next to the code.
- **Tests stay outside the addon folders** and are never shipped.

## 5. The core

### 5.1 The global

`Auctionite` is the one table global, with the slash command entries and the saved variables. Code that uses it a lot aliases it locally: `local nite = Auctionite`. The core creates the global first thing in `Core.lua`.

**Every frame Auctionite creates is named**, with one exception: the overlay that AuctioniteAuctions hooks onto Blizzard's `AuctionHouseFrame` (and its three tab containers) stays anonymous, as do the panels inside those containers, so nothing of Auctionite's enters the names Blizzard's Auction House UI lives among. Singletons have fixed names (`AuctioniteEventFrame`, `AuctioniteSettingsPage`, `AuctioniteWindow`, `AuctioniteGallery`); everything else gets `Auctionite.Util.NextFrameName(prefix)`, one counter for every module, and template children get `$parent` names. Named frames:

- let windows join `UISpecialFrames`, so **Escape closes them**;
- satisfy Blizzard templates with `$parent`-named children (and their variants on older clients, which the Forever dump cannot rule out);
- make `/fstack` and `/dump` show where a frame comes from.

Rows of `ScrollTable` and `TreeGroup` are created by Blizzard's ScrollBox pool and keep Blizzard's naming.

### 5.2 Modules register themselves

A module's first file calls `Auctionite:RegisterModule(addonName)`, which creates `Auctionite.Module[Name]`. Its files then add components with `module:NewComponent(name, opts)`. Modules only use the core's registration functions, events and messages; they never replace core functions or other modules' commands (`RegisterCommand` refuses a name that is taken), which is what "hook into Auctionite safely" means here.

### 5.3 Loading modules

```mermaid
flowchart TD
    Start(["ADDON_LOADED Auctionite"]):::event --> Init["Initialize: config,<br/>ScanModules reads every module's toc"]:::core
    Init --> Reg["RegisterLoadTriggers, send Initialized"]:::core
    Reg --> Trig{"a trigger fires"}:::decision
    Trig -->|"event in X-Auctionite-LoadOn<br/>or the load policy event"| Load
    Trig -->|"ADDON_LOADED of a trigger addon,<br/>one frame later"| Load
    Trig -->|"a command in X-Auctionite-Commands<br/>or /nite load"| Load
    Load["LoadModule: LoadAddOn"]:::core --> Files[["module files: RegisterModule, NewComponent"]]:::toggle
    Files --> Loaded["ModuleLoaded, also reached from the<br/>module's ADDON_LOADED, runs once"]:::core
    Loaded --> InitC["InitializeComponents: sort by dependencies,<br/>skip broken and unsupported, OnInitialize"]:::core
    InitC --> Msg["send ModuleLoaded"]:::core
    InitC -.->|"after login"| Enable["EnablePendingComponents: OnEnable"]:::core
    Login(["PLAYER_LOGIN"]):::event --> Enable
    subgraph Legend
        L1(["client event"]):::event
        L2["core step"]:::core
        L3[["module code"]]:::toggle
        L4{"choice"}:::decision
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    classDef note fill:none,stroke-dasharray:3 3
    style Legend fill:none
```

- **Discovery:** a module is an addon whose name starts with `Auctionite` and whose toc has `## X-Auctionite-Module: 1`.
- **What a module offers is declared in its toc** (Toc fields below), so the core knows it before the module loads.
- **One initialization path:** `ModuleLoaded` runs once however it is reached, so the design does not depend on whether `ADDON_LOADED` is dispatched inside `LoadAddOn`.
- **No nested loads:** a load triggered by another addon's `ADDON_LOADED` waits one frame, because that event can arrive while the client is still inside `LoadAddOn`.
- **Bad dependencies stay local:** a broken component is reported and skipped instead of asserting, which would abort `ADDON_LOADED` handling for every module. An always-on component may not depend on a toggleable one, because the dependency's cascade would switch it off anyway.
- **Option mistakes fail at the call.** `NewComponent` asserts on an unknown option key, on `enabledByDefault = false` without `toggleable`, and on `Enabled` in `defaults`, so the Lua error points at the line that made them.

#### Toc fields

The core reads these from every installed module at login, loaded or not.

- `## X-Auctionite-Module: 1` marks the addon as a module. Why: the `Auctionite` name prefix alone would let a foreign `Auctionite...` addon be loaded by the load triggers.
- `## X-Auctionite-LoadOn:` lists load triggers: ALL_CAPS tokens are events, other tokens are addons whose `ADDON_LOADED` triggers the load. A load-on-demand module without triggers follows the core setting `ModuleLoadPolicy`. Why: the triggers stay with the module, so adding a module never touches the core.
- `## X-Auctionite-Commands:` lists the module's commands. Why: typing `/nite show` loads AuctioniteFrame and then runs the command it registers, and `help` lists commands of modules that are not loaded yet.
- `## X-Auctionite-Messages:` lists the messages the module sends. Registering or sending a name no one declared asserts; a name declared by two modules is reported and the first is kept. Why: a listener can load before the sender or without it (Gallery listens for AuctionFrame's `Attached`), so names declared in Lua would come too late to tell a typo from a message of a module that has not loaded.
- **Failure is quiet:** a failed load is printed once and not retried automatically; a disabled module is not reported.
- **Unloading does not exist** in the client: a loaded addon stays loaded until `/reload`. Disabling its components is how a loaded module is made inert.

### 5.4 Components

```mermaid
stateDiagram-v2
    direction TB
    [*] --> Created: NewComponent
    Created --> Unsupported: requires missing,<br/>or a dependency is unsupported
    Created --> Broken: unknown or circular dependency,<br/>or always on with a toggleable one
    Broken --> Created: the dependency's module loads
    Created --> Initialized: module loaded, OnInitialize
    Initialized --> On: after PLAYER_LOGIN, OnEnable
    Initialized --> Off: saved Enabled = false
    Initialized --> Waiting: a dependency is off
    Waiting --> On: the dependency is enabled
    On --> Waiting: a dependency is disabled (not saved)
    On --> Off: /nite disable (saved), OnDisable
    Off --> On: /nite enable, OnEnable
    Initialized --> Failed: OnEnable throws
    Off --> Failed: OnEnable throws
    Failed --> On: /nite enable or /reload
```

- **`OnEnable` never runs before `PLAYER_LOGIN`,** because realm and player data are only reliable then.
- **Only user choices are saved.** A cascade from a dependency is not saved; the dependant waits and comes back with it. Each component's saved state is applied once, so a later module load never re-enables what the user disabled.
- **Settings take effect at once:** a component that caches settings defines `ApplyConfig`, called after `SetConfig` or a reset. Changes that need a `/reload` (the module load policy) say so.
- **Commands** owned by a component work only while it is on; otherwise the command says how to turn it on.
- **A component of a module that is not loaded yet** is reached as `Module.Component`: `/nite enable Auctions.Debug` loads the module first. A bare name cannot, since tocs do not list components; the message names the unloaded modules. Why: listing components in every toc would change the module contract for one convenience.
- **Debug mode** (`/nite enable debug`, setting `Auctionite.Debug`) shows `Debug` log messages, records timers and switches every module's `Debug` component, also for modules that load later. Why: one switch for the whole suite while debugging, and nothing recorded outside it.
- **Timers:** `nite:StartTimer(label)` and `timer:Stop()` measure with `debugprofilestop`; in debug mode each label keeps count, total, last and peak in `Auctionite.Perf`, which `/nite perf` prints with memory per module. `timer:Elapsed()` reads without recording, for jobs that stop a frame after a time budget. Long jobs time their phases and their batches per frame (the dump, `ScanData:Prune`, Sync's index, encoding and merges). Why: a peak frame time shows a hitch that a total hides, and measuring costs one C call per section, so it always runs and only recording waits for debug mode.
- **The core cleans up handlers and timers.** Registered in `OnEnable` with `self:RegisterEvent`, `self:RegisterMessage`, `self:After` and `self:NewTicker`, they are removed on any disable, so a forgotten unregister cannot leave a component running. `OnDisable` only undoes other work.
- **Off means hidden and inactive.** WoW cannot delete a frame or remove a hook before `/reload`. Frames handed over with `self:OwnFrame` are hidden on disable and shown again on enable; hooks through `self:Hook` and `self:HookScript` are installed once per target and run only while the component is on. Tab builders draw into a panel their component owns. A hidden frame still gets its own `frame:RegisterEvent` events, so components use `self:RegisterEvent`.

| Component | Toggleable | Default | Why |
|---|---|---|---|
| `Frame.Widgets` | no | on | Library; disabling it would break callers. |
| `Frame.Gallery` | yes | on | Showcase and smoke test. |
| `Frame.Window` | no | on | Only shown on request. |
| `Auctions.AH` | no | on | Library. |
| `Auctions.AuctionFrame` | yes | on | Turning it off must give the player Blizzard's Auction House back. |
| `Auctions.Tabs` | yes | on | Depends on `AuctionFrame`. |
| `Auctions.Debug` | yes | **off** | Developer aid. |
| `Auctions.ScanData` | no | on | Storage. |
| `Charts.Chart` | no | on | Library. |
| `Sync.Exchange` | yes | on | Network activity must be switchable without disabling the addon. |

### 5.5 Events and messages

```mermaid
flowchart TD
    subgraph Events["Events: WoW's"]
        Client(["WoW client"]):::event --> EF["AuctioniteEventFrame<br/>RegisterEvent through pcall,<br/>false when the client lacks the event"]:::core
    end
    subgraph Messages["Messages: Auctionite's"]
        Sender(["SendMessage(name, ...)"]):::event --> Declared{"declared by the core or in<br/>the toc field X-Auctionite-Messages?"}:::decision
        Declared -->|no| Fail{{"! assert"}}:::error
    end
    EF --> Dispatch["Dispatch over a snapshot of the handlers"]:::core
    Declared -->|yes| Dispatch
    Dispatch --> Handler["each handler through SafeCall:<br/>fn(owner, ...) or fn(...)"]:::fixed
    subgraph Legend
        L1(["source"]):::event
        L2["core step"]:::core
        L3{"check"}:::decision
        L4{{"error"}}:::error
        L5["handler"]:::fixed
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    classDef note fill:none,stroke-dasharray:3 3
    style Events fill:none
    style Messages fill:none
    style Legend fill:none
```

Handlers get the arguments only, not the event or message name, and one failing handler cannot break the others. Why two channels: one `RegisterCallback` for both told them apart by casing, so a typo in a message name never fired and gave no error, and `Fire` could fake a WoW event. Now each call says which kind it is, and an undeclared message name asserts.

### 5.6 The slash command

`/auctionite`, with `/nite` as an alias. The core provides `help`, `modules`, `config`, `load`, `enable`, `disable` and `toggle`; every other command is appended by a module when it loads (`show`, `gallery`, `layout`, `state`, `sync`). Commands are flat: `/nite <command>`, with one name space for all modules, and a second registration of a name asserts. `help` groups them by module (Core first) and also lists the commands of modules that are not loaded yet. Why flat: commands stay short to type, and the grouped help shows where each command comes from without making every command longer (`/nite frame gallery`).

`/nite modules` shows component state as `+ on`, `- off`, `x unsupported` or `! error`: the sign and the word carry it, and the colors (sky blue, orange, grey, vermillion) only support them. Sky blue and orange stay apart for colorblind readers.

## 6. Saved variables, state and enums

- **`AuctioniteCFG`** (configuration) is declared by the core, so every module's settings exist at login, including those of load-on-demand modules. It is grouped by module and component: `AuctioniteCFG.Auctionite` for the core, `AuctioniteCFG[Module][Component]` for components. The settings UI and `/nite config` are core features too.
- **`AuctioniteDB`** (scan data) is declared by AuctioniteAuctions, where Scan and Stats live; it exists once that module has loaded.
- **Versioned:** each has a positive integer `version` (1) and migration steps keyed by the version they upgrade from (`Auctionite:InitSavedVariable`). A missing or invalid version is treated as new data; a newer version is left untouched with a warning. Migration steps are written from release 1.0 on; before that a schema change may leave old data unread. Why: until 1.0 nobody depends on saved data, and migrations for every schema change during the redesign would be thrown away.
- **References stay valid:** `Auctionite.Config` is `AuctioniteCFG`, and `component.config` is the component's table; resets wipe in place.
- **Keys are PascalCase**; `version` is lowercase.
- **Runtime state is not configuration.** `Auctionite.State` holds state that more than one module reads (Auction House open, active tab, logged in; later scan progress). It is never saved, so nothing stale survives `/reload`, and it stays out of `/nite config` and the Settings page. It mirrors `AuctioniteCFG`'s shape (`State.Auctionite`, `State[Module][Component]`), and every write goes through `SetState`, which fires `StateChanged` only on a real change, so modules react to each other without reaching into each other's internals. Private bookkeeping (Sync's queues and sessions, the widget registry) stays on the component.
- **One path scheme for State and config:** `Module.Component.Key` (`Auctionite.Key` for the core), exact case in code; typed paths in `/nite config` ignore case. A component writes only its own state and config, through shortcuts with keys relative to itself (`self:SetState("ActiveTab", key)`); anyone may read. `SetConfig` is the one way to change a setting. Why: config had no setter, so code wrote `self.config` directly and skipped `ConfigChanged` and `ApplyConfig`; and components built their own State paths from `fullName`. The core cannot tell which component calls `Auctionite:SetState`, so the ownership rule is kept by the shortcuts, not enforced.

```mermaid
flowchart TD
    subgraph Saved["saved"]
        CFG[("AuctioniteCFG = Auctionite.Config")]:::core --> CCore["Auctionite<br/>core settings"]:::fixed
        CFG --> CMod["Auctions<br/>= module.config"]:::fixed --> CComp["AuctionFrame<br/>= component.config"]:::fixed --> CLayout["Layout"]:::fixed --> CKey(["Top = 29"]):::decision
    end
    subgraph Runtime["runtime, never saved"]
        ST[["Auctionite.State"]]:::runtime --> SCore["Auctionite"]:::fixed --> SLogin(["LoggedIn"]):::decision
        ST --> SMod["Auctions<br/>= module.state"]:::fixed --> SComp["AH<br/>= component.state"]:::fixed --> SKey(["IsOpen"]):::decision
    end
    CKey -.- CPath["Auctions.AuctionFrame.Layout.Top<br/>SetConfig: existing path, same type,<br/>sends ConfigChanged, runs ApplyConfig"]:::note
    SKey -.- SPath["Auctions.AH.IsOpen<br/>SetState: sends StateChanged<br/>only on a real change"]:::note
    subgraph Legend
        L1[("saved variable")]:::core
        L2[["runtime table"]]:::runtime
        L3["group table"]:::fixed
        L4(["value"]):::decision
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    classDef note fill:none,stroke-dasharray:3 3
    style Saved fill:none
    style Runtime fill:none
    style Legend fill:none
```
- **Enums** follow Blizzard's `Enum` style (`Key = integer`) wherever a boolean cannot express the state. Each enum is defined at the top of the file that uses it and appended to `Auctionite.Enums` when that file loads, so a module's enums exist only while it is loaded.

## 7. AuctioniteFrame

- **Structure in XML, behaviour in Lua.** `Frames/Templates.xml` declares structure and parent keys (a contract the Lua relies on).
- **Blizzard templates are wrapped** (`Auctionite*Template`), not copied: restyling one Blizzard piece is a single-node edit, and no Lua names a Blizzard template directly. One verified template per widget, no fallback chains.
- **Registry plus factory** (`Widgets:Register`, `Widgets:Create`), one options convention (`Widgets.Finish`), one event convention (`On`, `Emit`). `HookScript`, not `SetScript`, so templates' own scripts keep working.
- **Virtualized lists** (`ScrollTable`, `TreeGroup`) on Blizzard's ScrollBox; rows are pooled, so initializers are idempotent.
- **No dependency on AuctioniteAuctions:** `Gallery` and `ItemButton:SetItemKey` look up `Auctionite.Module.Auctions.AH` when called.

## 8. AuctioniteAuctions

### 8.1 AuctionFrame: overlay, not replacement

```mermaid
flowchart TD
    subgraph AHF["AuctionHouseFrame: Blizzard, load on demand"]
        Kept["kept: window chrome, tab buttons,<br/>money display, UI panel logic"]:::fixed
        Content["content frames of each display mode<br/>BrowseResultsFrame, ItemSellFrame, ...<br/>hidden while AuctionFrame is on"]:::fixed
        subgraph Overlay["AuctionFrame overlay: unnamed, inset by Layout"]
            Buy(["BuyTab"]):::toggle
            Sell(["SellTab"]):::toggle
            Own(["AuctionsTab"]):::toggle
        end
    end
    Hooks{{"post-hooks, installed once:<br/>SetDisplayMode, OnShow"}}:::event --> Refresh["Refresh: hide Blizzard content,<br/>show the selected tab's container"]:::core
    Refresh -->|"TabShown, TabHidden"| Overlay
    Tabs[["Tabs: each builder draws one owned panel<br/>into each container, once"]]:::runtime --> Overlay
    subgraph Legend
        L1["Blizzard frame"]:::fixed
        L2(["Auctionite container"]):::toggle
        L3{{"hook"}}:::event
        L4["AuctionFrame code"]:::core
        L5[["Tabs code"]]:::runtime
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef planned fill:#DDDDDD,stroke:#000,color:#000,stroke-dasharray:5 5
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef error fill:#D55E00,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    classDef note fill:none,stroke-dasharray:3 3
    style AHF fill:none
    style Overlay fill:none
    style Legend fill:none
```

- **Hook, never replace:** `hooksecurefunc` and `HookScript` only. Replacing methods of a UI panel taints the panel manager.
- **Lazy attachment:** `TryAttach` runs from `OnEnable`, the Blizzard addon's `ADDON_LOADED` and `AUCTION_HOUSE_SHOW`, and does nothing until `AuctionHouseFrame` exists.
- **Tab from the selected index,** not the display mode: item and commodity buy have no tab of their own, but the Buy tab stays selected.
- **Restoring** shows the current display mode's frames directly, because `SetDisplayMode(sameMode)` returns early.
- **Layout insets** are derived from Blizzard's anchors and saved; `/nite layout` tunes them.

### 8.2 AH

Thin and faithful: each wrapper forwards to the `C_AuctionHouse` function of the same name with Blizzard's argument shapes. Convenience only where Blizzard's split is awkward (commodity vs item results and deposits). Categories are converted from Blizzard's own category data, never rebuilt from item classes. `AH:OnInitialize` reads the interaction state because the module loads from inside `AUCTION_HOUSE_SHOW`. The backend switch ([section 3](#3-one-codebase-for-every-client)) keeps one codebase for clients with and without `C_AuctionHouse`.

### 8.3 ScanData, Scan and Stats

ScanData owns `AuctioniteDB`. Scan and Stats will be `Scan.lua` and `Stats.lua` next to it.

- **House key:** scan data is kept per realm and auction house: `AuctioniteDB.ScanData[houseKey]`, where the house key is `Util.GetRealmKey()` and the house, as in `Firemaw-Horde`. On Forever the realm name is empty and the realm ID 0, so the realm part is the region (`US-Alliance`). Why: a fallback on the empty name, not on the game type, keeps working if Forever gets realms. The house is `Shared` on clients with one house per realm, and `Alliance`, `Horde` or `Neutral` on clients that split houses by faction. `Auctions.AH` sets it when the Auction House opens (State `Auctions.AH.House`); before that, the player's home house is used. Why: on clients with faction houses, Alliance, Horde and neutral prices differ, and one table per realm mixed them.
- **Retail commodities:** commodities (stackable goods such as herbs, ore and potions) trade on one Auction House per region on Retail since patch 9.2.7 (Wowhead, **verify in game**), so their key is the region and `Commodity` (`US-Commodity`); gear and pets stay under the realm house key. `AH:GetItemHouseKey(itemKey)` picks the house from `C_AuctionHouse.GetItemKeyInfo(itemKey).isCommodity` and returns nil while the client has no data for the item. Forever is keyed by region already and keeps its faction houses. Why: one table per connected realm would hold its own copy of the same region-wide prices, and data from guild members on other realms of the region could never merge. Item keys and ScanData do not change; a commodity house is one more house key.
- **Which clients split houses:** TBC Anniversary and Forever have Alliance, Horde and neutral houses (checked in game); Classic Era has them too (player guides). Mists Classic is assumed to, as the original expansion did (**verify in game**). Retail has been cross-faction since Warlords of Draenor; Retail and unknown clients count as one shared house. A neutral house is detected by an auctioneer without an Alliance or Horde faction: `UnitFactionGroup("npc")` returns nil for a goblin auctioneer (checked in game on TBC Anniversary and Forever).
- **Item key:** inside a house, an item variant is one string with the same shape on every client: `itemID:itemLevel:itemSuffix:battlePetSpeciesID` with trailing zero fields dropped (`2589`, `15210:0:1185`, `82800:0:0:39`). The Modern backend builds it from Blizzard's `ItemKey` (`AH.ItemKeyToString`), the Legacy backend from the item link (`AH.ItemKeyFromLink`, link layout checked in game on TBC Anniversary). On Forever the link has no suffix in field 7: the random suffix is a bonus ID with a different number (`item:9747::::::::13:1484::1:1:12719:...` for `itemSuffix` 14301, checked in game), while the browse `ItemKey` carries `itemSuffix` and `itemLevel`. So Modern keys never come from links; a scan that reads replicate rows, which give only a link, cannot tell suffixes apart that way. Retail is likely the same (not checked). Stats groups variants by the `itemID` prefix when it wants all of them. Why: item levels, random suffixes ("of the Bear") and battle pet species sell at different prices, and every caged pet shares one itemID; one flat string keeps Sync's index unchanged and the saved table small.
- **Time series:** scan data is a time series per item and source. Each scan adds one point (`Time`, `MinPrice`, `MedianPrice`, `Quantity`, `Auctions`; `ScanData.PointFields`); a point never changes and is identified by item, source and `Time`. A series is stored as parallel arrays, one per field. Why: a scan is a snapshot in time, history is what Charts and Stats need, and immutable points let Sync ask for only what it is missing. Parallel arrays need one Lua table per field instead of one per point, so a long history takes far less memory and saved-file space. The median resists one underpriced or absurd listing; quantity and listings show how deep the market is.
- **Retention:** a setting (`AuctioniteCFG.Auctions.ScanData.Retention`). `Tiered`, the default, keeps every point for `RawDays` (7), then the last point of each day up to `DailyDays` (90), then the last point of each week; `All` keeps every point. Thinning keeps real points, never averages, and a point the rule would drop at once is not stored. Reads take a timeframe (`ScanData:GetPoints(houseKey, itemKey, from, to)`) so callers never copy a whole series unless they ask for it. Why: saved variables load at every login, and as an unverified estimate 20,000 items scanned daily for 90 days is about 144 MB in memory; keeping real points means what remains is exact. `All` is there for players who want every scan and accept the size.
- **Packed history:** points older than a day are sealed into one string per series (`Packed`), newest point first: the first record is the newest packed point as it is, each later record the next older point as base-36 differences (newer minus older), a difference of 0 written as nothing (`snlhds,2j1s,2kz8,6,5;1uo0,-5eg,-83o,2,2`). Points of the last day stay in the arrays. The seal age is a constant, not a setting, and does not change retention: packed points past `RawDays` are thinned to daily at the next weekly re-thin. Sealing puts the new points in front and rewrites only the old first record as differences; the rest of the string is kept. `Prune` seals at every login and re-thins packed points (unpack, thin, seal) once a week or after a retention change; a point not newer than the newest packed point unpacks its series until the next `Prune`. `GetPoints` decodes from the newest packed point and stops at the start of the timeframe, and the newest point is always in the arrays. Why: measured on the real Forever dump (7,206 items, 111 points each, projected), arrays take 75.5 MB; packing past `RawDays` took 32.0 MB, most of it the raw week still in arrays, and packing past a day 19.0 MB (packed text 8.6 MB). Adding a point stays a table insert, and a day in the arrays keeps late points of today (a second scan, a relayed point) from unpacking the series. Stats reads a recent timeframe of every item, so the newest points come first: on that data the last 7 days of every item read in 0.40 s of Lua, against 1.0 s when blocks were oldest first; the whole history of every item takes 1.4 s. Callers that read every item batch it over frames. Re-thinning decodes and encodes every block (2.9 s of Lua on that data, spread over frames), so it runs weekly; meanwhile at most a week of daily points waits to become weekly. In game on Forever, with 7,000 generated series of 111 points: arrays 103 to 108 MB of total Lua memory; packing past `RawDays` 34.7 MB, packing past a day newest first 18.3 MB. With the current layout the first `Prune` took 3.3 s of CPU over 789 frames and a re-thin 4.7 s over 1,095 frames, peak frame 7.3 ms, with no stutter, and memory did not grow across re-thins. WoW reads `tonumber(s, 36)` only up to 2^32 - 1 (checked in game on Forever), so values are parsed six digits at a time.
- **Provenance:** each house keeps the player's own scans in `Local[itemKey]` and received points in `Remote[itemKey][scanner]`, where the scanner is the character that scanned them, not the peer that relayed them. Scan writes only `Local` (`AddLocal`), Sync writes only `Remote` (`AddRemote`), and Stats reads both. Why: local scans must never be overwritten by received data, and keeping each scanner apart lets Stats weight remote data lower and reject a scanner whose prices are off.
- **Scans:** the points of one source (`Local` or one scanner) that share a `Time` are one scan. ScanData indexes them per item class (`GetScanIndex`, `GetScans`, `GetScanPoints`) for the points younger than `RawDays`, built on first use and updated by `AddLocal` and `AddRemote`. The item class comes from `GetItemInfoInstant`, which reads the client's item database without a server query; an item the client does not know is class -1. Why: Sync lists, asks for and checks whole scans per class, and points younger than `RawDays` are never thinned, so every copy of such a scan holds the same points.
- **Old data:** `AuctioniteDB` version 1 (one entry per item, no sender) is dropped on load, and data under a bare realm key is no longer read. `Remote` series written by 0.4.3 and older are keyed by the peer the points came from, not the scanner; they stay until thinned. Saved variables get real migrations from 1.0 on.

```mermaid
flowchart TD
    Show(["AUCTION_HOUSE_SHOW"]):::event --> Split{"client splits houses"}:::decision
    Split -->|"no: Mainline, unknown"| Shared["Shared"]:::fixed
    Split -->|"yes: Vanilla, TBC, Forever, Mists"| Npc{"UnitFactionGroup of the auctioneer"}:::decision
    Npc -->|"Alliance or Horde"| Faction["that faction"]:::fixed
    Npc -->|"anything else"| Neutral["Neutral"]:::fixed
    Shared & Faction & Neutral --> State[["State Auctions.AH.House"]]:::runtime
    State --> Key["AH:GetHouseKey<br/>realm key - house"]:::core
    Home["AH:GetHomeHouseKey<br/>player's own faction or Shared"]:::core
    Item["AH:GetItemHouseKey<br/>an item's house"]:::core --> Commodity{"Retail commodity"}:::decision
    Commodity -->|"yes"| Region["region - Commodity"]:::fixed
    Commodity -->|"no"| Key
    Key --> SD[("AuctioniteDB.ScanData[houseKey]<br/>Local, Remote[scanner]: time series")]:::core
    Region --> SD
    Home --> Sync(["Sync.Exchange"]):::toggle
    Home -.->|"before the first open"| Key
    subgraph Legend
        L1(["client event"]):::event
        L2{"choice"}:::decision
        L3["house"]:::fixed
        L4[["runtime state"]]:::runtime
        L5["core step or saved data"]:::core
        L6(["toggleable component"]):::toggle
    end
    classDef core fill:#0072B2,stroke:#0072B2,color:#fff
    classDef fixed fill:#56B4E9,stroke:#000,color:#000
    classDef toggle fill:#E69F00,stroke:#000,color:#000
    classDef event fill:#009E73,stroke:#000,color:#000
    classDef decision fill:#F0E442,stroke:#000,color:#000
    classDef runtime fill:#CC79A7,stroke:#000,color:#000
    style Legend fill:none
```

## 9. Settings (core)

AuctioniteConfig was merged into the core, so settings exist from login without any module and the "Auctionite" Settings category is always listed. `Config.lua` creates the page on `Initialized` (clients without the Settings API get no page) and implements `/nite config` over `AuctioniteCFG` with dotted paths; setting `<Module>.<Component>.Enabled` goes through the component toggle so `OnEnable` / `OnDisable` run. The cost: the core is no longer frame-free (one XML template).

## 10. AuctioniteSync

Peer-to-peer sync of AuctioniteAuctions' scan data over addon messages, with no server. Load-on-demand right after AuctioniteAuctions, because the data lives there.

- **The unit is a scan.** Sync exchanges whole scans (ScanData's scans: one scanner, one `Time`), one item class at a time, never single points. A received point is stored under its scanner (`ScanData:AddRemote`) and never replaces a local scan. Why: a scan is what a scanner produces and never changes once its points are older than the scan, so any peer holding a copy can serve it, a peer can tell what it is missing by listing scans, and a whole copy can be checked against one hash.
- **Window:** scans from the last `WindowDays` (7), never further back than ScanData's `RawDays`. Older history stays local. Why: past `RawDays` points are thinned, so two copies of one old scan would differ and could not be checked.
- **Inventory:** each peer announces on GUILD and PARTY/RAID the scans it holds in the window: its own with a point count and hash per item class, and those of other scanners with counts only. It announces 15 to 45 s after enabling, every `AnnounceInterval` (900 s), 60 s after a scan of its own and 30 s after its group grows.
- **Trust comes from the scanner's hash.** A copy is stored only if it hashes like the scanner announced: SHA-256 over house, scanner, time, class and the records sorted by item key, of which 16 bytes are sent. Hashes count only from an inventory the scanner sent itself, whose sender the server stamps (believed, not checked in game). A scan whose scanner was not heard this session is not accepted. Why: any peer may pass a scan on, so data keeps flowing while its scanner is offline, but no peer can change a scan or announce one in another player's name. The hash does not catch a scanner who reports false prices in its own scan; that is for Stats (corroboration across scanners). No client API has a hash function (`C_EncodingUtil` offers compression, base 64, hex, CBOR and JSON), so SHA-256 is written in Lua on the `bit` library, and the same digest comes out whether `bit` returns signed or unsigned numbers. 16 bytes are enough against forgery of scan data and keep inventory messages short. Its speed in game is not measured yet.
- **Asking:** 5 s after an inventory and every 30 s, a peer asks for each missing scan and class with a Want on the channel the holder announced on, naming one holder: the scanner first, else another peer holding the same number of points (only a whole copy can match the hash). A want not answered in 120 s goes to another holder. A peer that alone sent a copy that failed its hash is not asked again this session.
- **Sending:** a holder collects the wants addressed to it for 3 s. A scan two or more peers want goes out once on the channel, so everyone who wants it reads it there; a scan one peer wants is whispered. Why: in a guild, many peers miss the same new scan, and one broadcast costs what one whisper does.
- **Filters:** `Classes` (such as `"2,4.1"`: class 2, subclass 1 of class 4; empty for every class) and `MinItemLevel`. The class decides what is asked for; subclass and item level only narrow what is stored. An item whose level the client does not know yet is kept. Why: the hash covers a whole class, so a copy must arrive whole to be checked. A filtered copy is not a whole copy, so its holder is never asked for it.
- **Caps:** a scanner on the player's ignore list (`C_FriendList.IsIgnored`) is skipped and messages from ignored peers are dropped; a scan with more points than 1.5 times the item keys seen in the house (at least 50,000, a guess not measured on Retail) is skipped; per scanner and server day only the newest `MaxScansPerDay` (8) scans count. Scans outside the caps are not asked for, not stored and not offered on, and `Prune` removes ignored scanners' points. Why: a guild member could otherwise fill everyone's saved variables and the message throttle with made-up scans; the ignore list is the player's own judgement, from the game. Battle.net blocks are not used because they need a Battle.net account ID, which a character name does not give.

```mermaid
sequenceDiagram
    participant A as Scanner A
    participant G as Guild channel
    participant B as Peer B
    participant C as Peer C
    participant D as Peer D
    A->>G: I: A's scans, count and hash per class
    G-->>B: inventory
    G-->>C: inventory
    B->>G: W to A: scan, classes
    C->>G: W to A: scan, classes
    Note over A: two peers want the scan within 3 s
    A->>G: S: the scan's points, class by class
    G-->>B: points
    G-->>C: points
    Note over B,C: a whole copy that hashes like A announced is stored under A
    Note over A: A logs off
    B->>G: I: scans B holds, counts only
    Note over D: heard A's hashes before A logged off;<br/>its want to A got no answer in 120 s
    D->>G: W to B: A's scan
    B->>D: S (whisper): A's scan
    Note over D: checked against A's hash, stored under A
```
- **Protocol:** prefix `AuctioniteSync`; text messages `<code>3~<houseKey>~` followed by `~`-separated fields: `I` inventory (`scanner~time,class:count:hash,...`), `W` want (`holder~scanner~time,class,...`) and `S` scan (`scanner~time~class~itemKey,MinPrice,MedianPrice,Quantity,Auctions;...`, records without a time). Numbers are ScanData's base 36, exact above 2^32; `~` because `|` is the chat escape character. Version 3; version 2 (newest point per item, leaf checksums) is not understood any more, so 0.4.3 peers do not sync with later ones.
- **One house:** Sync exchanges the player's home house (`AH:GetHomeHouseKey()`) and ignores messages and updates for any other house. A neutral house the player visits is scanned but not synced. Why: peers of one faction share one data set, and the home house is known from login, before any Auction House opens.
- **Throttling:** token bucket (burst 8, 1 message per second), inventories and wants before scan transfers, transfers encoded when they reach the front and capped (`MaxQueue`). Sending pauses in combat, in instances and during chat messaging lockdown.
- **Measured** in `tests/test_sync.lua`: three peers with two scans of 300 items each all hold both after 70 s and 52 messages. On Forever dump data protocol 2 fit about 9 records per message (24 bytes each), about 800 messages and 13 minutes per scan; protocol 3 records carry no time, so a scan takes fewer messages (estimated about 600 and 10 minutes from the record and header sizes, not measured).

## 11. AuctioniteCharts

The starting point for the Charts feature.

- **Braille** characters (U+2800 to U+28FF) are 2x4 dot cells; the 256 glyphs are precomputed as UTF-8 because the client's Lua has no UTF-8 helper. Empty cells use U+2800 so columns align.
- **Font:** a subset of DejaVu Sans with only the braille block is bundled (the game's fonts are not known to contain braille glyphs; DejaVu Sans Mono has none). Applied per FontString, because a named `<Font>` object would add a global.
- **Size from the parent container:** `setAllPoints` in the template, re-measured on `OnSizeChanged` and `OnShow`.
- **One colour per braille character;** overlapping series share it.
- `Braille.lua` is plain Lua so it is tested outside the game.

## 12. Conventions

- **Comments only for nuances and traps, prefixed `WARN:`.** Descriptions belong in [docs/api/](docs/api/core.md). Section dividers in long files stay.
- **No Ace3 and no third-party code;** an MIT-licensable library only if truly needed. The bundled font is data under its own license; Pawn (Upgrades) would be called at runtime, never bundled.
- **Hook, never replace** Blizzard functions and scripts.
- **Documentation is checked against the code and the dump,** and uses the terms core, module and component strictly.
- **Names:** one rule per kind of name.
  - Functions and methods are PascalCase: `SetConfig`, `chart:SetSeries`.
  - Tables that name a type or group code are PascalCase: the `Auctionite` global and everything on it (`Auctionite.Config`, `Auctionite.Util`), modules, components, mixins, classes (`Braille`, `Canvas`), enums, and what a file exports on its module or component (`Chart.Palette`, `Chart.FontPath`).
  - Data keys are PascalCase: saved variables, config, State, enum values, and plain records without methods (`Available` entries, scan entries, sync messages, chart series). Each saved variable's `version` is lowercase.
  - Object fields are camelCase: what an object keeps about itself at runtime, such as the component fields (`isEnabled`, `fullName`, `config`), a chart's `series` and `canvas`, and Sync's `sessions` and `houseKey`.
  - Frame children set by `parentKey` are PascalCase (`chart.Text`), like Blizzard's.
  - Option tables passed to a function have camelCase keys, like parameters: `NewComponent(name, { deps = { ... }, toggleable = true })`.
  - Locals and parameters are camelCase. File-level constants are UPPER_SNAKE: `PUMP_INTERVAL`.
  - Messages are PascalCase (`TabShown`), commands lowercase (`/nite sync`); WoW events keep Blizzard's ALL_CAPS.
  - Global names start with `Auctionite`: frames, templates and saved variables (`AuctioniteWindow`, `AuctioniteChartTemplate`, `AuctioniteCFG`).
  - Files: Lua files are PascalCase, one per component (`AuctionFrame.lua`); XML goes in `Frames/`; tests are `tests/test_<area>.lua`; shell and PowerShell tools are kebab-case (`tools/build-zip.sh`, `tools/link-addons.ps1`); files in `docs/` are lowercase kebab-case, root docs uppercase (`DESIGN.md`).

  Why: object fields were split about evenly between camelCase and PascalCase, so a reader could not tell a field from a method or from saved data. camelCase sets an object's own state apart from methods and data, which stay PascalCase as in Blizzard's API, and matches the component fields the core already had. `parentKey` children stay PascalCase because they sit next to Blizzard's own children on the same frames.

## 13. Known limitations

- **Not run in game.** Checked with `luac -p`, XML parsing, the plain-Lua tests in `tests/` and the Forever dump.
- **Classic Era and TBC Anniversary:** no Auction House backend or overlay yet.
- **MoP Classic:** no dump of its own in the project; **verify in game**. The Interface numbers in the tocs must be kept current.
- **Categories need one Auction House visit** after login.
- **Load triggers and policy** take effect after `/reload`.
- **The `[Name]` colour `0F0C11`** in the module tocs is nearly black on the addon list.

## 14. Decisions that changed

| Before | Now |
|---|---|
| "Module" meant a piece of an addon; the core held widgets, the main window, scan data and the Settings page. | Strict terms: core, module (addon), component. The core only loads modules and runs the slash command; widgets moved to AuctioniteFrame and scan data to AuctioniteAuctions. |
| `Auctionite.Module[name]` for pieces such as `AH`. | `Auctionite.Module[Name][Component]`, for example `Auctionite.Module.Auctions.AH`. |
| Core alias `Nite` via the addon namespace. | `Auctionite = {}`; local alias `nite`. |
| Frames unnamed where possible (v0.3.0 draft); Escape could not close windows. | Every frame named except the Auction House overlay; windows close with Escape. |
| Component files under `Components/`, several components per file. | One `.lua` file per component, directly in the module folder. |
| Runtime flags on components and the core (`AH.isOpen`, `AuctionFrame.activeTab`, `Auctionite.LoggedIn`). | `Auctionite.State`, written with `SetState`, observable through `StateChanged`. |
| Both saved variables in the core. | `AuctioniteCFG` in the core, `AuctioniteDB` in AuctioniteAuctions. |
| A load-on-demand AuctioniteConfig module filled a Settings category the core registered. | AuctioniteConfig merged into the core (`Config.lua`). |
| AuctioniteSync always loaded. | Loads right after AuctioniteAuctions. |
| Overlay component `Frame`. | `AuctionFrame` (AuctioniteFrame is now a module). |
| Each component unregistered its own callbacks and cancelled its own timers, or checked `isEnabled` in every handler. | `self:RegisterEvent`, `self:RegisterMessage`, `self:After`, `self:NewTicker`; the core removes them on disable (redesign step 3). |
| One `RegisterCallback` for WoW and Auctionite events, told apart by ALL_CAPS; `Fire` sent either. | `RegisterEvent` for WoW events; `RegisterMessage` / `SendMessage` for messages declared in `## X-Auctionite-Messages` (redesign step 3). |
| Each component hid its own frames in `OnDisable` (Tabs did not) and checked `isEnabled` in its hooks. | `self:OwnFrame`, `self:Hook`, `self:HookScript`; the core hides and silences them on disable (redesign step 3). |
| Component options were not checked: typos were ignored, and an always-on component could depend on a toggleable one and be switched off by its cascade. | `NewComponent` asserts on option mistakes; the dependency sort skips an always-on component with a toggleable dependency (redesign step 3). |
| Four docs in `Auctionite/`, shipped with the core addon; one 3,500-line API reference. | `DESIGN.md` at the root, the rest in `docs/`, the API split per module. |
| `help` was one sorted list; `/nite modules` colored on/off green and red. | `help` grouped by module; `+ on` / `- off` in sky blue and orange (redesign step 3). |
| Config had no setter; code wrote `self.config` directly and skipped `ConfigChanged` and `ApplyConfig`. `/nite config` could not reach `Enabled` of a component that was never toggled. | `SetConfig` and `GetConfig(path)`; component shortcuts `GetState`, `SetState`, `GetConfig`, `SetConfig` with relative keys (redesign step 3). |
| Every addon named `Auctionite<Name>` was a module. | The name prefix and `## X-Auctionite-Module: 1` in the toc (redesign step 3). |
| Object fields mixed camelCase and PascalCase (`chart.Series`, `Exchange.RealmKey` next to `component.isEnabled`). | Object fields camelCase; methods, data keys, exports and the global PascalCase (redesign step 3). |
| Each component checked for missing client APIs itself (AH warned and its wrappers threw); an `OnEnable` that threw left its component counted as on. | `requires` in `NewComponent` and an unsupported state; a failed `OnEnable` switches the component off (redesign step 4). |
| `Auctions.AH` chose the Modern backend whenever `C_AuctionHouse` existed; AuctionFrame required `C_AuctionHouse`. | The backend follows the game type from `WOW_PROJECT_ID` (`API.Client`); AuctionFrame requires `AH.ModernAPI` (redesign step 4). |
| Forever was assumed to report `WOW_PROJECT_ID` 1 (Mainline); it reports 18, so it got one shared house. | `GameClient.Forever`: Modern backend, faction and neutral houses (redesign step 5). |
| Scan data and Sync were keyed by connected realm only, mixing faction and neutral houses. | Keyed by realm and house (`AH:GetHouseKey`); Sync exchanges the home house (redesign step 5). |
| Scan data was one last-writer-wins entry per item; received data could overwrite the player's own scans. | `Local` and `Remote[itemKey][sender]` per house; Sync writes only `Remote` (redesign step 5). |
| One record per item and source (`Time`, `Price`, `Quantity`). | A time series per item and source in parallel arrays, points `Time`, `MinPrice`, `MedianPrice`, `Quantity`, `Auctions`; Sync protocol version 2 (redesign step 5). |
| Scan history was kept as arrays only, 99 bytes per point (75.5 MB projected for Forever). | Points older than a day packed into one delta base-36 string per series, newest first, 19.0 MB on the same data (redesign step 5). |
| Retail commodities would have been kept per connected realm, though they trade region-wide since patch 9.2.7. | A region commodity house key, as in `US-Commodity` (redesign step 5). |
| The realm key was empty on Forever, which has no realms, so its house key was `-Alliance`. | The region stands in for the realm, as in `US-Alliance` (found in game, redesign step 5). |
| Sync sent the newest point per item, found differences with 256 leaf checksums, and stored points under the peer they came from, so a relayed point was stored once per relaying peer. | Sync exchanges whole scans listed by inventory, stores them under the scanner, and accepts a copy only if it matches the scanner's SHA-256 hash; protocol version 3 (redesign step 5, decisions 4 and 5). |
| Whispers were trusted from peers with an open session, at most `MaxSessions`. | Trust comes from the scanner's hash, with caps per scanner and day and the game's ignore list (redesign step 5, decision 5). |
| Cata Classic was a supported client (game type 4, Interface 40402, Modern backend, split houses). | Removed, with `INFO:` comments where it was; Blizzard does not provide the client (redesign step 5). |
| Retail-only (v0.1.0) or Forever-only (v0.2.0) code. | One codebase for Retail, Forever, TBC Anniversary, MoP Classic, Classic Era, with wrappers and an AH backend switch. |
| v0.2.0: categories from item classes, tab from display mode, fallback template chains, many small files. | Checked against the Forever dump (see the v0.2.0 history in git). |
