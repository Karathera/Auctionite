--[[
    AuctioniteSync - Sync.lua

    Peer-to-peer synchronization of AuctioniteDB.ScanData over addon messages.
    Peers find each other with a Hello broadcast on GUILD and PARTY/RAID; the
    exchange itself is whispered. See DESIGN.md for the protocol.
]]

local addonName, ns = ...
local Nite = Auctionite
local NiteEnum = Nite.Enum
local P = ns.Protocol

local floor, min, random = math.floor, math.min, math.random

--- Outcome of one SendAddonMessage call, independent of client version.
NiteEnum.SyncSendResult = {
    Sent      = 0,
    Throttled = 1, -- retry later
    Failed    = 2, -- drop
}

local Sync = Nite:NewModule(addonName)

Sync.Defaults = {
    Enabled          = true,
    Guild            = true, -- sync with guild members
    Group            = true, -- sync with party/raid members
    AnnounceInterval = 900,  -- seconds between periodic Hello broadcasts
    MaxSessions      = 3,    -- peers exchanged with at the same time
    MaxQueue         = 2000, -- pending leaf transfers; the rest catch up next round
}

local SESSION_TIMEOUT    = 300 -- seconds a session lasts after its last activity
local HELLO_REPLY_WINDOW = 120 -- seconds after our Hello that replies are accepted
local MAX_FUTURE_SKEW    = 300 -- reject entries timestamped further in the future
local BURST, RATE        = 8, 1 -- token bucket: messages, messages per second
local MAX_RETRIES        = 5
local PUMP_INTERVAL      = 0.25

----------------------------------------------------------------------
-- Addon message API, independent of client version
----------------------------------------------------------------------

-- C_ChatInfo exists since 8.0; older clients expose globals.
local ChatInfo = C_ChatInfo or _G
local SendAddonMessage = ChatInfo.SendAddonMessage
local RegisterAddonMessagePrefix = ChatInfo.RegisterAddonMessagePrefix

local function Send(text, channel, target)
    local ok, result = pcall(SendAddonMessage, P.Prefix, text, channel, target)
    if not ok then
        return NiteEnum.SyncSendResult.Failed
    end
    -- Old clients return nothing; 8.x-10.x return a boolean;
    -- newer clients return Enum.SendAddonMessageResult.
    if result == nil or result == true then
        return NiteEnum.SyncSendResult.Sent
    elseif result == false then
        return NiteEnum.SyncSendResult.Throttled -- most common reason; retries are capped
    end
    local Result = Enum and Enum.SendAddonMessageResult
    if Result then
        if result == Result.Success then
            return NiteEnum.SyncSendResult.Sent
        elseif result == Result.AddonMessageThrottle or result == Result.ChannelThrottle then
            return NiteEnum.SyncSendResult.Throttled
        end
    end
    return NiteEnum.SyncSendResult.Failed
end

local HOME = LE_PARTY_CATEGORY_HOME -- nil on old clients, which is fine

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------

Sync.Sessions = {} -- [peer] = expiry (GetTime)
Sync.Control  = {} -- queue of { Text, Channel, Target, Retries }
Sync.Data     = {} -- queue of { Peer, Leaf, Key, Messages, Next, Retries }
Sync.Pending  = {} -- [peer:leaf] = true while a transfer is queued
Sync.Tokens   = BURST
Sync.Stats    = { Sent = 0, Received = 0, Merged = 0 }

local function Now()
    return GetTime()
end

local function PlayerRealm()
    return (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName() or ""):gsub("[%s%-]", "")
end

--- Sender names come as "Name" (same realm) or "Name-Realm"; use the full form.
local function FullName(name)
    if name and not name:find("-", 1, true) then
        name = name .. "-" .. PlayerRealm()
    end
    return name
end

----------------------------------------------------------------------
-- Index (leaf checksums of our own scan data)
----------------------------------------------------------------------

