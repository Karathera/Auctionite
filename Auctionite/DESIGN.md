# DESIGN

Design decisions for Auctionite: *why* the project is built the way it is. API reference is in [API_AUCTIONITE.md](API_AUCTIONITE.md) (Auctionite) and [API_BLIZZARD.md](API_BLIZZARD.md) (Blizzard); planned work is in [TODO.md](TODO.md). There is no README; this file is the entry point.

Priorities when decisions conflict, in order: **accuracy, readability, clarity, modularity**.

## 1. Purpose

Auctionite is a toolkit for building your own Auction House UI, plus a few self-contained Auctionite modules. It:

1. **Takes over Blizzard's tab contents.** `AuctioniteFrame` safely hooks Blizzard's `AuctionHouseFrame` and replaces the content of its three tabs (buy, sell, auctions) with empty Auctionite containers.
2. **Wraps the Auction House API** (`Auctionite.Module.AH`).
3. **Ships a widget toolkit** (`Auctionite.Module.Widgets`). None of the widgets fill the tab containers: **the containers stay empty on purpose**; you design the UI with the pieces provided.
4. **Hosts Auctionite modules**: separate addons named `Auctionite<Name>` that the core discovers and loads. Today: `AuctioniteAuctions` (items 1 and 2), `AuctioniteConfig` (settings), `AuctioniteCharts` (braille charts) and `AuctioniteSync` (peer-to-peer scan data).

Who builds what is tracked in [TODO.md](TODO.md): Scan, Stats, Charts and Sync are yours to implement (Charts and Sync already exist as a starting point); Upgrades is built together.

## 2. Source of truth

Blizzard-facing decisions are checked against `BlizzardInterfaceCode_forever_1_60_1_71037.zip` (WoW Forever 1.60.1, build 71037, Interface 16001, game type `camelot`), not against memory of other versions. [API_BLIZZARD.md](API_BLIZZARD.md) cites the file for each API.

Auctionite also targets **retail** (Interface 120000). There is no retail dump in the project, so retail behaviour is **verify in game**. The tocs declare `## Interface: 16001, 120000`; whether Forever accepts a comma-separated Interface line cannot be shown from the dump (no Blizzard toc in it uses one) and is **verify in game**.

