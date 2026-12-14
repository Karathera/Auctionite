-- Run from the repository root: lua5.1 tests/test_sync_keep.lua
-- Sync's queues survive a reload: saved at PLAYER_LOGOUT in AuctioniteSyncDB, restored when Sync enables at login.
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
   Auctionite = H.CoreFiles,
   AuctioniteData = H.DataFiles,
   AuctioniteAuctions = H.AuctionsFiles,
   AuctioniteSync = H.SyncFiles,
}
local addons = {
   { name = "AuctioniteData", module = "1", lod = true },
   { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteData" },
     loadOn = "AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI", commands = "show" },
   { name = "AuctioniteSync", module = "1", lod = true, deps = { "AuctioniteData" }, loadOn = "PLAYER_LOGIN",
     commands = "sync" },
}
local house = "Realm-Shared"
local sc = H.serverClock
local function Now() return H.serverClock + math.floor(H.clock) end
local function EX(env) return env.Auctionite.Module.Sync.Exchange end

---@param opts table? db, cfg and syncDB for the new peer
local function Alice(opts)
   opts = opts or {}
   local env = H.NewPeer("Alice", { files = files, addons = addons, db = opts.db, cfg = opts.cfg, syncDB = opts.syncDB })
   H.Step(0)
   assert(EX(env).isEnabled, "Exchange enabled at login")
   assert(env.loadedAddOns.AuctioniteData and not env.loadedAddOns.AuctioniteAuctions,
      "Sync and Data load at login; Auctions waits for the Auction House")
   return env
end

-- Counts Sync debug lines, status color removed, that match the Lua pattern text.
local function Logged(env, text)
   local n, prefix = 0, "Auctionite Sync|r: [Debug] "
   for _, line in ipairs(env.printed) do
      local start = line:find(prefix, 1, true)
      if start then
         local rest = line:sub(start + #prefix):gsub("^|cff%x%x%x%x%x%x(<[%u_]+>)|r", "%1")
         if rest:find(text) then n = n + 1 end
      end
   end
   return n
end

local function Copy(value)
   if type(value) ~= "table" then return value end
   local copy = {}
   for k, v in pairs(value) do copy[k] = Copy(v) end
   return copy
end

-- Alice's own scan: items 1 to 100 are class 2, the rest class 7
for id = 1, 100 do H.itemClasses[id] = 2 end
local A = Alice()
A.SlashCmdList.AUCTIONITE("enable debug")
local exA = EX(A)
local t1, t2 = sc - 3000, sc - 1000
local sd = A.Auctionite.Module.Data.ScanData
for i = 1, 300 do
   local price = 100 + i * 7
   sd:AddLocal(nil, tostring(i), { Time = t1, MinPrice = price, MedianPrice = price + 3, Quantity = 1, Auctions = 1 })
end
sd:NotifyUpdated(house, 300, "Scanner")
for _ = 1, 12 do
   if exA.hashes[t1 .. "~2~100"] and exA.hashes[t1 .. "~7~200"] then break end
   H.Run(10)
end
local hash2 = exA.hashes[t1 .. "~2~100"]
assert(hash2 and exA.hashes[t1 .. "~7~200"], "the own scan is hashed before the reload")
exA.hashes[(sc - 30 * 86400) .. "~2~5"] = "old"

-- work waiting at logout: combat holds the send queue
A.InCombatLockdown = function() return true end
exA:EnqueueScan("Alice-Realm", true, t1, 2, "GUILD")
exA:EnqueueScan("Alice-Realm", true, t1, 7, "WHISPER", "Bob-Realm")
local bobKey, wantKey = "Bob-Realm~" .. t2, "Bob-Realm~" .. t2 .. "~2"
exA.heard[bobKey] = { Scanner = "Bob-Realm", Time = t2, Counts = { [2] = 50 }, Hashes = { [2] = "bobhash" } }
exA.holders[bobKey] = { ["Bob-Realm"] = { Channel = "GUILD", Counts = { [2] = 50 } } }
local since = H.clock - 20
exA.wants[wantKey] = { Holder = "Bob-Realm", Since = since }
exA.requests["Alice-Realm~" .. t1] = { Scanner = "Alice-Realm", Local = true, Time = t1, Classes = { [7] = true },
   Peers = { ["Cara-Realm"] = true }, Channel = "GUILD" }
exA.incoming[wantKey] = { Points = {}, N = 0, Count = 50, Peers = { ["Bob-Realm"] = true }, Since = H.clock }
local keys = { exA.data[1].Key, exA.data[2].Key }
local oldKey = "Old-Realm~" .. (sc - 30 * 86400)
exA.heard[oldKey] = { Scanner = "Old-Realm", Time = sc - 30 * 86400, Counts = { [2] = 5 }, Hashes = { [2] = "old" } }
exA.holders[oldKey] = { ["Old-Realm"] = { Channel = "GUILD", Counts = { [2] = 5 } } }
exA.holders["Cy-Realm~" .. t2] = { ["Cy-Realm"] = { Channel = "GUILD", Counts = { [2] = 9 } } }

A.FireEvent("PLAYER_LOGOUT")
local save = A.AuctioniteSyncDB
assert(type(save) == "table" and save.Player == "Alice-Realm" and save.House == house
   and save.Version == A.Auctionite.Version and save.Saved == Now(), "the save names the player, house and version")
assert(save.Incoming == nil and save.incoming == nil, "half-received copies are not saved")
assert(save.Heard[oldKey] == nil and save.Holders[oldKey] == nil and save.Heard[bobKey] and save.Holders[bobKey]
   and save.Holders["Cy-Realm~" .. t2], "heard scans and holders outside the window are not saved")
assert(Logged(A, "^<SAVED> 2 transfers, 1 scans heard 1 asks 1 requests 2 own hashes, %-$") == 1,
   "saving is logged with what was kept")
local saved = Copy(save)

-- the reload: a new Alice starts with the same saved variables 30 seconds later
H.Run(30)
local A2 = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG, syncDB = Copy(saved) })
local ex2 = EX(A2)
assert(A2.AuctioniteSyncDB == nil, "the save is cleared once read")
assert(Logged(A2, "^<RESTORED> 2 transfers, 1 scans heard 1 asks 1 requests 2 own hashes, %- %- saved 30 s ago$")
   == 1, "restoring is logged")
