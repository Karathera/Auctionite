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
      Inventory = 5,
      Want      = 6,
      Scan      = 7,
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
-- Inventory, Want and Scan messages; Exchange still speaks version 2 until it moves to scans.
P.ScanVersion     = 3
-- WARN: 16 of SHA-256's 32 bytes are sent: enough against forgery for scan data, and two fewer messages per scan.
P.HashBytes       = 16

-- WARN: hashes use modular arithmetic on doubles (exact below 2^53) because plain Lua 5.1 has no bit library.
local MOD = 4294967296

local Codes = {
   [Enums.SyncMessage.Hello]   = "H",
   [Enums.SyncMessage.Leaves]  = "L",
   [Enums.SyncMessage.Request] = "R",
   [Enums.SyncMessage.Data]    = "D",
   [Enums.SyncMessage.Inventory] = "I",
   [Enums.SyncMessage.Want]      = "W",
   [Enums.SyncMessage.Scan]      = "S",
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
-- Version 3: scans
----------------------------------------------------------------------

local function ScanData()
   return Auctionite.Module.Auctions.ScanData
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- Base 64 without padding; 16 bytes give 22 characters.
function P.Base64(bytes)
   local out = {}
   for i = 1, #bytes, 3 do
      local a, b, c = byte(bytes, i, i + 2)
      local n = (a * 256 + (b or 0)) * 256 + (c or 0)
      local chars = c and 4 or b and 3 or 2
      for j = 1, chars do
         local d = floor(n / 2 ^ (18 - 6 * (j - 1))) % 64
         out[#out + 1] = B64:sub(d + 1, d + 1)
      end
   end
   return concat(out)
end

-- A name or key field: anything but the separators and control characters.
function P.IsValidName(name)
   return type(name) == "string" and #name > 0 and #name <= 64 and not name:find("[%c~;,:]")
end

local function IsValidHash(hash)
   return #hash == 22 and hash:find("^[%w+/]+$") ~= nil
end

-- One point of a scan: item key and the fields after Time, base 36 with 0 as nothing.
function P.EncodeRecord(point)
   local ToB36 = ScanData().ToB36
   local values = { point.ItemKey }
   local fields = PointFields()
   for i = 2, #fields do values[i] = ToB36(point[fields[i]]) end
   return concat(values, ",")
end

-- Checksum of one scan in one item class: SHA-256 over the house, scanner, Time, class and every record sorted by
-- item key, truncated to HashBytes, in base 64. points must be sorted by ItemKey (ScanData:GetScanPoints).
function P.ScanHash(houseKey, scanner, time, class, points)
   local ToB36 = ScanData().ToB36
   local hasher = ns.SHA256.New()
   hasher:Update(concat({ houseKey, scanner, ToB36(time), ToB36(class) }, "~") .. "~")
   for i, point in ipairs(points) do
      hasher:Update((i > 1 and ";" or "") .. P.EncodeRecord(point))
   end
   return P.Base64(hasher:Final():sub(1, P.HashBytes))
end

local function ScanHeader(messageType, houseKey, ...)
   local parts = { Codes[messageType] .. P.ScanVersion, houseKey, ... }
   return concat(parts, "~") .. "~"
end

local function SortedClasses(classes)
   local list = {}
   for class in pairs(classes) do list[#list + 1] = class end
   table.sort(list)
   return list
end

-- Packs items (strings) into messages of at most MaxLength, joined by sep after header. An item that does not fit
-- an empty message is dropped.
local function Pack(header, items, sep)
   local budget = P.MaxLength - #header
   local messages, parts, length = {}, {}, 0
   for _, item in ipairs(items) do
      local added = #item + (#parts > 0 and 1 or 0)
      if length + added > budget and #parts > 0 then
         messages[#messages + 1] = header .. concat(parts, sep)
         parts, length, added = {}, 0, #item
      end
      if #item <= budget then
         parts[#parts + 1] = item
         length = length + added
      end
   end
   if #parts > 0 then messages[#messages + 1] = header .. concat(parts, sep) end
   return messages
end

-- scans: { { Time, Classes = { [class] = points }, Hashes = { [class] = hash } or nil } } of one scanner. Each scan
-- is "time,class:count:hash,..."; a scan with more classes than fit one message continues in the next with its Time
-- repeated. Hashes are sent only by the scanner itself; a peer listing a scan it holds leaves them out.
function P.EncodeInventory(houseKey, scanner, scans)
   local ToB36 = ScanData().ToB36
   local header = ScanHeader(Enums.SyncMessage.Inventory, houseKey, scanner)
   local budget = P.MaxLength - #header
   local items = {}
   for _, scan in ipairs(scans) do
      local time = ToB36(scan.Time)
      local item = time
      for _, class in ipairs(SortedClasses(scan.Classes)) do
         local hash = scan.Hashes and scan.Hashes[class] or ""
         local entry = ToB36(class) .. ":" .. ToB36(scan.Classes[class]) .. ":" .. hash
         if #item + 1 + #entry > budget then
            items[#items + 1] = item
            item = time
         end
         item = item .. "," .. entry
      end
      items[#items + 1] = item
   end
   return Pack(header, items, ";")
end

-- wants: { { Time, Classes = { class, ... } or nil for every class } } of one scanner, asked of holder.
function P.EncodeWant(houseKey, holder, scanner, wants)
   local ToB36 = ScanData().ToB36
   local items = {}
   for _, want in ipairs(wants) do
      local values = { ToB36(want.Time) }
      for _, class in ipairs(want.Classes or {}) do values[#values + 1] = ToB36(class) end
      items[#items + 1] = concat(values, ",")
   end
   return Pack(ScanHeader(Enums.SyncMessage.Want, houseKey, holder, scanner), items, ";")
end

-- The points of one scan in one class, sorted by ItemKey; records have no Time, the header carries it.
function P.EncodeScan(houseKey, scanner, time, class, points)
   local ToB36 = ScanData().ToB36
   local records = {}
   for i, point in ipairs(points) do records[i] = P.EncodeRecord(point) end
   return Pack(ScanHeader(Enums.SyncMessage.Scan, houseKey, scanner, ToB36(time), ToB36(class)), records, ";")
end

-- WARN: FromB36 trusts its input; received text is checked first, and 11 digits stay exact below 2^53.
local function ParseNumber(text)
   if text == "" then return 0 end
   if not text or #text > 12 or not text:find("^%-?%w+$") then return nil end
   return ScanData().FromB36(text)
end

local function DecodeScanMessage(message, payload)
   local FromB36 = ParseNumber
   if message.Type == Enums.SyncMessage.Inventory then
      local scanner, entries = payload:match("^([^~]+)~(.+)$")
      if not P.IsValidName(scanner) then return nil end
      message.Scanner, message.Scans = scanner, {}
      local byTime = {}
      for entry in entries:gmatch("[^;]+") do
         local time, rest = entry:match("^([^,]+)(.*)$")
         time = FromB36(time)
         if not time then return nil end
         local scan = byTime[time]
         if not scan then
            scan = { Time = time, Classes = {}, Hashes = {} }
            byTime[time] = scan
            message.Scans[#message.Scans + 1] = scan
         end
         for part in rest:gmatch(",([^,]*)") do
            local class, count, hash = part:match("^([^:]*):([^:]*):([^:]*)$")
            class, count = FromB36(class), FromB36(count)
            if not class or not count or (hash ~= "" and not IsValidHash(hash)) then return nil end
            scan.Classes[class] = count
            if hash ~= "" then scan.Hashes[class] = hash end
         end
      end

   elseif message.Type == Enums.SyncMessage.Want then
      local holder, scanner, entries = payload:match("^([^~]+)~([^~]+)~(.+)$")
      if not P.IsValidName(holder) or not P.IsValidName(scanner) then return nil end
      message.Holder, message.Scanner, message.Wants = holder, scanner, {}
      for entry in entries:gmatch("[^;]+") do
         local want = {}
         for value in (entry .. ","):gmatch("([^,]*),") do
            local n = FromB36(value)
            if not n then return nil end
            if want.Time then
               want.Classes = want.Classes or {}
               want.Classes[#want.Classes + 1] = n
            else
               want.Time = n
            end
         end
         message.Wants[#message.Wants + 1] = want
      end

   elseif message.Type == Enums.SyncMessage.Scan then
      local scanner, time, class, records = payload:match("^([^~]+)~([^~]+)~([^~]*)~(.+)$")
      time, class = FromB36(time), FromB36(class)
      if not P.IsValidName(scanner) or not time or not class then return nil end
      message.Scanner, message.Time, message.Class, message.Points = scanner, time, class, {}
      local fields = PointFields()
      for record in records:gmatch("[^;]+") do
         local values = {}
         for value in (record .. ","):gmatch("([^,]*),") do values[#values + 1] = value end
         local point = { ItemKey = values[1], Time = time }
         local ok = #values == #fields and P.IsValidKey(values[1])
         for i = 2, #fields do
            local n = ok and FromB36(values[i])
            if not n then ok = false break end
            point[fields[i]] = n
         end
         if ok then message.Points[#message.Points + 1] = point end
      end
   end
   return message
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
   if version == P.ScanVersion and messageType >= Enums.SyncMessage.Inventory then
      return DecodeScanMessage(message, payload)
   end
   if version ~= P.Version or messageType >= Enums.SyncMessage.Inventory then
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
