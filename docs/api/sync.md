# Auctionite API: AuctioniteSync

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteSync (`Auctionite.Module.Sync`)

Load-on-demand; loads right after AuctioniteAuctions (`## Dependencies: Auctionite, AuctioniteAuctions`; `## X-Auctionite-LoadOn: AuctioniteAuctions`; `## X-Auctionite-Commands: sync`). Files: `Exchange.lua` (component) with its private helper library `Protocol.lua`. Behaviour and protocol: [DESIGN.md](../../DESIGN.md#10-auctionitesync).

### 1.1 Component Exchange (`Auctionite.Module.Sync.Exchange`)

Toggleable (on); depends on `Auctions.ScanData`. Settings (`AuctioniteCFG.Sync.Exchange`): `Guild = true`, `Group = true`, `AnnounceInterval = 900`, `MaxSessions = 3`, `MaxQueue = 2000`, plus `Enabled`.

| Member | Description |
|---|---|
| `Exchange:Announce()` | Queues a Hello on GUILD and PARTY/RAID as configured; returns whether anything was queued. |
| `Exchange:ScheduleAnnounce(delay)` | Announces after `delay` seconds; repeated calls merge. Does nothing while Exchange is disabled. |
| `Exchange:PrintStatus()` | `/nite sync`. |
| `Exchange:ScanData()` | `Auctionite.Module.Auctions.ScanData`. |
| `Exchange:GetIndex()` | Checksum index of the home house's newest view (`Exchange.houseKey`, from `AH:GetHomeHouseKey()` at enable). Rebuilds `Exchange.view` (`ScanData:GetNewestAll`), the points Sync sends, when the index is stale. |
| Timers | In debug mode: `Sync.Exchange.BuildIndex`, `Sync.Exchange.EncodeData`, `Sync.Exchange.OnData` (`/nite perf`). |
| `Exchange.view` | `itemKey -> newest point` of the home house; Sync's own merges update it. Sync sends only these latest points, not the history. |
| `Exchange:CanSend()` | `false` in combat, in an instance, or during chat messaging lockdown. |
| `Exchange.stats` | `{ Sent, Received, Merged }`. |
| `Exchange.sessions`, `.control`, `.data`, `.pending`; `OnHello`, `OnLeaves`, `OnRequest`, `OnData`, `Pump`, `Enqueue`, `EnqueueData`, `OpenSession`, `HasSession`, `ActiveSessions`, `NextMessage` | Internal. |

| Command | Action |
|---|---|
| `/nite sync` | Status. |
| `/nite sync now` | Announce now. |
| `/nite sync on` / `off` | Enable or disable the Exchange component. Owned by the Sync module, not Exchange, so it works while Exchange is off. |

```lua
local Exchange = Auctionite.Module.Sync and Auctionite.Module.Sync.Exchange
if Exchange and Exchange.isEnabled then Exchange:Announce() end
```

The protocol library (`ns.Protocol`, private to the module): `Hash`, `LeafOf`, `EntryHash`, `ToBase36`, `FromBase36`, `IsValidKey`, `BuildIndex`, `EncodeHello`, `EncodeLeaves`, `EncodeRequest`, `EncodeData`, `Decode`, `Diff`.
