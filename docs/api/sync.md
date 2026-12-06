# Auctionite API: AuctioniteSync

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteSync (`Auctionite.Module.Sync`)

Load-on-demand; loads right after AuctioniteAuctions (`## Dependencies: Auctionite, AuctioniteAuctions`; `## X-Auctionite-LoadOn: AuctioniteAuctions`; `## X-Auctionite-Commands: sync`). Files: `Exchange.lua` (component) with its private helper libraries `Protocol.lua` and `SHA256.lua`. Behaviour and protocol: [DESIGN.md](../../DESIGN.md#10-auctionitesync).

### 1.1 Component Exchange (`Auctionite.Module.Sync.Exchange`)

Toggleable (on); depends on `Auctions.ScanData`. Settings (`AuctioniteCFG.Sync.Exchange`): `Guild = true`, `Group = true`, `AnnounceInterval = 900`, `MaxQueue = 2000` (queued scan transfers), `WindowDays = 7` (how far back scans are fetched; never past `ScanData` `RawDays`), `Classes = ""` (item classes to fetch, such as `"2,4.1"` for class 2 and subclass 1 of class 4; empty fetches every class), `MinItemLevel = 0`, `MaxScansPerDay = 8`, plus `Enabled`. Subclass and item level narrow what is stored, never what is requested, because a copy is checked against the hash of the whole class; an item whose level the client does not know yet is kept.

Exchange syncs the home house (`Exchange.houseKey`, from `AH:GetHomeHouseKey()` at enable) scan by scan:

1. `Announce` sends the inventory on GUILD and PARTY/RAID: the player's own scans in the window with a hash per item class, then the scans held of other scanners without hashes. An own scan is left out until every class of it is hashed (`OwnHash` queues the missing ones); when the last is done, the inventory is announced again.
2. `OnInventory` keeps the hashes a scanner announced itself (`Exchange.heard`) and who holds which classes (`Exchange.holders`). Scans from the future are not heard.
3. `WantMissing` (5 s after an inventory, and every 30 s) asks one holder per missing scan and class with a Want on the channel the holder announced on: the scanner first, else another holder of a whole copy. An unanswered want goes to another holder after 120 s.
4. `OnWant` collects the wants addressed to the player for 3 s; `SendRequested` sends a scan two or more peers want once on the channel, else whispers it.
5. `OnScan` gathers the points of a scan and class from any sender. When the copy is whole, `VerifyScan` queues its hash (copies of the same class arriving meanwhile are ignored), then `StoreScan` compares it with the scanner's hash and stores the points under the scanner (`AddRemote`). A copy that does not match is dropped, and if one peer sent all of it, that peer is not asked again this session.

Hashing (`QueueHash`, `HashStep`): own scans and received copies are hashed in one queue, about 4 ms and at most 200 item keys per frame (`P.NewScanHash`). A job sorts its item keys when it reaches the front, then reads and hashes the points a few keys per frame. Turning Exchange off empties the queue.

Debug log: in debug mode (`/nite enable debug`) Exchange prints one `[Debug] Sync:` line per action, never one per message: announcing (own and held scans, own scans waiting for hashes), an inventory heard, a want sent (and the holder that did not answer) or received (and whether it is served), a transfer queued, sent or dropped (queue full, throttled, failed), a copy started, checked (time and frames), stored or rejected, an incomplete copy given up, own hashes queued and done (time and frames), sending paused (combat, instance, chat messaging lockdown) and resumed, and messages from a blocked player (once per player). Scans are named by scanner and local time (`Alice-Realm 12-05 14:30`).

Caps (`WithinCaps`): a scan with more points than 1.5 times the item keys seen in the house, and at least 50,000 (a guess, not measured on Retail), is skipped; of the rest, per scanner and server day only the newest `MaxScansPerDay` scans count. Scans outside the caps are not asked for, not stored and not offered on to others. With AuctioniteBlocklist loaded and its Players component on ([blocklist.md](blocklist.md)), a blocked scanner is skipped too and every message from a blocked peer is dropped, so they get no answers (broadcasts on the channel still reach them).

| Member | Description |
|---|---|
| `Exchange:Announce()` | Queues the inventory on GUILD and PARTY/RAID as configured; returns `false` when Sync is off or there is no guild or group. |
| `Exchange:ScheduleAnnounce(delay)` | Announces after `delay` seconds; repeated calls merge. Does nothing while Exchange is disabled. |
| `Exchange:PrintStatus()` | `/nite sync`. |
| `Exchange:ScanData()` | `Auctionite.Module.Auctions.ScanData`. |
| `Exchange:WindowStart()` | Server time of the oldest scan in the window: `min(WindowDays, RawDays)` days ago. |
| `Exchange.ParseClasses(text)` | `{ [class] = true or { [subclass] = true } }` from the `Classes` setting, or `nil` for every class. |
| `Exchange:WantsClass(class)`, `Exchange:KeepPoint(itemKey, class)` | The class filter for requests, and the subclass and item-level filter for storing. |
| `Exchange:WithinCaps(scans)`, `Exchange:AllowedScans()`, `Exchange:ScanPointLimit()` | The caps: `scans` are `{ Key, Scanner, Time, Points }` and the result is the set of keys within them; `AllowedScans` applies them to the heard scans (recomputed after an inventory and every `WantMissing`). `Exchange.relayable` is the set `BuildInventory` offers on and `OnWant` serves. |
| `Exchange:PickHolder(scanKey, scanner, class, count, previous?)` | The holder to ask: the scanner first unless it was `previous`, then others with `count` points by name; peers that sent a bad copy are skipped. |
| `Exchange:IsBlocked(name)` | `true` when AuctioniteBlocklist is loaded, its Players component is on, and `name` is blocked; `false` without the module. |
| `Exchange:CanSend()` | `false` in combat, in an instance, or during chat messaging lockdown. |
| `Exchange.stats` | `{ Sent, Received, Merged, Rejected }`: messages, points, points stored, copies rejected. |
| Timers | In debug mode: `Sync.Exchange.HashFrame` (the hash queue's work in one frame), `Sync.Exchange.HashScan` and `Sync.Exchange.VerifyScan` (one own scan class or one received copy, from the start of its job to its hash, across frames; own hashes are cached per scan, class and point count), `Sync.Exchange.EncodeScan` (`/nite perf`). |
| `.heard`, `.holders`, `.wants`, `.complete`, `.incoming`, `.requests`, `.rejected`, `.control`, `.data`, `.pending`, `.hashes`, `.hashJobs`, `.hashingOwn`, `.verifying`, `.blockedLogged`, `.pausedFor`; `OwnHash`, `QueueHash`, `ScheduleHashStep`, `HashStep`, `VerifyScan`, `StoreScan`, `BuildInventory`, `BroadcastChannels`, `HeldCount`, `ScheduleWants`, `Pump`, `Enqueue`, `EnqueueScan`, `NextMessage` | Internal. |

| Command | Action |
|---|---|
| `/nite sync` | Status. |
| `/nite sync now` | Announce now. |
| `/nite sync on` / `off` | Enable or disable the Exchange component. Owned by the Sync module, not Exchange, so it works while Exchange is off. |

```lua
local Exchange = Auctionite.Module.Sync and Auctionite.Module.Sync.Exchange
if Exchange and Exchange.isEnabled then Exchange:Announce() end
```

The protocol library (`ns.Protocol`, private to the module), version 3 (`P.Version`; version 2 is not understood any more). Every message is `<code>3~<houseKey>~` followed by `~`-separated fields; numbers are `ScanData.ToB36` (0 written as nothing, `-` for negative), and names may hold anything but control characters and `~ ; , :` (`P.IsValidName`).

| Message | Format | Decoded fields |
|---|---|---|
| Inventory `I` | `scanner~time,class:count:hash,...;time,...` | `Scanner`, `Scans = { { Time, Classes = { [class] = points }, Hashes = { [class] = hash } } }`. Hashes are empty when a peer lists a scan it holds; only the scanner sends them. A scan with more classes than fit one message continues in the next with its time repeated. |
| Want `W` | `holder~scanner~time,class,...;time` | `Holder`, `Scanner`, `Wants = { { Time, Classes } }`; `Classes` is `nil` for every class. |
| Scan `S` | `scanner~time~class~itemKey,MinPrice,MedianPrice,Quantity,Auctions;...` | `Scanner`, `Time`, `Class`, `Points` (each with `ItemKey` and `Time`). Records carry no time; malformed records are dropped. |

`P.ScanHash(houseKey, scanner, time, class, points)` is the checksum of one scan in one item class: SHA-256 over `houseKey~scanner~time~class~` and the records joined by `;`, sorted by item key, truncated to `P.HashBytes` (16) and written in base 64 without padding (`P.Base64`, 22 characters). `P.NewScanHash(houseKey, scanner, time, class)` gives the same hash fed one record at a time (`:Add(point)` in item key order, then `:Final()`), so it can be spread over frames. `P.EncodeRecord(point)` gives one record; `P.EncodeInventory`, `P.EncodeWant` and `P.EncodeScan` return lists of messages of at most `P.MaxLength` bytes. `P.Decode(text)` returns the decoded message, `{ Type, Version, House }` only for another version, or `nil` when malformed. `P.IsValidKey(itemKey)` checks an item key.

The SHA-256 library (`ns.SHA256`, private to the module, FIPS 180-4 on WoW's `bit` library): `SHA256.New()` returns a hasher with `:Update(text)` (hashes whole 64-byte blocks, keeps the rest, returns the hasher, so a large input can be fed across frames) and `:Final()` (the 32-byte digest; the hasher cannot be used afterwards); `SHA256.Digest(text)` and `SHA256.Hex(text)` hash a whole string. Every sum is reduced mod 2^32, so the result does not depend on whether `bit` returns signed or unsigned numbers. `tests/harness.lua` provides a pure-Lua `bit` (`H.Bit(signed)`) for plain Lua 5.1.