assert(not A2.loadedAddOns.AuctioniteAuctions, "the save is restored at login, without an Auction House visit")
assert(#ex2.data == 3 and ex2.data[1].Key == keys[1] and ex2.data[2].Key == keys[2]
   and ex2.data[3].Key == table.concat({ "Alice-Realm", t1, 7, "WHISPER", "Cara-Realm" }, "~"),
   "queued transfers come back in order, then the requests")
assert(ex2.pending[keys[1]] and ex2.data[1].Local == true and ex2.data[2].Target == "Bob-Realm",
   "a restored transfer keeps its target and is marked pending")
assert(next(ex2.requests) == nil, "restored requests are queued as transfers")
assert(ex2.heard[bobKey] and ex2.heard[bobKey].Hashes[2] == "bobhash"
   and ex2.holders[bobKey]["Bob-Realm"].Channel == "GUILD", "heard scans and their holders come back")
assert(ex2.wants[wantKey] and ex2.wants[wantKey].Holder == "Bob-Realm" and ex2.wants[wantKey].Since == since,
   "an ask keeps its age, the time away included")
assert(next(ex2.incoming) == nil, "no half-received copy comes back")
assert(ex2.hashes[t1 .. "~2~100"] == hash2 and ex2.hashes[(sc - 30 * 86400) .. "~2~5"] == nil,
   "own hashes in the window come back; older ones are dropped")

local sentBeforeAnnounce = false
for _ = 1, 14 do
   H.Run(1)
   if Logged(A2, "^<SENT> ") > 0 and Logged(A2, "^<ANNOUNCED> ") == 0 then sentBeforeAnnounce = true end
end
assert(sentBeforeAnnounce, "restored transfers are sent without a new announce")
for _ = 1, 12 do
   if #ex2.data == 0 then break end
   H.Run(10)
