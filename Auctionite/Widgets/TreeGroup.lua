local nite = Auctionite
local W = nite.Module.Frame.Widgets

W:Register("TreeGroup", function(parent, opts)
   local frame = CreateFrame("Frame", W:NextName("TreeGroup"), parent)
   frame:SetSize(opts.width or 200, opts.height or 300)
   W.Finish(frame, opts)

   local rowHeight = opts.rowHeight or 20
   local indent = opts.indent or 14
   frame.nodes, frame.flat, frame.nodesByKey, frame.parents = {}, {}, {}, {}
   frame.selectedKey = nil

   frame.list = W.CreateScrollList(frame, rowHeight, "AuctioniteTreeRowTemplate",
      function(row, entry) frame:InitRow(row, entry) end)
   frame.list:SetAllPoints()

   ---@param node table
   ---@return boolean
   local function hasChildren(node)
      return node.children ~= nil and #node.children > 0
   end

   -- WARN: only expanded branches are flattened into the list, but every node is indexed by key.
   ---@param list table[]
   ---@param parentNode table?
   function frame:Index(list, parentNode)
      for index, node in ipairs(list) do
         node.key = node.key or node.text or ((parentNode and parentNode.key or "root") .. "." .. index)
         self.nodesByKey[node.key] = node
         self.parents[node] = parentNode or false
         if hasChildren(node) then self:Index(node.children, node) end
      end
   end

   ---@param list table[]
   ---@param depth integer
   function frame:Flatten(list, depth)
      for _, node in ipairs(list) do
         table.insert(self.flat, { node = node, depth = depth })
         if hasChildren(node) and node.expanded then self:Flatten(node.children, depth + 1) end
      end
   end

   ---@param retainScroll boolean?
   function frame:Refresh(retainScroll)
      wipe(self.flat)
      self:Flatten(self.nodes, 0)
      self.list:SetData(self.flat, retainScroll)
   end

   ---@param nodes table[]?
   function frame:SetNodes(nodes)
      self.nodes = nodes or {}
      wipe(self.nodesByKey)
      wipe(self.parents)
      self:Index(self.nodes)
      self:Refresh(false)
   end

   ---@param key any
   ---@return table?
   function frame:GetNode(key) return self.nodesByKey[key] end
   ---@return table? # the selected node
   function frame:GetSelected() return self.selectedKey and self.nodesByKey[self.selectedKey] end

   ---@param key any
   ---@param expanded boolean
   function frame:SetExpanded(key, expanded)
      local node = self.nodesByKey[key]
      if node and hasChildren(node) and (node.expanded and true or false) ~= expanded then
         node.expanded = expanded
         self:Refresh(true)
         self:Emit("Toggled", node)
      end
   end
   ---@param key any
   function frame:Expand(key) self:SetExpanded(key, true) end
   ---@param key any
   function frame:Collapse(key) self:SetExpanded(key, false) end
   ---@param key any
   function frame:Toggle(key)
      local node = self.nodesByKey[key]
      if node then self:SetExpanded(key, not node.expanded) end
   end

   function frame:ExpandAll()
      for _, node in pairs(self.nodesByKey) do
         if hasChildren(node) then node.expanded = true end
      end
      self:Refresh(true)
   end

   function frame:CollapseAll()
      for _, node in pairs(self.nodesByKey) do node.expanded = false end
      self:Refresh(true)
   end

   ---@param row Frame
   function frame:UpdateRowSelection(row)
      row.SelectedTexture:SetShown(row.entry ~= nil and row.entry.node.key == self.selectedKey)
   end

   ---@param key any
   ---@param silent boolean? no Selected event
   function frame:Select(key, silent)
      local node = self.nodesByKey[key]
      if not node then return end
      local ancestor, changed = self.parents[node], false
      while ancestor do
         if not ancestor.expanded then
            ancestor.expanded, changed = true, true
         end
         ancestor = self.parents[ancestor]
      end
      self.selectedKey = key
      if changed then self:Refresh(true) end
      self.list.ScrollBox:ForEachFrame(function(row) self:UpdateRowSelection(row) end)
      if not silent then self:Emit("Selected", node) end
   end

   ---@param row Frame
   ---@param entry { node: table, depth: integer }
   function frame:InitRow(row, entry)
      if not row.built then
         row.built = true
         row.Label:SetPoint("RIGHT", -4, 0)
         row:SetScript("OnClick", function(r)
            local node = r.entry.node
            if hasChildren(node) and opts.toggleOnClick ~= false then
               node.expanded = not node.expanded
               self:Select(node.key, true)
               self:Refresh(true)
               self:Emit("Toggled", node)
               self:Emit("Selected", node)
            else
               self:Select(node.key)
            end
         end)
      end

      row.entry = entry
      local node = entry.node
      local x = 4 + entry.depth * indent

      row.ToggleTexture:ClearAllPoints()
      row.Icon:ClearAllPoints()
      row.Label:SetPoint("LEFT", row, "LEFT", x + 16, 0)

      row.ToggleTexture:SetShown(hasChildren(node))
      if hasChildren(node) then
         row.ToggleTexture:SetTexture(node.expanded and "Interface\\Buttons\\UI-MinusButton-Up"
            or "Interface\\Buttons\\UI-PlusButton-Up")
         row.ToggleTexture:SetPoint("LEFT", x, 0)
      end

      row.Icon:SetShown(node.icon ~= nil)
      if node.icon then
         row.Icon:SetSize(rowHeight - 4, rowHeight - 4)
         row.Icon:SetTexture(node.icon)
         row.Icon:SetPoint("LEFT", row, "LEFT", x + 16, 0)
         row.Label:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
      end
      row.Label:SetText(node.text or node.key or "")
      self:UpdateRowSelection(row)
   end

   if opts.nodes then frame:SetNodes(opts.nodes) end
   return frame
end)
