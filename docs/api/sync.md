# Auctionite API: AuctioniteSync

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteSync (`Auctionite.Module.Sync`)

Load-on-demand; loads right after AuctioniteAuctions (`## Dependencies: Auctionite, AuctioniteAuctions`; `## X-Auctionite-LoadOn: AuctioniteAuctions`; `## X-Auctionite-Commands: sync`). Files: `Exchange.lua` (component) with its private helper libraries `Protocol.lua` and `SHA256.lua`. Behaviour and protocol: [DESIGN.md](../../DESIGN.md#10-auctionitesync).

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

Version 3 messages (`P.ScanVersion = 3`), for the scan exchange; Exchange still sends version 2. Every message is `<code>3~<houseKey>~` followed by `~`-separated fields; numbers are `ScanData.ToB36` (0 written as nothing, `-` for negative), and names may hold anything but control characters and `~ ; , :` (`P.IsValidName`).

| Message | Format | Decoded fields |
|---|---|---|
| Inventory `I` | `scanner~time,class:count:hash,...;time,...` | `Scanner`, `Scans = { { Time, Classes = { [class] = points }, Hashes = { [class] = hash } } }`. Hashes are empty when a peer lists a scan it holds; only the scanner sends them. A scan with more classes than fit one message continues in the next with its time repeated. |
| Want `W` | `holder~scanner~time,class,...;time` | `Holder`, `Scanner`, `Wants = { { Time, Classes } }`; `Classes` is `nil` for every class. |
| Scan `S` | `scanner~time~class~itemKey,MinPrice,MedianPrice,Quantity,Auctions;...` | `Scanner`, `Time`, `Class`, `Points` (each with `ItemKey` and `Time`). Records carry no time; malformed records are dropped. |

`P.ScanHash(houseKey, scanner, time, class, points)` is the checksum of one scan in one item class: SHA-256 over `houseKey~scanner~time~class~` and the records joined by `;`, sorted by item key, truncated to `P.HashBytes` (16) and written in base 64 without padding (`P.Base64`, 22 characters). `P.EncodeRecord(point)` gives one record; `P.EncodeInventory`, `P.EncodeWant` and `P.EncodeScan` return lists of messages of at most `P.MaxLength` bytes. A malformed message decodes to `nil`.

The SHA-256 library (`ns.SHA256`, private to the module, FIPS 180-4 on WoW's `bit` library): `SHA256.New()` returns a hasher with `:Update(text)` (hashes whole 64-byte blocks, keeps the rest, returns the hasher, so a large input can be fed across frames) and `:Final()` (the 32-byte digest; the hasher cannot be used afterwards); `SHA256.Digest(text)` and `SHA256.Hex(text)` hash a whole string. Every sum is reduced mod 2^32, so the result does not depend on whether `bit` returns signed or unsigned numbers. `tests/harness.lua` provides a pure-Lua `bit` (`H.Bit(signed)`) for plain Lua 5.1.
