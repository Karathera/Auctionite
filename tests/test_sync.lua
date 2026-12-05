-- Run from the repository root: lua5.1 tests/test_sync.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
   Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
   AuctioniteFrame = { "AuctioniteFrame/Widgets.lua", "AuctioniteFrame/Gallery.lua", "AuctioniteFrame/Window.lua" },
   AuctioniteAuctions = { "AuctioniteAuctions/AH.lua", "AuctioniteAuctions/AuctionFrame.lua", "AuctioniteAuctions/Tabs.lua", "AuctioniteAuctions/Debug.lua",
                          "AuctioniteAuctions/ScanData.lua" },
   AuctioniteSync = { "AuctioniteSync/SHA256.lua", "AuctioniteSync/Protocol.lua", "AuctioniteSync/Exchange.lua" },
}
local addons = {
   { name = "AuctioniteFrame", module = "1", lod = true, commands = "show, gallery" },
   { name = "AuctioniteAuctions", module = "1", lod = true, deps = { "AuctioniteFrame" }, loadOn = "AUCTION_HOUSE_SHOW, Blizzard_AuctionHouseUI" },
   { name = "AuctioniteSync", module = "1", lod = true, deps = { "AuctioniteAuctions" }, loadOn = "AuctioniteAuctions", commands = "sync" },
}
local function Peer(n)
   local env = H.NewPeer(n, { files = files, addons = addons })
   assert(env.Auctionite.Module.Auctions == nil, "Auctions is load-on-demand")
   env.FireEvent("AUCTION_HOUSE_SHOW")
   assert(env.Auctionite.Module.Sync == nil, "a load triggered by another addon waits one frame")
   H.Step(0)
   local m = env.Auctionite.Module
   assert(m.Frame and m.Auctions and m.Sync, "AH visit loads Frame, Auctions and Sync")
   assert(env.AuctioniteDB.version == 2, "AuctioniteDB owned by Auctions")
   assert(m.Sync.Exchange.isEnabled, "Exchange enabled")
   return env
end
local A, B, C = Peer("Alice"), Peer("Bob"), Peer("Cara")
A.SlashCmdList.AUCTIONITE("enable debug")

-- AH state lives in Auctionite.State
local AH = A.Auctionite.Module.Auctions.AH
A.FireEvent("AUCTION_HOUSE_SHOW")
assert(AH:IsOpen() and A.Auctionite.State.Auctions.AH.IsOpen == true)
A.FireEvent("AUCTION_HOUSE_CLOSED")
assert(not AH:IsOpen() and A.Auctionite:GetState("Auctions.AH.IsOpen") == false)
local sc = H.serverClock

local function SD(env) return env.Auctionite.Module.Auctions.ScanData end
local function Fill(env, from, to, timeBase, priceBase)
   local sd = SD(env)
   for i = from, to do
      local price = priceBase + i * 7
      sd:AddLocal(nil, tostring(i), { Time = timeBase + i, MinPrice = price, MedianPrice = price + 3,
         Quantity = i % 20 + 1, Auctions = i % 5 + 1 })
   end
   sd:NotifyUpdated(env.Auctionite.Module.Auctions.AH:GetHouseKey(), to - from + 1, "Scanner")
end
local function Same(a, b)
   local da, db = SD(a):GetNewestAll(), SD(b):GetNewestAll()
   for k, v in pairs(da) do
      local w = db[k]
      if not w then return false end
      for _, field in ipairs(SD(a).PointFields) do if w[field] ~= v[field] then return false end end
   end
   for k in pairs(db) do if not da[k] then return false end end
   return true
end
local function Count(env) local n = 0 for _ in pairs(SD(env):GetNewestAll()) do n = n + 1 end return n end

Fill(A, 1, 1500, sc - 5000, 100)
Fill(B, 1001, 2000, sc - 1000, 500)
local elapsed = 0
for _ = 1, 60 do H.Run(60); elapsed = elapsed + 60; if Same(A, B) and Same(B, C) then break end end
print("converged after", elapsed, "s:", Count(A), Count(B), Count(C), "messages", H.sent)
assert(Same(A, B) and Same(B, C))
assert(A.Auctionite.Module.Sync.Exchange:GetIndex().count == Count(A), "index counts every entry")
for _, label in ipairs({ "Sync.Exchange.BuildIndex", "Sync.Exchange.EncodeData", "Sync.Exchange.OnData" }) do
   assert(A.Auctionite.Perf[label] and A.Auctionite.Perf[label].Count > 0, "debug mode times " .. label)
