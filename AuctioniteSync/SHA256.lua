local _, ns = ...

-- SHA-256 (FIPS 180-4) on WoW's bit library. No client API has a hash function.
-- WARN: bit results may be signed or unsigned 32-bit integers depending on the library, so every sum is reduced
-- with % MOD, and rotations use arithmetic on values already in [0, 2^32) instead of lshift.
local band, bxor, rshift = bit.band, bit.bxor, bit.rshift
local byte, char, format, sub = string.byte, string.char, string.format, string.sub
local floor = math.floor
local concat = table.concat

local MOD = 4294967296

local K = {
   0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
   0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
   0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
   0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
   0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
   0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
   0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
   0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local H0 = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }

local POW = {}
for i = 0, 32 do POW[i] = 2 ^ i end

--- x must be in [0, 2^32).
---@param x integer
---@param n integer
---@return integer # x rotated right by n bits
local function RotR(x, n)
   local low = x % POW[n]
   return (x - low) / POW[n] + low * POW[32 - n]
end

local w = {}

---@param h integer[] the eight hash words, updated in place
---@param s string
---@param i integer the first byte of the 64-byte block
local function Block(h, s, i)
   for j = 1, 16 do
      local a, b, c, d = byte(s, i, i + 3)
      w[j] = ((a * 256 + b) * 256 + c) * 256 + d
      i = i + 4
   end
   for j = 17, 64 do
      local x, y = w[j - 15], w[j - 2]
      local s0 = bxor(bxor(RotR(x, 7), RotR(x, 18)), rshift(x, 3))
      local s1 = bxor(bxor(RotR(y, 17), RotR(y, 19)), rshift(y, 10))
      w[j] = (w[j - 16] + s0 + w[j - 7] + s1) % MOD
   end
   local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
   for j = 1, 64 do
      local S1 = bxor(bxor(RotR(e, 6), RotR(e, 11)), RotR(e, 25))
      local ch = bxor(g, band(e, bxor(f, g)))
      local t1 = hh + S1 + ch + K[j] + w[j]
      local S0 = bxor(bxor(RotR(a, 2), RotR(a, 13)), RotR(a, 22))
      local maj = bxor(band(a, b), band(c, bxor(a, b)))
      hh, g, f = g, f, e
      e = (d + t1) % MOD
      d, c, b = c, b, a
      a = (t1 + S0 + maj) % MOD
   end
   h[1], h[2], h[3], h[4] = (h[1] + a) % MOD, (h[2] + b) % MOD, (h[3] + c) % MOD, (h[4] + d) % MOD
   h[5], h[6], h[7], h[8] = (h[5] + e) % MOD, (h[6] + f) % MOD, (h[7] + g) % MOD, (h[8] + hh) % MOD
end

---@class Auctionite.SHA256Hasher
---@field h integer[]? the hash words; nil after Final
---@field rest string bytes waiting for a whole block
---@field length integer bytes fed so far
local Hasher = {}
Hasher.__index = Hasher

--- Feeds text; whole 64-byte blocks are hashed at once and the rest is kept for the next call, so a caller can
--- spread a large input over frames.
---@param text string
---@return Auctionite.SHA256Hasher # self
function Hasher:Update(text)
   local s = self.rest .. text
   self.length = self.length + #text
   local n = #s - #s % 64
   for i = 1, n, 64 do Block(self.h, s, i) end
   self.rest = sub(s, n + 1)
   return self
end

--- The 32-byte digest. The hasher cannot be used afterwards.
---@return string
function Hasher:Final()
   local bits = self.length * 8
   local pad = 64 - (self.length + 9) % 64
   if pad == 64 then pad = 0 end
   local tail = {}
   for i = 7, 0, -1 do tail[#tail + 1] = char(floor(bits / 256 ^ i) % 256) end
   self:Update("\128" .. string.rep("\0", pad) .. concat(tail))
   local out = {}
   for i = 1, 8 do
      local v = self.h[i]
      out[i] = char(floor(v / 16777216), floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
   end
   self.h = nil
   return concat(out)
end

local SHA256 = {}
ns.SHA256 = SHA256

---@return Auctionite.SHA256Hasher
function SHA256.New()
   return setmetatable({ h = { unpack(H0) }, rest = "", length = 0 }, Hasher)
end

---@param text string
---@return string # the 32-byte digest
function SHA256.Digest(text)
   return SHA256.New():Update(text):Final()
end

---@param text string
---@return string # the digest as 64 hex digits
function SHA256.Hex(text)
   return (SHA256.Digest(text):gsub(".", function(c) return format("%02x", byte(c)) end))
end
