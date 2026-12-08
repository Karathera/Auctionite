local nite = Auctionite
local Util = nite.Util
---@class Auctionite.Widgets
local W = nite.Widgets

---------------------------------------------------------------------------
-- Virtualized lists: shared scroll-list builder, ScrollTable, TreeGroup
---------------------------------------------------------------------------

-- WARN: initializer(row, elementData) runs every time a pooled row is reused, so per-row one-time
-- setup must be guarded (rows carry a `built` flag in both widgets below).
---@param parent Frame
---@param rowHeight number
---@param rowTemplate string
---@param initializer fun(row: Frame, data: any)
---@return Frame # holds ScrollBox, ScrollBar and SetData(array, retainScroll)
function W.CreateScrollList(parent, rowHeight, rowTemplate, initializer)
   local container = CreateFrame("Frame", W:NextName("List"), parent)

   local scrollBar = CreateFrame("EventFrame", W:NextName("ScrollBar"), container, "MinimalScrollBar")
   scrollBar:SetPoint("TOPRIGHT", container, "TOPRIGHT", -2, -2)
   scrollBar:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -2, 2)

   local scrollBox = CreateFrame("Frame", W:NextName("ScrollBox"), container, "WowScrollBoxList")
   scrollBox:SetPoint("TOPLEFT")
   scrollBox:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -14, 0)

   local view = CreateScrollBoxListLinearView()
   view:SetElementExtent(rowHeight)
   view:SetElementInitializer(rowTemplate, initializer)
   ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)

   container.ScrollBox, container.ScrollBar = scrollBox, scrollBar
   ---@param array any[]
   ---@param retainScroll boolean?
   function container:SetData(array, retainScroll)
      scrollBox:SetDataProvider(CreateDataProvider(Util.ShallowCopy(array)), retainScroll and true or false)
   end
   return container
end