end
assert(next(B.Auctionite.Perf) == nil, "no timings recorded outside debug mode")
local e = SD(A):GetNewest(nil, "1200")
assert(e.Time == sc - 1000 + 1200 and e.MinPrice == 500 + 1200 * 7, "newest wins")
assert(e.MedianPrice == e.MinPrice + 3 and e.Quantity == 1200 % 20 + 1 and e.Auctions == 1200 % 5 + 1,
   "every point field crosses Sync")
-- provenance: received records never replace local scans and are kept per sender
local houseA = SD(A):Get()
local ownSeries, bobSeries = houseA.Local["1200"], houseA.Remote["1200"]["Bob-Realm"]
assert(#ownSeries.Time == 1 and ownSeries.Time[1] == sc - 5000 + 1200, "Alice's own scan is kept")
assert(bobSeries.Time[#bobSeries.Time] == e.Time and bobSeries.MinPrice[#bobSeries.Time] == e.MinPrice,
   "Bob's newer point is kept under Bob")
assert(not houseA.Local["1700"] and houseA.Remote["1700"]["Bob-Realm"], "received items go to Remote only")
assert(not SD(C):Get().Local["1"], "Cara scanned nothing, so her Local stays empty")
local function Pt(t, p) return { Time = t, MinPrice = p, MedianPrice = p, Quantity = 1, Auctions = 1 } end
local stored, newest = SD(A):AddRemote(nil, "1200", "Bob-Realm", e)
assert(not stored and not newest and #bobSeries.Time == 1, "a point already held is stored once")
stored, newest = SD(A):AddRemote(nil, "1200", "Bob-Realm", Pt(e.Time - 60, 1))
assert(stored and not newest and #bobSeries.Time == 2 and bobSeries.Time[1] == e.Time - 60
   and bobSeries.MinPrice[2] == e.MinPrice, "an older point goes into its place in the history")
assert(SD(A):GetNewest(nil, "1200").Time == e.Time, "the newest view keeps the latest point")
stored, newest = SD(A):AddRemote(nil, "5", "Zed-Realm", Pt(sc - 6000, 1))
assert(stored and not newest and houseA.Remote["5"]["Zed-Realm"], "an older point from a new sender is kept")
assert(SD(A):GetNewest(nil, "5").Time == ownSeries.Time[1] - 1200 + 5, "but the newest view stays on the local scan")
assert(not SD(A):AddRemote(nil, "5", "Zed-Realm", { Time = sc }), "a point missing fields is refused")
assert(not pcall(SD(A).AddLocal, SD(A), nil, "5", { Time = sc }), "a local point missing fields is an error")
assert(not SD(A):AddLocal(nil, "5", SD(A):GetNewest(nil, "5")), "a local point already held is stored once")
houseA.Remote["5"] = nil
table.remove(bobSeries.Time, 1) table.remove(bobSeries.MinPrice, 1) table.remove(bobSeries.MedianPrice, 1)
table.remove(bobSeries.Quantity, 1) table.remove(bobSeries.Auctions, 1)

C.SlashCmdList.AUCTIONITE("sync off")
assert(not C.Auctionite.Module.Sync.Exchange.isEnabled and C.AuctioniteCFG.Sync.Exchange.Enabled == false)
SD(A):AddLocal(nil, "99999", Pt(sc + math.floor(H.clock), 42))
SD(A):NotifyUpdated("Realm-Shared", 1, "Scanner")
H.Run(120)
assert(SD(B):GetNewest(nil, "99999"), "reached Bob")
assert(not SD(C):GetNewest(nil, "99999"), "Cara is off")
C.SlashCmdList.AUCTIONITE("sync on")
C.SlashCmdList.AUCTIONITE("sync now")
H.Run(120)
assert(SD(C):GetNewest(nil, "99999"), "Cara caught up after sync on")
SD(B):AddLocal(nil, "88888", Pt(sc + math.floor(H.clock), 7))
SD(B):NotifyUpdated("Realm-Shared", 1, "Scanner")
H.Run(120)
local got = SD(A):GetNewest(nil, "88888")
local offered = A.Auctionite.Module.Sync.Exchange.view["88888"]
assert(got and offered and offered.Time == got.Time and offered.MinPrice == 7,
   "received points are offered on to others")
assert(A.Auctionite.Module.Sync.Exchange.stats.Merged > 0, "stored records are counted")
-- points that differ in any one field have different checksums, so the difference is synced (Cara off, so
-- she cannot relay it)
C.SlashCmdList.AUCTIONITE("sync off")
local same = Pt(sc + math.floor(H.clock), 9)
SD(A):AddLocal(nil, "66666", same)
same.Auctions = 4
SD(B):AddLocal(nil, "66666", same)
SD(A):NotifyUpdated("Realm-Shared", 1, "Scanner")
SD(B):NotifyUpdated("Realm-Shared", 1, "Scanner")
H.Run(120)
assert(SD(A):GetNewest(nil, "66666").Auctions == 4, "a point differing only in Auctions is synced")
C.SlashCmdList.AUCTIONITE("sync on")

local function Timers(ex) local n = 0 for _ in pairs(ex.timers) do n = n + 1 end return n end
local exA = A.Auctionite.Module.Sync.Exchange
H.Run(120)
local before = Timers(exA)
exA:ScheduleAnnounce(5); exA:ScheduleAnnounce(5)
assert(Timers(exA) == before + 1, "a pending announce is not scheduled twice")

C.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "D2~Realm-Shared~00~zzz,zzzzzzz,1,1,1,1", "WHISPER", "Mallory-Realm")
assert(not SD(C):GetNewest(nil, "zzz"))

-- /nite show loads AuctioniteFrame on demand in a fresh session
local D = H.NewPeer("Dan", { files = files, addons = addons })
assert(not D.Auctionite.Module.Frame)
D.SlashCmdList.AUCTIONITE("show")
assert(D.Auctionite.Module.Frame and D.Auctionite.Module.Frame.Window.frame, "show loaded Frame and built the window")
assert(D.AuctioniteWindow == D.Auctionite.Module.Frame.Window.frame, "window is named")
local escape = false
for _, n in ipairs(D.UISpecialFrames) do if n == "AuctioniteWindow" then escape = true end end
assert(escape, "Escape closes the window")
assert(D.AuctioniteEventFrame, "core event frame is named")
assert(A.Auctionite.Module.Auctions.AuctionFrame.frame.name == nil, "Auction House overlay stays unnamed")
-- only messages and updates for the same house are handled
local exB = B.Auctionite.Module.Sync.Exchange
local sums = string.rep("ffffffff", 16)
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "H2~Realm-Horde~" .. sums, "GUILD", "Zed-Realm")
assert(not exB:HasSession("Zed-Realm"), "a Hello for another house is ignored")
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "H2~Realm-Shared~" .. sums, "GUILD", "Zed-Realm")
assert(exB:HasSession("Zed-Realm"), "a Hello for the same house opens a session")
-- data records carry every point field in ScanData.PointFields order, in base 36
local function Leaf(key)
   local h = 5381
   for i = 1, #key do h = (h * 33 + key:byte(i)) % 4294967296 end
   return h % 256
