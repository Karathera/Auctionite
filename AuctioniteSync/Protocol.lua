local _, ns = ...

local floor = math.floor
local byte = string.byte
local concat = table.concat

local Enums = {
   SyncMessage = {
      Inventory = 1,
      Want      = 2,
      Scan      = 3,
   },
}
Auctionite:AddEnums(Enums)

local P = {}
ns.Protocol = P

-- WARN: version 2 (newest point per item, leaf checksums) is not understood any more; peers must match.
P.Version   = 3
-- WARN: addon message prefixes are limited to 16 characters; 255 bytes is the per-message limit.
P.Prefix    = "AuctioniteSync"
P.MaxLength = 255
-- WARN: 16 of SHA-256's 32 bytes are sent: enough against forgery for scan data, and two fewer messages per scan.
P.HashBytes = 16

local Codes = {
   [Enums.SyncMessage.Inventory] = "I",
   [Enums.SyncMessage.Want]      = "W",
   [Enums.SyncMessage.Scan]      = "S",
}
local TypeOfCode = {}
for messageType, code in pairs(Codes) do
   TypeOfCode[code] = messageType
end

-- WARN: the wire format and hashes follow ScanData.PointFields in order; a change there changes the protocol and
-- needs a new P.Version.
---@return string[] # ScanData.PointFields
local function PointFields()
   return Auctionite.Module.Auctions.ScanData.PointFields
end

---@param itemKey any
---@return boolean
function P.IsValidKey(itemKey)
   return type(itemKey) == "string" and #itemKey <= 64 and itemKey:find("^[%w:%-]+$") ~= nil
end

----------------------------------------------------------------------
-- Scans
----------------------------------------------------------------------

---@return Auctionite.ScanData
local function ScanData()
   return Auctionite.Module.Auctions.ScanData
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

--- Base 64 without padding; 16 bytes give 22 characters.
---@param bytes string
---@return string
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

--- A name or key field: anything but the separators and control characters.
---@param name any
---@return boolean
function P.IsValidName(name)
   return type(name) == "string" and #name > 0 and #name <= 64 and not name:find("[%c~;,:]")
end

---@param hash string
---@return boolean
local function IsValidHash(hash)
   return #hash == 22 and hash:find("^[%w+/]+$") ~= nil
end

--- One point of a scan: item key and the fields after Time, base 36 with 0 as nothing.
---@param point Auctionite.ScanPoint
---@return string
function P.EncodeRecord(point)
   local ToB36 = ScanData().ToB36
   local values = { point.ItemKey }
   local fields = PointFields()
   for i = 2, #fields do values[i] = ToB36(point[fields[i]]) end
   return concat(values, ",")
end

--- Checksum of one scan in one item class: SHA-256 over the house, scanner, Time, class and every record sorted by
--- item key, truncated to HashBytes, in base 64. points must be sorted by ItemKey (ScanData:GetScanPoints).
--- A scan hash fed one record at a time, so hashing can be spread over frames: :Add(point) in item key order,
--- then :Final() for the hash.
---@param houseKey string
---@param scanner string
---@param time integer
---@param class integer
---@return Auctionite.ScanHash
function P.NewScanHash(houseKey, scanner, time, class)
   local ToB36 = ScanData().ToB36
   local hasher = ns.SHA256.New()
   hasher:Update(concat({ houseKey, scanner, ToB36(time), ToB36(class) }, "~") .. "~")
   local separator = ""
   ---@class Auctionite.ScanHash
   local scanHash = {}
   ---@param point Auctionite.ScanPoint
   function scanHash:Add(point)
      hasher:Update(separator .. P.EncodeRecord(point))
      separator = ";"
   end
   ---@return string # the hash in base 64
   function scanHash:Final()
      return P.Base64(hasher:Final():sub(1, P.HashBytes))
   end
   return scanHash
end

---@param houseKey string
---@param scanner string
---@param time integer
---@param class integer
---@param points Auctionite.ScanPoint[] sorted by ItemKey
---@return string # the hash in base 64
function P.ScanHash(houseKey, scanner, time, class, points)
   local scanHash = P.NewScanHash(houseKey, scanner, time, class)
   for _, point in ipairs(points) do scanHash:Add(point) end
   return scanHash:Final()
