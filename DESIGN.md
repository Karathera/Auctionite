# DESIGN

Design decisions for Auctionite: *why* it is built the way it is. API reference: [docs/api/](docs/api/core.md) (Auctionite, one file per module) and [docs/blizzard-api.md](docs/blizzard-api.md) (Blizzard). Planned work: [docs/todo.md](docs/todo.md). There is no README; this file is the entry point.

Priorities when decisions conflict, in order: **accuracy, readability, clarity, modularity**.

## 1. Terms

| Term | Meaning |
|---|---|
| **core** | The `Auctionite` addon. It creates the `Auctionite` global, loads modules and runs the `/auctionite` command (`/nite` is an alias). It also keeps the API wrappers and `Util` that more than one module uses, and the Auctionite settings (Settings page and `/nite config`). |
| **module** | An addon named `Auctionite<Name>`, loaded by the core if it is installed: AuctioniteFrame, AuctioniteAuctions, AuctioniteCharts, AuctioniteSync. It registers itself at `Auctionite.Module[Name]` and appends its commands to `/auctionite`. |
| **component** | A piece inside a module, at `Auctionite.Module[Name][Component]` (for example `Auctionite.Module.Auctions.Scan`). |

## 2. Purpose

Auctionite is a toolkit for building your own Auction House UI:

1. **AuctioniteAuctions** hooks Blizzard's Auction House window and replaces the content of its three tabs (buy, sell, auctions) with containers that are **empty on purpose**: you design the UI. It also wraps the Auction House API and stores scan data; Scan and Stats will live there.
2. **AuctioniteFrame** ships the widget toolkit you build that UI with, a widget gallery, and the Auctionite window.
3. **AuctioniteCharts** and **AuctioniteSync** add braille charts and peer-to-peer price sharing.
4. The **core** loads all of them and provides the settings.

Who builds what is tracked in [todo.md](docs/todo.md).

## 3. One codebase for every client

Auctionite runs unchanged on **Retail, WoW Forever, Cata / MoP Classic and Classic Era and TBC Anniversary**. There are no per-client copies of any file.

