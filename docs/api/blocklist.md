# Auctionite API: AuctioniteBlocklist

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteBlocklist (`Auctionite.Module.Blocklist`)

Load-on-demand; loads at login (`## Dependencies: Auctionite`; `## X-Auctionite-LoadOn: PLAYER_LOGIN`), before AuctioniteAuctions and AuctioniteSync. Optional: Sync works without it and then blocks no one. Files: `Players.lua` (component). Behaviour: [DESIGN.md](../../DESIGN.md#11-auctioniteblocklist).

### 1.1 Component Players (`Auctionite.Module.Blocklist.Players`)

Toggleable (on). Settings (`AuctioniteCFG.Blocklist.Players`): `PurgeBlockedData = false`, plus `Enabled`.

A blocked player is a player on the ignore list (`C_FriendList.IsIgnored`). While the component is on, AuctioniteSync drops every message from a blocked player and does not ask for, store or offer on scans whose scanner is blocked (`Exchange:IsBlocked` in [sync.md](sync.md)).

Stored data is kept until `PurgeBlockedData` is turned on. Turning it on (checkbox or `/nite config`, also while the component is off) shows a Yes/No prompt (`StaticPopupDialogs.AUCTIONITE_PURGE_BLOCKED`) that says what is lost: the prices, quantities and auction counts from blocked players' scans in every house, now and for players blocked later. A yes deletes them and keeps the setting on. A no, Escape, no free popup, or a logout with the prompt open turns the setting off again (`OnCancel`, `PLAYER_LOGOUT`); turning it off with the prompt open closes it. The prompt is driven by `ConfigChanged` on the core, not by the component.

While the setting is on and the component is on, the data of blocked players is deleted without asking: at enable, on `IGNORELIST_UPDATE`, and when AuctioniteAuctions has loaded (`ModuleLoaded`). Each deletion prints how many points from how many players; nothing is printed when there is nothing to delete.

| Member | Description |
|---|---|
| `Players:IsBlocked(name)` | `true` when `name` (`Name-Realm`) is on the ignore list. Asks with the full name, then with the short name when the realm is the player's own (the list keeps a same-realm player by short name; checked in game on Retail and TBC Anniversary). `false` for a name that is not a string or on a client without the API. Does not check `isEnabled`; `Exchange:IsBlocked` does. |
| `Players:FindBlockedData()` | `{ [scanner] = points }` for blocked scanners with stored points. Empty before AuctioniteAuctions has loaded. |
| `Players:PurgeBlocked()` | Deletes the points of every blocked scanner (`ScanData:DropScanner`), prints the result and returns how many points it removed. Called by the prompt's yes. |
| `Players:AutoPurge()` | `PurgeBlocked` when the component is on, the setting is on and the prompt is not open. |
| `Players:ScanData()` | `Auctionite.Module.Auctions.ScanData` once its data is loaded, else `nil`. |
| `Players.page`, `Players.check`, `Players.category` | The settings page frame (`AuctioniteBlocklistSettingsPage`), its checkbox, and its Settings subcategory "Blocklist" under Auctionite; `nil` on a client without the Settings API. |
| `.asking`; `IGNORELIST_UPDATE`, `OnModuleLoaded` | Internal. `asking` is `true` while the prompt is open. |

The settings page has one checkbox, "Purge Data sourced from Ignored/Blocked Players" (`AuctioniteBlocklistPurgeCheck`). It sets `PurgeBlockedData` through `SetConfig` and follows every change of it, so it and `/nite config Blocklist.Players.PurgeBlockedData on` are the same setting.

```lua
local blocklist = Auctionite.Module.Blocklist
local players = blocklist and blocklist.Players
if players and players.isEnabled and players:IsBlocked(sender) then return end
```
