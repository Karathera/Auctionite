-- Run from the repository root: lua5.1 tests/test_sync.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
   Auctionite = { "Auctionite/Core.lua", "Auctionite/Config.lua" },
   AuctioniteFrame = { "AuctioniteFrame/Widgets.lua", "AuctioniteFrame/Gallery.lua", "AuctioniteFrame/Window.lua" },
   AuctioniteAuctions = { "AuctioniteAuctions/AH.lua", "AuctioniteAuctions/AuctionFrame.lua", "AuctioniteAuctions/Tabs.lua", "AuctioniteAuctions/Debug.lua",
                          "AuctioniteAuctions/ScanData.lua" },
   AuctioniteSync = { "AuctioniteSync/Protocol.lua", "AuctioniteSync/Exchange.lua" },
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
   for i = from, to do sd:SetLocal(nil, tostring(i), timeBase + i, priceBase + i * 7, i % 20 + 1) end
   sd:NotifyUpdated(env.Auctionite.Module.Auctions.AH:GetHouseKey(), to - from + 1, "Scanner")
end
local function Same(a, b)
   local da, db = SD(a):GetNewestAll(), SD(b):GetNewestAll()
   for k, v in pairs(da) do local w = db[k]; if not w or w.Time ~= v.Time or w.Price ~= v.Price or w.Quantity ~= v.Quantity then return false end end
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
local e = SD(A):GetNewest(nil, "1200")
assert(e.Time == sc - 1000 + 1200 and e.Price == 500 + 1200 * 7, "newest wins")
-- provenance: received records never replace local scans and are kept per sender
local houseA = SD(A):Get()
assert(houseA.Local["1200"].Time == sc - 5000 + 1200, "Alice's own scan is kept")
assert(houseA.Remote["1200"]["Bob-Realm"] == e, "Bob's newer record is kept under Bob")
assert(not houseA.Local["1700"] and houseA.Remote["1700"]["Bob-Realm"], "received items go to Remote only")
assert(not SD(C):Get().Local["1"], "Cara scanned nothing, so her Local stays empty")
local stored, newest = SD(A):MergeRemote(nil, "1200", "Bob-Realm", e.Time - 1, 1, 1)
assert(not stored and not newest, "an older record from the same sender is ignored")
stored, newest = SD(A):MergeRemote(nil, "5", "Zed-Realm", sc - 6000, 1, 1)
assert(stored and not newest and houseA.Remote["5"]["Zed-Realm"], "an older record from a new sender is kept")
assert(SD(A):GetNewest(nil, "5") == houseA.Local["5"], "but the newest view stays on the local scan")
houseA.Remote["5"] = nil

C.SlashCmdList.AUCTIONITE("sync off")
assert(not C.Auctionite.Module.Sync.Exchange.isEnabled and C.AuctioniteCFG.Sync.Exchange.Enabled == false)
SD(A):SetLocal(nil, "99999", sc + math.floor(H.clock), 42, 1)
SD(A):NotifyUpdated("Realm-Shared", 1, "Scanner")
H.Run(120)
assert(SD(B):GetNewest(nil, "99999"), "reached Bob")
assert(not SD(C):GetNewest(nil, "99999"), "Cara is off")
C.SlashCmdList.AUCTIONITE("sync on")
C.SlashCmdList.AUCTIONITE("sync now")
H.Run(120)
assert(SD(C):GetNewest(nil, "99999"), "Cara caught up after sync on")
SD(B):SetLocal(nil, "88888", sc + math.floor(H.clock), 7, 1)
SD(B):NotifyUpdated("Realm-Shared", 1, "Scanner")
H.Run(120)
local got = SD(A):GetNewest(nil, "88888")
assert(got and A.Auctionite.Module.Sync.Exchange.view["88888"] == got, "received records are offered on to others")
assert(A.Auctionite.Module.Sync.Exchange.stats.Merged > 0, "stored records are counted")

local function Timers(ex) local n = 0 for _ in pairs(ex.timers) do n = n + 1 end return n end
local exA = A.Auctionite.Module.Sync.Exchange
H.Run(120)
local before = Timers(exA)
exA:ScheduleAnnounce(5); exA:ScheduleAnnounce(5)
assert(Timers(exA) == before + 1, "a pending announce is not scheduled twice")

C.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "D1~Realm-Shared~00~zzz,zzzzzzz,1,1", "WHISPER", "Mallory-Realm")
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
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "H1~Realm-Horde~" .. sums, "GUILD", "Zed-Realm")
assert(not exB:HasSession("Zed-Realm"), "a Hello for another house is ignored")
B.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "H1~Realm-Shared~" .. sums, "GUILD", "Zed-Realm")
assert(exB:HasSession("Zed-Realm"), "a Hello for the same house opens a session")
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
print("sync tests passed")
