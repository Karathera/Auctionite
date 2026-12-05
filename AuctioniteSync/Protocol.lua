local _, ns = ...

local floor = math.floor
local format = string.format
local byte = string.byte
local concat = table.concat

local Enums = {
   SyncMessage = {
      Hello   = 1,
      Leaves  = 2,
      Request = 3,
      Data    = 4,
   },
}
Auctionite:AddEnums(Enums)

local P = {}
ns.Protocol = P

P.Version         = 2
-- WARN: addon message prefixes are limited to 16 characters; 255 bytes is the per-message limit.
P.Prefix          = "AuctioniteSync"
P.MaxLength       = 255
P.Buckets         = 16
P.LeavesPerBucket = 16
P.Leaves          = P.Buckets * P.LeavesPerBucket

-- WARN: hashes use modular arithmetic on doubles (exact below 2^53) because plain Lua 5.1 has no bit library.
local MOD = 4294967296

local Codes = {
   [Enums.SyncMessage.Hello]   = "H",
   [Enums.SyncMessage.Leaves]  = "L",
   [Enums.SyncMessage.Request] = "R",
   [Enums.SyncMessage.Data]    = "D",
}
local TypeOfCode = {}
for messageType, code in pairs(Codes) do
   TypeOfCode[code] = messageType
end

----------------------------------------------------------------------
-- Hashing and number encoding
----------------------------------------------------------------------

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

function P.LeafOf(itemKey)
   return KeyHash(itemKey) % P.Leaves
end

-- WARN: the wire format and hashes follow ScanData.PointFields in order; a change there changes the protocol and
-- needs a new P.Version.
local function PointFields()
   return Auctionite.Module.Auctions.ScanData.PointFields
end

function P.EntryHash(itemKey, point)
   local h = KeyHash(itemKey)
   for _, field in ipairs(PointFields()) do
      h = (h * 1000003 + point[field] % MOD) % MOD
   end
   return h
end

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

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

function P.IsValidKey(itemKey)
   return type(itemKey) == "string" and #itemKey <= 64 and itemKey:find("^[%w:%-]+$") ~= nil
end

----------------------------------------------------------------------
-- Index: leaf checksums and members for one house's scan data
----------------------------------------------------------------------

local Index = {}
Index.__index = Index
P.Index = Index

function P.BuildIndex(data)
   local index = setmetatable({ sums = {}, members = {}, count = 0 }, Index)
   for leaf = 0, P.Leaves - 1 do
      index.sums[leaf] = 0
      index.members[leaf] = {}
   end
   for itemKey, e in pairs(data) do
      if P.IsValidKey(itemKey) then
         index:Add(itemKey, e)
      end
   end
   return index
end

function Index:Add(itemKey, point)
   local leaf = P.LeafOf(itemKey)
   self.sums[leaf] = (self.sums[leaf] + P.EntryHash(itemKey, point)) % MOD
   self.members[leaf][itemKey] = true
   self.count = self.count + 1
end

function Index:Update(itemKey, previous, point)
   if previous then
      local leaf = P.LeafOf(itemKey)
      local old = P.EntryHash(itemKey, previous)
      local new = P.EntryHash(itemKey, point)
      self.sums[leaf] = (self.sums[leaf] - old + new) % MOD
   else
      self:Add(itemKey, point)
   end
end

function Index:BucketSum(bucket)
   local sum = 0
   local first = bucket * P.LeavesPerBucket
   for leaf = first, first + P.LeavesPerBucket - 1 do
      sum = (sum + self.sums[leaf]) % MOD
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
      sums[i] = self.sums[first + i]
   end
   return sums
end

----------------------------------------------------------------------
-- Encoding
----------------------------------------------------------------------

local function Header(messageType, houseKey)
   return Codes[messageType] .. P.Version .. "~" .. houseKey .. "~"
end

local function HexList(sums, count)
   local out = {}
   for i = 0, count - 1 do
      out[i + 1] = format("%08x", sums[i])
   end
   return concat(out)
end

function P.EncodeHello(houseKey, bucketSums)
   return Header(Enums.SyncMessage.Hello, houseKey) .. HexList(bucketSums, P.Buckets)
end

function P.EncodeLeaves(houseKey, bucket, leafSums)
   return Header(Enums.SyncMessage.Leaves, houseKey) .. format("%x", bucket) .. "~"
      .. HexList(leafSums, P.LeavesPerBucket)
end

function P.EncodeRequest(houseKey, leaves)
   local header = Header(Enums.SyncMessage.Request, houseKey)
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

function P.EncodeData(houseKey, leaf, data, members)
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

   local header = Header(Enums.SyncMessage.Data, houseKey) .. format("%02x", leaf) .. "~"
   local budget = P.MaxLength - #header
   local messages, parts, length = {}, {}, 0
   for _, itemKey in ipairs(keys) do
      local e = data[itemKey]
      local values = { itemKey }
      for _, field in ipairs(PointFields()) do values[#values + 1] = P.ToBase36(e[field]) end
      local record = concat(values, ",")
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

function P.Decode(text)
   if type(text) ~= "string" then return nil end
   local code, version, house, payload = text:match("^(%a)(%d+)~([^~]+)~(.*)$")
   local messageType = code and TypeOfCode[code]
   if not messageType then return nil end
   version = tonumber(version)
   local message = { Type = messageType, Version = version, House = house }
   if version ~= P.Version then
      return message
   end

   if messageType == Enums.SyncMessage.Hello then
      message.BucketSums = ParseHexList(payload, P.Buckets)
      if not message.BucketSums then return nil end

   elseif messageType == Enums.SyncMessage.Leaves then
      local bucket, sums = payload:match("^(%x)~(%x+)$")
      message.Bucket = bucket and tonumber(bucket, 16)
      message.LeafSums = ParseHexList(sums, P.LeavesPerBucket)
      if not message.Bucket or not message.LeafSums then return nil end

   elseif messageType == Enums.SyncMessage.Request then
      if #payload == 0 or #payload % 2 ~= 0 or payload:find("%X") then return nil end
      message.Leaves = {}
      for i = 1, #payload, 2 do
         message.Leaves[#message.Leaves + 1] = tonumber(payload:sub(i, i + 1), 16)
      end

   elseif messageType == Enums.SyncMessage.Data then
      local leaf, records = payload:match("^(%x%x)~(.+)$")
      if not leaf then return nil end
      message.Leaf = tonumber(leaf, 16)
      message.Entries = {}
      local fields = PointFields()
      for record in records:gmatch("[^;]+") do
         local values = {}
         for value in (record .. ","):gmatch("([^,]*),") do values[#values + 1] = value end
         local itemKey = values[1]
         local entry = { Key = itemKey }
         local ok = #values == #fields + 1 and P.IsValidKey(itemKey) and P.LeafOf(itemKey) == message.Leaf
         for i, field in ipairs(fields) do
            local n = ok and values[i + 1]:find("^%w+$") and P.FromBase36(values[i + 1])
            if not n then ok = false break end
            entry[field] = n
         end
         if ok then message.Entries[#message.Entries + 1] = entry end
      end
   end
   return message
end

function P.Diff(mine, theirs, count)
   local differ = {}
   for i = 0, count - 1 do
      if mine[i] ~= theirs[i] then
         differ[#differ + 1] = i
      end
   end
   return differ
end
