-- Run from the repository root: lua5.1 tests/test_sync.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
   Auctionite = H.CoreFiles,
   AuctioniteData = H.DataFiles,
   AuctioniteAuctions = H.AuctionsFiles,
   AuctioniteSync = H.SyncFiles,
   AuctioniteBlocklist = { "AuctioniteBlocklist/Players.lua" },
}
local addons = {
   { name = "AuctioniteData", module = "1", lod = true },
   { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteData" },
     loadOn = "AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI", commands = "show" },
   { name = "AuctioniteSync", module = "1", lod = true, deps = { "AuctioniteData" }, loadOn = "PLAYER_LOGIN",
     commands = "sync" },
   { name = "AuctioniteBlocklist", module = "1", lod = true, loadOn = "PLAYER_LOGIN" },
}
local function Peer(n)
   local env = H.NewPeer(n, { files = files, addons = addons })
   local m = env.Auctionite.Module
   assert(m.Data and m.Sync and m.Auctions == nil, "login loads Data and Sync; Auctions waits for the Auction House")
   assert(env.AuctioniteDB.version == 2, "AuctioniteDB owned by Data")
   assert(m.Sync.Exchange.isEnabled, "Exchange enabled at login")
   env.FireEvent("AUCTION_HOUSE_SHOW")
   assert(m.Auctions and m.Auctions.AuctionFrame and not m.Frame, "an AH visit loads Auctions")
   return env
end
local A, B, C = Peer("Alice"), Peer("Bob"), Peer("Cara")
A.SlashCmdList.AUCTIONITE("enable debug")

-- AH state lives in Auctionite.State
local AH = A.Auctionite.Module.Data.AH
A.FireEvent("AUCTION_HOUSE_SHOW")
assert(AH:IsOpen() and A.Auctionite.State.Data.AH.IsOpen == true)
A.FireEvent("AUCTION_HOUSE_CLOSED")
assert(not AH:IsOpen() and A.Auctionite:GetState("Data.AH.IsOpen") == false)
assert(A.Auctionite.State.Auctions == nil or A.Auctionite.State.Auctions.AH == nil, "no AH state under Auctions")
local sc = H.serverClock