end
assert(#ex2.data == 0 and Logged(A2, "^<SENT> ") == 3, "every restored transfer is sent")
assert(Logged(A2, "^<HASHING> ") == 0, "the own scan is not hashed again")

-- a save that does not fit is ignored, never partly applied
local function Ignored(change, reason, message)
   local bad = Copy(saved)
   change(bad)
   local env = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG, syncDB = bad })
   local ex = EX(env)
   assert(env.AuctioniteSyncDB == nil and next(ex.heard) == nil and next(ex.wants) == nil and #ex.data == 0
      and ex.hashes[t1 .. "~2~100"] == nil, message)
   assert(Logged(env, "^<DROPPED> %-, saved work, %- %- " .. reason .. "$") == 1, message .. " (logged)")
end
local now = Now()
Ignored(function(s) s.Saved = now - 960 end, "saved 960 s ago", "a save 16 minutes old is ignored")
Ignored(function(s) s.Saved = now - 900 end, "saved 900 s ago", "a save 15 minutes old is ignored")
local fresh = Copy(saved)
fresh.Saved = now
local A3 = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG, syncDB = fresh })
assert(Logged(A3, "^<RESTORED> .- saved 0 s ago$") == 1 and EX(A3).heard[bobKey], "a save of this second is restored")
Ignored(function(s) s.Saved = now + 60 end, "saved in the future", "a save from the future is ignored")
Ignored(function(s) s.Player = "Bob-Realm" end, "from Bob%-Realm", "a save of another player is ignored")
Ignored(function(s) s.House = "Realm-Horde" end, "from house Realm%-Horde", "a save of another house is ignored")
Ignored(function(s) s.Version = "99.0.0" end, "from version 99%.0%.0", "a save of another version is ignored")
Ignored(function(s) s.Saved = nil end, "saved %?", "a save without a time is ignored")
Ignored(function(s) s.Wants[wantKey].Age = nil end, "unreadable", "a save with an ask without an age is ignored")
Ignored(function(s) s.Transfers[2].Class = nil end, "unreadable", "a save with a broken transfer is ignored")
Ignored(function(s) s.Requests["Alice-Realm~" .. t1].Peers = nil end, "unreadable",
   "a save with a broken request is ignored")
Ignored(function(s) s.Heard = "x" end, "unreadable", "a save with broken heard scans is ignored")
Ignored(function(s) s.Holders[bobKey]["Bob-Realm"] = 3 end, "unreadable", "a save with a broken holder is ignored")
for field, value in pairs({ Scanner = 5, Time = "x", Counts = 1, Hashes = 1 }) do
   Ignored(function(s) s.Heard[bobKey][field] = value end, "unreadable", "a save with a heard scan's bad " .. field
      .. " is ignored")
end
for field, value in pairs({ Channel = 5, Counts = 1 }) do
   Ignored(function(s) s.Holders[bobKey]["Bob-Realm"][field] = value end, "unreadable",
      "a save with a holder's bad " .. field .. " is ignored")
end
Ignored(function(s) s.Wants[wantKey].Holder = 5 end, "unreadable", "a save with an ask's bad holder is ignored")
Ignored(function(s) s.Hashes[t1 .. "~2~100"] = 3 end, "unreadable", "a save with a broken hash is ignored")
local empty = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG })
assert(Logged(empty, "^<RESTORED> ") == 0 and Logged(empty, "^<DROPPED> %-, saved work") == 0,
   "no save, nothing logged")
local junk = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG, syncDB = "junk" })
assert(junk.AuctioniteSyncDB == nil and Logged(junk, "^<DROPPED> %-, saved work, %- %- not a table$") == 1,
   "a save that is not a table is cleared")

-- disabled Sync saves nothing
local off = Alice({ db = A.AuctioniteDB, cfg = A.AuctioniteCFG })
off.SlashCmdList.AUCTIONITE("sync off")
off.FireEvent("PLAYER_LOGOUT")
assert(off.AuctioniteSyncDB == nil, "Sync turned off saves nothing")
off.SlashCmdList.AUCTIONITE("sync on")

print("sync keep tests passed")
