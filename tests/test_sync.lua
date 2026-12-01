-- Run from the repository root: lua5.1 tests/test_sync.lua
ROOT = (arg[0]:match("^(.-)tests/[^/]*$") or "")
dofile(ROOT .. "tests/harness.lua")
local files = {
  Auctionite = { "Auctionite/Core.lua", "Auctionite/Modules/Widgets.lua" },
  AuctioniteSync = { "AuctioniteSync/Protocol.lua", "AuctioniteSync/Sync.lua" },
}
local addons = { { name = "AuctioniteSync" } }
local function Peer(n) return H.NewPeer(n, { files = files, addons = addons }) end
local A, B, C = Peer("Alice"), Peer("Bob"), Peer("Cara")
local sc = H.serverClock

local function Fill(env, from, to, timeBase, priceBase)
  local N = env.Auctionite
  for i = from, to do N:MergeScanEntry(N:GetRealmKey(), tostring(i), timeBase + i, priceBase + i * 7, i % 20 + 1) end
  N:Fire("ScanDataUpdated", N:GetRealmKey(), to - from + 1, "Scanner")
end
local function Same(a, b)
  local da, db = a.Auctionite:GetScanData(), b.Auctionite:GetScanData()
  for k, v in pairs(da) do local w = db[k]; if not w or w.Time ~= v.Time or w.Price ~= v.Price or w.Quantity ~= v.Quantity then return false end end
  for k in pairs(db) do if not da[k] then return false end end
  return true
end
local function Count(env) local n = 0 for _ in pairs(env.Auctionite:GetScanData()) do n = n + 1 end return n end

assert(A.Auctionite.Module.Sync.isEnabled, "Sync enabled at login")
assert(A.Auctionite.Enums.SyncMessage and A.Auctionite.Enums.SyncSendResult, "sync enums")
Fill(A, 1, 1500, sc - 5000, 100)
Fill(B, 1001, 2000, sc - 1000, 500)
local elapsed = 0
for _ = 1, 60 do H.Run(60); elapsed = elapsed + 60; if Same(A, B) and Same(B, C) then break end end
print("converged after", elapsed, "s:", Count(A), Count(B), Count(C), "messages", H.sent)
assert(Same(A, B) and Same(B, C))
local e = A.Auctionite:GetScanData()["1200"]
assert(e.Time == sc - 1000 + 1200 and e.Price == 500 + 1200 * 7, "newest wins")

-- disable stops sending and ignores messages
C.SlashCmdList.AUCTIONITE("sync off")
assert(not C.Auctionite.Module.Sync.isEnabled and C.AuctioniteCFG.Sync.Enabled == false)
A.Auctionite:MergeScanEntry("Realm", "99999", sc + math.floor(H.clock), 42, 1)
A.Auctionite:Fire("ScanDataUpdated", "Realm", 1, "Scanner")
H.Run(120)
assert(B.Auctionite:GetScanData()["99999"], "reached Bob")
assert(not C.Auctionite:GetScanData()["99999"], "Cara is off")
C.SlashCmdList.AUCTIONITE("sync on")
C.SlashCmdList.AUCTIONITE("sync now")
H.Run(120)
assert(C.Auctionite:GetScanData()["99999"], "Cara caught up after sync on")

-- unsolicited data rejected
C.FireEvent("CHAT_MSG_ADDON", "AuctioniteSync", "D1~Realm~00~zzz,zzzzzzz,1,1", "WHISPER", "Mallory-Realm")
assert(not C.Auctionite:GetScanData()["zzz"])
print("sync tests passed")