local function SD(env) return env.Auctionite.Module.Data.ScanData end
local function EX(env) return env.Auctionite.Module.Sync.Exchange end
local house = "Realm-Shared"
local log = {}
local deliver = H.Deliver
H.Deliver = function()
   for _, m in ipairs(H.bus) do log[#log + 1] = m end
   return deliver()
end
local function Now() return H.serverClock + math.floor(H.clock) end
-- a scan: every item of one pass shares one Time; items 1 to 100 are class 2, the rest class 7
for id = 1, 100 do H.itemClasses[id] = 2 end
local function Scan(env, keys, time, priceBase)
   local sd = SD(env)
   for _, key in ipairs(keys) do
      local i = tonumber(key:match("^%d+"))
      local price = priceBase + i * 7
      sd:AddLocal(nil, key, { Time = time, MinPrice = price, MedianPrice = price + 3, Quantity = i % 20 + 1,
         Auctions = i % 5 + 1 })
   end
   sd:NotifyUpdated(house, #keys, "Scanner")
end
local function Range(from, to)
   local keys = {}
   for i = from, to do keys[#keys + 1] = tostring(i) end
   return keys
end
local function Holds(env, scanner, time) return #SD(env):GetScanPoints(nil, scanner, time) end
local function RunUntil(seconds, done)
   for _ = 1, seconds / 10 do
      if done() then return true end
      H.Run(10)
   end
   return done()
end

-- every peer gets every scan, under its scanner; a scan two peers want goes out once on the guild channel
local t1, t2 = sc - 3000, sc - 1000
Scan(A, Range(1, 300), t1, 100)
Scan(B, Range(201, 500), t2, 500)
local sent0 = H.sent
assert(RunUntil(600, function()
   return Holds(B, "Alice-Realm", t1) == 300 and Holds(A, "Bob-Realm", t2) == 300 and Holds(C, "Alice-Realm", t1) == 300
      and Holds(C, "Bob-Realm", t2) == 300
end), "every peer holds every scan")
print("scans converged after", math.floor(H.clock), "s, messages", H.sent - sent0)
local a250 = SD(A):GetPoints(nil, "250")
local b250 = SD(B):GetPoints(nil, "250", nil, nil, "Alice-Realm")
for _, field in ipairs(SD(A).PointFields) do
   assert(b250[field][1] == a250[field][1], "every point field crosses Sync: " .. field)
end
local houseA = SD(A):Get()
for key, scanners in pairs(houseA.Remote) do assert(not scanners["Alice-Realm"], "own scans never go to Remote") end
local function Messages(code, scanner, time, channel)
   local n = 0
   for _, m in ipairs(log) do
      local prefix = code .. "3~" .. house .. "~" .. scanner .. "~" .. SD(A).ToB36(time)
      if m.text:sub(1, #prefix) == prefix and m.channel == channel then
         n = n + 1
      end
   end
   return n
end
assert(Messages("S", "Alice-Realm", t1, "GUILD") > 0 and Messages("S", "Alice-Realm", t1, "WHISPER") == 0,
   "Bob and Cara both wanted Alice's scan, so it went out once on the guild channel")
for _, label in ipairs({ "Sync.Exchange.HashScan", "Sync.Exchange.EncodeScan", "Sync.Exchange.VerifyScan",
                         "Sync.Exchange.WorkFrame", "Data.ScanData.BuildScanIndex" }) do
   assert(A.Auctionite.Perf[label] and A.Auctionite.Perf[label].Count > 0, "debug mode times " .. label)
end
assert(next(B.Auctionite.Perf) == nil, "no timings recorded outside debug mode")
-- debug mode logs Sync's actions to chat, one line each
-- counts the Sync lines that start with text, or that hold it anywhere
-- Counts Sync debug lines, status color removed, that start with text, hold it (anywhere), or match it when it
-- starts with "^" (a Lua pattern).
local function Logged(env, text, anywhere)
   local n, prefix = 0, "Auctionite Sync|r: [Debug] "
   for _, line in ipairs(env.printed) do
      local start = line:find(prefix, 1, true)
      if start then
         local rest = line:sub(start + #prefix):gsub("^|cff%x%x%x%x%x%x(<[%u_]+>)|r", "%1")
         local at
         if text:sub(1, 1) == "^" then at = rest:find(text) else at = rest:find(text, 1, true) end
         if at and (anywhere or at == 1) then n = n + 1 end
      end
   end
   return n
end
for _, text in ipairs({ "<ANNOUNCED> ", "<HASHING> ", "^<HASHED> %d+/%d+ points, Alice%-Realm .- class %-?%d+, %S+ %- ",
                        "<HEARD> 1 scans, Bob-Realm from Bob-Realm on GUILD, -",
                        "^<ASKED> %d+ classes, Bob%-Realm .- from Bob%-Realm on ",
                        "^<WANTED> %-, Alice%-Realm %S+ %S+ classes [%d%- ]*%d by Bob%-Realm, %-$",
                        "^<SENDING> %d+ classes, Alice%-Realm ",
                        "^<SENT> %d+/%d+ messages, Alice%-Realm .- class %-?%d+ to %S+, [^-]",
                        "^<RECEIVING> 0/300 points, Bob%-Realm .- from ", "^<CHECKING> 300/300 points, Bob%-Realm ",
                        "^<CHECKED> 300/300 points, Bob%-Realm ",
                        "^<STORED> 300/300 points, Bob%-Realm .- from %S+, [^-]" }) do
   assert(Logged(A, text) > 0, "debug mode logs: " .. text)
end
assert(Logged(B, "") == 0, "no Sync lines outside debug mode")
local LogEvent = A.namespaces.AuctioniteSync.LogEvent
local function LastLine() return A.printed[#A.printed]:match("%[Debug%] (.*)$") end
LogEvent("STORED", "7000/7000 points", "Zz-Test 12-07 09:53 class -1 from Peer-Realm", "3f9a1c2eXYZ")
assert(LastLine() == "|cff009e73<STORED>|r 7000/7000 points, Zz-Test 12-07 09:53 class -1 from Peer-Realm, 3f9a1c2e",
   "an event line: status, progress, source and the hash's first 8 characters")
LogEvent("REJECTED", nil, nil, nil, "hash does not match")
assert(LastLine() == "|cffd55e00<REJECTED>|r -, -, - - hash does not match", "empty fields print -, a reason follows")
for color, statuses in pairs({
   ["009e73"] = { "STORED", "SENT", "CHECKED", "HASHED", "RESTORED", "RESUMED" },
   f0e442 = { "HASHING", "CHECKING", "SENDING", "RECEIVING", "ASKED", "PAUSED", "SAVED" },
   d55e00 = { "REJECTED", "DROPPED", "FAILED", "GAVE_UP", "BLOCKED", "REFUSED" },
   ffffff = { "HEARD", "WANTED", "ANNOUNCED" },
}) do
   for _, status in ipairs(statuses) do
      LogEvent(status)
      assert(LastLine():find("^|cff" .. color .. "<" .. status .. ">|r "), status .. " is " .. color)
   end
end
LogEvent("SOMETHING_NEW")
assert(LastLine():find("^|cffffffff<SOMETHING_NEW>|r "), "a status without a color prints white")
for _, file in ipairs(H.SyncFiles) do
   local handle = assert(io.open(ROOT .. file))
   local source = handle:read("*a")
   handle:close()
   assert(not source:find("[^%w_]Log%("), file .. " logs through LogEvent only")
end
assert(EX(A).stats.Merged == 300 and EX(C).stats.Merged == 600, "stored points are counted")
-- a reload forgets which copies passed their hash; the scan index still shows them held
for _, env in ipairs({ A, B, C }) do env.wipe(EX(env).complete) end
local logAt = #log
H.Run(400)
for i = logAt + 1, #log do
   assert(not log[i].text:find("^W3~"), "a scan already held is not asked for again: " .. log[i].text)
end

-- provenance: received points never replace local scans and are kept per scanner
local e = SD(A):GetNewest(nil, "250")
local ownSeries, bobSeries = houseA.Local["250"], houseA.Remote["250"]["Bob-Realm"]
assert(e.Time == t2 and #ownSeries.Time == 1 and ownSeries.Time[1] == t1, "Alice's own scan is kept")
assert(bobSeries.Time[1] == t2 and bobSeries.MinPrice[1] == 500 + 250 * 7, "Bob's newer point is kept under Bob")
assert(not houseA.Local["450"] and houseA.Remote["450"]["Bob-Realm"], "received items go to Remote only")
assert(not SD(C):Get().Local["1"], "Cara scanned nothing, so her Local stays empty")
local function Pt(t, p) return { Time = t, MinPrice = p, MedianPrice = p, Quantity = 1, Auctions = 1 } end
local stored, newest = SD(A):AddRemote(nil, "250", "Bob-Realm", e)
assert(not stored and not newest and #bobSeries.Time == 1, "a point already held is stored once")
stored, newest = SD(A):AddRemote(nil, "250", "Bob-Realm", Pt(e.Time - 60, 1))
assert(stored and not newest and #bobSeries.Time == 2 and bobSeries.Time[1] == e.Time - 60
   and bobSeries.MinPrice[2] == e.MinPrice, "an older point goes into its place in the history")
assert(SD(A):GetNewest(nil, "250").Time == e.Time, "the newest view keeps the latest point")
stored, newest = SD(A):AddRemote(nil, "5", "Zed-Realm", Pt(t1 - 600, 1))
assert(stored and not newest and houseA.Remote["5"]["Zed-Realm"], "an older point from a new scanner is kept")
assert(SD(A):GetNewest(nil, "5").Time == t1, "but the newest view stays on the local scan")
assert(not SD(A):AddRemote(nil, "5", "Zed-Realm", { Time = sc }), "a point missing fields is refused")
assert(not pcall(SD(A).AddLocal, SD(A), nil, "5", { Time = sc }), "a local point missing fields is an error")
assert(not SD(A):AddLocal(nil, "5", SD(A):GetNewest(nil, "5")), "a local point already held is stored once")
houseA.Remote["5"] = nil
table.remove(bobSeries.Time, 1) table.remove(bobSeries.MinPrice, 1) table.remove(bobSeries.MedianPrice, 1)
table.remove(bobSeries.Quantity, 1) table.remove(bobSeries.Auctions, 1)
SD(A):ApplyConfig()

-- relay: Cara heard Alice's hash, Alice went away, so Cara takes Bob's copy
C.SlashCmdList.AUCTIONITE("enable debug")
C.SlashCmdList.AUCTIONITE("sync off")
local t3 = Now() - 10
Scan(A, Range(1, 120), t3, 900)
assert(RunUntil(300, function() return Holds(B, "Alice-Realm", t3) == 120 end), "Bob got Alice's new scan")
assert(Holds(C, "Alice-Realm", t3) == 0, "Cara is off")
C.SlashCmdList.AUCTIONITE("sync on")
EX(A):Announce()
H.Run(3)
assert(EX(C).heard["Alice-Realm~" .. t3], "Cara heard Alice's inventory")
A.SlashCmdList.AUCTIONITE("sync off")
EX(B):Announce()
assert(RunUntil(400, function() return Holds(C, "Alice-Realm", t3) == 120 end), "Cara took the scan from Bob")
assert(Messages("W", "Bob-Realm~Alice-Realm", t3, "GUILD") > 0, "after Alice did not answer, Cara asked Bob")
assert(Logged(C, "^<ASKED> %d+ classes, Alice%-Realm .- from Bob%-Realm on %S+, %- %- no answer from Alice%-Realm$")
   > 0,
   "asking another holder is logged")
A.SlashCmdList.AUCTIONITE("sync on")

-- only the scanner's own hash lets a copy in; a bad copy is dropped and its sender not asked again
local P = C.namespaces.AuctioniteSync.Protocol
local exC = EX(C)
local function Fire(env, text, channel, from) env.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", text, channel, from) end
local zedTime = Now() - 100
local zedPoints = {}
for i = 1, 4 do
   zedPoints[i] = { ItemKey = tostring(700 + i), Time = zedTime, MinPrice = 70 + i, MedianPrice = 71, Quantity = 1,
      Auctions = 1 }
end
local zedHash = P.ScanHash(house, "Zed-Realm", zedTime, 7, zedPoints)
local zedRecords = {}
for i, point in ipairs(zedPoints) do zedRecords[i] = P.EncodeRecord(point) end
local zedInput = table.concat({ house, "Zed-Realm", SD(C).ToB36(zedTime), SD(C).ToB36(7) }, "~") .. "~"
   .. table.concat(zedRecords, ";")
assert(zedHash == P.Base64(C.namespaces.AuctioniteSync.SHA256.Digest(zedInput):sub(1, P.HashBytes)),
   "a scan hash is SHA-256 over house~scanner~time~class~ and the records joined by ;")
local zedInventory = P.EncodeInventory(house, "Zed-Realm",
   { { Time = zedTime, Classes = { [7] = 4 }, Hashes = { [7] = zedHash } } })[1]
Fire(C, zedInventory, "GUILD", "Mallory-Realm")
assert(not exC.heard["Zed-Realm~" .. zedTime] and exC.holders["Zed-Realm~" .. zedTime]["Mallory-Realm"],
   "hashes from someone else than the scanner do not count; the sender becomes a holder")
local forged = { unpack(zedPoints) }
forged[2] = { ItemKey = "702", Time = zedTime, MinPrice = 1, MedianPrice = 71, Quantity = 1, Auctions = 1 }
Fire(C, P.EncodeScan(house, "Zed-Realm", zedTime, 7, zedPoints)[1], "WHISPER", "Mallory-Realm")
assert(Holds(C, "Zed-Realm", zedTime) == 0, "a scan whose scanner was never heard is dropped")
Fire(C, zedInventory, "GUILD", "Zed-Realm")
assert(exC.heard["Zed-Realm~" .. zedTime].Hashes[7] == zedHash, "the scanner's own inventory is heard")
Fire(C, P.EncodeScan(house, "Zed-Realm", zedTime, 7, forged)[1], "WHISPER", "Mallory-Realm")
assert(exC.verifying["Zed-Realm~" .. zedTime .. "~7"] == 4 and exC.stats.Rejected == 0,
   "a whole copy is checked in the hash queue, not at once")
H.Step(0)
assert(Holds(C, "Zed-Realm", zedTime) == 0 and exC.stats.Rejected == 1 and exC.rejected["Mallory-Realm"],
   "a copy that does not match the scanner's hash is rejected")
assert(Logged(C, "<REJECTED> 4/4 points, Zed-Realm ") == 1
   and Logged(C, " - hash does not match, Mallory-Realm is not asked again this session", true) == 1,
   "a rejection is logged")
assert(exC:PickHolder("Zed-Realm~" .. zedTime, "Zed-Realm", 7, 4) == "Zed-Realm"
   and exC:PickHolder("Zed-Realm~" .. zedTime, "Zed-Realm", 7, 4, "Zed-Realm") == "Zed-Realm",
   "the rejected peer is not asked, even when the scanner did not answer")
Fire(C, P.EncodeScan(house, "Zed-Realm", zedTime, 7, zedPoints)[1], "WHISPER", "Ned-Realm")
Fire(C, P.EncodeScan(house, "Zed-Realm", zedTime, 7, zedPoints)[1], "WHISPER", "Ole-Realm")
assert(#exC.workJobs == 1 and Holds(C, "Zed-Realm", zedTime) == 0,
   "a copy is stored only once its hash is checked; a second copy meanwhile is not checked again")
H.Step(0)
assert(Holds(C, "Zed-Realm", zedTime) == 4 and not exC.verifying["Zed-Realm~" .. zedTime .. "~7"],
   "a matching copy from anyone is stored under the scanner")
Fire(C, P.EncodeScan(house, "Cara-Realm", zedTime, 7, zedPoints)[1], "WHISPER", "Ned-Realm")
H.Step(0)
assert(Holds(C, "Cara-Realm", zedTime) == 0, "copies of one's own scans are not stored")
Fire(C, P.EncodeInventory("Realm-Horde", "Xia-Realm",
   { { Time = zedTime, Classes = { [7] = 4 }, Hashes = { [7] = zedHash } } })[1], "GUILD", "Xia-Realm")
assert(not exC.heard["Xia-Realm~" .. zedTime], "messages for another house are ignored")
Fire(C, P.EncodeInventory(house, "Zed-Realm",
   { { Time = Now() + 3600, Classes = { [7] = 4 }, Hashes = { [7] = zedHash } } })[1], "GUILD", "Zed-Realm")
assert(not exC.heard["Zed-Realm~" .. (Now() + 3600)], "a scan from the future is not heard")
local yuriInventory = P.EncodeInventory(house, "Yuri-Realm",
   { { Time = zedTime, Classes = { [7] = 4 }, Hashes = { [7] = zedHash } } })[1]
Fire(C, yuriInventory, "OFFICER", "Yuri-Realm")
assert(not exC.heard["Yuri-Realm~" .. zedTime], "messages on other channels are ignored")
C.SlashCmdList.AUCTIONITE("config Sync.Exchange.Guild off")
Fire(C, yuriInventory, "GUILD", "Yuri-Realm")
assert(not exC.heard["Yuri-Realm~" .. zedTime], "the guild channel can be turned off")
C.SlashCmdList.AUCTIONITE("config Sync.Exchange.Guild on")

-- filters: class and subclass are requested whole and narrowed when stored, with the minimum item level
for id = 9001, 9006 do H.itemClasses[id], H.itemSubclasses[id] = 2, 3 end
H.itemSubclasses[9003], H.itemClasses[9004], H.itemLevels[9005] = 1, 7, 200
C.SlashCmdList.AUCTIONITE("config Sync.Exchange.Classes 2.3")
C.SlashCmdList.AUCTIONITE("config Sync.Exchange.MinItemLevel 100")
local t5 = Now() - 5
Scan(A, { "9001:150", "9002:50", "9003:150", "9004:150", "9005", "9006" }, t5, 10)
assert(RunUntil(300, function() return Holds(B, "Alice-Realm", t5) == 6 and Holds(C, "Alice-Realm", t5) > 0 end),
   "Bob and Cara got the filtered scan")
local cKeys = {}
for _, point in ipairs(SD(C):GetScanPoints(nil, "Alice-Realm", t5)) do cKeys[#cKeys + 1] = point.ItemKey end
assert(table.concat(cKeys, " ") == "9001:150 9005 9006",
   "Cara keeps class 2.3 at item level 100 or more, and items whose level is unknown")
local cWant
for _, m in ipairs(log) do
   if m.from == "Cara" and m.text:find("~" .. SD(A).ToB36(t5), 1, true) then cWant = m.text end
end
assert(cWant == "W3~" .. house .. "~Alice-Realm~Alice-Realm~" .. SD(A).ToB36(t5) .. ",2",
   "Cara asked Alice for class 2 only")
C.SlashCmdList.AUCTIONITE("config reset Sync.Exchange")
assert(EX(C).config.Classes == "" and EX(C).config.MinItemLevel == 0, "filters reset")
assert(EX(A).ParseClasses("2, 4.1,4.3,x") [2] == true and EX(A).ParseClasses("4.1,4.3")[4][3]
   and EX(A).ParseClasses(" ") == nil, "class list parsing")

-- the window: a scan older than WindowDays is not fetched
B.SlashCmdList.AUCTIONITE("config Sync.Exchange.WindowDays 1")
local t6 = Now() - 2 * 86400
Scan(A, Range(1, 3), t6, 5)
EX(A):Announce()
assert(RunUntil(200, function() return Holds(C, "Alice-Realm", t6) == 3 end), "Cara fetched the two-day-old scan")
assert(Holds(B, "Alice-Realm", t6) == 0, "Bob's one-day window leaves it out")
B.SlashCmdList.AUCTIONITE("config Sync.Exchange.WindowDays 7")

-- caps: per scanner and server day the newest MaxScansPerDay scans, and no scan larger than the point limit
local dayStart = Now() - Now() % 86400 - 86400
local function KimPoints(t)
   local points = {}
   for i, point in ipairs(zedPoints) do
      points[i] = { ItemKey = point.ItemKey, Time = t, MinPrice = point.MinPrice, MedianPrice = 71, Quantity = 1,
         Auctions = 1 }
   end
   return points
end
local capScans = {}
for i = 1, 10 do
   local t = dayStart + i * 60
   local hash = P.ScanHash(house, "Kim-Realm", t, 7, KimPoints(t))
   capScans[i] = { Time = t, Classes = { [7] = 4 }, Hashes = { [7] = hash } }
end
capScans[11] = { Time = dayStart + 86400 + 60, Classes = { [7] = 60000 }, Hashes = { [7] = zedHash } }
for _, text in ipairs(P.EncodeInventory(house, "Kim-Realm", capScans)) do Fire(C, text, "GUILD", "Kim-Realm") end
assert(exC:ScanPointLimit() == 50000, "the point limit has a floor for a house with few item keys")
local allowedKim = {}
for key in pairs(exC:AllowedScans()) do
   if key:find("^Kim%-Realm~") then allowedKim[#allowedKim + 1] = tonumber(key:match("~(%d+)$")) end
end
table.sort(allowedKim)
assert(#allowedKim == 8 and allowedKim[1] == dayStart + 3 * 60 and allowedKim[8] == dayStart + 10 * 60,
   "the eight newest scans of one day are allowed; a scan over the point limit is not")
exC:WantMissing()
local kimWants = 0
for key in pairs(exC.wants) do if key:find("^Kim%-Realm~") then kimWants = kimWants + 1 end end
assert(kimWants == 8, "only allowed scans are asked for")
local kimKey = next(exC.wants)
local kimScanKey, kimClass = kimKey:match("^(.+)~(%-?%d+)$")
exC.wants[kimKey] = nil
exC.verifying[kimKey] = exC.heard[kimScanKey].Counts[tonumber(kimClass)]
exC:WantMissing()
assert(not exC.wants[kimKey], "a class whose copy is being checked or stored is not asked for again")
exC.verifying[kimKey] = nil
Fire(C, P.EncodeScan(house, "Kim-Realm", dayStart + 60, 7, KimPoints(dayStart + 60))[1], "WHISPER", "Kim-Realm")
H.Step(0)
assert(Holds(C, "Kim-Realm", dayStart + 60) == 0, "a copy of a scan over the cap is not stored")
Fire(C, P.EncodeScan(house, "Kim-Realm", dayStart + 300, 7, KimPoints(dayStart + 300))[1], "WHISPER", "Kim-Realm")
H.Step(0)
assert(Holds(C, "Kim-Realm", dayStart + 300) == 4, "a copy of an allowed scan is stored")
local sdB = SD(B)
for i = 1, 10 do
   for k = 1, 2 do
      sdB:AddRemote(nil, tostring(800 + k), "Quinn-Realm", Pt(dayStart + i * 60, 5))
   end
end
local quinn = 0
for _, text in ipairs(EX(B):BuildInventory()) do
   local m = P.Decode(text)
   if m.Scanner == "Quinn-Realm" then quinn = quinn + #m.Scans end
end
assert(quinn == 8, "held scans over the cap are not offered on")
assert(EX(B).relayable["Quinn-Realm~" .. (dayStart + 600)] and not EX(B).relayable["Quinn-Realm~" .. (dayStart + 60)])
local wantCount = #EX(B).data
B.SlashCmdList.AUCTIONITE("enable debug")
Fire(B, P.EncodeWant(house, "Bob-Realm", "Quinn-Realm", { { Time = dayStart + 60 } })[1], "GUILD", "Cara-Realm")
H.Run(5)
assert(#EX(B).data == wantCount and Messages("S", "Quinn-Realm", dayStart + 60, "WHISPER") == 0,
   "a scan over the cap is not served")
assert(Logged(B, "^<REFUSED> %-, Quinn%-Realm .- by Cara%-Realm, %- %- outside the window or the caps$") == 1,
   "a want that is not served is logged")
B.SlashCmdList.AUCTIONITE("disable debug")

-- Blocklist: a blocked scanner is cut off from Sync; stored data is purged only with the setting on and a yes
local blB = B.Auctionite.Module.Blocklist and B.Auctionite.Module.Blocklist.Players
assert(blB and blB.isEnabled and EX(A):IsBlocked("Zed-Realm") == false,
   "Blocklist loaded at login; nobody blocked yet")
H.ignored["Quinn"] = true
assert(blB:IsBlocked("Quinn-Realm") and not blB:IsBlocked("Quinn-Other"),
   "a same-realm player on the list by short name")
H.ignored["Lee-Other"] = true
assert(blB:IsBlocked("Lee-Other") and EX(B):IsBlocked("Lee-Other"), "a player of another realm by full name")
assert(blB:IsBlocked(nil) == false and blB:IsBlocked(5) == false, "a name that is not a string is not blocked")
local normalizedRealm, realmName = B.GetNormalizedRealmName, B.GetRealmName
B.GetNormalizedRealmName, B.GetRealmName = nil, function() return "Re alm" end
assert(blB:IsBlocked("Quinn-Realm"), "without GetNormalizedRealmName the realm name is normalized")
B.GetNormalizedRealmName, B.GetRealmName = normalizedRealm, realmName
H.ignored["Lee-Other"] = nil
H.ignored["Kim-Realm"] = true
exC:WantMissing()
assert(not exC:AllowedScans()["Kim-Realm~" .. (dayStart + 600)], "a blocked scanner's scans are not allowed")
quinn = 0
for _, text in ipairs(EX(B):BuildInventory()) do
   if P.Decode(text).Scanner == "Quinn-Realm" then quinn = quinn + 1 end
end
assert(quinn == 0, "a blocked scanner's scans are not offered on")
local before = Holds(C, "Kim-Realm", dayStart + 600)
Fire(C, P.EncodeScan(house, "Kim-Realm", dayStart + 600, 7, KimPoints(dayStart + 600))[1], "WHISPER", "Ned-Realm")
H.Step(0)
assert(Holds(C, "Kim-Realm", dayStart + 600) == before and before == 0, "a blocked scanner's copy is not stored")
local heardBefore = exC.heard["Kim-Realm~" .. (dayStart + 3600)]
Fire(C, P.EncodeInventory(house, "Kim-Realm", { { Time = dayStart + 3600, Classes = { [7] = 4 },
   Hashes = { [7] = zedHash } } })[1], "GUILD", "Kim-Realm")
assert(not heardBefore and not exC.heard["Kim-Realm~" .. (dayStart + 3600)],
   "messages from a blocked peer are dropped")
Fire(C, P.EncodeInventory(house, "Kim-Realm", { { Time = dayStart + 3600, Classes = { [7] = 4 },
   Hashes = { [7] = zedHash } } })[1], "GUILD", "Kim-Realm")
assert(Logged(C, "<BLOCKED> -, Kim-Realm, - - messages ignored") == 1, "a blocked peer is logged once")
B.SlashCmdList.AUCTIONITE("disable Blocklist.Players")
assert(not blB.isEnabled and not EX(B):IsBlocked("Quinn-Realm"), "with Blocklist off, no one is blocked")
B.SlashCmdList.AUCTIONITE("enable Blocklist.Players")
assert(EX(B):IsBlocked("Quinn-Realm"), "Blocklist on again")

-- purging: turning PurgeBlockedData on asks first; a yes deletes, and while on, later blocks are deleted too
local purgeDialog = B.StaticPopupDialogs.AUCTIONITE_PURGE_BLOCKED
local function PurgeOn() return B.AuctioniteCFG.Blocklist.Players.PurgeBlockedData end
local function QuinnPoints() return SD(B):GetScannerPoints()["Quinn-Realm"] end
local quinnSeries = SD(B):Get().Remote["801"]["Quinn-Realm"]
SD(B).SealSeries(quinnSeries, Now())
assert(quinnSeries.Packed and QuinnPoints() == 20, "points are counted, packed ones too")
B.FireEvent("IGNORELIST_UPDATE")
assert(#B.popups == 0 and QuinnPoints() == 20, "nothing is asked or deleted while the setting is off")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
assert(#B.popups == 1 and B.popups[1][1] == "AUCTIONITE_PURGE_BLOCKED" and PurgeOn() and QuinnPoints() == 20,
   "turning the setting on asks before deleting anything")
B.FireEvent("IGNORELIST_UPDATE")
assert(QuinnPoints() == 20, "nothing is deleted while the question is open")
purgeDialog.OnCancel()
assert(not PurgeOn() and QuinnPoints() == 20, "a no turns the setting off and keeps the data")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
B.FireEvent("PLAYER_LOGOUT")
assert(#B.popups == 2 and not PurgeOn() and QuinnPoints() == 20, "a logout with the question open turns it off")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData off")
assert(#B.popups == 3 and B.popupsHidden[1] == "AUCTIONITE_PURGE_BLOCKED" and not blB.asking,
   "turning the setting off with the question open closes it")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
local ownBefore = 0
for _ in pairs(SD(B):Get().Local) do ownBefore = ownBefore + 1 end
purgeDialog.OnAccept()
assert(PurgeOn() and not SD(B):Get().Remote["801"] and not SD(B):Get().Remote["802"] and not QuinnPoints(),
   "a yes deletes the blocked scanner's points and keeps the setting on")
local ownAfter = 0
for _ in pairs(SD(B):Get().Local) do ownAfter = ownAfter + 1 end
assert(ownAfter == ownBefore and ownAfter > 0, "own scans are never deleted")
for _, scan in ipairs(SD(B):GetScans(nil)) do assert(scan.Scanner ~= "Quinn-Realm", "the index forgets Quinn") end
assert(SD(B):Get().Remote["250"]["Alice-Realm"], "other scanners' points stay")
B.FireEvent("PLAYER_LOGOUT")
assert(PurgeOn(), "a logout keeps a confirmed setting")
local function AddQuinn()
   SD(B):AddRemote(nil, "803", "Quinn-Realm", Pt(dayStart + 60, 5))
   SD(B):AddRemote(nil, "803", "Quinn-Realm", Pt(dayStart + 120, 6))
end
AddQuinn()
assert(blB:PurgeBlocked() == 2 and not QuinnPoints(), "PurgeBlocked returns the points it deleted")
AddQuinn()
local scanDataDB = SD(B).db
SD(B).db = nil
B.FireEvent("IGNORELIST_UPDATE")
SD(B).db = scanDataDB
assert(QuinnPoints() == 2, "nothing is read before the scan data is loaded")
B.FireEvent("IGNORELIST_UPDATE")
assert(#B.popups == 4 and not QuinnPoints(), "while on, data of a blocked player is deleted without asking")
assert(B.printed[#B.printed]:find("deleted 2 price points from 1 ", 1, true), "a deletion is reported")
local printedBefore = #B.printed
B.FireEvent("IGNORELIST_UPDATE")
assert(#B.printed == printedBefore, "nothing is reported when there is nothing to delete")
AddQuinn()
-- kept for a peer that logs in with the setting on and blocked data stored
local function Copy(t)
   if type(t) ~= "table" then return t end
   local c = {}
   for k, v in pairs(t) do c[k] = Copy(v) end
   return c
end
local blockedDB, blockedCFG = Copy(B.AuctioniteDB), Copy(B.AuctioniteCFG)
B.SlashCmdList.AUCTIONITE("disable Blocklist.Players")
B.FireEvent("IGNORELIST_UPDATE")
blB:AutoPurge()
assert(QuinnPoints() == 2, "with the component off nothing is deleted")
B.SlashCmdList.AUCTIONITE("enable Blocklist.Players")
assert(#B.popups == 4 and not QuinnPoints(), "turning the component on deletes without asking")
B.SlashCmdList.AUCTIONITE("disable Blocklist.Players")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData off")
B.SlashCmdList.AUCTIONITE("config Blocklist.Players.PurgeBlockedData on")
assert(#B.popups == 5, "turning the setting on asks while the component is off")
purgeDialog.OnCancel()
B.SlashCmdList.AUCTIONITE("enable Blocklist.Players")
assert(not PurgeOn(), "setting off after the test")
H.ignored = {}

-- hashing runs in a queue, about 4 ms and at most 200 records per frame; an own scan is announced once hashed
local exQ = EX(A)
local tQ = Now() - 20
for i = 101, 550 do
   SD(A):AddLocal(nil, tostring(i), { Time = tQ, MinPrice = i, MedianPrice = i, Quantity = 1, Auctions = 1 })
end
if exQ.announceTimer then
   exQ.announceTimer:Cancel()
   exQ.announceTimer = nil
end
local hashKey = tQ .. "~7~450"
local tQ36 = SD(A).ToB36(tQ) .. ","
local function Announced()
   for _, item in ipairs(exQ.control) do if item.Text:find(tQ36, 1, true) then return item.Text end end
   for _, m in ipairs(log) do if m.from == "Alice" and m.text:find(tQ36, 1, true) then return m.text end end
end
exQ:Announce()
assert(exQ.hashingOwn[hashKey] and #exQ.workJobs == 1 and not Announced(),
   "an own scan is left out of the inventory until it is hashed")
local steps = 0
repeat
   H.Step(0)
   steps = steps + 1
until not exQ.hashingOwn[hashKey] or steps > 10
assert(steps == 3 and Logged(A, "^<HASHING> 0/450 points, Alice%-Realm .- class 7, %-$") == 1
   and Logged(A, "^<HASHED> 450/450 points, Alice%-Realm .- class 7, %S+ %- %d+ ms over 3 frames$") == 1,
   "450 records take three frames at 200 per frame, logged")
local qHash = P.ScanHash(house, "Alice-Realm", tQ, 7, SD(A):GetScanPoints(nil, nil, tQ, 7))
assert(exQ.hashes[hashKey] == qHash and exQ.announceTimer, "the queued hash is right; the inventory is announced again")
H.Step(0)
assert(Announced() and Announced():find(qHash, 1, true), "the own scan is announced with its hash")
assert(Logged(A, "<ANNOUNCED> ") > 1
   and Logged(A, "^<ANNOUNCED> %d+ messages, %d+ own and %d+ held scans on %S+, %- %- [1-9]%d* own scans wait for") > 0
   and Logged(A, " - 0 own scans wait", true) == 0,
   "an announce logs the own scans still waiting for hashes")
A.InCombatLockdown = function() return true end
exQ:Announce()
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
H.Run(1)
assert(#exQ.data == 1, "a scan transfer waits in combat")
assert(#exQ.control > 0 and Logged(A, ("^<PAUSED> %d queued, send queue, %%- %%- in combat$"):format(#exQ.control
   + #exQ.data)) == 1, "a pause is logged once, with the number of queued items")
A.InCombatLockdown = function() return false end
H.Run(1)
assert(Logged(A, "<RESUMED> -, send queue, -") == 1, "resuming is logged")
assert(RunUntil(600, function() return #exQ.control == 0 and #exQ.data == 0 end), "the send queue drains")
A.InCombatLockdown = function() return true end
H.Run(1)
A.InCombatLockdown = function() return false end
assert(Logged(A, ", send queue, - - ", true) == 1, "a pause with nothing to send is not logged")
A.SlashCmdList.AUCTIONITE("config Sync.Exchange.MaxQueue 0")
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
assert(Logged(A, "^<DROPPED> %-, Alice%-Realm .- class %-?%d+ to %S+, %- %- queue full %(MaxQueue 0%)$") == 1,
   "a full queue is logged")
A.SlashCmdList.AUCTIONITE("config reset Sync.Exchange")
H.sendResult = 3
exQ:Enqueue("x", "GUILD")
H.Run(10)
assert(Logged(A, "<DROPPED> 1 message, control to GUILD, - - throttled 5 times") == 1,
   "a message dropped after throttling is logged")
H.sendResult = "error"
exQ:Enqueue("x", "GUILD")
H.Run(1)
H.sendResult = nil
assert(Logged(A, "<FAILED> 1 message, control to GUILD, -") >= 1, "a failed send is logged")
local SENT_HASH = "[^%-%s]%S*"
H.sendResult = 3
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
H.Run(15)
assert(Logged(A, "^<DROPPED> 0/%d+ messages, Alice%-Realm .- class 7 to GUILD, " .. SENT_HASH
   .. " %- throttled 5 times$") == 1, "a scan transfer dropped after throttling names the scan and its hash")
H.sendResult = "error"
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "PARTY")
H.Run(2)
H.sendResult = nil
assert(Logged(A, "^<FAILED> 0/%d+ messages, Alice%-Realm .- class 7 to PARTY, " .. SENT_HASH .. "$") == 1,
   "a failed scan transfer names the scan")
exQ:EnqueueScan("Alice-Realm", true, tQ, 99, "GUILD")
H.Run(2)
assert(#exQ.data == 0 and Logged(A, "^<DROPPED> 0/0 messages, Alice%-Realm .- class 99 to GUILD, %- %- no points to send$")
   == 1, "a scan transfer with no points to send is logged")
exQ.heard["Hal-Realm~5"] = { Scanner = "Hal-Realm", Time = 5, Counts = { [7] = 1 }, Hashes = { [7] = "halhash" } }
assert(exQ:HashOf(false, "Hal-Realm", 5, 7, 1) == "halhash" and exQ:HashOf(false, "Hal-Realm", 5, 8, 1) == nil
   and exQ:HashOf(false, "Nobody-Realm", 5, 7, 1) == nil, "another scanner's hash is the one it announced")
exQ.heard["Hal-Realm~5"] = nil
exQ.incoming["Zed-Realm~1~7"] = { Points = {}, N = 1, Count = 4, Peers = { ["Yan-Realm"] = true, ["Bea-Realm"] = true },
   Since = -1000 }
exQ.heard["Zed-Realm~1"] = { Scanner = "Zed-Realm", Time = 1, Counts = { [7] = 4 }, Hashes = { [7] = "zedhash1xyz" } }
exQ:WantMissing()
assert(Logged(A, "^<GAVE_UP> 1/4 points, Zed%-Realm .- class 7 from Bea%-Realm/Yan%-Realm, zedhash1 %- "
   .. "incomplete after 300 s$") == 1,
   "a timed-out copy is logged")
local fakeClock, realClock = 0, A.debugprofilestop
A.debugprofilestop = function() fakeClock = fakeClock + 1 return fakeClock end
exQ.hashes[hashKey] = nil
exQ:OwnHash(tQ, 7, 450)
local function WorkDone() local n = 0 for _, job in ipairs(exQ.workJobs) do n = n + job.Next - 1 end return n end
local workBefore = WorkDone()
H.Step(0)
local workedInFrame = WorkDone() - workBefore
A.debugprofilestop = realClock
assert(workedInFrame > 0 and workedInFrame < 10, "a frame stops at the time budget")
A.SlashCmdList.AUCTIONITE("sync off")
assert(#exQ.workJobs == 0 and not next(exQ.hashingOwn) and not exQ.workTimer, "turning Sync off empties the queue")
A.SlashCmdList.AUCTIONITE("sync on")
assert(exQ:OwnHash(tQ, 7, 450) == nil and exQ:OwnHash(tQ, 7, 450) == nil and #exQ.workJobs == 1,
   "hashing is queued again after Sync is back on, once per scan class")
exQ:OwnHash(tQ, 7, 449)
steps = 0
repeat
   H.Step(0)
   steps = steps + 1
until not next(exQ.hashingOwn) or steps > 10
assert(exQ.hashes[hashKey] == qHash and steps == 5,
   "the queue runs again after Sync is back on; two jobs of 450 records share one frame step of 200")
local seen, workDone = {}, nil
exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 450) end,
   function(item) seen[#seen + 1] = item end,
   function(self, ms, frames) workDone = { self = self, ms = ms, frames = frames } end)
steps = 0
repeat
   H.Step(0)
   steps = steps + 1
until workDone or steps > 10
assert(workDone and workDone.self == exQ and workDone.frames == 3 and type(workDone.ms) == "number"
   and #seen == 450 and seen[1] == "1" and seen[450] == "450" and #exQ.workJobs == 0,
   "a work job of 450 items runs over three frames, each item once and in order, then done")
local function Drain(ex)
   for _ = 1, 20 do
      if #ex.workJobs == 0 then return true end
      H.Step(0)
   end
   return #ex.workJobs == 0
end
local perFrame = {}
for _, ms in ipairs({ 1, 6 }) do
   A.Auctionite:SetConfig("Auctionite.MaxFrameTime", ms)
   local done = 0
   H.cpuMs = 0
   exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 20) end,
      function() done = done + 1 H.cpuMs = H.cpuMs + 1 end, function() end)
   H.Step(0)
   perFrame[ms] = done
   Drain(exQ)
end
H.cpuMs = 0
A.Auctionite:SetConfig("Auctionite.MaxFrameTime", 0)
assert(perFrame[1] == 1 and perFrame[6] == 6, "a frame stops at the max frame time: " .. perFrame[1] .. ", " ..
   perFrame[6])

-- work waits out combat and keeps its place
local combatSeen = {}
exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 450) end,
   function(item) combatSeen[#combatSeen + 1] = item end, function() end)
H.Step(0)
assert(#combatSeen == 200, "the first frame runs before combat")
A.InCombatLockdown = function() return true end
for _ = 1, 3 do H.Step(0) end
H.Run(1)
local WORK_PAUSED = "^<PAUSED> %d+ jobs, work queue, %- %- in combat$"
local WORK_RESUMED = "^<RESUMED> %d+ jobs, work queue, %-$"
assert(#combatSeen == 200 and #exQ.workJobs == 1 and not exQ.workTimer and Logged(A, WORK_PAUSED) == 1,
   "no work and no timer in combat; the pause is logged once")
exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 2) end, function() end, function() end)
H.Step(0)
assert(#exQ.workJobs == 2 and Logged(A, WORK_PAUSED) == 1, "work queued in combat waits, logged once")
A.InCombatLockdown = function() return false end
A.FireEvent("PLAYER_REGEN_ENABLED")
assert(Drain(exQ) and #combatSeen == 450 and combatSeen[201] == "201" and Logged(A, WORK_RESUMED) == 1,
   "after combat the job goes on where it stopped")
A.FireEvent("PLAYER_REGEN_ENABLED")
assert(Logged(A, WORK_RESUMED) == 1, "leaving combat without paused work logs nothing")
A.InCombatLockdown = function() return true end
exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 2) end, function() end, function() end)
H.Step(0)
A.InCombatLockdown = function() return false end
H.Run(1)
assert(#exQ.workJobs == 0 and not exQ.workPaused and Logged(A, WORK_RESUMED) == 2,
   "a missed PLAYER_REGEN_ENABLED is caught by the send ticker")
A.InCombatLockdown = function() return true end
H.Step(0)
A.InCombatLockdown = function() return false end
assert(Logged(A, ", work queue, - - in combat", true) == 2, "combat with no work logs nothing")
A.InCombatLockdown = function() return true end
exQ:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 2) end, function() end, function() end)
H.Step(0)
A.SlashCmdList.AUCTIONITE("sync off")
assert(exQ.workPaused == nil and #exQ.workJobs == 0, "turning Sync off in combat drops the work and the pause")
A.InCombatLockdown = function() return false end
A.SlashCmdList.AUCTIONITE("sync on")
assert(#exQ.control == 0 and #exQ.data == 0 and #exQ.workJobs == 0, "nothing queued before the encode test")
local qPoints = SD(A):GetScanPoints(nil, nil, tQ, 7)
local qMessages = P.EncodeScan(house, "Alice-Realm", tQ, 7, qPoints)
local qRecords = {}
for i, point in ipairs(qPoints) do qRecords[i] = P.EncodeRecord(point) end
assert(table.concat(P.PackScan(house, "Alice-Realm", tQ, 7, qRecords), "\n") == table.concat(qMessages, "\n"),
   "PackScan packs encoded records into the messages EncodeScan gives")
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
local encodeJob = exQ.data[1]
assert(exQ:NextMessage() == nil and encodeJob.Encoding and not encodeJob.Messages and #exQ.workJobs == 1,
   "a scan to send waits for its encode job")
assert(exQ:NextMessage() == nil and #exQ.workJobs == 1, "the encode job is queued once")
steps = 0
repeat
   H.Step(0)
   steps = steps + 1
until encodeJob.Messages or steps > 10
assert(steps == 3 and table.concat(encodeJob.Messages, "\n") == table.concat(qMessages, "\n"),
   "450 points encode over three frames into the messages EncodeScan gives")
local sentItem, sentText = exQ:NextMessage()
assert(sentItem == encodeJob and sentText == qMessages[1], "the encoded scan goes out")
A.SlashCmdList.AUCTIONITE("sync off")
A.SlashCmdList.AUCTIONITE("sync on")
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
exQ:NextMessage()
assert(#exQ.workJobs == 1, "a second encode job is queued")
A.SlashCmdList.AUCTIONITE("sync off")
assert(#exQ.workJobs == 0 and #exQ.data == 0 and not exQ.workTimer, "turning Sync off drops the encode job")
A.SlashCmdList.AUCTIONITE("sync on")
H.Step(0)
H.Step(0)
assert(#exQ.workJobs == 0 and #exQ.data == 0, "a dropped encode job leaves nothing behind")
exQ:EnqueueScan("Alice-Realm", true, tQ, 7, "GUILD")
exQ:NextMessage()
assert(Drain(exQ) and exQ.data[1].Messages
   and table.concat(exQ.data[1].Messages, "\n") == table.concat(qMessages, "\n"),
   "after a dropped encode job the next scan encodes as usual")
A.SlashCmdList.AUCTIONITE("sync off")
A.SlashCmdList.AUCTIONITE("sync on")
local exB = EX(B)
local tZ = Now() - 60
local zScanKey = "Zoe-Realm~" .. tZ
local zKey = zScanKey .. "~7"
local zPoints = {}
for i = 1, 450 do
   local point = Pt(tZ, 1000 + i)
   point.ItemKey = tostring(i)
   zPoints[i] = point
end
local zHeard = { Scanner = "Zoe-Realm", Time = tZ, Hashes = { [7] = "zhash" }, Counts = { [7] = 450 } }
local notified, realNotify = 0, SD(B).NotifyUpdated
SD(B).NotifyUpdated = function(...)
   notified = notified + 1
   return realNotify(...)
end
exB.heard[zScanKey] = zHeard
exB.verifying[zKey] = 450
exB.wants[zKey] = { Holder = "Zoe-Realm", Since = 0 }
exB:StoreScan(zHeard, 7, { Count = 450, Peers = { ["Yan-Realm"] = true } }, zPoints, "zhash")
assert(exB.verifying[zKey] == 450 and not exB.complete[zKey] and #exB.workJobs == 1,
   "a copy that passed its hash waits for its store job")
H.Step(0)
assert(exB.verifying[zKey] == 450 and notified == 0, "the class stays marked while it is stored")
exB:OnScan("Yan-Realm", { Scanner = "Zoe-Realm", Time = tZ, Class = 7, Points = { zPoints[1] } })
assert(not exB.incoming[zKey], "a copy arriving while the class is stored is ignored")
steps = 1
repeat
   H.Step(0)
   steps = steps + 1
until not exB.verifying[zKey] or steps > 10
assert(steps == 3 and exB.complete[zKey] == 450 and not exB.wants[zKey] and notified == 1
   and Holds(B, "Zoe-Realm", tZ) == 450, "450 points store over three frames, then one update is sent")
exB.verifying[zKey], exB.complete[zKey] = 450, nil
exB:StoreScan(zHeard, 7, { Count = 450, Peers = { ["Yan-Realm"] = true } }, zPoints, "other")
assert(not exB.verifying[zKey] and exB.rejected["Yan-Realm"] and #exB.workJobs == 0,
   "a copy with the wrong hash is rejected at once")
exB.rejected["Yan-Realm"] = nil
exB:QueueWork("Sync.Exchange.TestWork", function() return Range(1, 450) end, function() end, function() end)
exB:StoreScan(zHeard, 7, { Count = 450, Peers = { ["Yan-Realm"] = true } }, zPoints, "zhash")
H.Step(0)
assert(exB.workJobs[1].Next - 1 == 200 and exB.workJobs[2].Next == 1,
   "two jobs share one budget of 200 items per frame")
assert(Drain(exB), "the work queue drains")
local tY = Now() - 30
local yPoints = {}
for i = 1, 450 do
   local point = Pt(tY, 2000 + i)
   point.ItemKey = tostring(i)
   yPoints[i] = point
end
local yHeard = { Scanner = "Yara-Realm", Time = tY, Hashes = { [7] = "yhash" }, Counts = { [7] = 450 } }
exB.verifying["Yara-Realm~" .. tY .. "~7"] = 450
exB:StoreScan(yHeard, 7, { Count = 450, Peers = { ["Yan-Realm"] = true } }, yPoints, "yhash")
H.Step(0)
local realIsBlocked = exB.IsBlocked
exB.IsBlocked = function(self, name) return name == "Yara-Realm" or realIsBlocked(self, name) end
assert(Drain(exB), "the work queue drains")
exB.IsBlocked = realIsBlocked
assert(Holds(B, "Yara-Realm", tY) == 200, "a scanner blocked while its copy is stored gets no more points stored")
exB:StoreScan(zHeard, 7, { Count = 450, Peers = { ["Yan-Realm"] = true } }, zPoints, "zhash")
H.Step(0)
B.SlashCmdList.AUCTIONITE("sync off")
assert(#exB.workJobs == 0 and not next(exB.verifying) and not exB.workTimer, "turning Sync off drops a store job")
B.SlashCmdList.AUCTIONITE("sync on")
H.Step(0)
assert(#exB.workJobs == 0, "a dropped store job leaves nothing behind")
SD(B).NotifyUpdated = realNotify

local function Timers(ex) local n = 0 for _ in pairs(ex.timers) do n = n + 1 end return n end
local exA = EX(A)
H.Run(120)
local before = Timers(exA)
exA:ScheduleAnnounce(5); exA:ScheduleAnnounce(5)
assert(Timers(exA) == before + 1, "a pending announce is not scheduled twice")

-- /nite show needs debug mode; the real toc declares it
assert(H.TocField("AuctioniteAuctions", "X-Auctionite-DebugCommands") == "show", "debug commands in the toc")
local G = H.NewPeer("Gus", { files = files, addons = addons })
G.SlashCmdList.AUCTIONITE("show")
assert(not G.Auctionite.Module.Auctions, "debug commands refused before loading their module")
assert(table.concat(G.printed, "\n"):find("show: debug mode only (/nite enable debug)", 1, true), "refusal says why")
G.printed = {}
G.SlashCmdList.AUCTIONITE("help")
assert(table.concat(G.printed, "\n"):find("show - loads the module (debug mode)", 1, true), "help marks debug commands")
-- turning debug mode on loads AuctioniteAuctions and opens the window; off closes it
local D = H.NewPeer("Dan", { files = files, addons = addons })
assert(not D.Auctionite.Module.Auctions)
D.SlashCmdList.AUCTIONITE("show")
assert(not D.Auctionite.Module.Auctions, "show refused without debug mode")
D.SlashCmdList.AUCTIONITE("enable debug")
local window = D.Auctionite.Module.Auctions and D.Auctionite.Module.Auctions.Window.frame
assert(window and window:IsShown(), "debug mode loaded Auctions and opened the window")
D.SlashCmdList.AUCTIONITE("enable debug")
assert(window:IsShown(), "enabling debug mode again changes nothing, so the window stays open")
D.SlashCmdList.AUCTIONITE("show")
assert(not window:IsShown(), "show toggles in debug mode")
D.SlashCmdList.AUCTIONITE("show")
D.printed = {}
D.SlashCmdList.AUCTIONITE("help")
assert(table.concat(D.printed, "\n"):find("show - toggle the Auctionite window (debug mode)", 1, true),
   "help marks a loaded debug command")
D.printed = {}
D.SlashCmdList.AUCTIONITE("disable debug")
assert(not window:IsShown(), "debug mode off closes the window")
assert(not table.concat(D.printed, "\n"):find("debug mode only", 1, true), "debug mode off runs no debug command")
D.SlashCmdList.AUCTIONITE("show")
assert(not window:IsShown(), "show refused again")
assert(D.AuctioniteWindow == D.Auctionite.Module.Auctions.Window.frame, "window is named")
local escape = false
for _, n in ipairs(D.UISpecialFrames) do if n == "AuctioniteWindow" then escape = true end end
assert(escape, "Escape closes the window")
assert(D.AuctioniteEventFrame, "core event frame is named")
assert(A.Auctionite.Module.Auctions.AuctionFrame.frame.name == nil, "Auction House overlay stays unnamed")
-- Sync exchanges the player's home house, also after a visit to a neutral house
assert(exA.houseKey == "Realm-Shared", "one shared house on Mainline")
local E = H.NewPeer("Eve",
   { files = files, addons = addons, projectID = 2, faction = "Horde", interacting = true })
E.FireEvent("AUCTION_HOUSE_SHOW")
H.Step(0)
local exE = E.Auctionite.Module.Sync.Exchange
assert(E.Auctionite.Module.Data.AH:GetHouseKey() == "Realm-Neutral" and exE.houseKey == "Realm-Horde")
-- without AuctioniteBlocklist installed, Sync runs and blocks no one
local noBlocklist = {}
for _, addon in ipairs(addons) do
   if addon.name ~= "AuctioniteBlocklist" then noBlocklist[#noBlocklist + 1] = addon end
end
local F = H.NewPeer("Fay", { files = files, addons = noBlocklist })
F.FireEvent("AUCTION_HOUSE_SHOW")
H.Step(0)
H.ignored["Quinn"] = true
assert(not F.Auctionite.Module.Blocklist and F.Auctionite.Module.Sync.Exchange.isEnabled
   and F.Auctionite.Module.Sync.Exchange:IsBlocked("Quinn-Realm") == false, "Sync works without Blocklist")
-- with Sync disabled, Data waits for the Auction House and loads there with Auctions
local syncOff = {}
for _, addon in ipairs(addons) do
   syncOff[#syncOff + 1] = addon.name == "AuctioniteSync" and Copy(addon) or addon
   if addon.name == "AuctioniteSync" then syncOff[#syncOff].enabled = false end
end
local O = H.NewPeer("Ola", { files = files, addons = syncOff, interacting = true })
H.Step(0)
assert(not O.loadedAddOns.AuctioniteData and not O.Auctionite.Module.Sync, "nothing loads Data at login without Sync")
O.FireEvent("AUCTION_HOUSE_SHOW")
assert(O.Auctionite.Module.Data and O.Auctionite.Module.Auctions and O.Auctionite.Module.Data.AH:IsOpen(),
   "the Auction House loads Data with Auctions, and Data sees it open")
-- a player who logs in with the setting on and blocked data stored
local G = H.NewPeer("Gil", { files = files, addons = addons, db = blockedDB, cfg = blockedCFG })
H.Step(0)
assert(not G.Auctionite.Module.Auctions and G.AuctioniteCFG.Blocklist.Players.PurgeBlockedData)
local gilScanData = G.Auctionite.Module.Data.ScanData
assert(#G.popups == 0 and gilScanData:GetScannerPoints()["Alice-Realm"]
   and not gilScanData:GetScannerPoints()["Quinn-Realm"], "with the setting on, deleted at login once Data has loaded")
H.ignored = {}
-- SHA-256: FIPS 180-4 test vectors and padding boundaries, with signed and unsigned bit results
local function LoadSHA(bitlib)
   local ns, env = {}, setmetatable({ bit = bitlib }, { __index = _G })
   local chunk = assert(loadfile(ROOT .. "AuctioniteSync/SHA256.lua"))
   setfenv(chunk, env)
   chunk("AuctioniteSync", ns)
   return ns.SHA256
end
local vectors = {
   { "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
   { "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
   { "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
     "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1" },
   { "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
     "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1" },
   { ("a"):rep(55), "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318" },
   { ("a"):rep(56), "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a" },
   { ("a"):rep(63), "7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34" },
   { ("a"):rep(64), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb" },
   { ("a"):rep(65), "635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0" },
   { ("a"):rep(119), "31eba51c313a5c08226adf18d4a359cfdfd8d2e816b13f4af952f7ea6584dcfb" },
   { ("a"):rep(120), "2f3d335432c70b580af0e8e1b3674a7c020d683aa5f73aaaedfdc55af904c21c" },
   { ("a"):rep(1000), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3" },
}
local allBytes = {}
for i = 0, 255 do allBytes[#allBytes + 1] = string.char(i) end
allBytes = table.concat(allBytes)
vectors[#vectors + 1] = { allBytes, "40aff2e9d2d8922e47afd4648e6967497158785fbd1da870e7110266bf944880" }
for _, signed in ipairs({ true, false }) do
   local SHA = LoadSHA(H.Bit(signed))
   for _, v in ipairs(vectors) do
      assert(SHA.Hex(v[1]) == v[2], ("SHA-256 of %d bytes, signed bit %s"):format(#v[1], tostring(signed)))
   end
   local hasher = SHA.New()
   for i = 1, #allBytes, 37 do hasher:Update(allBytes:sub(i, i + 36)) end
   assert(hasher:Final() == SHA.Digest(allBytes) and #SHA.Digest("") == 32, "input split across Update calls")
end
assert(A.Auctionite.Module.Sync, "SHA256.lua loads with the module")

-- Protocol version 3: scan inventory, wants and scan data
local P = A.namespaces.AuctioniteSync.Protocol
local SM = A.Auctionite.Enums.SyncMessage
local house3, scanner3 = "Realm-Shared", "Alice-Realm"
assert(P.Base64("") == "" and P.Base64("\0\0\0") == "AAAA" and P.Base64("\255\255\255\255") == "/////w"
   and P.Base64("Man") == "TWFu" and #P.Base64(("x"):rep(16)) == 22, "base 64 without padding")
local scanPoints = {}
for i = 1, 40 do
   scanPoints[i] = { ItemKey = ("%d:0:%d"):format(1000 + i, i % 3), Time = sc, MinPrice = 5e9 + i, MedianPrice = 0,
      Quantity = i, Auctions = 1 }
end
local hash = P.ScanHash(house3, scanner3, sc, 2, scanPoints)
assert(#hash == 22 and hash == P.ScanHash(house3, scanner3, sc, 2, scanPoints), "scan hash is 22 characters")
for _, change in ipairs({ { house3 .. "x", scanner3, sc, 2 }, { house3, "Bob-Realm", sc, 2 },
                          { house3, scanner3, sc + 1, 2 }, { house3, scanner3, sc, 3 } }) do
   assert(P.ScanHash(change[1], change[2], change[3], change[4], scanPoints) ~= hash, "header fields are hashed")
end
scanPoints[7].Quantity = 8
assert(P.ScanHash(house3, scanner3, sc, 2, scanPoints) ~= hash, "a changed point changes the hash")
scanPoints[7].Quantity = 7

local scanMsgs = P.EncodeScan(house3, scanner3, sc, 0, scanPoints)
assert(#scanMsgs > 1, "a scan spans several messages")
local got = {}
for _, text in ipairs(scanMsgs) do
   assert(#text <= P.MaxLength, "scan message within the limit")
   local m = P.Decode(text)
   assert(m.Type == SM.Scan and m.Version == 3 and m.House == house3 and m.Scanner == scanner3 and m.Time == sc
      and m.Class == 0, "scan header")
   for _, point in ipairs(m.Points) do got[#got + 1] = point end
end
assert(#got == 40, "every record arrives")
for i, point in ipairs(got) do
   for _, field in ipairs({ "ItemKey", "Time", "MinPrice", "MedianPrice", "Quantity", "Auctions" }) do
      assert(point[field] == scanPoints[i][field], "record round trip: " .. field)
   end
end
assert(P.ScanHash(house3, scanner3, sc, 0, got) == P.ScanHash(house3, scanner3, sc, 0, scanPoints),
   "received points hash like the sent ones")

local inv = {
   { Time = sc, Classes = { [0] = 12, [2] = 5, [-1] = 1 }, Hashes = { [0] = hash, [2] = hash, [-1] = hash } },
   { Time = sc - 3600, Classes = { [4] = 300 } },
}
for c = 5, 17 do inv[1].Classes[c], inv[1].Hashes[c] = c, hash end
local invMsgs = P.EncodeInventory(house3, scanner3, inv)
assert(#invMsgs > 1, "an inventory spans several messages")
local scansByTime = {}
for _, text in ipairs(invMsgs) do
   assert(#text <= P.MaxLength, "inventory message within the limit")
   local m = P.Decode(text)
   assert(m and m.Type == SM.Inventory and m.Scanner == scanner3, "inventory header")
   for _, scan in ipairs(m.Scans) do
      local into = scansByTime[scan.Time] or { Classes = {}, Hashes = {} }
      scansByTime[scan.Time] = into
      for class, count in pairs(scan.Classes) do into.Classes[class] = count end
      for class, h in pairs(scan.Hashes) do into.Hashes[class] = h end
   end
end
for class, count in pairs(inv[1].Classes) do
   assert(scansByTime[sc].Classes[class] == count and scansByTime[sc].Hashes[class] == hash,
      "inventory classes, counts and hashes, split across messages")
end
assert(scansByTime[sc - 3600].Classes[4] == 300 and next(scansByTime[sc - 3600].Hashes) == nil,
   "a held scan is listed without hashes")

local wantMsgs = P.EncodeWant(house3, "Bob-Realm", scanner3,
   { { Time = sc, Classes = { 0, 2 } }, { Time = sc - 3600 } })
local want = P.Decode(wantMsgs[1])
assert(#wantMsgs == 1 and want.Type == SM.Want and want.Holder == "Bob-Realm" and want.Scanner == scanner3,
   "want header")
assert(want.Wants[1].Time == sc and want.Wants[1].Classes[1] == 0 and want.Wants[1].Classes[2] == 2
   and want.Wants[2].Time == sc - 3600 and want.Wants[2].Classes == nil, "wanted scans and classes; none means all")

local inv3 = "I3~" .. house3 .. "~" .. scanner3 .. "~"
for _, bad in ipairs({ inv3 .. "1,2:3", inv3 .. "1,2:3:short", inv3 .. "-,2:3:", "I3~" .. house3 .. "~a;b~1",
                       "W3~" .. house3 .. "~Bob~" .. scanner3 .. "~1,$",
                       "S3~" .. house3 .. "~" .. scanner3 .. "~-~~k,1,1,1,1" }) do
   assert(P.Decode(bad) == nil, "malformed version 3 message rejected: " .. bad)
end
local partial = P.Decode("S3~" .. house3 .. "~" .. scanner3 .. "~1~~5,1,1,1,1;6,1,1,1;7,z!,1,1,1;8,1,1,1,1,1")
assert(#partial.Points == 1 and partial.Points[1].ItemKey == "5", "malformed records are dropped")
assert(P.IsValidName("Kara Il-") and P.IsValidName("Ælfrida-Kel'Thuzad") and not P.IsValidName("a,b")
   and not P.IsValidName(""), "names allow anything but separators")
assert(P.Decode("H2~" .. house3 .. "~" .. ("0"):rep(128)) == nil, "version 2 messages are not understood")
local other = P.Decode("I4~" .. house3 .. "~x")
assert(other.Version == 4 and other.Scanner == nil, "a message of another version is not parsed")

print("sync tests passed")
