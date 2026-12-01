# AuctioniteSync — Design

AuctioniteSync is an **Auctionite Module** that keeps `AuctioniteDB.ScanData`
in sync between players running Auctionite, peer to peer, over WoW addon
messages. There is no server: every peer is equal, and only data that differs
is exchanged.

See `Auctionite/DESIGN.md` for the core, the module system and the scan data
format and merge rule.

## Files

| File | Purpose |
|---|---|
| `AuctioniteSync.toc` | `## Dependencies: Auctionite`. **Not** load-on-demand: always loaded when the addon is enabled. |
| `Protocol.lua` | Pure-Lua protocol: hashing, checksum index, message encoding/decoding. No WoW API, so it can be tested with plain Lua 5.1. |
| `Sync.lua` | Addon messaging, send queue, sessions, message handlers, `/nite sync`. |

No XML: the module has no UI of its own.

## Data model

Scan data entries are last-writer-wins registers (see the core's
`Nite.IsNewerScanEntry`): newer `Time` wins, ties go to the higher `Price`, then
the higher `Quantity`. Merging is order-independent and repeatable, so peers can
receive the same entry many times, from anyone, in any order, and still end up
with identical data. That's what makes a serverless design safe.

Only the current connected-realm group (`Nite:GetRealmKey()`) is synced; every
message carries the realm key and messages for other realms are ignored.

## Finding differences cheaply

Addon messages are small (255 bytes) and throttled (about one per second
sustained), so sending everything is not an option. Instead the data is split
into a two-level checksum tree:

```
item key --hash--> leaf (0-255) ---> bucket = leaf / 16 (0-15)

leaf checksum   = sum of entry hashes in the leaf (mod 2^32)
bucket checksum = sum of its 16 leaf checksums (mod 2^32)
```

- Item keys are hashed with djb2 (`Protocol.Hash`). Entry hashes mix the key
  hash with `Time`, `Price` and `Quantity`, using arithmetic only, since plain
  Lua 5.1 has no bit operations.
- Sums are order-independent, so a checksum only depends on the data, not on
  how it was inserted, and can be updated incrementally:
  `sum = sum − oldEntryHash + newEntryHash`.
- The index (`Protocol.BuildIndex`) is built once and updated incrementally as
  entries merge. It is rebuilt only when another source (for example a scanner)
  fires `SCAN_DATA_UPDATED`.

## Protocol

Prefix `AuctioniteSync`. Each message is text, fields separated by `~`
(no `|`, which is the chat escape character):

```
<code><version>~<realmKey>~<payload>
```

| Message | Code | Channel | Payload |
|---|---|---|---|
| Hello | `H` | GUILD, PARTY, RAID | 16 bucket checksums (8 hex digits each) |
| Leaves | `L` | WHISPER | bucket id, then its 16 leaf checksums |
| Request | `R` | WHISPER | leaf ids, 2 hex digits each |
| Data | `D` | WHISPER | leaf id, then `key,time,price,qty` records joined by `;` (numbers in base 36) |

Message types are `Nite.Enum.SyncMessage` (`Hello`, `Leaves`, `Request`,
`Data`); the one-letter codes are only the wire format. Messages with another
protocol version are ignored.

### Exchange

```
Alice                                         Bob
  |-- Hello (bucket sums) ---- GUILD/PARTY/RAID -->|  compare buckets
  |<-------- Leaves (for each differing bucket) ---|  whisper
compare leaves
  |-- Data (Alice's entries, differing leaves) --->|  merge
  |-- Request (differing leaves) ----------------->|
  |<----------------------- Data (Bob's entries) --|  merge
```

1. A peer broadcasts **Hello** with its 16 bucket checksums.
2. Each receiver compares them with its own. For every bucket that differs, it
   whispers back **Leaves** with its 16 leaf checksums for that bucket. If
   nothing differs, it stays silent.
3. The announcer compares leaf checksums. For every differing leaf it sends its
   own entries (**Data**) and asks for the other side's (**Request**).
4. The receiver answers a Request with Data for those leaves.
5. Both merge with the last-writer-wins rule. After one exchange both sides hold
   the newest entry for every item either had.

Data for a leaf is sent newest first, so if a transfer is cut short the freshest
prices arrive first. Each Data message holds whole records, so messages never
need reassembly and can be processed in any order.

### When Hellos are sent

- 15–45 seconds after login (random, so a guild logging in together doesn't
  send at once),
- every `AnnounceInterval` seconds (default 900),
- 60 seconds after another source updates scan data (debounced),
- 30 seconds after someone joins your party or raid,
- `/nite sync now`.

## Sending: throttling and queueing

WoW throttles addon messages per prefix; exceeding it drops messages. Sending
goes through a queue pumped every 0.25 seconds with a token bucket (burst 8,
1 message per second), with control messages (Hello, Leaves, Request) always
before data.

- Data transfers are queued per `(peer, leaf)`, de-duplicated, and encoded only
  when they reach the front, so they carry the latest data.
- At most `MaxQueue` (2000) leaf transfers are queued; anything beyond that is
  caught by the next Hello round, because the checksums will still differ.
- Sending pauses in combat (`InCombatLockdown`) and inside instances
  (`IsInInstance`). Newer clients restrict addon communication in instances; the
  queue resumes when you leave.

