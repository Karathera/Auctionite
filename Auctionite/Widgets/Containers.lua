local nite = Auctionite
local W = nite.Module.Frame.Widgets

---------------------------------------------------------------------------
-- Window, tabs, scrolling content
---------------------------------------------------------------------------

W:Register("Window", function(parent, opts)
   local name = opts.name or W:NextName("Window")
   local frame = CreateFrame("Frame", name, parent or UIParent, "AuctioniteWindowTemplate")
   frame:SetSize(opts.width or 400, opts.height or 300)
   ---@param text string?
   function frame:SetTitle(text) self.TitleText:SetText(text or "") end
   frame:SetTitle(opts.title)
   -- WARN: WoW's layout cache saves named frames moved with StartMoving; components save positions themselves.
   frame:SetDontSavePosition(true)
   frame:RegisterForDrag("LeftButton")
   frame:SetScript("OnDragStart", frame.StartMoving)
   frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
   -- WARN: UISpecialFrames holds frame names; Escape hides every shown frame listed there.
   table.insert(UISpecialFrames, name)
   frame:SetShown(opts.shown == true)
   return W.Finish(frame, { point = opts.point, on = opts.on }, true)
end)

-- INFO: opts.side "top" uses Blizzard's top tab buttons; otherwise the bottom ones.
W:Register("TabGroup", function(parent, opts)
   local frame = CreateFrame("Frame", W:NextName("TabGroup"), parent)
   local template = opts.side == "top" and "AuctioniteTopTabButtonTemplate" or "AuctioniteTabButtonTemplate"
   frame:SetSize(opts.width or 300, opts.height or 32)
   frame.tabButtons = {}
   frame.selectedKey = nil
   W.Finish(frame, opts, true)

   ---@return any # the selected tab key
   function frame:GetSelected() return self.selectedKey end

   ---@param key any
   ---@param silent boolean? no Selected event
   function frame:SelectTab(key, silent)
      self.selectedKey = key
      for _, button in ipairs(self.tabButtons) do
         local selected = button.def.key == key
         if selected then PanelTemplates_SelectTab(button) else PanelTemplates_DeselectTab(button) end
         if button.def.content then button.def.content:SetShown(selected) end
      end
      if not silent then self:Emit("Selected", key) end
   end

   ---@param tabs { key: any?, text: string?, content: Frame? }[]
   function frame:SetTabs(tabs)
      for _, button in ipairs(self.tabButtons) do button:Hide() end
      wipe(self.tabButtons)
      local previous
      for index, def in ipairs(tabs) do
         def.key = def.key or def.text
         local button = CreateFrame("Button", W:NextName("Tab"), self, template)
         button.def = def
         button:SetID(index)
         button:SetText(def.text or tostring(def.key))
         PanelTemplates_TabResize(button, 20, nil, 70)
         if previous then
            button:SetPoint("LEFT", previous, "RIGHT", -16, 0)
         else
            button:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, 0)
         end
         button:SetScript("OnClick", function() self:SelectTab(def.key) end)
         self.tabButtons[index] = button
         previous = button
      end
      if tabs[1] then self:SelectTab(self.selectedKey or tabs[1].key, true) end
   end

   if opts.tabs then
      frame:SetTabs(opts.tabs)
      if opts.selected then frame:SelectTab(opts.selected, true) end
   end
   return frame
end)

-- WARN: the template creates its own scroll bar to the right of the frame; leave room for it.
W:Register("ScrollFrame", function(parent, opts)
   local frame = CreateFrame("ScrollFrame", W:NextName("ScrollFrame"), parent, "AuctioniteScrollFrameTemplate")
   frame:SetSize(opts.width or 300, opts.height or 200)
   local content = CreateFrame("Frame", W:NextName("ScrollContent"), frame)
   content:SetSize(opts.width or 300, opts.contentHeight or 1)
   frame:SetScrollChild(content)
   frame.content = content
   frame:HookScript("OnSizeChanged", function(_, width) content:SetWidth(width) end)
   ---@param height number
   function frame:SetContentHeight(height) content:SetHeight(height) end
   return W.Finish(frame, opts)
end)

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

W:Register("Stack", function(parent, opts)
   local frame = CreateFrame("Frame", W:NextName("Stack"), parent)
   frame:SetSize(opts.width or 200, opts.height or 200)
   frame.direction = opts.direction or "vertical"
   frame.spacing = opts.spacing or 4
   frame.padding = opts.padding or 0
   frame.items = {}

   ---@param widget Frame
   ---@param itemOpts { size: number?, grow: number?, stretch: boolean? }?
   ---@return Frame # widget
   function frame:Add(widget, itemOpts)
      itemOpts = itemOpts or {}
      widget:SetParent(self)
      table.insert(self.items, {
         widget = widget, size = itemOpts.size, grow = itemOpts.grow, stretch = itemOpts.stretch ~= false,
      })
      self:Layout()
      return widget
   end

   function frame:Clear()
      for _, item in ipairs(self.items) do item.widget:Hide() end
      wipe(self.items)
   end

   function frame:Layout()
      local count = #self.items
      if count == 0 then return end
      local horizontal = self.direction == "horizontal"
      local padding = self.padding
      local total = (horizontal and self:GetWidth() or self:GetHeight()) - padding * 2 - self.spacing * (count - 1)

      local fixed, growTotal = 0, 0
      for _, item in ipairs(self.items) do
         if item.grow then
            growTotal = growTotal + item.grow
         else
            item.resolved = item.size or (horizontal and item.widget:GetWidth() or item.widget:GetHeight())
            fixed = fixed + item.resolved
         end
      end
      local remaining = math.max(0, total - fixed)

      local offset = padding
      for _, item in ipairs(self.items) do
         local size = item.grow and (remaining * item.grow / growTotal) or item.resolved
         local widget = item.widget
         widget:ClearAllPoints()
         if horizontal then
            widget:SetPoint("TOPLEFT", self, "TOPLEFT", offset, -padding)
            if item.stretch then widget:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", offset, padding) end
            widget:SetWidth(size)
         else
            widget:SetPoint("TOPLEFT", self, "TOPLEFT", padding, -offset)
            if item.stretch then widget:SetPoint("TOPRIGHT", self, "TOPRIGHT", -padding, -offset) end
            widget:SetHeight(size)
         end
         offset = offset + size + self.spacing
      end
   end

   frame:SetScript("OnSizeChanged", function(self) self:Layout() end)
   return W.Finish(frame, { point = opts.point, on = opts.on }, true)
end)