function Sync:GetIndex()
    if not self.Index or self.IndexDirty then
        self.Index = P.BuildIndex((Nite:GetScanData(self.RealmKey)))
        self.IndexDirty = false
    end
    return self.Index
end

--- Core callback: scan data changed. Our own merges keep the index updated
--- incrementally; anything else (e.g. a new scan) rebuilds it and is announced.
function Sync:OnScanDataUpdated(_, realmKey, _, source)
    if source == addonName or realmKey ~= self.RealmKey then return end
    self.IndexDirty = true
    self:ScheduleAnnounce(60)
end

----------------------------------------------------------------------
-- Sessions
----------------------------------------------------------------------

function Sync:HasSession(peer)
    local expires = self.Sessions[peer]
    return expires ~= nil and expires > Now()
end

function Sync:ActiveSessions()
    local count, now = 0, Now()
    for peer, expires in pairs(self.Sessions) do
        if expires > now then
            count = count + 1
        else
            self.Sessions[peer] = nil
        end
    end
    return count
end

--- Opens or extends a session. Returns false if at MaxSessions.
function Sync:OpenSession(peer)
    if not self:HasSession(peer) and self:ActiveSessions() >= self.Config.MaxSessions then
        return false
    end
    self.Sessions[peer] = Now() + SESSION_TIMEOUT
    return true
end

----------------------------------------------------------------------
-- Send queue (token bucket; control messages before data)
----------------------------------------------------------------------

