-- Shared mock of the WoW API for plain Lua 5.1 tests; H.NewPeer(name, opts) loads the real addon files.
local root = ROOT or ""
H = { clock = 0, framerate = 144, serverClock = 1700000000, bus = {}, peers = {}, sent = 0, itemClasses = {}, itemSubclasses = {},
   itemLevels = {}, ignored = {} }

-- Pure-Lua stand-in for WoW's bit library (plain Lua 5.1 has none). signed: results as signed 32-bit integers
-- (Lua BitOp style), else unsigned; addon code must work with either.
function H.Bit(signed)
   local MOD = 4294967296
   local AND, XOR = {}, {}
   for a = 0, 255 do
      AND[a], XOR[a] = {}, {}
      for b = 0, 255 do
         local r, x, bitv = 0, 0, 1
         for _ = 1, 8 do
            local p, q = a % (bitv * 2) >= bitv, b % (bitv * 2) >= bitv
            if p and q then r = r + bitv end
            if p ~= q then x = x + bitv end
            bitv = bitv * 2
         end
         AND[a][b], XOR[a][b] = r, x
      end
   end
   local function out(v) v = v % MOD if signed and v >= 2147483648 then v = v - MOD end return v end
   local function op(t, a, b)
      a, b = a % MOD, b % MOD
      local r, m = 0, 1
      for _ = 1, 4 do
         r = r + t[a % 256][b % 256] * m
         a, b, m = math.floor(a / 256), math.floor(b / 256), m * 256
      end
      return r
   end
   local B = {}
   function B.band(a, b) return out(op(AND, a, b)) end
   function B.bxor(a, b) return out(op(XOR, a, b)) end
   function B.bor(a, b) a, b = a % MOD, b % MOD return out(a + b - op(AND, a, b)) end
   function B.bnot(a) return out(MOD - 1 - a % MOD) end
   function B.rshift(a, n) return out(math.floor((a % MOD) / 2 ^ n)) end
   function B.lshift(a, n) return out((a % MOD) * 2 ^ n) end
   return B
end
H.bit = H.Bit(true)

-- The core's widget toolkit files in toc order.
H.WidgetFiles = { "Auctionite/Widgets.lua", "Auctionite/Widgets/Display.lua", "Auctionite/Widgets/Buttons.lua",
   "Auctionite/Widgets/Inputs.lua", "Auctionite/Widgets/Containers.lua", "Auctionite/Widgets/ScrollTable.lua",
   "Auctionite/Widgets/TreeGroup.lua" }
