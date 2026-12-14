# Testing Auctionite

How to check Auctionite in game, collect what a bug report needs, and the `/run` lines used for each check in the README's Testing table.

## Before testing

After updating from 0.8.0 or earlier, delete `Interface/AddOns/AuctioniteFrame`. Left installed, it registers `/nite show` a second time, and debug mode opens and closes the window in one step.

1. Show Lua errors: `/console scriptErrors 1` (`/console scriptErrors 0` hides them again).
2. Turn on debug mode: `/nite enable debug`. It loads AuctioniteDebug, shows debug messages, records timings, tints the empty Auction House containers and opens the Auctionite window and widget gallery. `/nite disable debug` turns it off.
3. Print the client and version:

   ```
   /run local n=Auctionite print(WOW_PROJECT_ID,n:GetEnumKey(n.Enums.GameClient,n.API.Client),n.Version)
   ```

   Prints the project ID, the client (`Mainline` for Retail, `Forever`, `Mists`, `TBC`, `Vanilla`) and the Auctionite version.

AuctioniteAuctions loads when the Auction House opens. AuctioniteSync and AuctioniteData, which it depends on, load at login. Lines that use AuctioniteAuctions need the Auction House opened once this session, or `/nite load Auctions` first.

## Reporting a problem

A useful report holds:

- the client and version line above;
- the output of `/nite modules`;
- the self-test results (below);
- the full text of the Lua error, if there is one;
- the steps that show the problem, from login.

## Self-test

`/nite selftest` (debug mode) checks the client against what the automated tests assume: functions and their return types, enum values, frame templates and events, plus packing and hashing in memory. It writes no scan data.

1. Open the Auction House once, so AuctioniteAuctions is loaded; checks that need it are skipped otherwise. AuctioniteSync and AuctioniteData load at login.
2. `/nite selftest`. Chat prints the totals and one line per failure; a window shows every result.
3. For a report, click the text in the window, then Ctrl+A and Ctrl+C (Cmd on a Mac), and paste it. The results are also saved in `AuctioniteDebugDB.SelfTest` at `/reload` or logout.

Pass: `0 failed`. A `FAIL` line names the check and what the client returned.

## Commands for testing

- `/nite modules`: every module and component with its state: `+ on`, `- off`, `x unsupported` (with the reason) or `! error`.
- `/run print(Auctionite:GetMaxFrameTime(), GetFramerate())`: the frame budget in milliseconds and the frame rate it was chosen from; frame timers such as `Sync.Exchange.WorkFrame` in `/nite perf` should average under it.
- `/nite perf`: timings and memory per module. Timings are recorded in debug mode only; `/nite perf reset` clears them.
- `/nite load <Module>`: loads a module now and prints the result.
- `/nite config <path> [value]`: reads or sets one setting.
- `/nite sync`: Sync's state: house, scans held, queues, messages sent and received.

Debug mode only:

- `/nite selftest`: the self-test above.
- `/nite state`: whether the overlay is attached, the active tab and whether the Auction House is open. Loads AuctioniteAuctions if needed.
- `/nite layout [left|right|top|bottom <pixels>]`: prints or sets the overlay's insets.
- `/nite dump`: saves every auction of the open house (item, count, buyout; no player names) to `AuctioniteDebugDB`. `/nite dump list` lists the saved dumps, `/nite dump clear` deletes them.
- `/nite show`, `/nite gallery`: the Auctionite window and the widget gallery.

`state`, `dump`, `gallery` and `selftest` belong to AuctioniteDebug.

## Checks

One section per row of the README's Testing table. Each lists the steps and what a pass looks like.

### Detection

1. Run the client and version line from "Before testing".
2. Open the Auction House, then:

   ```
   /run local n=Auctionite print(n:GetEnumKey(n.Enums.Backend,n.Module.Data.Backend))
   ```

Pass: the client matches the game client; the backend is `Modern` on Retail, WoW Forever and MoP Classic, `Legacy` on TBC Anniversary and Classic Era.

### Houses

Open the Auction House, then:

```
/run local A=Auctionite.Module.Data.AH print(A:GetHouseKey(),A:GetHomeHouseKey(),A:GetCommodityHouseKey(),UnitFactionGroup("player"))
```

Pass: the house keys read as `Realm-House` (`Realm-Shared` where factions share one house, `Realm-Alliance` or `Realm-Horde` where they do not, `Realm-Neutral` at a neutral auctioneer). The commodity key reads as `US-Commodity` on clients with a region commodity house, `nil` elsewhere.

### Items

Put an item in the first slot of the backpack, open the Auction House, then:

```
/run local A=Auctionite.Module.Data.AH local l=C_Container.GetContainerItemLink(0,1) local k=A.ItemKeyFromLink(l) print(l,A.ItemKeyToString(k),A:IsCommodity(k))
```

Pass: the item link, its item key as text, and `true` for a commodity (ore, herbs, cloth) or `false` for gear. `nil` in the last place means the client has no data for the item yet; running the line again fixes it.

### Overlay

1. Open the Auction House. Blizzard's Buy, Sell and Auctions tabs are hidden; one Auctionite tab shows with its own Buy, Sell and Auctions sub-tabs on top.
2. Pick Sell, close the Auction House and open it again: Sell is still selected. After `/reload` it is too.
3. `/nite config Auctions.AuctionFrame.SubTabsAtBottom true`: the sub-tabs move to the bottom. Set it back to `false`.
4. `/nite config Auctions.AuctionFrame.MergeTabs false`: Blizzard's three tabs come back, each with its own empty container. Set it back to `true`.
5. In debug mode, `/nite state` prints the active tab.

Pass: every step behaves as described, with no Lua error.

### Packing and Hashing

Packing (the saved scan data format) and Hashing (the summaries Sync compares) are checked by the self-test, in memory.

1. Open the Auction House, then run `/nite selftest`.

Pass: the results show `PASS Packing ScanData` and `PASS Hashing SHA256`.

### Ignore

Put a player on the ignore list, then:

```
/run local F=C_FriendList local n=F.GetIgnoreName(1) print(F.GetNumIgnores(),n,n and F.IsIgnored(n))
```

Pass: the number of ignored players, the first name, and `true`. A player of the own realm is listed by short name, one of a connected realm as `Name-Realm`.

### Blocklist

With a player on the ignore list:

```
/run local B=Auctionite.Module.Blocklist.Players local n=C_FriendList.GetIgnoreName(1) print(B.isEnabled,n,n and B:IsBlocked(n))
```

Pass: `true`, the name, `true`.

### Icons

On the character select screen, open AddOns. Pass: Auctionite and each module show their icon.

### Sync

Needs a second player with Auctionite in the same guild or group.

1. `/nite sync`: prints `on - house ...`; `/nite sync on` turns it on if it is off.
2. Both players run `/nite sync now`.
3. `/nite sync` again on both. Pass: `sent` and `received` counts go up. In debug mode, chat shows one `Auctionite Sync: [Debug] <STATUS> progress, source, checksum` line per step, the status colored: green done, yellow waiting or in progress, red failed or refused, white information.
4. In debug mode, start an own-scan hash (`/nite sync now` with a large own scan) and enter combat. Pass: one `<PAUSED> N jobs, work queue, - - in combat` line, no `Sync.Exchange.WorkFrame` count added in `/nite perf` during combat, then `<RESUMED> N jobs, work queue, -` after combat.
5. In debug mode, while scan transfers are still queued (`/nite sync` shows `scan transfers` above 0), `/reload`; AuctioniteSync loads at login and takes back work saved under 15 minutes ago. Pass: one `<RESTORED> N transfers, ... - saved N s ago` line, then `<SENT>` lines for those transfers. Restart the client once after installing a version that adds a saved variable, so the client reads it.

## Writing /run lines

- Keep a `/run` line under 255 characters; a longer line is cut and fails without an error.
- Write `\124` for `|` inside a `/run` line; chat turns a typed `|` into `||`.
- Use `local` for names inside a line. A global set by one line for the next (`S=...`) is cleared after: `/run S=nil`.