function Sync:Enqueue(text, channel, target)
    self.Control[#self.Control + 1] = { Text = text, Channel = channel, Target = target, Retries = 0 }
end

--- Queues sending all our entries of `leaf` to `peer`. Messages are built
--- when the transfer reaches the front, so they carry the latest data.
function Sync:EnqueueData(peer, leaf)
    local key = peer .. ":" .. leaf
    if self.Pending[key] or #self.Data >= self.Config.MaxQueue then return end
    if not next(self:GetIndex().Members[leaf]) then return end -- nothing to send
    self.Pending[key] = true
    self.Data[#self.Data + 1] = { Peer = peer, Leaf = leaf, Key = key, Retries = 0 }
end

function Sync:CanSend()
    if InCombatLockdown() then return false end
    -- Addon communication is restricted inside instances on newer clients;
    -- pause there and resume outside.
    if IsInInstance() then return false end
    return true
end

local function DropJob(self, index)
    local job = table.remove(self.Data, index)
    self.Pending[job.Key] = nil
end

--- Returns the next message to send: item table, text, channel, target.
function Sync:NextMessage()
    local item = self.Control[1]
    if item then
        return item, item.Text, item.Channel, item.Target
    end

    while self.Data[1] do
        local job = self.Data[1]
        if not self:HasSession(job.Peer) then
            DropJob(self, 1) -- session ended; the next round picks it up again
        else
            if not job.Messages then
                local index = self:GetIndex()
                job.Messages = P.EncodeData(self.RealmKey, job.Leaf, Nite:GetScanData(self.RealmKey), index.Members[job.Leaf])
                job.Next = 1
            end
            local text = job.Messages[job.Next]
            if text then
                return job, text, "WHISPER", job.Peer
            end
            DropJob(self, 1)
        end
    end
end

local function Advance(self, item)
    if item == self.Control[1] then
        table.remove(self.Control, 1)
    else
        item.Next = item.Next + 1
        item.Retries = 0
        if item.Next > #item.Messages then
            DropJob(self, 1)
        end
    end
end

function Sync:Pump()
    local now = Now()
    self.Tokens = min(BURST, self.Tokens + (now - (self.LastPump or now)) * RATE)
    self.LastPump = now
    if not self.Config.Enabled or not self:CanSend() then return end

    while self.Tokens >= 1 do
        local item, text, channel, target = self:NextMessage()
        if not item then return end

        local result = Send(text, channel, target)
        if result == NiteEnum.SyncSendResult.Sent then
            self.Tokens = self.Tokens - 1
            self.Stats.Sent = self.Stats.Sent + 1
            if item.Peer then self:OpenSession(item.Peer) end -- keep the session alive
            Advance(self, item)
        elseif result == NiteEnum.SyncSendResult.Throttled then
            self.Tokens = 0
            item.Retries = item.Retries + 1
            if item.Retries > MAX_RETRIES then
                if item == self.Control[1] then table.remove(self.Control, 1) else DropJob(self, 1) end
            end
            return
        else
            Nite:Debug("AuctioniteSync: send failed on", channel, target or "")
            if item == self.Control[1] then table.remove(self.Control, 1) else DropJob(self, 1) end
        end
    end
end

----------------------------------------------------------------------
-- Announcing (Hello)
----------------------------------------------------------------------

function Sync:Announce()
    if not self.Config.Enabled or not self.RealmKey then return false end
    local text = P.EncodeHello(self.RealmKey, self:GetIndex():BucketSums())
    local sent = false
    if self.Config.Guild and IsInGuild() then
        self:Enqueue(text, "GUILD")
        sent = true
    end
    if self.Config.Group then
        if IsInRaid(HOME) then
            self:Enqueue(text, "RAID")
            sent = true
        elseif IsInGroup(HOME) then
            self:Enqueue(text, "PARTY")
            sent = true
        end
    end
    if sent then
        self.LastAnnounce = Now()
    end
    return sent
end

--- Announces after `delay` seconds; repeated calls within the delay are merged.
function Sync:ScheduleAnnounce(delay)
    if self.AnnounceTimer then return end
    self.AnnounceTimer = C_Timer.NewTimer(delay, function()
        Sync.AnnounceTimer = nil
        Sync:Announce()
    end)
end

----------------------------------------------------------------------
-- Message handlers
----------------------------------------------------------------------

local BroadcastChannels = {
    GUILD = "Guild",
    PARTY = "Group",
    RAID  = "Group",
}

function Sync:OnHello(peer, message, channel)
    local setting = BroadcastChannels[channel]
    if not setting or not self.Config[setting] then return end

    local index = self:GetIndex()
    local differ = P.Diff(index:BucketSums(), message.BucketSums, P.Buckets)
    if #differ == 0 or not self:OpenSession(peer) then return end

    for _, bucket in ipairs(differ) do
        self:Enqueue(P.EncodeLeaves(self.RealmKey, bucket, index:LeafSums(bucket)), "WHISPER", peer)
    end
end

function Sync:OnLeaves(peer, message)
    -- Leaves answer our Hello: accept them shortly after we announced.
    if not self:HasSession(peer) then
        if not self.LastAnnounce or Now() - self.LastAnnounce > HELLO_REPLY_WINDOW then return end
        if not self:OpenSession(peer) then return end
    end

    local first = message.Bucket * P.LeavesPerBucket
    local differ = P.Diff(self:GetIndex():LeafSums(message.Bucket), message.LeafSums, P.LeavesPerBucket)
    if #differ == 0 then return end

    local leaves = {}
    for i, offset in ipairs(differ) do
        leaves[i] = first + offset
        self:EnqueueData(peer, first + offset) -- our side of the leaf
    end
    for _, text in ipairs(P.EncodeRequest(self.RealmKey, leaves)) do
        self:Enqueue(text, "WHISPER", peer) -- ask for their side
    end
end

function Sync:OnRequest(peer, message)
    if not self:HasSession(peer) then return end
    for _, leaf in ipairs(message.Leaves) do
        if leaf >= 0 and leaf < P.Leaves then
            self:EnqueueData(peer, leaf)
        end
    end
end

function Sync:OnData(peer, message)
    if not self:HasSession(peer) then return end
    self:OpenSession(peer)

    local index = self:GetIndex()
    local limit = GetServerTime() + MAX_FUTURE_SKEW
    local changed = 0
    for _, e in ipairs(message.Entries) do
        self.Stats.Received = self.Stats.Received + 1
        if e.Time <= limit then
            local merged, previous = Nite:MergeScanEntry(self.RealmKey, e.Key, e.Time, e.Price, e.Quantity)
            if merged then
                changed = changed + 1
                index:Update(e.Key, previous, e.Time, e.Price, e.Quantity)
            end
        end
    end

    if changed > 0 then
        self.Stats.Merged = self.Stats.Merged + changed
        Nite:Fire("SCAN_DATA_UPDATED", self.RealmKey, changed, addonName)
    end
end

local Handlers = {
    [NiteEnum.SyncMessage.Leaves]  = Sync.OnLeaves,
    [NiteEnum.SyncMessage.Request] = Sync.OnRequest,
    [NiteEnum.SyncMessage.Data]    = Sync.OnData,
}

function Sync:CHAT_MSG_ADDON(prefix, text, channel, sender)
    if prefix ~= P.Prefix or not self.Config.Enabled then return end

    local peer = FullName(sender)
    if peer == self.PlayerName then return end

    local message = P.Decode(text)
    if not message or message.Version ~= P.Version or message.Realm ~= self.RealmKey then return end

    if message.Type == NiteEnum.SyncMessage.Hello then
        if channel ~= "WHISPER" then
            self:OnHello(peer, message, channel)
        end
    elseif channel == "WHISPER" then -- everything after Hello is whispered
        Handlers[message.Type](self, peer, message)
    end
end

function Sync:GROUP_ROSTER_UPDATE()
    local size = GetNumGroupMembers(HOME)
    if size > (self.GroupSize or 0) and size > 1 then
        self:ScheduleAnnounce(30) -- someone joined
    end
    self.GroupSize = size
end

----------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
eventFrame:SetScript("OnEvent", function(_, event, ...)
    Sync[event](Sync, ...)
end)

function Sync:OnInitialize()
    self.Config = Nite:GetModuleConfig(addonName, self.Defaults)
end

function Sync:OnEnable()
    self.Config = self.Config or Nite:GetModuleConfig(addonName, self.Defaults)
    self.RealmKey = Nite:GetRealmKey()
    self.PlayerName = FullName(UnitName("player"))
    self.GroupSize = GetNumGroupMembers(HOME)

    RegisterAddonMessagePrefix(P.Prefix)
    eventFrame:RegisterEvent("CHAT_MSG_ADDON")
    eventFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
    Nite:RegisterCallback("SCAN_DATA_UPDATED", self, self.OnScanDataUpdated)

    C_Timer.NewTicker(PUMP_INTERVAL, function() Sync:Pump() end)
    -- First announce after a random delay, so a guild logging in together doesn't burst.
    C_Timer.After(15 + random() * 30, function() Sync:Announce() end)
    C_Timer.NewTicker(self.Config.AnnounceInterval, function() Sync:Announce() end)
end

function Sync:SetEnabled(enabled)
    self.Config.Enabled = enabled and true or false
    if not enabled then
        wipe(self.Control)
        wipe(self.Data)
        wipe(self.Pending)
        wipe(self.Sessions)
    end
end

----------------------------------------------------------------------
-- /nite sync
----------------------------------------------------------------------

function Sync:PrintStatus()
    local index = self:GetIndex()
    Nite:Print("Sync", self.Config.Enabled and "on" or "off", "- realm", self.RealmKey or "?",
        "- entries", index.Count)
    Nite:Print("Sessions", self:ActiveSessions(), "- queued", #self.Control, "control,", #self.Data, "leaf transfers")
    Nite:Print("Sent", self.Stats.Sent, "messages - received", self.Stats.Received,
        "entries, merged", self.Stats.Merged)
end

Nite:RegisterSlashCommand("sync", function(arg)
    arg = (arg or ""):lower()
    if arg == "now" then
        if not Sync:Announce() then
            Nite:Print("Sync: not in a guild or group, or sync is off.")
        end
    elseif arg == "on" or arg == "off" then
        Sync:SetEnabled(arg == "on")
        Nite:Print("Sync", arg)
    else
        Sync:PrintStatus()
    end
end, "sync [now | on | off]")