-- The core's Lua files in toc order, the toolkit included; test_core.lua checks them against Auctionite.toc.
H.CoreFiles = { "Auctionite/Core.lua", "Auctionite/Modules.lua" }
for _, path in ipairs(H.WidgetFiles) do H.CoreFiles[#H.CoreFiles + 1] = path end
H.CoreFiles[#H.CoreFiles + 1] = "Auctionite/Config.lua"
-- AuctioniteData's Lua files in toc order.
H.DataFiles = { "AuctioniteData/Backend.lua", "AuctioniteData/AH.lua", "AuctioniteData/ScanData.lua" }
-- AuctioniteAuctions' Lua files in toc order.
H.AuctionsFiles = {
   "AuctioniteAuctions/AuctionFrame.lua", "AuctioniteAuctions/Tabs.lua", "AuctioniteAuctions/Window.lua",
}
-- AuctioniteSync's Lua files in toc order.
H.SyncFiles = { "AuctioniteSync/SHA256.lua", "AuctioniteSync/Protocol.lua", "AuctioniteSync/Exchange.lua",
   "AuctioniteSync/Exchange/Limits.lua", "AuctioniteSync/Exchange/Work.lua",
   "AuctioniteSync/Exchange/SendQueue.lua", "AuctioniteSync/Exchange/Hashing.lua",
   "AuctioniteSync/Exchange/Wanting.lua", "AuctioniteSync/Exchange/Handlers.lua" }

local function deepcopy(t) local r = {} for k, v in pairs(t) do r[k] = type(v) == "table" and deepcopy(v) or v end return r end

-- addons: list of { name=, lod=, enabled=, loadOn= }
function H.NewPeer(name, opts)
   opts = opts or {}
   local env = setmetatable({}, { __index = _G })
   env._G = env
   env.bit = H.bit
   local frames, timers = {}, {}
   env.timers = timers
   local noop = function() end
   local FrameMeta = { __index = function(_, k) if type(k) == "string" and k:match("^%u") then return noop end end }
   local function NewFrame()
      local f = setmetatable({ events = {}, scripts = {}, shown = true }, FrameMeta)
      function f:RegisterEvent(e) assert(not e:match("^UNKNOWN_"), "unknown event " .. e) self.events[e] = true end
      function f:UnregisterEvent(e) self.events[e] = nil end
      function f:SetScript(k, fn) self.scripts[k] = fn end
      function f:HookScript(k, fn)
         local old = self.scripts[k]
         self.scripts[k] = old and function(...) old(...) fn(...) end or fn
      end
      function f:Show() self.shown = true if self.scripts.OnShow then self.scripts.OnShow(self) end end
      function f:Hide() self.shown = false end
      function f:SetShown(v) if v then self:Show() else self:Hide() end end
      function f:IsShown() return self.shown end
      function f:CreateFontString() return NewFrame() end
      function f:SetText(t) self.text = t end
      function f:SetupMenu(generator) self.menu = generator end
      function f:GenerateMenu() self.generated = (self.generated or 0) + 1 end
      function f:SetChecked(v) self.checked = v and true or false end
      function f:GetChecked() return self.checked end
      return f
   end
   env.CreateFrame = function(_, name, _, template)
      local f = NewFrame() frames[#frames + 1] = f
      if name then
         assert(rawget(env, name) == nil, "duplicate frame name " .. name)
         f.name = name; rawset(env, name, f)
      end
      if template == "AuctioniteConfigPanelTemplate" then
         for _, key in ipairs({ "Title", "Version", "LogLevelLabel", "LoadPolicyLabel", "ShowLoginMessage",
                                "LogLevelDropdown", "LoadPolicyDropdown", "MaxFrameTimeLabel",
                                "MaxFrameTimeDropdown", "ResetButton" }) do f[key] = NewFrame() end
         f.ShowLoginMessage.Text = NewFrame()
      end
      if template == "UICheckButtonTemplate" then f.Text = NewFrame() end
      if template == "AuctioniteWindowTemplate" then f.TitleText = NewFrame(); f.Content = NewFrame() end
      if template == "AuctioniteAuctionFrameTemplate" then
         for _, key in ipairs({ "BuyTab", "SellTab", "AuctionsTab", "MergedTab" }) do f[key] = NewFrame(); f[key].DebugBackground = NewFrame() end
      end
      return f
   end
   env.FireEvent = function(e, ...) for _, f in ipairs(frames) do if f.events[e] and f.scripts.OnEvent then f.scripts.OnEvent(f, e, ...) end end end
   -- opts.addons: { name=, module=, lod=, enabled=, loadOn=, commands=, messages=, deps={} } in load order
   local addons = opts.addons or {}
   local loaded = { Auctionite = true }
   env.loadedAddOns = loaded
   local files = opts.files or {}
   local function find(n) for i, a in ipairs(addons) do if a.name == n or i == n then return a end end end
   local function load(a)
      if loaded[a.name] then return true end
      for _, dep in ipairs(a.deps or {}) do
         local d = find(dep); if d and not load(d) then return false end
      end
      env.LoadFiles(a.name); loaded[a.name] = true; env.FireEvent("ADDON_LOADED", a.name); return true
   end
   env.C_AddOns = {
      GetAddOnMetadata = function(n, f)
         local a = find(n)
         if f == "Version" then return "0.10.0" end
         if not a then return nil end
         if f == "X-Auctionite-Module" then return a.module end
         if f == "X-Auctionite-LoadOn" then return a.loadOn end
         if f == "X-Auctionite-Commands" then return a.commands end
         if f == "X-Auctionite-DebugCommands" then return a.debugCommands or H.TocField(a.name, f) end
         -- messages fall back to the real toc, so the tests use what the module declares
         if f == "X-Auctionite-Messages" then return a.messages or H.TocField(a.name, f) end
      end,
      GetNumAddOns = function() return #addons end,
      GetAddOnInfo = function(n) local a = find(n) if a then return a.name, a.name, "", true end end,
      IsAddOnLoaded = function(n) local a = find(n) local key = a and a.name or n return loaded[key] or false, loaded[key] or false end,
      IsAddOnLoadOnDemand = function(n) local a = find(n) return a and a.lod or false end,
      GetAddOnEnableState = function(n) local a = find(n) return (a and a.enabled == false) and 0 or 2 end,
      DoesAddOnExist = function(n) return find(n) ~= nil or n == "Auctionite" end,
      LoadAddOn = function(n)
         local a = find(n); if not a then return false, "MISSING" end
         if a.enabled == false then return false, "DISABLED" end
         return load(a)
      end,
   }
   -- Each addon's private namespace, so tests can reach libraries such as Sync's Protocol.
   env.namespaces = {}
   env.LoadFiles = function(addon)
      local ns = {}
      env.namespaces[addon] = ns
      for _, file in ipairs(files[addon] or {}) do
         local chunk = assert(loadfile(root .. file)); setfenv(chunk, env); chunk(addon, ns)
      end
   end
   env.StartAddOns = function()
      for _, a in ipairs(addons) do if not a.lod and a.enabled ~= false then load(a) end end
   end
   env.CopyTable = deepcopy
   env.hooksecurefunc = function(t, k, hook)
      local orig = t[k]
      t[k] = function(...) local r = { orig(...) } hook(...) return unpack(r) end
   end
   env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
   env.strjoin = function(sep, ...) return table.concat({...}, sep) end
   env.tostringall = function(...) local t = {...} for i = 1, select("#", ...) do t[i] = tostring(t[i]) end return unpack(t, 1, select("#", ...)) end
   env.geterrorhandler = function() return function(e) error(e, 0) end end
   env.Mixin = function(o, ...) for _, m in ipairs({...}) do for k, v in pairs(m) do o[k] = v end end return o end
   env.CreateFromMixins = function(...) return env.Mixin({}, ...) end
   env.SlashCmdList = {}
   env.StaticPopupDialogs = {}
   -- env.popups: every StaticPopup_Show call as { which, text_arg1, text_arg2, data }
   env.popups = {}
   env.StaticPopup_Show = function(which, a1, a2, data) env.popups[#env.popups + 1] = { which, a1, a2, data } end
   -- env.popupsHidden: every StaticPopup_Hide call's which
   env.popupsHidden = {}
   env.StaticPopup_Hide = function(which) env.popupsHidden[#env.popupsHidden + 1] = which end
   env.YES, env.NO = "Yes", "No"
   env.UISpecialFrames = {}
   env.printed = {}
   env.print = function(...) local s = table.concat({ env.tostringall(...) }, " ") table.insert(env.printed, s) if opts.verbose then print(name .. ":", s) end end
   env.GetTime = function() return H.clock end
   env.date = os.date
   -- H.cpuMs: extra milliseconds a test adds to debugprofilestop to simulate work inside a timed section
   env.debugprofilestop = function() return H.clock * 1000 + (H.cpuMs or 0) end
   -- H.framerate: GetFramerate's value (default 144)
   env.GetFramerate = function() return H.framerate end
   env.UpdateAddOnMemoryUsage = function() env.memoryUpdated = (env.memoryUpdated or 0) + 1 end
   env.GetAddOnMemoryUsage = function(addon) return addon == "AuctioniteAuctions" and 2048 or 512 end
   env.GetServerTime = function() return H.serverClock + math.floor(H.clock) end
   -- H.itemClasses[itemID]: the item class GetItemInfoInstant reports (default 7, Tradegoods); false for unknown.
   -- H.itemSubclasses[itemID]: its subclass (default 0); H.itemLevels[itemID]: GetItemInfo's item level, or no data.
   env.GetItemInfoInstant = function(itemID)
      local class = H.itemClasses[itemID]
      if class == false then return nil end
      return itemID, "", "", "", 0, class or 7, H.itemSubclasses[itemID] or 0
   end
   -- H.ignored[name]: names on the ignore list, as C_FriendList.IsIgnored is asked for them
   env.C_FriendList = { IsIgnored = function(name) return H.ignored[name] == true end }
   env.GetItemInfo = function(itemID)
      local level = H.itemLevels[itemID]
      if level then return "item", "link", 1, level end
   end
   -- opts.realm: the realm name (default Realm, "" on Forever); opts.realms: connected realms; opts.region
   local realm = opts.realm or "Realm"
   env.GetNormalizedRealmName = function() return (realm:gsub("[%s%-]", "")) end
   env.GetRealmName = function() return realm end
   env.GetAutoCompleteRealms = function() return opts.realms or {} end
   env.GetCurrentRegionName = function() return opts.region or "US" end
   -- opts.faction: the player's faction (default Alliance); opts.npcFaction: the auctioneer's, nil for a goblin
   env.UnitFactionGroup = function(unit)
      if unit == "player" then return opts.faction or "Alliance", opts.faction or "Alliance" end
      if unit == "npc" then return opts.npcFaction, opts.npcFaction end
   end
   env.UnitName = function() return name end
   env.InCombatLockdown = function() return false end
   env.IsInInstance = function() return false end
   env.IsInGuild = function() return true end
   env.IsInRaid = function() return false end
   env.IsInGroup = function() return false end
   env.GetNumGroupMembers = function() return 0 end
   env.Settings = nil
   local function timer(d, fn, every) local t = { at = H.clock + d, fn = fn, every = every } function t:Cancel() self.cancelled = true end timers[#timers + 1] = t return t end
   env.C_Timer = { After = function(d, fn) timer(d, fn) end, NewTimer = function(d, fn) return timer(d, fn) end, NewTicker = function(d, fn) return timer(d, fn, d) end }
   -- opts.legacyAH: a client without C_AuctionHouse (Classic Era, TBC Anniversary)
   if not opts.legacyAH then env.C_AuctionHouse = {} end
   -- opts.projectID: WOW_PROJECT_ID (default 1, Mainline); false leaves it nil
   if opts.projectID ~= false then env.WOW_PROJECT_ID = opts.projectID or 1 end
   env.C_ChatInfo = {
      RegisterAddonMessagePrefix = function() return 0 end,
      InChatMessagingLockdown = function() return false end,
      SendAddonMessage = function(prefix, text, channel, target)
         assert(#text <= 255, "message too long: " .. #text)
         assert(not text:find("|", 1, true), "pipe in message")
         -- H.sendResult: a result code to return instead of sending, or "error" to raise an error
         if H.sendResult == "error" then error("send failed") elseif H.sendResult then return H.sendResult end
         H.sent = H.sent + 1
         H.bus[#H.bus + 1] = { from = name, prefix = prefix, text = text, channel = channel, target = target }
         return 0
      end,
   }
   env.Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3, ChannelThrottle = 8 } }
   -- opts.interacting: the Auction House is already open when AuctioniteData loads
   if opts.interacting then
      env.Enum.PlayerInteractionType = { Auctioneer = 21 }
      env.C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function() return true end }
   end
   env.AuctioniteDB, env.AuctioniteCFG, env.AuctioniteSyncDB = opts.db, opts.cfg, opts.syncDB
   env.Settings = opts.settings

   env.LoadFiles("Auctionite")
   env.FireEvent("ADDON_LOADED", "Auctionite")
   env.StartAddOns()
   if not opts.noLogin then env.FireEvent("PLAYER_LOGIN") end
   env.Name = name
   H.peers[name] = env
   return env
end

function H.TocField(addon, field)
   local f = io.open(root .. addon .. "/" .. addon .. ".toc")
   if not f then return nil end
   local text = f:read("*a")
   f:close()
   return text:match("\n## " .. field:gsub("%-", "%%-") .. ":%s*([^\r\n]*)")
end

function H.Deliver()
   local queue = H.bus; H.bus = {}
   for _, m in ipairs(queue) do
      for pname, env in pairs(H.peers) do
         local to = (m.channel == "GUILD") and pname ~= m.from or (m.channel == "WHISPER" and m.target == pname .. "-Realm")
         if to then env.FireEvent("CHAT_MSG_ADDON", m.prefix, m.text, m.channel, m.from .. "-Realm") end
      end
   end
end

function H.Step(dt)
   H.clock = H.clock + dt
   for _, env in pairs(H.peers) do
      local due = {}
      for i = #env.timers, 1, -1 do local t = env.timers[i]
         if t.cancelled then table.remove(env.timers, i)
         elseif t.at <= H.clock then due[#due + 1] = t; if t.every then t.at = t.at + t.every else table.remove(env.timers, i) end end end
      for _, t in ipairs(due) do t.fn() end
   end
   H.Deliver()
end

function H.Run(seconds) for _ = 1, seconds * 4 do H.Step(0.25) end end
