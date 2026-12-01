--[[
    AuctioniteSync - Protocol.lua

    Pure-Lua wire protocol (no WoW API), so it can be tested outside the game.

    Scan data is split into 256 "leaves" by a hash of the item key; 16 leaves
    form a "bucket". Each leaf has a checksum: the sum of its entries' hashes,
    which doesn't depend on order. Two peers with the same checksum for a leaf
    (almost certainly) hold the same data for it, so only leaves that differ
    are exchanged.

    Messages are plain text, fields separated by "~":
        <code><version>~<realmKey>~<payload>

        H  Hello    payload = 16 bucket checksums (8 hex digits each)
        L  Leaves   payload = <bucket hex>~16 leaf checksums of that bucket
        R  Request  payload = leaf ids (2 hex digits each)
        D  Data     payload = <leaf hex>~key,time,price,qty;key,time,price,qty...
                    (numbers in base 36)
]]

local _, ns = ...

local floor = math.floor
local format = string.format
local byte = string.byte
local concat = table.concat

local Nite = Auctionite
local NiteEnum = Nite.Enum

--- Sync message types.
NiteEnum.SyncMessage = {
    Hello   = 1,
    Leaves  = 2,
    Request = 3,
    Data    = 4,
}

local P = {}
ns.Protocol = P

P.Version         = 1
P.Prefix          = "AuctioniteSync" -- addon message prefix (max 16 chars)
P.MaxLength       = 255              -- addon message size limit (bytes)
P.Buckets         = 16
P.LeavesPerBucket = 16
P.Leaves          = P.Buckets * P.LeavesPerBucket

local MOD = 4294967296 -- 2^32

-- Wire codes for each message type, and the reverse lookup.
local Codes = {
    [NiteEnum.SyncMessage.Hello]   = "H",
    [NiteEnum.SyncMessage.Leaves]  = "L",
    [NiteEnum.SyncMessage.Request] = "R",
    [NiteEnum.SyncMessage.Data]    = "D",
}
local TypeOfCode = {}
for messageType, code in pairs(Codes) do
    TypeOfCode[code] = messageType
end

----------------------------------------------------------------------
-- Hashing and number encoding
----------------------------------------------------------------------

--- 32-bit string hash (djb2), using plain arithmetic: no bit library needed.
function P.Hash(str)
    local h = 5381
    for i = 1, #str do
        h = (h * 33 + byte(str, i)) % MOD
    end
    return h
end

local keyHashes = {}

local function KeyHash(itemKey)
    local h = keyHashes[itemKey]
    if not h then
        h = P.Hash(itemKey)
        keyHashes[itemKey] = h
    end
    return h
end

--- Leaf (0..255) an item key belongs to.
function P.LeafOf(itemKey)
    return KeyHash(itemKey) % P.Leaves
end

--- Hash of one entry. Mixes in every field so any change alters the checksum.
function P.EntryHash(itemKey, time, price, quantity)
    local h = KeyHash(itemKey)
    h = (h * 1000003 + time % MOD) % MOD
    h = (h * 1000003 + price % MOD) % MOD
    h = (h * 1000003 + quantity % MOD) % MOD
    return h
end

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

