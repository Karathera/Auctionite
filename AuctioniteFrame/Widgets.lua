local addonName = ...
local nite = Auctionite
local Util = nite.Util

local Frame = nite:RegisterModule(addonName, { description = "Widget toolkit and the Auctionite window" })
---@class Auctionite.Widgets : Auctionite.Component
---@field registry table<string, fun(parent: Frame?, opts: table): Auctionite.Widget>
---@field order string[]
local W = Frame:NewComponent("Widgets", { description = "Widget toolkit (scroll tables, trees, inputs, ...)" })

W.registry = {}
W.order = {}

-- WARN: every widget frame is named (Blizzard templates with $parent-named children need it, and named
-- frames are easier to inspect); Util.NextFrameName keeps the names unique across modules.
---@param prefix string
---@return string
function W:NextName(prefix)
   return Util.NextFrameName(prefix)
end

---@param name string
---@param constructor fun(parent: Frame?, opts: table): Auctionite.Widget
function W:Register(name, constructor)
   self:Assert(type(name) == "string" and type(constructor) == "function", "Register expects (name, constructor)")
   if not self.registry[name] then table.insert(self.order, name) end
   self.registry[name] = constructor
end

---@param name string a registered widget
---@param parent Frame?
---@param opts table?
---@return Auctionite.Widget
function W:Create(name, parent, opts)
   local constructor = self.registry[name]
   self:Assert(constructor, "unknown widget '%s'", name)
   local widget = constructor(parent, opts or {})
   widget.widgetType = name
   return widget
end

---@return string[] # widget names in registration order
function W:List()
   return Util.ShallowCopy(self.order)
end

---------------------------------------------------------------------------
-- Shared behaviour (mixed into every widget frame)
---------------------------------------------------------------------------

---@class Auctionite.Widget : Frame
---@field widgetType string the registered name
---@field handlers table<string, function[]>?
W.Mixin = {}

---@param event string
---@param handler fun(widget: Auctionite.Widget, ...: any)
---@return Auctionite.Widget # self
function W.Mixin:On(event, handler)
   self.handlers = self.handlers or {}
   self.handlers[event] = self.handlers[event] or {}
   table.insert(self.handlers[event], handler)
   return self
end

---@param event string
---@param ... any
function W.Mixin:Emit(event, ...)
   local list = self.handlers and self.handlers[event]
   if not list then return end
   for _, handler in ipairs(list) do nite.SafeCall(handler, self, ...) end
end

---@param frame Auctionite.Widget
local function showHoverTooltip(frame)
   local title, text = frame.tipTitle, frame.tipText
   if type(title) == "function" then title, text = title(frame) end
   if not (title or text) then return end
   GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
   if title then GameTooltip:AddLine(title, 1, 1, 1) end
   if text then GameTooltip:AddLine(text, 1, 0.82, 0, true) end
   GameTooltip:Show()
end

---@param title string|function|nil the title, or a function(frame) returning title and text
---@param text string? with text nil and a string title, the title is the text
function W.Mixin:SetHoverTooltip(title, text)
   if text == nil and type(title) == "string" then title, text = nil, title end
   self.tipTitle, self.tipText = title, text
   if not self.tipHooked then
      self.tipHooked = true
      self:HookScript("OnEnter", showHoverTooltip)
      self:HookScript("OnLeave", function(frame)
         if GameTooltip:GetOwner() == frame then GameTooltip:Hide() end
      end)
   end
end

---@param enabled boolean
function W.Mixin:SetEnabledState(enabled)
   if self.SetEnabled then self:SetEnabled(enabled) else self:SetAlpha(enabled and 1 or 0.5) end
end

-- WARN: pass skipSize when the widget computes its own size (Label, MoneyDisplay).
---@param frame Frame
---@param opts table width, height, point, tooltip, on, on<Event> handlers
---@param skipSize boolean?
---@return Auctionite.Widget # frame
function W.Finish(frame, opts, skipSize)
   Mixin(frame, W.Mixin)
   ---@cast frame Auctionite.Widget
   if not skipSize then
      if opts.width then frame:SetWidth(opts.width) end
      if opts.height then frame:SetHeight(opts.height) end
   end
   if opts.point then frame:SetPoint(unpack(opts.point)) end
   if opts.tooltip then
      if type(opts.tooltip) == "table" then
         frame:SetHoverTooltip(opts.tooltip[1], opts.tooltip[2])
      else
         frame:SetHoverTooltip(opts.tooltip)
      end
   end
   for event, handler in pairs(opts.on or {}) do frame:On(event, handler) end
   for key, handler in pairs(opts) do
      if type(handler) == "function" and type(key) == "string" and key:match("^on%u") then
         frame:On(key:sub(3), handler)
      end
   end
   return frame
end

---------------------------------------------------------------------------
-- Confirm popup
---------------------------------------------------------------------------

StaticPopupDialogs["AUCTIONITE_CONFIRM"] = {
   text = "%s",
   button1 = ACCEPT,
   button2 = CANCEL,
   OnAccept = function(_, data) if data and data.onAccept then nite.SafeCall(data.onAccept) end end,
   OnCancel = function(_, data) if data and data.onCancel then nite.SafeCall(data.onCancel) end end,
   timeout = 0,
   whileDead = 1,
   hideOnEscape = 1,
}

---@param text string
---@param onAccept function?
---@param onCancel function?
function W:Confirm(text, onAccept, onCancel)
   StaticPopup_Show("AUCTIONITE_CONFIRM", text, nil, { onAccept = onAccept, onCancel = onCancel })
end