**Version-independent sending:** `C_ChatInfo` exists since 8.0, older clients
have globals, resolved once as `local ChatInfo = C_ChatInfo or _G`. The return
value of `SendAddonMessage` differs by client, so it is normalized to
`Nite.Enum.SyncSendResult`:

| Client returns | Meaning |
|---|---|
| nothing (old clients) or `true` | `Sent` |
| `false` (8.x–10.x) | `Throttled`, retried up to 5 times |
| `Enum.SendAddonMessageResult.Success` | `Sent` |
| `…AddonMessageThrottle` / `…ChannelThrottle` | `Throttled` |
| anything else, or a Lua error | `Failed`, dropped |

References:
[C_ChatInfo.SendAddonMessage](https://warcraft.wiki.gg/wiki/API_C_ChatInfo.SendAddonMessage),
[C_ChatInfo.RegisterAddonMessagePrefix](https://warcraft.wiki.gg/wiki/API_C_ChatInfo.RegisterAddonMessagePrefix),
[CHAT_MSG_ADDON](https://warcraft.wiki.gg/wiki/CHAT_MSG_ADDON),
[InCombatLockdown](https://warcraft.wiki.gg/wiki/API_InCombatLockdown),
[IsInInstance](https://warcraft.wiki.gg/wiki/API_IsInInstance),
[C_Timer.NewTicker](https://warcraft.wiki.gg/wiki/API_C_Timer.NewTicker).

## Sessions and trust

Anyone can whisper an addon message, so whispered messages are only accepted
from peers with an open **session**:

- receiving a Hello on GUILD, PARTY or RAID opens a session with the sender
  (only if that channel is enabled in settings and something differs),
- Leaves are accepted within 120 seconds of our own Hello, which opens a session,
- Request and Data are only accepted from peers with a session,
- sessions expire 300 seconds after their last activity, and at most
  `MaxSessions` (3) are open at once, so a big guild can't flood one player;
  others get their turn on a later Hello.

Incoming data is also validated: item keys must match `^[%w:%-]+$` and belong
to the stated leaf, numbers must parse, and entries timestamped more than
5 minutes in the future (by `GetServerTime`) are dropped, so a peer can't make
an entry win forever.

**Limit:** a guild or group member can still send false prices with plausible
timestamps. Only sync with people you trust; turn off `Guild` or `Group` sync
to narrow it down.

Sender names are compared in `Name-Realm` form. Whispers between realms only
work where the game allows them (same or connected realm, or the same group).

References:
[GetServerTime](https://warcraft.wiki.gg/wiki/API_GetServerTime),
[IsInGuild](https://warcraft.wiki.gg/wiki/API_IsInGuild),
[IsInGroup](https://warcraft.wiki.gg/wiki/API_IsInGroup),
[IsInRaid](https://warcraft.wiki.gg/wiki/API_IsInRaid),
[GROUP_ROSTER_UPDATE](https://warcraft.wiki.gg/wiki/GROUP_ROSTER_UPDATE).

## Lifecycle

| Step | What happens |
|---|---|
| `OnInitialize` | Loads settings from `AuctioniteDB.Modules.AuctioniteSync`. |
| `OnEnable` (login) | Resolves realm key and player name, registers the prefix, listens to `CHAT_MSG_ADDON` and `GROUP_ROSTER_UPDATE` on its own event frame, subscribes to `SCAN_DATA_UPDATED`, starts the pump and announce timers. |
| On merge | Writes through `Nite:MergeScanEntry`, updates the index, fires `SCAN_DATA_UPDATED` with source `AuctioniteSync` (which it then ignores itself). |

The module uses its own event frame rather than `Nite:RegisterEvent`, because the
core keeps a single handler per event.

## Settings

`AuctioniteDB.Modules.AuctioniteSync`:

| Key | Default | Meaning |
|---|---|---|
| `Enabled` | `true` | Master switch (`/nite sync on|off`). |
| `Guild` | `true` | Sync with guild members. |
| `Group` | `true` | Sync with party/raid members. |
| `AnnounceInterval` | `900` | Seconds between periodic Hellos (applies after `/reload`). |
| `MaxSessions` | `3` | Peers exchanged with at once. |
| `MaxQueue` | `2000` | Queued leaf transfers. |

## Slash command

| Command | Action |
|---|---|
| `/nite sync` | Status: realm, entry count, sessions, queue, counters. |
| `/nite sync now` | Send a Hello now. |
| `/nite sync on` / `off` | Enable or disable sync (off also clears the queue). |

## Bandwidth

At about one 255-byte message per second, roughly 10 entries move per second.
In a plain-Lua simulation, three peers starting with 1,500, 1,000 and 0 entries
converged in about 21 minutes. Once peers agree, sync costs one Hello per
`AnnounceInterval`, and a single new price reached all peers in 9 messages.
A first sync of a very large database can take hours; it resumes across Hello
rounds and sends the newest data first.

## Testing outside the game

`Protocol.lua` only needs Lua 5.1 and an `Auctionite` table with an `Enum`
field. The whole module (with the real `Core.lua`) can be run against stubbed
WoW functions and a fake message bus, which is how the numbers above were
measured.