--- Non-negative integer to base 36.
function P.ToBase36(n)
    n = floor(n)
    if n <= 0 then return "0" end
    local out = {}
    while n > 0 do
        local d = n % 36
        out[#out + 1] = DIGITS:sub(d + 1, d + 1)
        n = (n - d) / 36
    end
    return string.reverse(concat(out))
end

function P.FromBase36(s)
    return s and tonumber(s, 36)
end

--- True if an item key is safe to put on the wire.
function P.IsValidKey(itemKey)
    return type(itemKey) == "string" and #itemKey <= 64 and itemKey:find("^[%w:%-]+$") ~= nil
end

----------------------------------------------------------------------
-- Index: leaf checksums and members for one realm's scan data
----------------------------------------------------------------------

local Index = {}
Index.__index = Index
P.Index = Index

--- Builds an index over `data` ([itemKey] = { Time, Price, Quantity }).
function P.BuildIndex(data)
    local index = setmetatable({ Sums = {}, Members = {}, Count = 0 }, Index)
    for leaf = 0, P.Leaves - 1 do
        index.Sums[leaf] = 0
        index.Members[leaf] = {}
    end
    for itemKey, e in pairs(data) do
        if P.IsValidKey(itemKey) then
            index:Add(itemKey, e.Time, e.Price, e.Quantity)
        end
    end
    return index
end

function Index:Add(itemKey, time, price, quantity)
    local leaf = P.LeafOf(itemKey)
    self.Sums[leaf] = (self.Sums[leaf] + P.EntryHash(itemKey, time, price, quantity)) % MOD
    self.Members[leaf][itemKey] = true
    self.Count = self.Count + 1
end

--- Updates the index after an entry changed. `previous` is nil for a new entry.
function Index:Update(itemKey, previous, time, price, quantity)
    if previous then
        local leaf = P.LeafOf(itemKey)
        local old = P.EntryHash(itemKey, previous.Time, previous.Price, previous.Quantity)
        local new = P.EntryHash(itemKey, time, price, quantity)
        self.Sums[leaf] = (self.Sums[leaf] - old + new) % MOD
    else
        self:Add(itemKey, time, price, quantity)
    end
end

function Index:BucketSum(bucket)
    local sum = 0
    local first = bucket * P.LeavesPerBucket
    for leaf = first, first + P.LeavesPerBucket - 1 do
        sum = (sum + self.Sums[leaf]) % MOD
    end
    return sum
end

function Index:BucketSums()
    local sums = {}
    for bucket = 0, P.Buckets - 1 do
        sums[bucket] = self:BucketSum(bucket)
    end
    return sums
end

function Index:LeafSums(bucket)
    local sums = {}
    local first = bucket * P.LeavesPerBucket
    for i = 0, P.LeavesPerBucket - 1 do
        sums[i] = self.Sums[first + i]
    end
    return sums
end

----------------------------------------------------------------------
-- Encoding
----------------------------------------------------------------------

local function Header(messageType, realmKey)
    return Codes[messageType] .. P.Version .. "~" .. realmKey .. "~"
end

local function HexList(sums, count)
    local out = {}
    for i = 0, count - 1 do
        out[i + 1] = format("%08x", sums[i])
    end
    return concat(out)
end

function P.EncodeHello(realmKey, bucketSums)
    return Header(NiteEnum.SyncMessage.Hello, realmKey) .. HexList(bucketSums, P.Buckets)
end

function P.EncodeLeaves(realmKey, bucket, leafSums)
    return Header(NiteEnum.SyncMessage.Leaves, realmKey) .. format("%x", bucket) .. "~"
        .. HexList(leafSums, P.LeavesPerBucket)
end

--- Returns a list of messages requesting `leaves` (array of leaf ids).
function P.EncodeRequest(realmKey, leaves)
    local header = Header(NiteEnum.SyncMessage.Request, realmKey)
    local perMessage = floor((P.MaxLength - #header) / 2)
    local messages, ids = {}, {}
    for _, leaf in ipairs(leaves) do
        ids[#ids + 1] = format("%02x", leaf)
        if #ids == perMessage then
            messages[#messages + 1] = header .. concat(ids)
            ids = {}
        end
    end
    if #ids > 0 then
        messages[#messages + 1] = header .. concat(ids)
    end
    return messages
end

--- Returns a list of Data messages carrying every entry of `leaf`.
--- Newest entries go first, so a partial transfer delivers the freshest data.
function P.EncodeData(realmKey, leaf, data, members)
    local keys = {}
    for itemKey in pairs(members) do
        if data[itemKey] then
            keys[#keys + 1] = itemKey
        end
    end
    table.sort(keys, function(a, b)
        local ta, tb = data[a].Time, data[b].Time
        if ta ~= tb then return ta > tb end
        return a < b
    end)

    local header = Header(NiteEnum.SyncMessage.Data, realmKey) .. format("%02x", leaf) .. "~"
    local budget = P.MaxLength - #header
    local messages, parts, length = {}, {}, 0
    for _, itemKey in ipairs(keys) do
        local e = data[itemKey]
        local record = itemKey .. "," .. P.ToBase36(e.Time) .. "," .. P.ToBase36(e.Price) .. "," .. P.ToBase36(e.Quantity)
        local added = #record + (#parts > 0 and 1 or 0)
        if length + added > budget and #parts > 0 then
            messages[#messages + 1] = header .. concat(parts, ";")
            parts, length, added = {}, 0, #record
        end
        if #record <= budget then
            parts[#parts + 1] = record
            length = length + added
        end
    end
    if #parts > 0 then
        messages[#messages + 1] = header .. concat(parts, ";")
    end
    return messages
end

----------------------------------------------------------------------
-- Decoding
----------------------------------------------------------------------

local function ParseHexList(s, count)
    if not s or #s ~= count * 8 then return nil end
    local sums = {}
    for i = 0, count - 1 do
        local v = tonumber(s:sub(i * 8 + 1, i * 8 + 8), 16)
        if not v then return nil end
        sums[i] = v
    end
    return sums
end

--- Decodes a message.
---@return table|nil message { Type, Version, Realm, ... } or nil if malformed.
function P.Decode(text)
    if type(text) ~= "string" then return nil end
    local code, version, realm, payload = text:match("^(%a)(%d+)~([^~]+)~(.*)$")
    local messageType = code and TypeOfCode[code]
    if not messageType then return nil end
    version = tonumber(version)
    local message = { Type = messageType, Version = version, Realm = realm }
    if version ~= P.Version then
        return message -- caller ignores other versions
    end

    if messageType == NiteEnum.SyncMessage.Hello then
        message.BucketSums = ParseHexList(payload, P.Buckets)
        if not message.BucketSums then return nil end

    elseif messageType == NiteEnum.SyncMessage.Leaves then
        local bucket, sums = payload:match("^(%x)~(%x+)$")
        message.Bucket = bucket and tonumber(bucket, 16)
        message.LeafSums = ParseHexList(sums, P.LeavesPerBucket)
        if not message.Bucket or not message.LeafSums then return nil end

    elseif messageType == NiteEnum.SyncMessage.Request then
        if #payload == 0 or #payload % 2 ~= 0 or payload:find("%X") then return nil end
        message.Leaves = {}
        for i = 1, #payload, 2 do
            message.Leaves[#message.Leaves + 1] = tonumber(payload:sub(i, i + 1), 16)
        end

    elseif messageType == NiteEnum.SyncMessage.Data then
        local leaf, records = payload:match("^(%x%x)~(.+)$")
        if not leaf then return nil end
        message.Leaf = tonumber(leaf, 16)
        message.Entries = {}
        for record in records:gmatch("[^;]+") do
            local itemKey, t, p, q = record:match("^([^,]+),(%w+),(%w+),(%w+)$")
            t, p, q = P.FromBase36(t), P.FromBase36(p), P.FromBase36(q)
            -- Drop malformed entries, and entries that don't belong to the stated leaf.
            if P.IsValidKey(itemKey) and t and p and q and P.LeafOf(itemKey) == message.Leaf then
                message.Entries[#message.Entries + 1] = { Key = itemKey, Time = t, Price = p, Quantity = q }
            end
        end
    end
    return message
end

--- Returns the bucket ids (or leaf offsets) where two checksum lists differ.
function P.Diff(mine, theirs, count)
    local differ = {}
    for i = 0, count - 1 do
        if mine[i] ~= theirs[i] then
            differ[#differ + 1] = i
        end
    end
    return differ
end
