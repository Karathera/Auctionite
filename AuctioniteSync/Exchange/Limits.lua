local _, ns = ...

local nite = Auctionite
local floor, max, min = math.floor, math.max, math.min
---@class Auctionite.Exchange
local Exchange = nite.Module.Sync.Exchange
---@type integer
local DAY = ns.DAY

-- WARN: a scan may hold at most SCAN_POINTS_FACTOR times the item keys seen in the house, and never less than
-- MIN_SCAN_POINTS, so a first sync is not blocked. The floor is a guess, not measured on Retail.
local SCAN_POINTS_FACTOR = 1.5
local MIN_SCAN_POINTS    = 50000

---------------------------------------------------------------------------
-- Filters
---------------------------------------------------------------------------

--- Classes: "2,4.1" syncs class 2 and subclass 1 of class 4; empty syncs everything.
---@param text string?
---@return table<integer, true|table<integer, true>>? # nil when every class is synced
function Exchange.ParseClasses(text)
   local classes, any = {}, false
   for token in (text or ""):gmatch("[^,%s]+") do
      local class, subclass = token:match("^(%-?%d+)%.?(%d*)$")
      class = tonumber(class)
      if class then
         any = true
         if subclass == "" then
            classes[class] = true
         elseif classes[class] ~= true then
            classes[class] = classes[class] or {}
            classes[class][tonumber(subclass)] = true
         end
      end
   end
   return any and classes or nil
end

---@param class integer
---@return boolean
function Exchange:WantsClass(class)
   return not self.classes or self.classes[class] ~= nil
end

-- WARN: subclass and item level narrow what is stored, never what is requested: a copy is checked against the
-- scanner's hash of the whole class, so it must arrive whole. An item the client does not know yet is kept.
---@param itemKey string
---@param class integer
---@return boolean
function Exchange:KeepPoint(itemKey, class)
   local itemID = tonumber(itemKey:match("^%d+"))
   local subclasses = self.classes and self.classes[class]
   if type(subclasses) == "table" then
      local subclass = select(7, nite.API.GetItemInfoInstant(itemID))
      if subclass and not subclasses[subclass] then return false end
   end
   local minLevel = self.config.MinItemLevel
   if minLevel > 0 then
      local level = tonumber(itemKey:match("^%d+:(%d+)"))
      if not level or level == 0 then level = select(4, nite.API.GetItemInfo(itemID)) end
      if level and level < minLevel then return false end
   end
   return true
end

---------------------------------------------------------------------------
-- Caps and blocked players
---------------------------------------------------------------------------

-- WARN: AuctioniteBlocklist is optional and loads at login, before Sync; without it, or with its Players component
-- off, no one is blocked.
---@param name string
---@return boolean
function Exchange:IsBlocked(name)
   local blocklist = nite.Module.Blocklist
   local players = blocklist and blocklist.Players
   return players ~= nil and players.isEnabled == true and players:IsBlocked(name)
end

--- Most points a scan may hold: item keys seen in the house times SCAN_POINTS_FACTOR, at least MIN_SCAN_POINTS.
---@return integer
function Exchange:ScanPointLimit()
   local house = self:ScanData():Get(self.houseKey)
   local keys = 0
   for _ in pairs(house.Local) do keys = keys + 1 end
   for itemKey in pairs(house.Remote) do
      if not house.Local[itemKey] then keys = keys + 1 end
   end
   return max(MIN_SCAN_POINTS, floor(keys * SCAN_POINTS_FACTOR))
end

--- scans: { { Key, Scanner, Time, Points } }. Returns the set of keys within the caps: no blocked scanner, no
--- more points than ScanPointLimit, and per scanner and server day the newest MaxScansPerDay scans.
---@param scans table[]
---@return table<string, true> # the scan keys allowed
function Exchange:WithinCaps(scans)
   local limit, groups, order = self:ScanPointLimit(), {}, {}
   for _, scan in ipairs(scans) do
      if scan.Points <= limit and not self:IsBlocked(scan.Scanner) then
         local group = scan.Scanner .. "~" .. floor(scan.Time / DAY)
         if not groups[group] then
            groups[group] = {}
            order[#order + 1] = group
         end
         table.insert(groups[group], scan)
      end
   end
   local allowed = {}
   for _, group in ipairs(order) do
      local list = groups[group]
      table.sort(list, function(a, b) return a.Time > b.Time end)
      for i = 1, min(#list, self.config.MaxScansPerDay) do allowed[list[i].Key] = true end
   end
   return allowed
end

---@param classes table<integer, integer>
---@return integer
local function Total(classes)
   local n = 0
   for _, count in pairs(classes) do n = n + count end
   return n
end

--- The heard scans within the caps; recomputed after an inventory changed what was heard.
---@return table<string, true> # the scan keys allowed
function Exchange:AllowedScans()
   if not self.allowed then
      local scans = {}
      for scanKey, heard in pairs(self.heard) do
         scans[#scans + 1] = { Key = scanKey, Scanner = heard.Scanner, Time = heard.Time, Points = Total(heard.Counts) }
      end
      self.allowed = self:WithinCaps(scans)
   end
   return self.allowed
end

-- INFO: Hashing.lua reads it.
ns.Total = Total