end

---@param messageType integer Enums.SyncMessage
---@param houseKey string
---@param ... string more header fields
---@return string
local function ScanHeader(messageType, houseKey, ...)
   local parts = { Codes[messageType] .. P.Version, houseKey, ... }
   return concat(parts, "~") .. "~"
end

---@param classes table<integer, any>
---@return integer[]
local function SortedClasses(classes)
   local list = {}
   for class in pairs(classes) do list[#list + 1] = class end
   table.sort(list)
   return list
end

--- Packs items (strings) into messages of at most MaxLength, joined by sep after header. An item that does not fit
--- an empty message is dropped.
---@param header string
---@param items string[]
---@param sep string
---@return string[] # the messages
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

--- scans: { { Time, Classes = { [class] = points }, Hashes = { [class] = hash } or nil } } of one scanner. Each scan
--- is "time,class:count:hash,..."; a scan with more classes than fit one message continues in the next with its Time
--- repeated. Hashes are sent only by the scanner itself; a peer listing a scan it holds leaves them out.
---@param houseKey string
---@param scanner string
---@param scans table[]
---@return string[] # the messages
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

--- wants: { { Time, Classes = { class, ... } or nil for every class } } of one scanner, asked of holder.
---@param houseKey string
---@param holder string
---@param scanner string
---@param wants table[]
---@return string[] # the messages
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

--- The points of one scan in one class, sorted by ItemKey; records have no Time, the header carries it.
---@param houseKey string
---@param scanner string
---@param time integer
---@param class integer
---@param points Auctionite.ScanPoint[] sorted by ItemKey
---@return string[] # the messages
function P.EncodeScan(houseKey, scanner, time, class, points)
   local records = {}
   for i, point in ipairs(points) do records[i] = P.EncodeRecord(point) end
   return P.PackScan(houseKey, scanner, time, class, records)
end

--- The messages of one scan in one class from its records, already encoded with EncodeRecord in ItemKey order.
---@param houseKey string
---@param scanner string
---@param time integer
---@param class integer
---@param records string[]
---@return string[] # the messages
function P.PackScan(houseKey, scanner, time, class, records)
   local ToB36 = ScanData().ToB36
   return Pack(ScanHeader(Enums.SyncMessage.Scan, houseKey, scanner, ToB36(time), ToB36(class)), records, ";")
end

-- WARN: FromB36 trusts its input; received text is checked first, and 11 digits stay exact below 2^53.
---@param text string?
---@return number? # nil when text is no base 36 number
local function ParseNumber(text)
   if text == "" then return 0 end
   if not text or #text > 12 or not text:find("^%-?%w+$") then return nil end
   return ScanData().FromB36(text)
end

---@class Auctionite.SyncMessage
---@field Type integer Enums.SyncMessage
---@field Version integer
---@field House string
---@field Scanner string?
---@field Scans { Time: integer, Classes: table<integer, integer>, Hashes: table<integer, string> }[]? Inventory
---@field Holder string? Want
---@field Wants { Time: integer, Classes: integer[]? }[]? Want; Classes nil for every class
---@field Time integer? Scan
---@field Class integer? Scan
---@field Points Auctionite.ScanPoint[]? Scan

---@param message Auctionite.SyncMessage
---@param payload string
---@return Auctionite.SyncMessage? # nil when malformed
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

--- A message of another version decodes to { Type, Version, House } only; a malformed one to nil.
---@param text any
---@return Auctionite.SyncMessage?
function P.Decode(text)
   if type(text) ~= "string" then return nil end
   local code, version, house, payload = text:match("^(%a)(%d+)~([^~]+)~(.*)$")
   local messageType = code and TypeOfCode[code]
   if not messageType then return nil end
   version = tonumber(version)
   local message = { Type = messageType, Version = version, House = house }
   if version ~= P.Version then return message end
   return DecodeScanMessage(message, payload)
end