W:Register("ScrollTable", function(parent, opts)
   local frame = CreateFrame("Frame", W:NextName("ScrollTable"), parent)
   frame:SetSize(opts.width or 400, opts.height or 300)
   W.Finish(frame, opts)

   local rowHeight = opts.rowHeight or 22
   local headerHeight = opts.showHeader == false and 0 or (opts.headerHeight or 22)

   frame.columns, frame.layout, frame.headerButtons = {}, {}, {}
   frame.data, frame.displayData = {}, {}
   frame.sortId, frame.sortAscending = nil, true
   frame.selected, frame.rowTooltip = nil, nil

   frame.header = CreateFrame("Frame", W:NextName("TableHeader"), frame)
   frame.header:SetPoint("TOPLEFT")
   frame.header:SetPoint("TOPRIGHT")
   frame.header:SetHeight(math.max(headerHeight, 1))
   frame.header:SetShown(headerHeight > 0)

   frame.list = W.CreateScrollList(frame, rowHeight, "AuctioniteRowTemplate",
      function(row, data) frame:InitRow(row, data) end)
   frame.list:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT")
   frame.list:SetPoint("BOTTOMRIGHT")

   frame.emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
   frame.emptyText:SetPoint("CENTER", frame.list)
   frame.emptyText:SetText(opts.emptyText or "")

   ---@param column table
   ---@param row table
   ---@return any
   local function columnValue(column, row)
      if column.getter then return column.getter(row) end
      return row[column.key]
   end

   ---------------------------------------------------------------- columns
   ---@param id any
   ---@return table?
   function frame:GetColumn(id)
      for _, column in ipairs(self.columns) do
         if column.id == id then return column end
      end
   end

   -- WARN: width is read from the ScrollBox (rows stretch to it); before first layout it is 0, so the
   -- table width minus the scroll bar gutter is the fallback. OnSizeChanged re-runs this.
   function frame:Layout()
      local width = self.list.ScrollBox:GetWidth()
      if width <= 1 then width = self:GetWidth() - 14 end
      local fixed, flexTotal = 0, 0
      for _, column in ipairs(self.columns) do
         if column.width then fixed = fixed + column.width else flexTotal = flexTotal + (column.flex or 1) end
      end
      local remaining = math.max(0, width - fixed)
      local x = 0
      for index, column in ipairs(self.columns) do
         local columnWidth = column.width
            or math.max(column.minWidth or 30, remaining * (column.flex or 1) / math.max(flexTotal, 0.0001))
         self.layout[index] = { x = x, width = columnWidth }
         local button = self.headerButtons[index]
         button:ClearAllPoints()
         button:SetPoint("TOPLEFT", self.header, "TOPLEFT", x, 0)
         button:SetSize(columnWidth, math.max(headerHeight, 1))
         x = x + columnWidth
      end
      self.list.ScrollBox:ForEachFrame(function(row) self:LayoutRow(row) end)
   end

   ---@param columns table[]?
   function frame:SetColumns(columns)
      self.columns = columns or {}
      for _, button in ipairs(self.headerButtons) do button:Hide() end
      for index, column in ipairs(self.columns) do
         column.id = column.id or column.key or ("column" .. index)
         local button = self.headerButtons[index]
         if not button then
            button = CreateFrame("Button", W:NextName("ColumnHeader"), self.header, "AuctioniteColumnHeaderTemplate")
            button:SetScript("OnClick", function(b) self:OnHeaderClick(b.column) end)
            self.headerButtons[index] = button
         end
         button.column = column
         button.Label:SetText(column.title or "")
         button.Label:SetJustifyH(column.align or "LEFT")
         button:Show()
      end
      self:Layout()
      self:Refresh(true)
   end

   function frame:UpdateHeaders()
      for index, column in ipairs(self.columns) do
         local arrow = self.headerButtons[index].Arrow
         local active = self.sortId == column.id
         arrow:SetShown(active)
         if active then arrow:SetTexCoord(0, 1, self.sortAscending and 0 or 1, self.sortAscending and 1 or 0) end
      end
   end

   ---@param column table
   function frame:OnHeaderClick(column)
      if opts.sortable == false or column.sortable == false then return end
      if self.sortId == column.id then
         self.sortAscending = not self.sortAscending
      else
         self.sortId, self.sortAscending = column.id, not column.defaultDescending
      end
      self:Refresh(true)
      self:Emit("SortChanged", self.sortId, self.sortAscending)
   end

   ---@param id any a column id
   ---@param ascending boolean? true when nil
   function frame:SetSort(id, ascending)
      self.sortId, self.sortAscending = id, ascending ~= false
      self:Refresh(true)
   end

   ---------------------------------------------------------------- data
   -- WARN: sorting is stable (ties keep input order) and nil values always sort last.
   function frame:ApplySort()
      local column = self.sortId and self:GetColumn(self.sortId)
      if not column or opts.manualSort then
         self.displayData = self.data
         return
      end
      local ascending, decorated = self.sortAscending, {}
      for index, row in ipairs(self.data) do
         local value
         if column.sortValue then value = column.sortValue(row) else value = columnValue(column, row) end
         if type(value) == "boolean" then value = value and 1 or 0 end
         decorated[index] = { row = row, value = value, index = index }
      end
      table.sort(decorated, function(a, b)
         local av, bv = a.value, b.value
         if av == bv then return a.index < b.index end
         if av == nil then return false end
         if bv == nil then return true end
         if type(av) ~= type(bv) then av, bv = tostring(av), tostring(bv) end
         if type(av) == "string" then
            av, bv = av:lower(), bv:lower()
            if av == bv then return a.index < b.index end
         end
         if ascending then return av < bv end
         return av > bv
      end)
      self.displayData = {}
      for index, entry in ipairs(decorated) do self.displayData[index] = entry.row end
   end

   ---@param rows table[]?
   ---@param retainScroll boolean?
   function frame:SetData(rows, retainScroll)
      self.data = rows or {}
      if self.selected and not tContains(self.data, self.selected) then self.selected = nil end
      self:Refresh(retainScroll)
   end

   ---@return table[]
   function frame:GetData() return self.data end

   ---@param retainScroll boolean?
   function frame:Refresh(retainScroll)
      self:ApplySort()
      self.list:SetData(self.displayData, retainScroll)
      self.endNotified = false
      self.emptyText:SetShown(#self.displayData == 0)
      self:UpdateHeaders()
   end

   function frame:ScrollToTop() self.list.ScrollBox:ScrollToBegin() end
   ---@param row table
   function frame:ScrollToRow(row) self.list.ScrollBox:ScrollToElementData(row) end

   ---------------------------------------------------------------- selection and rows
   ---@return table? # the selected row
   function frame:GetSelected() return self.selected end

   ---@param row Frame
   function frame:UpdateRowSelection(row)
      row.SelectedTexture:SetShown(row.rowData ~= nil and row.rowData == self.selected)
   end

   ---@param row table?
   ---@param silent boolean? no SelectionChanged event
   function frame:SetSelected(row, silent)
      if self.selected == row then return end
      self.selected = row
      self.list.ScrollBox:ForEachFrame(function(rowFrame) self:UpdateRowSelection(rowFrame) end)
      if not silent then self:Emit("SelectionChanged", row) end
   end

   function frame:ClearSelection() self:SetSelected(nil) end
   ---@param fn fun(tooltip: GameTooltip, row: table)?
   function frame:SetRowTooltip(fn) self.rowTooltip = fn end

   ---@param row Frame
   function frame:LayoutRow(row)
      for index in ipairs(self.columns) do
         local cell, slot = row.cells[index], self.layout[index]
         if cell and slot then
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", row, "TOPLEFT", slot.x, 0)
            cell:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", slot.x, 0)
            cell:SetWidth(slot.width)
         end
      end
   end

   ---@param cell Frame
   ---@param column table
   ---@param row table
   local function fillCell(cell, column, row)
      local value = columnValue(column, row)
      local kind = column.type or "text"
      local iconSize = rowHeight - 4

      cell.Text:SetFontObject(column.font or "GameFontHighlight")
      cell.Text:SetJustifyH(column.align or (kind == "money" and "RIGHT" or "LEFT"))
      cell.Text:SetTextColor(1, 1, 1)
      cell.Text:ClearAllPoints()
      cell.Icon:ClearAllPoints()
      cell.Icon:SetSize(iconSize, iconSize)

      local hasIcon = kind == "icon" or kind == "item"
      cell.Icon:SetShown(hasIcon)
      if hasIcon then cell.Icon:SetPoint("LEFT", 2, 0) end
      if kind == "item" then
         cell.Text:SetPoint("LEFT", cell.Icon, "RIGHT", 4, 0)
      else
         cell.Text:SetPoint("LEFT", 4, 0)
      end
      cell.Text:SetPoint("RIGHT", -4, 0)

      if column.render then return column.render(cell, value, row) end

      if kind == "money" then
         cell.Text:SetText(value and Util.FormatMoney(value) or "")
      elseif kind == "icon" then
         cell.Icon:SetTexture(value)
         cell.Text:SetText("")
      elseif kind == "item" then
         cell.Icon:SetTexture(row[column.iconKey or "icon"])
         cell.Text:SetTextColor(Util.QualityColor(row[column.qualityKey or "quality"]))
         cell.Text:SetText(column.format and column.format(value, row) or tostring(value or ""))
      else
         local text = column.format and column.format(value, row) or value
         cell.Text:SetText(text == nil and "" or tostring(text))
      end
   end

   ---@param row Frame
   ---@param data table
   function frame:InitRow(row, data)
      if not row.built then
         row.built = true
         row.cells = {}
         row:SetScript("OnClick", function(r, mouseButton)
            if r.rowData == nil then return end
            if opts.selectable ~= false and mouseButton == "LeftButton" then self:SetSelected(r.rowData) end
            self:Emit("RowClick", r.rowData, mouseButton, r)
         end)
         row:SetScript("OnDoubleClick", function(r, mouseButton)
            if r.rowData ~= nil then self:Emit("RowDoubleClick", r.rowData, mouseButton, r) end
         end)
         row:SetScript("OnEnter", function(r)
            if r.rowData == nil then return end
            if self.rowTooltip then
               GameTooltip:SetOwner(r, "ANCHOR_RIGHT")
               nite.SafeCall(self.rowTooltip, GameTooltip, r.rowData)
               GameTooltip:Show()
            end
            self:Emit("RowEnter", r.rowData, r)
         end)
         row:SetScript("OnLeave", function(r)
            if self.rowTooltip and GameTooltip:GetOwner() == r then GameTooltip:Hide() end
            self:Emit("RowLeave", r.rowData, r)
         end)
      end

      row.rowData = data
      for index, column in ipairs(self.columns) do
         local cell = row.cells[index]
         if not cell then
            cell = CreateFrame("Frame", W:NextName("TableCell"), row, "AuctioniteTableCellTemplate")
            row.cells[index] = cell
         end
         cell:Show()
         fillCell(cell, column, data)
      end
      for index = #self.columns + 1, #row.cells do row.cells[index]:Hide() end

      self:LayoutRow(row)
      self:UpdateRowSelection(row)
   end

   frame.list.ScrollBox:HookScript("OnSizeChanged", function() frame:Layout() end)
   frame.list.ScrollBox:RegisterCallback(BaseScrollBoxEvents.OnScroll, function(owner, percentage)
      if not owner.endNotified and percentage >= 0.97 and owner.list.ScrollBox:HasScrollableExtent() then
         owner.endNotified = true
         owner:Emit("ScrolledToEnd")
      end
   end, frame)

   if opts.columns then frame:SetColumns(opts.columns) end
   if opts.data then frame:SetData(opts.data) end
   return frame
end)
