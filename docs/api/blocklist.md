# Auctionite API: AuctioniteBlocklist

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteBlocklist (`Auctionite.Module.Blocklist`)

Load-on-demand; loads at login (`## Dependencies: Auctionite`; `## X-Auctionite-LoadOn: PLAYER_LOGIN`), before AuctioniteAuctions and AuctioniteSync. Optional: Sync works without it and then blocks no one. Files: `Players.lua` (component). Behaviour: [DESIGN.md](../../DESIGN.md#11-auctioniteblocklist).

### 1.1 Component Players (`Auctionite.Module.Blocklist.Players`)

Toggleable (on). Settings (`AuctioniteCFG.Blocklist.Players`): `PurgeBlockedData = false`, plus `Enabled`.

A blocked player is a player on the ignore list (`C_FriendList.IsIgnored`). While the component is on, AuctioniteSync drops every message from a blocked player and does not ask for, store or offer on scans whose scanner is blocked (`Exchange:IsBlocked` in [sync.md](sync.md)). Stored data is kept; with `PurgeBlockedData` on, the component asks with a Yes/No prompt (`StaticPopupDialogs.AUCTIONITE_PURGE_BLOCKED`) whether to delete the points of blocked scanners, and only a yes deletes them.

It asks:

1. when the setting is ticked or the component is turned on, even after an earlier no;
2. when AuctioniteAuctions has loaded (`ModuleLoaded` message), since the scan data is not readable before;
3. on `IGNORELIST_UPDATE`, when the set of blocked players with stored data differs from the one last declined.

A no holds until the next login or until that set changes. Nothing is asked when no blocked player has stored data.

| Member | Description |
|---|---|
| `Players:IsBlocked(name)` | `true` when `name` (`Name-Realm`) is on the ignore list. Asks with the full name, then with the short name when the realm is the player's own (the list keeps a same-realm player by short name; checked in game on Retail and TBC Anniversary). `false` for a name that is not a string or on a client without the API. Does not check `isEnabled`; `Exchange:IsBlocked` does. |
| `Players:FindBlockedData()` | `found, total, count`: `{ [scanner] = points }` for blocked scanners with stored points, the sum of their points, and how many there are. Empty before AuctioniteAuctions has loaded. |
| `Players:CheckPurge()` | Shows the prompt when the component is on, `PurgeBlockedData` is on, blocked scanners have stored points and that set was not declined. |
| `Players:Purge(found)` | Deletes the points of every scanner in `found` (`ScanData:DropScanner`), prints the result and returns how many points it removed. Called by the prompt's yes. |
| `Players:ScanData()` | `Auctionite.Module.Auctions.ScanData` once its data is loaded, else `nil`. |
| `Players.page`, `Players.category` | The settings page frame (`AuctioniteBlocklistSettingsPage`) and its Settings subcategory "Blocklist" under Auctionite; `nil` on a client without the Settings API. |
| `.declined`; `IGNORELIST_UPDATE`, `OnModuleLoaded` | Internal. |

The settings page has one checkbox, "Purge Data sourced from Ignored/Blocked Players" (`AuctioniteBlocklistPurgeCheck`). It sets `PurgeBlockedData` through `SetConfig`, so it and `/nite config Blocklist.Players.PurgeBlockedData on` are the same setting.

```lua
local blocklist = Auctionite.Module.Blocklist
local players = blocklist and blocklist.Players
if players and players.isEnabled and players:IsBlocked(sender) then return end
```