The first iteration of the Auction House code was written from general knowledge and then rebuilt against the dump; see [section 15](#15-decisions-that-changed).

## 3. Project layout

```
Auctionite/                       core, always loaded; owns AuctioniteDB and AuctioniteCFG
  Auctionite.toc
  Core.lua                        enums, AddOn API, Util, logging, saved variables, scan data,
                                  callbacks, module system, addon-module loader, Settings
                                  category, main window, slash commands
  Frames/Templates.xml            Auctionite* wrappers of Blizzard templates + own templates
  Modules/Widgets.lua             modules Widgets and Gallery
  DESIGN.md  API_AUCTIONITE.md  API_BLIZZARD.md  TODO.md
AuctioniteAuctions/               load-on-demand: AH, Frame, Tabs, Debug, AuctioniteFrame
AuctioniteConfig/                 load-on-demand: Config (settings panel, /nite config)
AuctioniteCharts/                 load-on-demand: Charts (braille chart widget, bundled font)
AuctioniteSync/                   always loaded when enabled: Sync
tests/                            plain Lua 5.1 tests with a WoW API mock (not shipped)
```

```
Auctionite (core: Widgets, Gallery)
 ^ ## Dependencies: Auctionite
 |-- AuctioniteAuctions  (AH, Frame, Tabs -> Frame, Debug -> Frame)
 |-- AuctioniteConfig    (Config)
 |-- AuctioniteCharts    (Charts)
 '-- AuctioniteSync      (Sync)
```

- **Few, long files.** Files are grouped by module; a new file is created only to group modules. `Enums.lua` and `MainFrame.xml` from v0.1.0 were merged away (enums now live at the top of the file that uses them; the main window is a `Widgets` window).
- **The core knows nothing about the Auction House** beyond the `AUCTION_HOUSE_SHOW` load policy. `Widgets` reaches `AH` only at call time.
- **Documentation is four files with strict roles** in `Auctionite/`: design, Auctionite API, Blizzard API, plans. The per-addon `DESIGN.md` files of v0.1.0 were merged into them.
- **Tests stay outside the addon folders** so they are never shipped; the zip contains only the addon folders.

## 4. Module system

### 4.1 Namespaces

A module is a plain table registered with `Auctionite:NewModule(name, opts)` and reachable as `Auctionite.Module[name]`. Modules live in their own table, so a module name can never shadow a core function. Inside the core the namespace is aliased `Nite`; modules use `local A = Auctionite` or `local Nite = Auctionite`.

### 4.2 Registration and initialization

The client loads only files named in a toc, so each module file registers itself with `NewModule` at load and runs no game logic. On the core's `ADDON_LOADED`, `Auctionite:Initialize()` creates the saved variables and calls `InitializeModules()`, which sorts modules by `deps`, gives each its config group and calls `OnInitialize`. The same idempotent function runs again whenever an addon module loads.

### 4.3 Enabling waits for login

v0.2.0 enabled modules at `ADDON_LOADED`; v0.1.0 enabled them at `PLAYER_LOGIN`. The merge keeps the later point: `OnEnable` never runs before `PLAYER_LOGIN`, because realm and player data (`GetNormalizedRealmName`, `UnitName`) are only reliable then and Sync needs them. Modules initialized after login are enabled at once. Each module's saved state is applied once (`enableAttempted`), so a module the user disabled is never re-enabled by a later initialization.

### 4.4 Toggleable modules and dependencies

Self-contained functionality is toggleable and stores `Enabled` in its config group. Disabling cascades to dependants. A core module cannot depend on a module of a load-on-demand addon (it does not exist at core initialization; initialization asserts).

| Module (addon) | Toggleable | Default | Why |
|---|---|---|---|
| `Widgets` (core) | no | on | Library; disabling it would break callers. |
| `Gallery` (core) | yes | on | Showcase and smoke test. |
| `AH` (Auctions) | no | on | Library. |
| `Frame` (Auctions) | yes | on | Turning it off must give the player Blizzard's Auction House back. |
| `Tabs` (Auctions) | yes | on | Depends on `Frame`. |
| `Debug` (Auctions) | yes | **off** | Developer aid. |
| `Config` (Config) | no | on | Only loaded when settings are opened. |
| `Charts` (Charts) | no | on | Library. |
| `Sync` (Sync) | yes | on | Network activity must be switchable without disabling the addon. |

### 4.5 Callbacks and events

One event frame serves everything. `RegisterCallback` accepts WoW events (ALL_CAPS, registered through `pcall` so an unknown event on some client does not error) and Auctionite events (anything else). Handlers run through `SafeCall` over a snapshot, so one failing handler cannot break the others and handlers may unregister themselves. Handlers receive the event arguments only. v0.1.0's per-module event frames and `SCAN_DATA_UPDATED`-style names were replaced by this mechanism and CamelCase internal names (`ScanDataUpdated`, `ConfigChanged`).

### 4.6 Addon modules

The core manages every installed addon whose name starts with `Auctionite` (your stated intent), instead of v0.2.0's hard-coded table:

- **Discovery:** `ScanAddOnModules` walks the addon list by index and records each module addon's state.
- **Triggers live in the module's toc** (`## X-Auctionite-LoadOn: AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI`), so adding a module never touches the core. ALL_CAPS tokens are events; others are addons whose `ADDON_LOADED` triggers the load.
- **Fallback policy:** a load-on-demand module without the field follows `ModuleLoadPolicy` (`Manual`, `OnLogin`, `OnAuctionHouseShow`), kept from v0.1.0.
- **`AuctioniteConfig` is loaded by the core itself** (Settings window, main window, `/nite config`), never by the policy.
- **One initialization path:** `AddOnModuleLoaded` is idempotent and is reached both from `LoadAddOnModule` and from the client's `ADDON_LOADED`, so the design does not depend on whether `ADDON_LOADED` is dispatched inside `LoadAddOn`.
- **Failure is quiet:** a failed load is printed once and not retried automatically; a disabled addon is not reported at all.
- **"Unloading" does not exist** in the client: a loaded addon stays loaded until `/reload`. Disabling a module (`OnDisable`) is how a loaded addon module is made inert.

## 5. Saved variables and enums

- **Two saved variables, both declared in the core toc:** `AuctioniteDB` holds scan data, `AuctioniteCFG` holds configuration grouped by module (`AuctioniteCFG.Auctionite` for the core, `AuctioniteCFG[moduleName]` for each module). `AuctioniteConfig` owns the *UI and commands* for configuration but not the saved variable: an addon's saved variables load only with that addon, and `AuctioniteConfig` is load-on-demand, so every module's settings would be missing at login.
- **`Auctionite.Config` is `AuctioniteCFG`** (the same table), and `module.config` is the module's group. Writes persist without a commit step. Resets wipe tables in place so references stay valid.
- **Versioned from the first commit.** Each saved variable has a positive integer `version` (1). Migration steps are keyed by the version they upgrade from. A missing or invalid version is treated as new data; a version newer than the code is left untouched with a warning.
- **Keys are PascalCase**, `version` lowercase as specified. v0.2.0's camelCase settings (`hideBlizzardContent`, `layout.left`) were renamed in the merge.
- **Enums** follow Blizzard's `Enum` style (`Key = integer`) and are used wherever a boolean cannot express the state. Each enum is defined at the top of the file that uses it and appended to `Auctionite.Enums` with `AddEnums` when that file loads, so an addon module's enums exist only while it is loaded. `AddEnums` asserts on a name collision.

## 6. Settings window and slash commands

- **The core owns the Settings category** (an empty canvas registered at initialization), so "Auctionite" is listed before `AuctioniteConfig` loads. `AuctioniteConfig` fills the canvas when it loads. It loads when Blizzard's `SettingsPanel` is shown (`HookScript`), when the Auctionite page or main window is shown, or on `/nite config`.
- **Commands belong to modules.** `/auctionite` and `/nite` (v0.2.0's `/aucn` was replaced) dispatch to commands registered with `RegisterCommand`; a command registered with a module name exists only while that module is enabled. `/nite sync` is registered without a gate so `/nite sync on` works while Sync is off.
- **Config appends its commands when loaded.** The core registers a bootstrap `config` command that loads `AuctioniteConfig`; the addon replaces it with the full command (`list`, `reset`, get/set by group and key path, enum names accepted) and the bootstrap forwards the first call.

## 7. Client-version independence

Auctionite code runs on Forever and retail. Where APIs differ, the function is resolved once at file load and the differences are handled explicitly; there are no `pcall` chains around verified APIs.

| Difference | Handling |
|---|---|
| `C_AddOns` vs legacy globals | `local A = C_AddOns or _G`; each function bound once. |
| `GetAddOnEnableState` argument order: `(name, character)` vs `(character, name)` | Branches on `C_AddOns`. |
| `DoesAddOnExist` new-only | Falls back to `GetAddOnInfo(name)` returning a `nil` name. |
| `IsAddOnLoaded` returns `loadedOrLoading, loaded` on newer clients | Only the first value is used. |
| `LoadAddOn` return values differ | Only the first value is tested. |
| `GetAutoCompleteRealms` is `C_AutoComplete.GetAutoCompleteRealms` on Forever; the global is a deprecation fallback | `C_AutoComplete` first, then the global. |
| `C_ChatInfo` vs legacy globals; `SendAddonMessage` returns nothing, a boolean or `Enum.SendAddonMessageResult` | Normalized to `Enums.SyncSendResult`. |

Addon state is decided in a fixed order: exists, loaded, disabled, load-on-demand, otherwise unloaded. `IsAddOnLoaded` is false for both disabled and unloaded load-on-demand addons, and a disabled load-on-demand addon must not be reported as loadable. `GetAddOnInfo` is not used for state because its return shape and reason strings changed across clients.

## 8. The override (`Frame` module, AuctioniteAuctions)

- **Overlay, not replacement.** Blizzard's `AuctionHouseFrame` keeps the window chrome, tab buttons, money display and UI panel logic; `AuctioniteFrame` fills the content area, hides Blizzard's content frames and shows one container per tab.
- **Hook, never replace.** Only `hooksecurefunc` (`SetDisplayMode`) and `HookScript` (`OnShow` of the frame and content frames). Replacing methods of a UI panel taints the panel manager. Hooks are installed once and are inert while the module is disabled.
- **Lazy attachment.** `Blizzard_AuctionHouseUI` is load-on-demand, so `TryAttach` is idempotent and runs from `OnEnable`, the Blizzard addon's `ADDON_LOADED` and `AUCTION_HOUSE_SHOW`. If the client never loads the Blizzard addon, nothing attaches and nothing errors.
- **Tab from the selected index,** not the display mode: item and commodity buy modes are not mapped to a tab, but the Buy tab stays selected.
- **Restoring** shows the current display mode's frames directly, because `SetDisplayMode(sameMode)` returns early.
- **Layout insets** are derived from Blizzard's anchors and saved (`Frame.config.Layout`), with `/nite layout` to tune them.
- **`Tabs`** is a separate module holding three empty builders, run once per container, so re-enabling never duplicates UI.

## 9. Auction House wrappers (`AH` module)

Thin and faithful: each wrapper forwards to the `C_AuctionHouse` function of the same name, with Blizzard's argument shapes and no `pcall`. Convenience only where Blizzard's split is awkward (commodity vs item results and deposits). Blizzard constants are re-exported (`AH.SortOrder`, ...); Auctionite's own `AuctionDuration` enum is at the top of `AuctionHouse.lua` and also exposed as `AH.Duration`. Categories are converted from Blizzard's own category data, never rebuilt from item classes. `AH:OnInitialize` reads the interaction state because the addon is loaded from inside `AUCTION_HOUSE_SHOW`.

## 10. AuctioniteSync

Peer-to-peer sync of `AuctioniteDB.ScanData` over addon messages, with no server. It is your starting point for the Sync feature; [TODO.md](TODO.md) lists the planned changes (provenance, category timestamps, friends and target, `C_EncodingUtil`).

- **Merge rule:** each entry is a last-writer-wins register (newer `Time`, then higher `Price`, then higher `Quantity`), so entries can arrive in any order, any number of times, and every peer converges. Entries more than 5 minutes in the future are dropped so a peer cannot make one win forever.
- **Finding differences cheaply:** item keys are hashed into 256 leaves in 16 buckets; a leaf checksum is the sum of its entry hashes mod 2^32 (order-independent and updatable incrementally). Peers exchange bucket sums, then leaf sums of differing buckets, then the entries of differing leaves in both directions. Data for a leaf is sent newest first.
- **Protocol:** prefix `AuctioniteSync`; text messages `<code><version>~<realm>~<payload>` with codes `H` (Hello, broadcast on GUILD and PARTY/RAID), `L` (Leaves), `R` (Request) and `D` (Data), the last three whispered. `~` is used because `|` is the chat escape character; numbers are base 36.
- **Throttling:** a token bucket (burst 8, 1 message per second) with control messages before data; data transfers are encoded only when they reach the front of the queue and capped (`MaxQueue`); anything not sent is caught by the next Hello. Sending pauses in combat, in instances and during chat messaging lockdown.
- **Trust:** whispers are accepted only from peers with an open session (opened by their Hello on an enabled channel, or by their reply shortly after our Hello); at most `MaxSessions` at once. A guild or group member can still send false prices with plausible timestamps.
- **Measured** in the plain-Lua simulation (`tests/test_sync.lua`): three peers starting with 1,500, 1,000 and 0 entries converge in about 21 minutes; at rest Sync costs one Hello per `AnnounceInterval`.

## 11. AuctioniteCharts

A braille chart widget; your starting point for the Charts feature ([TODO.md](TODO.md) adds per-chart tooltips).

- **Braille** characters (U+2800 to U+28FF) are 2x4 dot cells; the client's Lua has no UTF-8 helper, so the 256 glyphs are precomputed as 3-byte strings. Empty cells use U+2800 so columns align.
- **Font:** the game's fonts are not known to contain braille glyphs, so a subset of DejaVu Sans with only the braille block is bundled (23 KB, license in `Fonts/LICENSE-DejaVu.txt`). DejaVu Sans Mono has no braille glyphs; all braille glyphs in DejaVu Sans share one width. The font is applied per FontString because a named `<Font>` object would add a global.
- **Size from the parent container:** the template uses `setAllPoints`, and the grid is re-measured and redrawn on `OnSizeChanged` and `OnShow`.
- **No mixin global:** the template's `OnLoad` reaches the module through `Auctionite.Module.Charts`.
- **Colour** is per braille character (escape sequences); overlapping series share a character, and the last series drawn sets its colour.
- **`Braille.lua` is pure Lua** so it is tested outside the game.

## 12. Widgets and XML

- **Structure in XML, behaviour in Lua.** Templates in `Frames/` declare structure and parent keys (a contract the Lua relies on); Lua wires scripts and data.
- **Blizzard templates are wrapped** (`Auctionite*Template`), not copied: restyling one Blizzard piece is a single-node edit, and no Lua names a Blizzard template directly.
- **One verified template per widget,** no fallback chains.
- **Unique frame names** for templated widgets (`Widgets:NextName`), because templates with `$parent`-named children collide when created anonymously.
- **Registry plus factory** (`Widgets:Register`, `Widgets:Create`), one options convention (`Widgets.Finish`) and one event convention (`On`, `Emit`).
- **`HookScript`, not `SetScript`,** on templated frames so the templates' own scripts keep working.
- **Virtualized lists** (`ScrollTable`, `TreeGroup`) on Blizzard's ScrollBox; rows are pooled, so initializers are idempotent.
- **The main window** (`AuctioniteMainWindow`) is a `Widgets` `Window` rather than its own XML template.

## 13. Conventions

- **Comments only for nuances and traps, each prefixed `WARN:`.** Descriptions of what code does belong in [API_AUCTIONITE.md](API_AUCTIONITE.md). Section divider comments in long files stay.
- **No Ace3 and no third-party code.** If a library is ever needed, only an MIT-licensable one. The bundled font is data under its own license.
- **Hook, never replace** Blizzard functions and scripts.
- **Ask before architecture changes;** features you implement yourself get guidance in [TODO.md](TODO.md), not code.
- **Documentation is checked against the code and the dump.**

## 14. Known limitations and open questions

- **Not run in game.** Checked with `luac -p`, XML parsing, the plain-Lua tests in `tests/` and the dump; client behaviour is unverified.
- **Forever and the Auction House addon:** `Blizzard_AuctionHouseUI.toc` lists `AllowLoadGameType: mainline, cata, mists` while shipping Camelot data files; whether Forever loads it is **verify in game**. Auctionite degrades to "nothing happens".
- **Multi-version Interface line** (`16001, 120000`) on Forever: **verify in game**.
- **Retail** was not checked against a dump.
- **Categories need one Auction House visit** after login.
- **Loading an addon from inside `AUCTION_HOUSE_SHOW`** and a possible combat restriction on `LoadAddOn` are untested.
- **The `[Auctions]` title colour `0F0C11`** is nearly black on the addon list.
- **Policy and trigger changes** take effect after `/reload`.
- **Sync** trusts guild and group members; message length (255 bytes) is assumed, not documented in the dump.

## 15. Decisions that changed

From the first Auction House iteration to v0.2.0 (checked against the dump):

| Before | Now |
|---|---|
| Tab guessed from display-mode names. | Selected tab index. |
| Disabling re-ran `SetDisplayMode`. | Current mode's frames shown directly. |
| Categories built from item classes. | Converted from Blizzard's category data. |
| Commodity purchase started with a unit price. | Item and quantity only, as the API does. |
| Template fallback chains and `pcall` everywhere. | One verified template; no defensive wrappers. |
| Many small files. | Few long files, XML in `Frames/`. |

From v0.1.0 + v0.2.0 to the merged v0.2.0 (this version):

| Before | Now |
|---|---|
| Two kernels: v0.1.0 `Core.lua` (one module per addon) and v0.2.0 `Auctionite.lua` (deps, toggles). | One `Core.lua` with v0.2.0's module system; modules at `Auctionite.Module[name]`. |
| `AuctioniteDB` held both settings and data. | `AuctioniteDB` (scan data) and `AuctioniteCFG` (config by module), each with `version`. |
| `Auctionite.Enum` from a separate `Enums.lua`. | `Auctionite.Enums`, each enum at the top of the file that uses it. |
| Hard-coded `Auctionite.addonModules` table. | Prefix discovery with toc `X-Auctionite-LoadOn` triggers and a fallback load policy. |
| `/aucn`. | `/nite`. |
| Modules enabled at `ADDON_LOADED`. | Enabled at `PLAYER_LOGIN`. |
| Retail-only (v0.1.0) or Forever-only (v0.2.0). | Both, with load-time API resolution. |
| `AuctioniteOptions`. | `AuctioniteConfig`. |
| `GetAutoCompleteRealms` global. | `C_AutoComplete.GetAutoCompleteRealms` first (found in the dump). |
