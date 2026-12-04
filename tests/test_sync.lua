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
   assert(env.AuctioniteDB.version == 1, "AuctioniteDB owned by Auctions")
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
   for i = from, to do sd:Merge(nil, tostring(i), timeBase + i, priceBase + i * 7, i % 20 + 1) end
   sd:NotifyUpdated(env.Auctionite.Util.GetRealmKey(), to - from + 1, "Scanner")
end
local function Same(a, b)
   local da, db = SD(a):Get(), SD(b):Get()
   for k, v in pairs(da) do local w = db[k]; if not w or w.Time ~= v.Time or w.Price ~= v.Price or w.Quantity ~= v.Quantity then return false end end
   for k in pairs(db) do if not da[k] then return false end end
   return true
end
local function Count(env) local n = 0 for _ in pairs(SD(env):Get()) do n = n + 1 end return n end

Fill(A, 1, 1500, sc - 5000, 100)
Fill(B, 1001, 2000, sc - 1000, 500)
local elapsed = 0
for _ = 1, 60 do H.Run(60); elapsed = elapsed + 60; if Same(A, B) and Same(B, C) then break end end
print("converged after", elapsed, "s:", Count(A), Count(B), Count(C), "messages", H.sent)
assert(Same(A, B) and Same(B, C))
assert(A.Auctionite.Module.Sync.Exchange:GetIndex().count == Count(A), "index counts every entry")
local e = SD(A):Get()["1200"]
assert(e.Time == sc - 1000 + 1200 and e.Price == 500 + 1200 * 7, "newest wins")

C.SlashCmdList.AUCTIONITE("sync off")
assert(not C.Auctionite.Module.Sync.Exchange.isEnabled and C.AuctioniteCFG.Sync.Exchange.Enabled == false)
SD(A):Merge(nil, "99999", sc + math.floor(H.clock), 42, 1)
SD(A):NotifyUpdated("Realm", 1, "Scanner")
H.Run(120)
assert(SD(B):Get()["99999"], "reached Bob")
assert(not SD(C):Get()["99999"], "Cara is off")
C.SlashCmdList.AUCTIONITE("sync on")
C.SlashCmdList.AUCTIONITE("sync now")
H.Run(120)
assert(SD(C):Get()["99999"], "Cara caught up after sync on")

local function Timers(ex) local n = 0 for _ in pairs(ex.timers) do n = n + 1 end return n end
local exA = A.Auctionite.Module.Sync.Exchange
H.Run(120)
local before = Timers(exA)
exA:ScheduleAnnounce(5); exA:ScheduleAnnounce(5)
assert(Timers(exA) == before + 1, "a pending announce is not scheduled twice")

C.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "D1~Realm~00~zzz,zzzzzzz,1,1", "WHISPER", "Mallory-Realm")
assert(not SD(C):Get()["zzz"])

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
print("sync tests passed")