end
local function Data(key, record) return ("D2~Realm-Shared~%02x~%s,%s"):format(Leaf(key), key, record) end
local function B36(n)
   local out = ""
   while n > 0 do
      local d = n % 36
      out = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1) .. out
      n = (n - d) / 36
   end
   return out
end
local now36 = B36(sc)
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", Data("77777", now36 .. ",a,b,c,d"), "WHISPER", "Zed-Realm")
local zed = SD(B):Get().Remote["77777"]["Zed-Realm"]
assert(zed.Time[1] == sc and zed.MinPrice[1] == 10 and zed.MedianPrice[1] == 11
   and zed.Quantity[1] == 12 and zed.Auctions[1] == 13, "a data record fills every point field")
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", Data("77778", now36 .. ",a,b,c"), "WHISPER", "Zed-Realm")
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", Data("77779", now36 .. ",a,b,c,d,e"), "WHISPER", "Zed-Realm")
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", Data("77780", now36 .. ",a,,c,d"), "WHISPER", "Zed-Realm")
assert(not SD(B):Get().Remote["77778"] and not SD(B):Get().Remote["77779"] and not SD(B):Get().Remote["77780"],
   "records with missing, extra or empty fields are dropped")
exB:GetIndex()
B.Auctionite:SendMessage("ScanDataUpdated", "Realm-Horde", 1, "Scanner")
assert(not exB.indexDirty, "an update of another house leaves the index alone")
B.Auctionite:SendMessage("ScanDataUpdated", "Realm-Shared", 1, "Scanner")
assert(exB.indexDirty, "an update of the same house marks the index")

-- Sync exchanges the player's home house, also after a visit to a neutral house
assert(exA.houseKey == "Realm-Shared", "one shared house on Mainline")
local E = H.NewPeer("Eve",
   { files = files, addons = addons, projectID = 2, faction = "Horde", interacting = true })
E.FireEvent("AUCTION_HOUSE_SHOW")
H.Step(0)
local exE = E.Auctionite.Module.Sync.Exchange
assert(E.Auctionite.Module.Auctions.AH:GetHouseKey() == "Realm-Neutral" and exE.houseKey == "Realm-Horde")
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
local v2 = P.Decode("H2~" .. house3 .. "~" .. ("0"):rep(128))
assert(v2 and v2.Version == 2 and v2.BucketSums, "version 2 messages still decode")
assert(P.Decode("I2~" .. house3 .. "~x").Scanner == nil, "a scan message under version 2 is not parsed")

print("sync tests passed")