- **Wrappers:** Blizzard functions that differ between clients are resolved once, at file load, behind a wrapper. Wrappers that more than one module needs live in the core (`Auctionite.API`: addon functions, realm list, item quality colour); module-specific ones live in their component (chat in `Sync.Exchange`, the Auction House in `Auctions.AH`). There are no `pcall` chains around verified APIs.
- **Backends:** where clients differ in whole systems, a component selects a backend. `Auctions.AH` uses `C_AuctionHouse` (`Modern`) on Retail, Forever and Cata / MoP Classic. Classic Era and TBC Anniversary have the legacy Auction House API (`Legacy`); that backend and an overlay for its `AuctionFrame` are not written yet ([todo.md](docs/todo.md)), so on those clients AuctioniteAuctions loads, warns, and leaves Blizzard's Auction House alone.
- **Missing APIs switch a component off, not the addon.** A component lists the client globals it needs in `requires` (`requires = { "C_AuctionHouse" }`, dotted paths allowed). The core checks them once, when the component is created. If one is missing, the component is unsupported: it is not initialized or enabled, cannot be toggled on that client, its dependants are unsupported too, and `/nite modules` shows `x unsupported (needs C_AuctionHouse)`. It is not reported as an error, because it is expected on that client. Small differences still go behind a wrapper with a fallback; `requires` is for a feature that cannot work without the API. AuctionFrame requires `C_AuctionHouse`, so on Classic Era and TBC Anniversary the overlay, Tabs and Debug are unsupported while AH and ScanData run. Why: a component that hits a missing API at runtime errors on every use, and each component checked for itself in its own way (AH warned, its wrappers threw); one declared list lets the core skip it cleanly and tell the player why.
- **Templates are checked before release, not at runtime.** Every Blizzard template Auctionite inherits must exist in every client's dump; `tools/check-dumps.sh` checks it. Why: the templates a client has are fixed by its build, so a check against each dump before release finds a missing one before a player does, at no cost at runtime. `C_XMLUtil.GetTemplateInfo` exists in every dump, so `requires` could check templates at runtime if a template ever differs between builds of one client.
- **A failing `OnEnable` switches its component off.** The core releases what it registered, keeps it off and shows `! error (OnEnable error)` in `/nite modules`; `/nite enable` or `/reload` tries again, a cascade does not. Why: the error was caught, but the component counted as on while half set up.
- **Load-time safety:** code that runs when a file loads must not touch an API that some client lacks (a test caught `Enum.AuctionHouseTimeLeftBand` being indexed at load on clients without `C_AuctionHouse`).
- **One toc per addon** with one comma-separated Interface line: `## Interface: 11509, 16001, 20506, 40402, 50500, 120107` (Classic Era, Forever, TBC Anniversary, Cata Classic, MoP Classic, Retail). The Classic Era, Forever, TBC Anniversary and Retail numbers come from the dump versions (1.15.9, 1.60.1, 2.5.6, 12.1.7); Cata and Mists have no dump of their own and are **verify in game**. The line is updated when a client patches. Whether every client accepts a comma-separated line is **verify in game** (Blizzard's tocs in the dumps carry placeholder numbers); a client that does not only shows the addons as out of date. Why: one file per addon to maintain. Per-client tocs (`_Mainline`, `_TBC`, `_Classic`, as Blizzard uses) would repeat the same file list five or six times, and no client needs a different file list yet.
- **Source of truth:** Blizzard-facing code is checked against `BlizzardInterfaceCode_forever_1_60_1_71037.zip` (WoW Forever 1.60.1, build 71037). Other clients have no dump in the project, so their behaviour is **verify in game**.

| Difference | Handling |
|---|---|
| `C_AddOns` vs legacy globals | `local AddOns = C_AddOns or _G`; each function bound once in `Auctionite.API`. |
| `GetAddOnEnableState` argument order `(name, character)` vs `(character, name)` | `API.IsAddOnDisabled`. |
| `DoesAddOnExist` only on newer clients | Falls back to `GetAddOnInfo(name)` returning a `nil` name. |
| `IsAddOnLoaded` returns `loadedOrLoading, loaded` on newer clients | `API.IsAddOnLoaded` returns the first value only. |
| `LoadAddOn` return values differ | Only the first value is tested. |
| `C_AutoComplete.GetAutoCompleteRealms` vs the deprecated global | `C_AutoComplete` first. |
| `C_Item.GetItemQualityColor` vs the global | `C_Item` first. |
| `C_ChatInfo` vs globals; `SendAddonMessage` returns nothing, a boolean or `Enum.SendAddonMessageResult` | Normalized to `Enums.SyncSendResult` in `Sync.Exchange`. |
| `C_AuctionHouse` vs the legacy Auction House API | `Auctions.AH` backend switch. |

Addon state is decided in a fixed order: exists, loaded, disabled, load-on-demand, otherwise unloaded. `IsAddOnLoaded` is false for both disabled and unloaded load-on-demand addons, and a disabled load-on-demand addon must not be reported as loadable. `GetAddOnInfo` is not used for state because its return shape and reason strings changed across clients.

## 4. Layout

```
Auctionite/            core: Core.lua, Config.lua, Frames/ConfigPanel.xml; saved variable AuctioniteCFG;
                       DESIGN, API_*, TODO
AuctioniteFrame/       module, load on demand: Frames/Templates.xml, Widgets.lua, Gallery.lua,
                       Window.lua
AuctioniteAuctions/    module, load on demand: Frames/AuctionFrame.xml, AH.lua, AuctionFrame.lua,
                       Tabs.lua, Debug.lua, ScanData.lua; saved variable AuctioniteDB
AuctioniteCharts/      module, load on demand: Braille.lua, Chart.lua,
                       Frames/Chart.xml, Fonts/
AuctioniteSync/        module, load on demand: Protocol.lua, Exchange.lua
tests/                 plain Lua 5.1 tests with a WoW API mock (not shipped)
```

```
Auctionite (core: module loader, /auctionite, settings)
 ^ every module: ## Dependencies: Auctionite
 |-- AuctioniteFrame      Widgets, Gallery, Window                load on demand
 |    ^
 |    '-- AuctioniteAuctions  AH, AuctionFrame, Tabs, Debug,       load on demand
 |         ^                  ScanData (Scan, Stats to come)      (AUCTION_HOUSE_SHOW)
 |         '-- AuctioniteSync     Exchange                        load on demand
 |                                                                 (after AuctioniteAuctions)
 |-- AuctioniteCharts     Chart                                   load on demand
 '-- AuctioniteUpgrades   planned; needs Pawn
```

- **The core is small:** the `Auctionite` global, the module and component system, the loader, the slash command, the shared API wrappers and `Util`, `AuctioniteCFG`, and the settings (`Config.lua`, `Frames/ConfigPanel.xml`). Settings live in the core so they exist without any module; every other frame lives in a module.
- **Optional features are leaves.** Nothing in Auctionite may require an optional feature. Code that uses one checks that it is loaded or enabled and works without it. A leaf is its own module when it is large, needs another addon (Upgrades needs Pawn) or uses the network (Sync), so it can be turned off in the addon list. Otherwise it is a toggleable component (`/nite disable`), like Scan and Stats. Shared code is always on: the core, AuctioniteFrame, and AuctioniteAuctions with AH and ScanData.
- **One file per component, flat.** Each component is one `.lua` file named after it, directly in its module folder (`AuctioniteAuctions/Tabs.lua` is the Tabs component). The first file in the module's toc registers the module. Helper libraries that are not components stay separate (`Braille.lua` for Chart, `Protocol.lua` for Exchange) so they can be tested in plain Lua.
- **Only XML and data are nested:** XML in `Frames/`, the font in `Fonts/`.
- **Documentation stays outside the addon folders,** so it is never shipped. `DESIGN.md` (decisions) is at the repo root, next to `LICENSE`. `docs/api/` has the Auctionite API, one file per module (`core.md`, `frame.md`, `auctions.md`, `charts.md`, `sync.md`); `docs/blizzard-api.md` the Blizzard APIs; `docs/todo.md` the plans. Why: other programmers open only the file for the module they work on, and GitHub shows `docs/` next to the code.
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

- **Discovery:** a module is an addon whose name starts with `Auctionite` and whose toc has `## X-Auctionite-Module: 1`. The core scans the addon list for both.
- **Always loaded by default;** load-on-demand where it makes sense: AuctioniteFrame and AuctioniteCharts load when something needs them, AuctioniteAuctions when the Auction House opens, AuctioniteSync right after AuctioniteAuctions (it needs its scan data).
- **What a module offers is declared in its toc** (see Toc fields below), so the core knows it before the module loads.
- **One initialization path:** `ModuleLoaded` is idempotent and is reached both from `LoadModule` and from the client's `ADDON_LOADED`, so the design does not depend on whether `ADDON_LOADED` is dispatched inside `LoadAddOn`.
- **No nested loads:** a load triggered by another addon's `ADDON_LOADED` (AuctioniteSync after AuctioniteAuctions) waits one frame, because that event can arrive while the client is still inside `LoadAddOn`.
- **Bad dependencies stay local:** a component with an unknown or circular dependency, or an always-on component that depends on a toggleable one, is reported and skipped instead of asserting, which would abort `ADDON_LOADED` handling for every module.
- **Option mistakes fail at the call.** `NewComponent` asserts on an unknown option key, on `enabledByDefault = false` without `toggleable`, and on `Enabled` in `defaults`. These are visible in the call itself, so the Lua error points at the line that made them.

#### Toc fields

The core reads these from every installed module at login, loaded or not.

- `## X-Auctionite-Module: 1` marks the addon as a module. Why: the `Auctionite` name prefix alone would let a foreign `Auctionite...` addon be loaded by the load triggers.
- `## X-Auctionite-LoadOn:` lists load triggers: ALL_CAPS tokens are events, other tokens are addons whose `ADDON_LOADED` triggers the load. A load-on-demand module without triggers follows the core setting `ModuleLoadPolicy`. Why: the triggers stay with the module, so adding a module never touches the core.
- `## X-Auctionite-Commands:` lists the module's commands. Why: typing `/nite show` loads AuctioniteFrame and then runs the command it registers, and `help` lists commands of modules that are not loaded yet.
- `## X-Auctionite-Messages:` lists the messages the module sends. Registering or sending a name no one declared asserts; a name declared by two modules is reported and the first is kept. Why: a listener can load before the sender or without it (Gallery listens for AuctionFrame's `Attached`), so names declared in Lua would come too late to tell a typo from a message of a module that has not loaded.
- **Failure is quiet:** a failed load is printed once and not retried automatically; a disabled module is not reported.
- **Unloading does not exist** in the client: a loaded addon stays loaded until `/reload`. Disabling its components is how a loaded module is made inert.

### 5.4 Components

Components keep the full lifecycle from v0.2.0:

- `OnInitialize` once when their module loads; `OnEnable` / `OnDisable` on toggles. `OnEnable` never runs before `PLAYER_LOGIN`, because realm and player data are only reliable then.
- **Dependencies** inside a module (`"AH"`) or across modules (`"Auctions.ScanData"`); disabling cascades to dependants. A component may only depend on components of modules loaded before it (declared in `## Dependencies`), otherwise initialization asserts.
- **Toggles** (`/nite enable|disable|toggle <Component | Module.Component>`) store `Enabled` in the component's settings. Each component's saved state is applied once, so a component the user disabled is never re-enabled by a later module load.
- **Only user choices are saved.** Disabling a component switches its dependants off without saving that; they wait for the dependency and come back with it. A command whose component is off says so instead of printing help.
- **Settings take effect at once:** a component that caches settings defines `ApplyConfig`, called after a reset or a `/nite config` change. Changes that need a `/reload` (the module load policy) say so.
- **Commands** registered with a component as owner exist only while it is enabled.
- **The core cleans up handlers and timers.** A component registers them in `OnEnable` with `self:RegisterEvent`, `self:RegisterMessage`, `self:After` and `self:NewTicker`. They run only while it is enabled, and the core removes them on disable, including a disable cascaded from a dependency. `OnDisable` only undoes other work (hiding frames, clearing caches). A forgotten unregister cannot leave a disabled component running.
- **Off hides built UI.** WoW cannot delete a frame or remove a hook before `/reload`, so a component that is off is hidden and inactive. It hands its frames to the core with `self:OwnFrame(frame)`; the core hides them on disable and shows the ones it hid again on enable, before `OnEnable`. Hooks on Blizzard frames go through `self:Hook(object, method, fn)` and `self:HookScript(frame, script, fn)`: one real hook per component and target, installed on the first call, and the handler runs only while the component is enabled. Tab builders draw into a panel the registering component owns, so turning Tabs off hides its tab content and leaves the containers. A hidden frame still gets events registered with `frame:RegisterEvent`, so components use `self:RegisterEvent` instead.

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

Two channels:

- **Events** are WoW's: `RegisterEvent(event, fn, owner?)`. One event frame in the core registers them through `pcall`, and `RegisterEvent` returns `false` when a client does not have the event, so code can branch per client.
- **Messages** are Auctionite's: `RegisterMessage(name, fn, owner?)` and `SendMessage(name, ...)`. Names are declared by the core or in the sending module's toc.

Why two channels: one `RegisterCallback` for both told them apart by casing, so a typo in a message name never fired and gave no error, and `Fire` could fake a WoW event. Now each call says which kind it is, and an undeclared message name asserts.

Handlers are called as `fn(owner, ...)` with an owner, else `fn(...)`; they get the arguments only. They run through `SafeCall` over a snapshot, so one failing handler cannot break the others.

### 5.6 The slash command

`/auctionite`, with `/nite` as an alias. The core provides `help`, `modules`, `config`, `load`, `enable`, `disable` and `toggle`; every other command is appended by a module when it loads (`show`, `gallery`, `layout`, `state`, `sync`). Commands are flat: `/nite <command>`, with one name space for all modules, and a second registration of a name asserts. `help` groups them by module (Core first) and also lists the commands of modules that are not loaded yet. Why flat: commands stay short to type, and the grouped help shows where each command comes from without making every command longer (`/nite frame gallery`).

`/nite modules` shows component state as `+ on`, `- off`, `x unsupported` or `! error`: the sign and the word carry it, and the colors (sky blue, orange, grey, vermillion) only support them. Sky blue and orange stay apart for colorblind readers.

## 6. Saved variables, state and enums

- **`AuctioniteCFG`** (configuration) is declared by the core, so every module's settings exist at login, including those of load-on-demand modules. It is grouped by module and component: `AuctioniteCFG.Auctionite` for the core, `AuctioniteCFG[Module][Component]` for components. The settings UI and `/nite config` are core features too.
- **`AuctioniteDB`** (scan data) is declared by AuctioniteAuctions, where Scan and Stats live; it exists once that module has loaded.
- **Versioned:** each has a positive integer `version` (1) and migration steps keyed by the version they upgrade from (`Auctionite:InitSavedVariable`). A missing or invalid version is treated as new data; a newer version is left untouched with a warning.
- **References stay valid:** `Auctionite.Config` is `AuctioniteCFG`, and `component.config` is the component's table; resets wipe in place.
- **Keys are PascalCase**; `version` is lowercase.
- **Runtime state is not configuration.** `Auctionite.State` holds state that more than one module reads (Auction House open, active tab, logged in; later scan progress). It is never saved, so nothing stale survives `/reload`, and it stays out of `/nite config` and the Settings page. It mirrors `AuctioniteCFG`'s shape (`State.Auctionite`, `State[Module][Component]`), and every write goes through `SetState`, which fires `StateChanged` only on a real change, so modules react to each other without reaching into each other's internals. Private bookkeeping (Sync's queues and sessions, the widget registry) stays on the component.
- **One path scheme for State and config:** `Module.Component.Key` (`Auctionite.Key` for the core), exact case in code. Typed paths in `/nite config` ignore case and are resolved to the exact path. Each side has a getter and a setter: `GetState` / `SetState` and `GetConfig` / `SetConfig`, and a component has shortcuts with keys relative to itself (`self:SetState("ActiveTab", key)`, `self:SetConfig("Layout.Top", 30)`). A component writes only its own state and config; anyone may read. `SetConfig` is the one way to change a setting: it accepts only existing paths and the key's type, sends `ConfigChanged`, and runs `ApplyConfig`. Why: config had no setter, so code wrote `self.config` directly and skipped `ConfigChanged` and `ApplyConfig`, which only ran for `/nite config` and the Settings page; and components built their own State paths from `fullName`. The core cannot tell which component calls `Auctionite:SetState`, so the ownership rule is kept by the shortcuts, not enforced.
- **Enums** follow Blizzard's `Enum` style (`Key = integer`) wherever a boolean cannot express the state. Each enum is defined at the top of the file that uses it and appended to `Auctionite.Enums` when that file loads, so a module's enums exist only while it is loaded.

## 7. AuctioniteFrame

- **Structure in XML, behaviour in Lua.** `Frames/Templates.xml` declares structure and parent keys (a contract the Lua relies on).
- **Blizzard templates are wrapped** (`Auctionite*Template`), not copied: restyling one Blizzard piece is a single-node edit, and no Lua names a Blizzard template directly. One verified template per widget, no fallback chains.
- **Registry plus factory** (`Widgets:Register`, `Widgets:Create`), one options convention (`Widgets.Finish`), one event convention (`On`, `Emit`). `HookScript`, not `SetScript`, so templates' own scripts keep working.
- **Virtualized lists** (`ScrollTable`, `TreeGroup`) on Blizzard's ScrollBox; rows are pooled, so initializers are idempotent.
- **No dependency on AuctioniteAuctions:** `Gallery` and `ItemButton:SetItemKey` look up `Auctionite.Module.Auctions.AH` when called.

## 8. AuctioniteAuctions

### 8.1 AuctionFrame: overlay, not replacement

- Blizzard's `AuctionHouseFrame` keeps the window chrome, tab buttons, money display and UI panel logic; the AuctionFrame component's unnamed overlay frame fills the content area, hides Blizzard's content frames and shows one container per tab.
- **Hook, never replace:** only `hooksecurefunc` (`SetDisplayMode`) and `HookScript` (`OnShow`). Replacing methods of a UI panel taints the panel manager. Hooks are installed once and are inert while the component is disabled.
- **Lazy attachment:** `Blizzard_AuctionHouseUI` is load-on-demand, so `TryAttach` is idempotent and runs from `OnEnable`, the Blizzard addon's `ADDON_LOADED` and `AUCTION_HOUSE_SHOW`. If the frame never appears, nothing attaches and nothing errors.
- **Tab from the selected index,** not the display mode (item and commodity buy are not mapped to a tab, but the Buy tab stays selected).
- **Restoring** shows the current display mode's frames directly, because `SetDisplayMode(sameMode)` returns early.
- **Layout insets** are derived from Blizzard's anchors and saved, with `/nite layout` to tune them.
- **Tabs** holds three empty builders, run once per container, so re-enabling never duplicates UI.

### 8.2 AH

Thin and faithful: each wrapper forwards to the `C_AuctionHouse` function of the same name with Blizzard's argument shapes. Convenience only where Blizzard's split is awkward (commodity vs item results and deposits). Categories are converted from Blizzard's own category data, never rebuilt from item classes. `AH:OnInitialize` reads the interaction state because the module loads from inside `AUCTION_HOUSE_SHOW`. The backend switch ([section 3](#3-one-codebase-for-every-client)) keeps one codebase for clients with and without `C_AuctionHouse`.

### 8.3 ScanData, Scan and Stats

ScanData owns `AuctioniteDB` and today stores one last-writer-wins entry per item. Scan and Stats will be `Scan.lua` and `Stats.lua` next to it; the planned schema (provenance, per-category timestamps) is in [todo.md](docs/todo.md).

## 9. Settings (core)

AuctioniteConfig was merged into the core, so settings exist from login without any module and the "Auctionite" Settings category is always listed. `Config.lua` creates the page on `Initialized` (clients without the Settings API get no page) and implements `/nite config` over `AuctioniteCFG` with dotted paths; setting `<Module>.<Component>.Enabled` goes through the component toggle so `OnEnable` / `OnDisable` run. The cost: the core is no longer frame-free (one XML template).

## 10. AuctioniteSync

Peer-to-peer sync of AuctioniteAuctions' scan data over addon messages, with no server. Load-on-demand right after AuctioniteAuctions, because the data lives there. It is your starting point for the Sync feature; [todo.md](docs/todo.md) has the planned changes.

- **Merge rule:** entries are last-writer-wins registers, so they can arrive in any order, any number of times, and every peer converges. Entries more than 5 minutes in the future are dropped.
- **Finding differences cheaply:** item keys hash into 256 leaves in 16 buckets; a leaf checksum is the sum of its entry hashes mod 2^32 (order-independent, updatable incrementally). Peers exchange bucket sums, then leaf sums of differing buckets, then the entries of differing leaves in both directions, newest first.
- **Protocol:** prefix `AuctioniteSync`; text messages `<code><version>~<realm>~<payload>` with `H` (Hello, broadcast on GUILD and PARTY/RAID), `L`, `R`, `D` (whispered). `~` because `|` is the chat escape character; numbers in base 36.
- **Throttling:** token bucket (burst 8, 1 message per second), control before data, transfers encoded when they reach the front and capped (`MaxQueue`). Sending pauses in combat, in instances and during chat messaging lockdown.
- **Trust:** whispers are accepted only from peers with an open session; at most `MaxSessions`. A guild or group member can still send false prices with plausible timestamps.
- **Measured** in `tests/test_sync.lua`: three peers starting with 1,500, 1,000 and 0 entries converge in about 21 minutes; at rest the cost is one Hello per `AnnounceInterval`.

## 11. AuctioniteCharts

Your starting point for the Charts feature.

- **Braille** characters (U+2800 to U+28FF) are 2x4 dot cells; the 256 glyphs are precomputed as UTF-8 because the client's Lua has no UTF-8 helper. Empty cells use U+2800 so columns align.
- **Font:** a subset of DejaVu Sans with only the braille block is bundled (the game's fonts are not known to contain braille glyphs; DejaVu Sans Mono has none). Applied per FontString, because a named `<Font>` object would add a global.
- **Size from the parent container:** `setAllPoints` in the template, re-measured on `OnSizeChanged` and `OnShow`.
- **One colour per braille character;** overlapping series share it.
- `Braille.lua` is plain Lua so it is tested outside the game.

## 12. Conventions

- **Comments only for nuances and traps, prefixed `WARN:`.** Descriptions belong in [docs/api/](docs/api/core.md). Section dividers in long files stay.
- **No Ace3 and no third-party code;** an MIT-licensable library only if truly needed. The bundled font is data under its own license; Pawn (Upgrades) would be called at runtime, never bundled.
- **Hook, never replace** Blizzard functions and scripts.
- **Ask before core changes;** features you implement yourself get guidance in [todo.md](docs/todo.md), not code.
- **Documentation is checked against the code and the dump,** and uses the terms core, module and component strictly.
- **Names:** one rule per kind of name.
  - Functions and methods are PascalCase: `SetConfig`, `chart:SetSeries`.
  - Tables that name a type or group code are PascalCase: the `Auctionite` global and everything on it (`Auctionite.Config`, `Auctionite.Util`), modules, components, mixins, classes (`Braille`, `Canvas`), enums, and what a file exports on its module or component (`Chart.Palette`, `Chart.FontPath`).
  - Data keys are PascalCase: saved variables, config, State, enum values, and plain records without methods (`Available` entries, scan entries, sync messages, chart series). Each saved variable's `version` is lowercase.
  - Object fields are camelCase: what an object keeps about itself at runtime, such as the component fields (`isEnabled`, `fullName`, `config`), a chart's `series` and `canvas`, and Sync's `sessions` and `realmKey`.
  - Frame children set by `parentKey` are PascalCase (`chart.Text`), like Blizzard's.
  - Option tables passed to a function have camelCase keys, like parameters: `NewComponent(name, { deps = { ... }, toggleable = true })`.
  - Locals and parameters are camelCase. File-level constants are UPPER_SNAKE: `PUMP_INTERVAL`.
  - Messages are PascalCase (`TabShown`), commands lowercase (`/nite sync`); WoW events keep Blizzard's ALL_CAPS.
  - Global names start with `Auctionite`: frames, templates and saved variables (`AuctioniteWindow`, `AuctioniteChartTemplate`, `AuctioniteCFG`).
  - Files: Lua files are PascalCase, one per component (`AuctionFrame.lua`); XML goes in `Frames/`; tests are `tests/test_<area>.lua`; shell tools are kebab-case (`tools/build-zip.sh`); files in `docs/` are lowercase kebab-case, root docs uppercase (`DESIGN.md`).

  Why: object fields were split about evenly between camelCase and PascalCase, so a reader could not tell a field from a method or from saved data. camelCase sets an object's own state apart from methods and data, which stay PascalCase as in Blizzard's API, and matches the component fields the core already had. `parentKey` children stay PascalCase because they sit next to Blizzard's own children on the same frames.

## 13. Known limitations

- **Not run in game.** Checked with `luac -p`, XML parsing, the plain-Lua tests in `tests/` and the Forever dump.
- **Classic Era and TBC Anniversary:** no Auction House backend or overlay yet.
- **Retail, Cata / MoP Classic, Classic Era:** no dump in the project; **verify in game**. The Interface numbers in the tocs must be kept current.
- **Forever and `Blizzard_AuctionHouseUI`:** its toc lists `AllowLoadGameType: mainline, cata, mists` while shipping Camelot data files; whether Forever loads it is **verify in game**.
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
| Retail-only (v0.1.0) or Forever-only (v0.2.0) code. | One codebase for Retail, Forever, Cata / MoP Classic, Classic Era, with wrappers and an AH backend switch. |
| v0.2.0: categories from item classes, tab from display mode, fallback template chains, many small files. | Checked against the Forever dump (see the v0.2.0 history in git). |
