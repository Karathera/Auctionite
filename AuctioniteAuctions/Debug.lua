local nite = Auctionite
local Auctions = nite.Module.Auctions
local AuctionFrame = Auctions.AuctionFrame
local AH = Auctions.AH

---@class Auctionite.AuctionsDebug : Auctionite.Component
---@field dump table? the running dump
---@field dumpDB table? AuctioniteDebugDB
local Debug = Auctions:NewComponent("Debug", {
   deps = { "AuctionFrame" },
   toggleable = true,
   enabledByDefault = false,
   description = "Tints tab containers; /nite state prints frame state; /nite dump saves the whole Auction House",
})

local DEBUG_DB_VERSION = 1
local READ_BATCH = 1000
local SETTLE = 2
local GIVE_UP = 60

local TINTS = {
   buy = { 0.2, 0.6, 1, 0.15 },
   sell = { 0.2, 1, 0.4, 0.15 },
   auctions = { 1, 0.6, 0.2, 0.15 },
   auctionite = { 0.8, 0.47, 0.65, 0.15 },
}

---@param shown boolean
function Debug:SetTint(shown)
   for key, container in pairs(AuctionFrame.tabs) do
      container.DebugBackground:SetColorTexture(unpack(TINTS[key]))
      container.DebugBackground:SetShown(shown)
   end
end


nite:RegisterCommand("state", function()
   local ah = AuctionFrame:GetBlizzardFrame()
   if not ah then return nite:Print("AuctionHouseFrame not attached yet") end
   nite:Print("active tab:", tostring(AuctionFrame:GetActiveTab()),
      "| Blizzard tab:", tostring(PanelTemplates_GetSelectedTab(ah)),
      "| AH open:", tostring(AH:IsOpen()))
end, "print attach and tab state", Debug)

---------------------------------------------------------------------------
-- Dump: every auction of the open house, for measuring scan data size
---------------------------------------------------------------------------

-- WARN: only item, count and buyout are kept: no owner or bidder names of other players.
---@param index integer the replicate item index, from 0
---@return string # "itemKey,count,buyout"
---@return boolean # the auction has an item link
local function AuctionRecord(index)
   local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = AH:GetReplicateItemInfo(index)
   local link = AH:GetReplicateItemLink(index)
   local itemKey = link and AH.ItemKeyFromLink(link)
   local key = itemKey and AH.ItemKeyToString(itemKey) or tostring(itemID or 0)
   return key .. "," .. (count or 0) .. "," .. (buyout or 0), link ~= nil
end

---@return table # AuctioniteDebugDB
function Debug:GetDumpDB()
   if not self.dumpDB then
      self.dumpDB = nite:InitSavedVariable("AuctioniteDebugDB", DEBUG_DB_VERSION, { Dumps = {} })
   end
   return self.dumpDB
end

-- WARN: UpdateAddOnMemoryUsage can hitch, so memory is read once, after the last batch.
function Debug:FinishDump()
   local dump = self.dump
   self.dump = nil
   local record = dump.Record
   local perf = record.Perf
   perf.ReadMs = dump.ReadTimer:Stop()
   local api = nite.API
   if api.UpdateAddOnMemoryUsage and api.GetAddOnMemoryUsage then
      api.UpdateAddOnMemoryUsage()
      perf.MemoryKB = api.GetAddOnMemoryUsage("AuctioniteAuctions")
   end
   local db = self:GetDumpDB()
   db.Dumps[#db.Dumps + 1] = record
   nite:Print("dump", #db.Dumps, "saved:", record.Total, "auctions,", record.NoLink,
      "without a link; /reload or log out to write the file")
   nite:Print(string.format("dump: wait %.1f s, %d events over %.1f s, read %.1f s in %d frames, peak frame %.0f ms%s",
      perf.WaitMs / 1000, record.Events, perf.EventsMs / 1000, perf.ReadMs / 1000, perf.Frames, perf.PeakFrameMs,
      perf.MemoryKB and string.format(", AuctioniteAuctions memory %.1f MB", perf.MemoryKB / 1024) or ""))
end

function Debug:ReadDump()
   local dump = self.dump
   if not dump or dump.Reading then return end
   dump.Reading = true
   local total = AH:GetNumReplicateItems()
   local perf = { WaitMs = dump.WaitMs, EventsMs = dump.EventsTimer:Stop(), Frames = 0, PeakFrameMs = 0 }
   local record = { House = AH:GetHouseKey(), Time = GetServerTime(), Client = nite.API.Client,
                    Total = total, NoLink = 0, Events = dump.Events, Perf = perf, Auctions = {} }
   dump.Record = record
   dump.ReadTimer = nite:StartTimer("Auctions.Debug.Dump.Read")
   local index = 0
   local function Step()
      local frame = nite:StartTimer("Auctions.Debug.Dump.ReadFrame")
      local last = math.min(index + READ_BATCH, total) - 1
      for i = index, last do
         local text, hasLink = AuctionRecord(i)
         record.Auctions[#record.Auctions + 1] = text
         if not hasLink then record.NoLink = record.NoLink + 1 end
      end
      index = last + 1
      local ms = frame:Stop()
      perf.Frames = perf.Frames + 1
      if ms > perf.PeakFrameMs then perf.PeakFrameMs = ms end
      if index < total then self:After(0, Step) else self:FinishDump() end
   end
   Step()
end

-- WARN: REPLICATE_ITEM_LIST_UPDATE may fire more than once while item data loads, so reading starts SETTLE
-- seconds after the last one. The request can be throttled; with no event after GIVE_UP seconds the dump stops.
function Debug:OnReplicateListUpdate()
   local dump = self.dump
   if not dump or dump.Reading then return end
   if dump.Events == 0 then
      dump.WaitMs = dump.WaitTimer:Stop()
      dump.EventsTimer = nite:StartTimer("Auctions.Debug.Dump.Events")
   end
   dump.Events = dump.Events + 1
   local events = dump.Events
   self:After(SETTLE, function()
      if self.dump == dump and dump.Events == events then self:ReadDump() end
   end)
end

function Debug:StartDump()
   if self.dump then return nite:Print("a dump is already running") end
   if not AH:IsSupported() then return nite:Print("dump needs the modern Auction House (C_AuctionHouse)") end
   if not AH:IsOpen() then return nite:Print("open the Auction House first") end
   local dump = { Events = 0, WaitTimer = nite:StartTimer("Auctions.Debug.Dump.Wait") }
   self.dump = dump
   AH:ReplicateItems()
   nite:Print("dump requested; keep the Auction House open")
   self:After(GIVE_UP, function()
      if self.dump == dump and dump.Events == 0 then
         self.dump = nil
         nite:Print("dump: no data after", GIVE_UP, "s; ReplicateItems may be throttled or unsupported here")
      end
   end)
end

function Debug:OnEnable()
   self:SetTint(true)
   self:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE", function() self:OnReplicateListUpdate() end)
end

function Debug:OnDisable()
   self:SetTint(false)
   self.dump = nil
end

nite:RegisterCommand("dump", function(arg)
   arg = (arg or ""):lower()
   if arg == "clear" then
      Debug:GetDumpDB().Dumps = {}
      return nite:Print("dumps cleared")
   elseif arg == "list" then
      local dumps = Debug:GetDumpDB().Dumps
      for i, d in ipairs(dumps) do
         nite:Print(i, d.House, date("%Y-%m-%d %H:%M", d.Time), d.Total, "auctions")
      end
      return nite:Print(#dumps, "dumps")
   end
   Debug:StartDump()
end, "save every auction of the open house to AuctioniteDebugDB (dump list, dump clear)", Debug)
