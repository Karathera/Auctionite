<img src="images/Icon.png" alt="Auctionite icon" width="96" align="right">

# Auctionite

Auctionite is an Auction House UI Addon suite for the Modern Auctioneer with integrated price statistics, price normalization, charts & data synchronization.

It hooks Blizzard's Auction House window, wraps the Auction House API, stores scan data and shares it with guild and group members. One codebase runs on every supported client.

Status: in development (0.10.0). The Auction House tabs are empty containers, and scanning, price statistics and price normalization are not written yet.

## Contents

- [Commands](#commands)
- [Modules](#modules)
- [Installation](#installation)
    - [Supported clients](#supported-clients)
- [Testing](#testing)
- [Development](#development)
- [License](#license)

## Commands

`/nite help` lists every command. The main ones:

- `/nite modules`: modules and their components, with their state.
- `/nite config`: opens the settings; `/nite config <path> [value]` reads or sets one.
- `/nite enable|disable|toggle <Component>`: switches a component; `debug` switches debug mode.
- `/nite load <Module>`: loads a load-on-demand module now.
- `/nite show`, `/nite gallery`: the Auctionite window and the widget gallery. Debug mode only; both open when `/nite enable debug` turns it on and close when it turns off.
- `/nite selftest`: checks the client against what the automated tests assume. Debug mode only.
- `/nite sync [now|on|off]`: runs or switches Sync.

## Modules

- **Auctionite** (core): loads the modules, runs `/auctionite` (alias `/nite`) and the settings, and holds the widget toolkit (scroll tables, tree groups, search boxes, dropdowns, money inputs). **Max frame time** (`/nite config Auctionite.MaxFrameTime`, or the settings page) caps the time per frame of work spread over frames: 0 is Auto (4 ms at 140 FPS and up, 6 ms below), 1 to 16 is a fixed number of milliseconds.
- **AuctioniteData:** Auction House API wrappers and the scan data storage (`AuctioniteDB`). Loads with AuctioniteAuctions or AuctioniteSync, which depend on it.
- **AuctioniteAuctions:** the Auctionite window, and the overlay that replaces Blizzard's Buy, Sell and Auctions tabs with one Auctionite tab and its own Buy, Sell and Auctions sub-tabs over empty containers (shown in debug mode only until the tabs have content). `/nite config Auctions.AuctionFrame.SubTabsAtBottom true` moves the sub-tabs to the bottom; `/nite config Auctions.AuctionFrame.RememberTab false` opens the Auction House on Buy instead of the last sub-tab, which is otherwise saved in `LastTab`; `/nite config Auctions.AuctionFrame.MergeTabs false` keeps Blizzard's three tabs, each with its own empty container. Loads when the Auction House opens.
- **AuctioniteCharts:** braille chart widget sized from its parent container.
- **AuctioniteSync:** peer-to-peer sync of scan data with guild and group members. Loads at login.
- **AuctioniteBlocklist** (optional): cuts off Sync with players on the ignore list, with an optional purge of their data. Loads at login.
- **AuctioniteDebug:** developer tools, loaded by debug mode: the in-game self-test, the overlay tools (container tints, `/nite state`, `/nite dump`) and the widget gallery.

Modules without their own load trigger, such as AuctioniteCharts, load by the load policy setting: when the Auction House opens (default), at login, or only by hand.

## Installation

Copy every `Auctionite*` folder into the client's `Interface/AddOns` folder, or build the zip (see Development) and extract it there.

When updating from 0.9.0 or earlier, delete `Backend.lua`, `AH.lua` and `ScanData.lua` from the `AuctioniteAuctions` folder; they moved to AuctioniteData (left there, they are not loaded). `AuctioniteDB` now belongs to AuctioniteData, so scan data saved by 0.9.0 or earlier is not read.

When updating from 0.8.0 or earlier, delete the `AuctioniteFrame` folder. Its widget toolkit is now part of the core and its window part of AuctioniteAuctions; left installed, it registers `/nite show` a second time.

### Supported clients

Clients are grouped by the Auction House backend they run:

- **Modern:** the `C_AuctionHouse` API and Blizzard's current Auction House window.
- **Legacy:** Blizzard's older Auction House window and API; the backend is not written yet.

| Client | Interface | Backend | State |
|---|---|---|---|
| Retail | 120107 | Modern | supported |
| WoW Forever | 16001 | Modern | supported |
| MoP Classic | 50500 | Modern | loads; tested only for client detection |
| TBC Anniversary | 20506 | Legacy | loads; Auction House window and API wrappers wait for the Legacy backend |
| Classic Era | 11509 | Legacy | loads; Auction House window and API wrappers wait for the Legacy backend |

The MoP Classic Interface number is not verified against a client. Wrath and Cataclysm Classic are not supported: Blizzard does not provide those clients, so they cannot be tested.

## Testing

Functional tests, run by hand in each client with the steps logged;

- $\color{#009E73}{\checkmark}$ passed in game
- "–" implemented but not tested
- $\color{#D55E00}{\times}$ not available on that client.

| Feature | Retail | WoW Forever | MoP Classic | TBC Anniversary | Classic Era |
|---|:-:|:-:|:-:|:-:|:-:|
| Backend | Modern | Modern | Modern | Legacy | Legacy |
| Detection | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ |
| Houses | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | – | $\color{#009E73}{\checkmark}$ | – |
| Items | – | $\color{#009E73}{\checkmark}$ | – | $\color{#009E73}{\checkmark}$ | – |
| Overlay | – | $\color{#009E73}{\checkmark}$ | – | $\color{#D55E00}{\times}$ | $\color{#D55E00}{\times}$ |
| Packing | – | $\color{#009E73}{\checkmark}$ | – | – | – |
| Hashing | – | $\color{#009E73}{\checkmark}$ | – | – | – |
| Self-test | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | – | – | – |
| Ignore | $\color{#009E73}{\checkmark}$ | $\color{#009E73}{\checkmark}$ | – | $\color{#009E73}{\checkmark}$ | – |
| Blocklist | – | $\color{#009E73}{\checkmark}$ | – | – | – |
| Icons | $\color{#009E73}{\checkmark}$ | – | – | – | – |
| Sync | – | – | – | – | – |

The Legacy backend (TBC Anniversary, Classic Era) is not written yet, so those clients have no overlay.

In game, `/nite selftest` checks the client against what the automated tests assume, and packing and hashing in memory.

Steps for each check, debug commands and `/run` lines: [TESTING.md](TESTING.md).

## Development

Claude was used to generate:

1. the automation scripts in `tools/`;
2. the API documentation, through those scripts;
3. the LuaLS annotations.

```mermaid
flowchart TD
    subgraph Side[" "]
        direction TB
        subgraph Legend
            direction TB
            L1{{"core"}}:::core
            L2["component"]:::component
            L3[/"Blizzard API or frame"/]:::api
            L4[("saved variables")]:::data
            L1 ~~~ L2 ~~~ L3 ~~~ L4
        end
        LegendPad["<br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/><br/>"]:::spacer
        Legend ~~~ LegendPad
    end
    subgraph Main[" "]
        Core{{"Auctionite core<br/>LoadAddOn, /nite, settings,<br/>widget toolkit"}}:::core
        CFG[("AuctioniteCFG")]:::data

        subgraph Charts["AuctioniteCharts"]
            Chart["Chart"]:::component
        end
        subgraph Auctions["AuctioniteAuctions"]
            Overlay["AuctionFrame, Tabs, Window"]:::component
        end
        subgraph Data["AuctioniteData"]
            AH["AH"]:::component
            ScanData["ScanData"]:::component
        end
        subgraph Sync["AuctioniteSync"]
            Exchange["Exchange"]:::component
        end
        subgraph Blocklist["AuctioniteBlocklist"]
            Players["Players"]:::component
        end
        subgraph Debug["AuctioniteDebug"]
            Tools["SelfTest, Overlay, Gallery"]:::component
        end

        Core -->|"AUCTION_HOUSE_SHOW"| Auctions
        Core -->|"PLAYER_LOGIN"| Exchange
        Auctions -->|"dependency"| Data
        Sync -->|"dependency"| Data
        Core -->|"PLAYER_LOGIN"| Players
        Core -->|"load policy"| Charts
        Core -->|"Auctionite.Debug"| Debug
        Core --> CFG
        Exchange <-->|"scans"| ScanData
        Exchange -->|"IsBlocked"| Players
        Exchange ~~~ Spacer
        Spacer ~~~ Chart
        Spacer ~~~ Tools
        Spacer[" "]:::spacer

        subgraph WoW["WoW client"]
            AHF[/"AuctionHouseFrame"/]:::api
            CAH[/"C_AuctionHouse"/]:::api
            Chat[/"C_ChatInfo.SendAddonMessage<br/>GUILD, PARTY, RAID, WHISPER"/]:::api
            Ignore[/"C_FriendList.IsIgnored"/]:::api
        end
        DB[("AuctioniteDB")]:::data
        DebugDB[("AuctioniteDebugDB")]:::data
        SyncDB[("AuctioniteSyncDB")]:::data

        Overlay -->|"hooks"| AHF
        AH -->|"call"| CAH
        ScanData --> DB
        Exchange -->|"Send"| Chat
        Exchange --> SyncDB
        Players --> Ignore
        Tools --> DebugDB
    end

    classDef spacer fill:none,stroke:none,color:transparent
    classDef core fill:#0072B2,stroke:#000,color:#fff
    classDef component fill:#56B4E9,stroke:#000,color:#000
    classDef api fill:#E69F00,stroke:#000,color:#000
    classDef data fill:#009E73,stroke:#000,color:#000
    style Charts fill:none
    style Auctions fill:none
    style Data fill:none
    style Sync fill:none
    style Debug fill:none
    style Blocklist fill:none
    style WoW fill:none
    style Legend fill:none
    style Main fill:none,stroke:none
    style Side fill:none,stroke:none
```

Tests are plain Lua 5.1 with a WoW API mock:

```bash
for t in tests/test_*.lua; do lua5.1 "$t" || echo "FAIL $t"; done
```

The API reference is generated from the code and its LuaLS annotations into `docs/`, which is not tracked:

```bash
python3 tools/gen_docs.py generate
```

`python3 tools/gen_docs.py check` exits 1 when a page is out of date.

Other tools in `tools/`:

- `check.sh [--zip] [--mutate REF]`: runs the Lua tests, the Python tests of `tools/`, `check-luals.sh` and the docs check, one line per check; `--zip` builds the zip when they pass, `--mutate REF` adds the mutation checks.
- `mutate.py`: mutation checks. Breaks the changed addon Lua lines (or `PATH:START-END`) one change at a time, runs the tests in a copy, and lists each change no test catches.
- `coverage.py`: line coverage of the addon code by the tests, and the functions no test runs; `--lines PATH` lists the lines of one file no test runs. Needs luacov: `luarocks --lua-version 5.1 --local install luacov`.
- `check-luals.sh`: runs lua-language-server over every addon file and fails on a warning not in `tools/luals/accepted.txt`.
- `build-zip.sh`: builds `archive/Auctionite-<version>-<commit>.zip` with every addon folder; `archive/` is not in the repository.
- `link-addons.sh add|remove|status`: links the addon folders into each installed client (`link-addons.ps1` on Windows); `status` also lists `Auctionite*` entries this repo has no addon for, such as a link to a removed module.
- `bump-version.sh`: sets the version in every toc (`bump-version.ps1` on Windows).
- `build-icon.sh`: renders the icons from `images/` (needs rsvg-convert and ImageMagick 7).
- `check-dumps.sh`, `extract-dumps.sh`: check the code against Blizzard's interface code dumps, which are not in the repository.
- `sync_bandwidth.py DUMP`: bytes, messages and send time of one scan under each Sync wire encoding, from a `/nite dump` saved variables file; with two dumps, also as a delta.
- `auctionator_data.py FILE...`: reads Auctionator's price history from its saved variables (CBOR) and prints item counts, history length, day-to-day change and the size of one day as a Sync transfer.

## License

MIT. See [LICENSE](LICENSE).
