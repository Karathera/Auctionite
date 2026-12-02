local addonName = ...
local nite = Auctionite
local Util = nite.Util

local Frame = nite:RegisterModule(addonName, { description = "Widget toolkit, widget gallery and the Auctionite window" })
local W = Frame:NewComponent("Widgets", { description = "Widget toolkit (scroll tables, trees, inputs, ...)" })

W.registry = {}
W.order = {}

-- WARN: every widget frame is named (Blizzard templates with $parent-named children need it, and named
-- frames are easier to inspect); Util.NextFrameName keeps the names unique across modules.
function W:NextName(prefix)
    return Util.NextFrameName(prefix)
end

function W:Register(name, constructor)
    assert(type(name) == "string" and type(constructor) == "function", "Register(name, constructor)")
    if not self.registry[name] then table.insert(self.order, name) end
    self.registry[name] = constructor
end

function W:Create(name, parent, opts)
    local constructor = self.registry[name]
    if not constructor then error("Auctionite: unknown widget '" .. tostring(name) .. "'", 2) end
    local widget = constructor(parent, opts or {})
    widget.widgetType = name
    return widget
end

function W:List()
    return Util.ShallowCopy(self.order)
end

---------------------------------------------------------------------------
-- Shared behaviour (mixed into every widget frame)
---------------------------------------------------------------------------

W.Mixin = {}

function W.Mixin:On(event, handler)
    self.handlers = self.handlers or {}
    self.handlers[event] = self.handlers[event] or {}
    table.insert(self.handlers[event], handler)
    return self
end

function W.Mixin:Emit(event, ...)
    local list = self.handlers and self.handlers[event]
    if not list then return end
    for _, handler in ipairs(list) do nite.SafeCall(handler, self, ...) end
end

local function showHoverTooltip(frame)
    local title, text = frame.tipTitle, frame.tipText
    if type(title) == "function" then title, text = title(frame) end
    if not (title or text) then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    if title then GameTooltip:AddLine(title, 1, 1, 1) end
    if text then GameTooltip:AddLine(text, 1, 0.82, 0, true) end
    GameTooltip:Show()
end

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

function W.Mixin:SetEnabledState(enabled)
    if self.SetEnabled then self:SetEnabled(enabled) else self:SetAlpha(enabled and 1 or 0.5) end
end

-- WARN: pass skipSize when the widget computes its own size (Label, MoneyDisplay).
function W.Finish(frame, opts, skipSize)
    Mixin(frame, W.Mixin)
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
-- Containers and display
---------------------------------------------------------------------------

W:Register("Panel", function(parent, opts)
    local template = opts.style == "flat" and "AuctioniteFlatPanelTemplate" or "AuctionitePanelTemplate"
    local frame = CreateFrame("Frame", W:NextName("Panel"), parent, template)
    frame:SetSize(opts.width or 200, opts.height or 100)
    if opts.title then
        frame.Title:SetText(opts.title)
        frame.Title:Show()
        frame.Content:SetPoint("TOPLEFT", 6, -24)
    end
    return W.Finish(frame, opts)
end)

W:Register("Label", function(parent, opts)
    local frame = CreateFrame("Frame", W:NextName("Label"), parent, "AuctioniteLabelTemplate")
    local text = frame.Text
    if opts.font then text:SetFontObject(opts.font) end
    text:SetJustifyH(opts.justify or "LEFT")
    if opts.width then text:SetWidth(opts.width) end

    function frame:SetText(value)
        text:SetText(value or "")
        self:SetSize(opts.width or math.max(text:GetStringWidth(), 1), math.max(text:GetStringHeight(), 1))
    end
    function frame:GetText() return text:GetText() end
    function frame:SetTextColor(r, g, b, a) text:SetTextColor(r, g, b, a or 1) end

    if opts.color then frame:SetTextColor(unpack(opts.color)) end
    frame:SetText(opts.text)
    return W.Finish(frame, { point = opts.point, tooltip = opts.tooltip, on = opts.on }, true)
end)

W:Register("Divider", function(parent, opts)
    local frame = CreateFrame("Frame", W:NextName("Divider"), parent, "AuctioniteDividerTemplate")
    frame:SetSize(opts.width or 100, opts.thickness or 1)
    return W.Finish(frame, opts, true)
end)

W:Register("StatusBar", function(parent, opts)
    local frame = CreateFrame("StatusBar", W:NextName("StatusBar"), parent, "AuctioniteStatusBarTemplate")
    frame:SetMinMaxValues(opts.min or 0, opts.max or 1)
    frame:SetValue(opts.value or 0)
    local color = opts.color or { 0.2, 0.6, 1 }
    frame:SetStatusBarColor(color[1], color[2], color[3])

    function frame:SetProgress(value, max, text)
        if max then self:SetMinMaxValues(0, max) end
        self:SetValue(value or 0)
        self.Text:SetText(text or "")
    end
    return W.Finish(frame, opts)
end)

W:Register("MoneyDisplay", function(parent, opts)
    local frame = CreateFrame("Frame", W:NextName("MoneyDisplay"), parent, "AuctioniteMoneyDisplayTemplate")
    if opts.font then frame.Text:SetFontObject(opts.font) end
    frame.Text:SetJustifyH(opts.justify or "LEFT")
    frame:SetHeight(opts.height or 16)

    function frame:SetCopper(copper)
        self.copper = copper or 0
        self.Text:SetText(Util.FormatMoney(self.copper))
        if not opts.width then self:SetWidth(math.max(self.Text:GetStringWidth(), 1)) end
    end
    function frame:GetCopper() return self.copper end

    if opts.width then frame:SetWidth(opts.width) end
    frame:SetCopper(opts.copper or 0)
    return W.Finish(frame, { point = opts.point, tooltip = opts.tooltip, on = opts.on }, true)
end)

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

W:Register("Button", function(parent, opts)
    local frame = CreateFrame("Button", W:NextName("Button"), parent, "AuctioniteButtonTemplate")
    frame:SetSize(opts.width or 120, opts.height or 24)
    frame:SetText(opts.text or "")
    frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    W.Finish(frame, opts)
    frame:HookScript("OnClick", function(self, mouseButton) self:Emit("Click", mouseButton) end)
    return frame
end)

W:Register("CheckButton", function(parent, opts)
    local frame = CreateFrame("CheckButton", W:NextName("Check"), parent, "AuctioniteCheckButtonTemplate")
    frame.Text:SetText(opts.text or "")
    frame:SetChecked(opts.checked and true or false)
    W.Finish(frame, opts)
    frame:HookScript("OnClick", function(self) self:Emit("Changed", self:GetChecked() and true or false) end)
    return frame
end)

-- WARN: ItemButton is a native frame type; SetItem(itemIDOrLink), SetItemLocation, Reset,
-- WARN: SetItemButtonCount and SetItemButtonQuality come from Blizzard's ItemButtonMixin; do not redefine them.
W:Register("ItemButton", function(parent, opts)
    local frame = CreateFrame("ItemButton", W:NextName("ItemButton"), parent, "AuctioniteItemButtonTemplate")
    if opts.size then frame:SetSize(opts.size, opts.size) end

    -- WARN: the only widget method that needs the Auction House module. Auctionite.AH exists only after
    -- AuctioniteAuctions has loaded, so it is resolved at call time, never captured at file load.
    function frame:SetItemKey(itemKey, count)
        local AH = assert(nite.Module.Auctions and nite.Module.Auctions.AH, "Auctionite: SetItemKey needs AuctioniteAuctions (/nite load Auctions)")
        self:Reset()
        self.itemKey = itemKey
        local info = AH:GetItemKeyInfo(itemKey)
        if info then
            self:SetItemButtonTexture(info.iconFileID)
            self:SetItemButtonQuality(info.quality, info.isPet and info.battlePetLink or itemKey.itemID)
            self:SetItemButtonCount(count)
        end
    end

    W.Finish(frame, opts)
    frame:HookScript("OnClick", function(self, mouseButton) self:Emit("Click", mouseButton) end)
    frame:HookScript("OnEnter", function(self)
        local link = self:GetItemLink()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if link then
            GameTooltip:SetHyperlink(link)
        elseif self.itemKey then
            GameTooltip:SetItemByID(self.itemKey.itemID)
        else
            return GameTooltip:Hide()
        end
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function(self)
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)
    return frame
end)

---------------------------------------------------------------------------
-- Inputs
---------------------------------------------------------------------------

W:Register("EditBox", function(parent, opts)
    local frame = CreateFrame("EditBox", W:NextName("EditBox"), parent, "AuctioniteEditBoxTemplate")
    frame:SetSize(opts.width or 150, opts.height or 22)
    if opts.numeric then frame:SetNumeric(true) end
    if opts.maxLetters then frame:SetMaxLetters(opts.maxLetters) end
    if opts.text then frame:SetText(opts.text) end
    W.Finish(frame, opts)
    frame:HookScript("OnEnterPressed", function(self) self:Emit("Enter", self:GetText()) end)
    frame:HookScript("OnTextChanged", function(self, userInput)
        self:Emit("Changed", self:GetText(), userInput and true or false)
    end)
    return frame
end)

W:Register("SearchBox", function(parent, opts)
    local frame = CreateFrame("EditBox", W:NextName("SearchBox"), parent, "AuctioniteSearchBoxTemplate")
    frame:SetSize(opts.width or 200, opts.height or 22)
    if opts.placeholder then frame.Instructions:SetText(opts.placeholder) end
    W.Finish(frame, opts)

    local lastSearch = ""
    local function search()
        lastSearch = frame:GetText()
        frame:Emit("Search", lastSearch)
    end
    function frame:Search() search() end

    local delay = opts.delay == nil and 0.35 or opts.delay
    local debounced = delay > 0 and Util.Debounce(delay, search) or nil

    -- WARN: HookScript, never SetScript; the template's own handlers drive the clear button.
    frame:HookScript("OnTextChanged", function(self, userInput)
        if userInput then
            if debounced then debounced() end
        elseif self:GetText() == "" and lastSearch ~= "" then
            search()   -- cleared with the X button
        end
    end)
    frame:HookScript("OnEnterPressed", search)
    return frame
end)

W:Register("MoneyInput", function(parent, opts)
    local frame = CreateFrame("Frame", W:NextName("MoneyInput"), parent, "AuctioniteMoneyInputTemplate")
    function frame:SetCopper(copper) MoneyInputFrame_SetCopper(self, copper or 0) end
    function frame:GetCopper() return MoneyInputFrame_GetCopper(self) end
    W.Finish(frame, opts)
    MoneyInputFrame_SetOnValueChangedFunc(frame, function() frame:Emit("Changed", frame:GetCopper()) end)
    if opts.copper then frame:SetCopper(opts.copper) end
    return frame
end)

W:Register("Dropdown", function(parent, opts)
    local frame = CreateFrame("DropdownButton", W:NextName("Dropdown"), parent, "AuctioniteDropdownTemplate")
    frame:SetWidth(opts.width or 160)
    frame:SetDefaultText(opts.placeholder or "")
    frame.options = {}

    function frame:GetValue() return self.value end

    function frame:SetValue(value, silent)
        self.value = value
        self:GenerateMenu()
        if silent then return end
        for _, option in ipairs(self.options) do
            if option.value == value then return self:Emit("Changed", value, option) end
        end
        self:Emit("Changed", value)
    end

    function frame:SetOptions(list)
        self.options = {}
        for index, entry in ipairs(list or {}) do
            self.options[index] = type(entry) == "table" and entry or { text = tostring(entry), value = entry }
        end
        self:SetupMenu(function(_, root)
            for _, option in ipairs(self.options) do
                root:CreateRadio(option.text,
                    function() return self.value == option.value end,
                    function() self:SetValue(option.value) end,
                    option.value)
            end
        end)
    end

    W.Finish(frame, { point = opts.point, tooltip = opts.tooltip, on = opts.on, onChanged = opts.onChanged }, true)
    frame:SetOptions(opts.options)
    if opts.value ~= nil then frame:SetValue(opts.value, true) end
    return frame
end)

W:Register("Slider", function(parent, opts)
    local frame = CreateFrame("Slider", W:NextName("Slider"), parent, "AuctioniteSliderTemplate")
    local low, high = opts.min or 0, opts.max or 100
    frame:SetWidth(opts.width or 180)
    frame:SetMinMaxValues(low, high)
    frame:SetValueStep(opts.step or 1)
    frame:SetObeyStepOnDrag(true)
    frame.Low:SetText(low)
    frame.High:SetText(high)

    local format = opts.format or function(value) return tostring(math.floor(value * 100 + 0.5) / 100) end
    local function refreshTitle(value)
        frame.Text:SetText((opts.text and (opts.text .. ": ") or "") .. format(value))
    end

    W.Finish(frame, { point = opts.point, tooltip = opts.tooltip, on = opts.on, onChanged = opts.onChanged }, true)
    frame:SetScript("OnValueChanged", function(self, value)
        refreshTitle(value)
        self:Emit("Changed", value)
    end)
    frame:SetValue(opts.value or low)
    refreshTitle(frame:GetValue())
    return frame
end)

---------------------------------------------------------------------------
-- Window, tabs, scrolling content
---------------------------------------------------------------------------

W:Register("Window", function(parent, opts)
    local name = opts.name or W:NextName("Window")
    local frame = CreateFrame("Frame", name, parent or UIParent, "AuctioniteWindowTemplate")
    frame:SetSize(opts.width or 400, opts.height or 300)
    function frame:SetTitle(text) self.TitleText:SetText(text or "") end
    frame:SetTitle(opts.title)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    -- WARN: UISpecialFrames holds frame names; Escape hides every shown frame listed there.
    table.insert(UISpecialFrames, name)
    frame:SetShown(opts.shown == true)
    return W.Finish(frame, { point = opts.point, on = opts.on }, true)
end)

W:Register("TabGroup", function(parent, opts)
    local frame = CreateFrame("Frame", W:NextName("TabGroup"), parent)
    frame:SetSize(opts.width or 300, opts.height or 32)
    frame.tabButtons = {}
    frame.selectedKey = nil
    W.Finish(frame, opts, true)

    function frame:GetSelected() return self.selectedKey end

    function frame:SelectTab(key, silent)
        self.selectedKey = key
        for _, button in ipairs(self.tabButtons) do
            local selected = button.def.key == key
            if selected then PanelTemplates_SelectTab(button) else PanelTemplates_DeselectTab(button) end
            if button.def.content then button.def.content:SetShown(selected) end
        end
        if not silent then self:Emit("Selected", key) end
    end

    function frame:SetTabs(tabs)
        for _, button in ipairs(self.tabButtons) do button:Hide() end
        wipe(self.tabButtons)
        local previous
        for index, def in ipairs(tabs) do
            def.key = def.key or def.text
            local button = CreateFrame("Button", W:NextName("Tab"), self, "AuctioniteTabButtonTemplate")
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

---------------------------------------------------------------------------
-- Virtualized lists: shared scroll-list builder, ScrollTable, TreeGroup
---------------------------------------------------------------------------

-- WARN: initializer(row, elementData) runs every time a pooled row is reused, so per-row one-time
-- setup must be guarded (rows carry a `built` flag in both widgets below).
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

    local function columnValue(column, row)
        if column.getter then return column.getter(row) end
        return row[column.key]
    end

    ---------------------------------------------------------------- columns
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

    function frame:SetData(rows, retainScroll)
        self.data = rows or {}
        if self.selected and not tContains(self.data, self.selected) then self.selected = nil end
        self:Refresh(retainScroll)
    end

    function frame:GetData() return self.data end

    function frame:Refresh(retainScroll)
        self:ApplySort()
        self.list:SetData(self.displayData, retainScroll)
        self.endNotified = false
        self.emptyText:SetShown(#self.displayData == 0)
        self:UpdateHeaders()
    end

    function frame:ScrollToTop() self.list.ScrollBox:ScrollToBegin() end
    function frame:ScrollToRow(row) self.list.ScrollBox:ScrollToElementData(row) end

    ---------------------------------------------------------------- selection and rows
    function frame:GetSelected() return self.selected end

    function frame:UpdateRowSelection(row)
        row.SelectedTexture:SetShown(row.rowData ~= nil and row.rowData == self.selected)
    end

    function frame:SetSelected(row, silent)
        if self.selected == row then return end
        self.selected = row
        self.list.ScrollBox:ForEachFrame(function(rowFrame) self:UpdateRowSelection(rowFrame) end)
        if not silent then self:Emit("SelectionChanged", row) end
    end

    function frame:ClearSelection() self:SetSelected(nil) end
    function frame:SetRowTooltip(fn) self.rowTooltip = fn end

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

    local function hasChildren(node)
        return node.children ~= nil and #node.children > 0
    end

    -- WARN: only expanded branches are flattened into the list, but every node is indexed by key.
    function frame:Index(list, parentNode)
        for index, node in ipairs(list) do
            node.key = node.key or node.text or ((parentNode and parentNode.key or "root") .. "." .. index)
            self.nodesByKey[node.key] = node
            self.parents[node] = parentNode or false
            if hasChildren(node) then self:Index(node.children, node) end
        end
    end

    function frame:Flatten(list, depth)
        for _, node in ipairs(list) do
            table.insert(self.flat, { node = node, depth = depth })
            if hasChildren(node) and node.expanded then self:Flatten(node.children, depth + 1) end
        end
    end

    function frame:Refresh(retainScroll)
        wipe(self.flat)
        self:Flatten(self.nodes, 0)
        self.list:SetData(self.flat, retainScroll)
    end

    function frame:SetNodes(nodes)
        self.nodes = nodes or {}
        wipe(self.nodesByKey)
        wipe(self.parents)
        self:Index(self.nodes)
        self:Refresh(false)
    end

    function frame:GetNode(key) return self.nodesByKey[key] end
    function frame:GetSelected() return self.selectedKey and self.nodesByKey[self.selectedKey] end

    function frame:SetExpanded(key, expanded)
        local node = self.nodesByKey[key]
        if node and hasChildren(node) and (node.expanded and true or false) ~= expanded then
            node.expanded = expanded
            self:Refresh(true)
            self:Emit("Toggled", node)
        end
    end
    function frame:Expand(key) self:SetExpanded(key, true) end
    function frame:Collapse(key) self:SetExpanded(key, false) end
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

    function frame:UpdateRowSelection(row)
        row.SelectedTexture:SetShown(row.entry ~= nil and row.entry.node.key == self.selectedKey)
    end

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

function W:Confirm(text, onAccept, onCancel)
    StaticPopup_Show("AUCTIONITE_CONFIRM", text, nil, { onAccept = onAccept, onCancel = onCancel })
end

---------------------------------------------------------------------------
-- Gallery: a standalone window showing every widget (not used by the tab containers)
---------------------------------------------------------------------------

local Gallery = Frame:NewComponent("Gallery", {
    deps = { "Widgets" },
    toggleable = true,
    description = "/nite gallery opens a window that shows every widget",
})

local PLACEHOLDER_NODES = { { key = "none", text = "Open the Auction House once to load categories" } }

-- WARN: AH belongs to the AuctioniteAuctions module, which may not be loaded; resolve it at call time.
local function GetAH()
    return nite.Module.Auctions and nite.Module.Auctions.AH
end

local function categoryNodes()
    local AH = GetAH()
    return AH and AH:GetCategoryTree() or PLACEHOLDER_NODES
end

local function timeLeftText(band)
    local AH = GetAH()
    return AH and AH.TimeLeftText(band) or tostring(band)
end

function Gallery:Build()
    local window = W:Create("Window", UIParent, {
        name = "AuctioniteGallery", title = "Auctionite widget gallery", width = 860, height = 580,
        point = { "CENTER" },
    })
    local content = window.Content

    local search = W:Create("SearchBox", content, { width = 240, placeholder = "SearchBox", point = { "TOPLEFT", 4, -2 } })
    local dropdown = W:Create("Dropdown", content, {
        options = { { text = "Price", value = "price" }, { text = "Name", value = "name" }, "Level" },
        value = "price", placeholder = "Dropdown", point = { "LEFT", search, "RIGHT", 16, 0 },
    })
    local button = W:Create("Button", content, { text = "Button", width = 100, point = { "LEFT", dropdown, "RIGHT", 16, 0 } })

    local tree = W:Create("TreeGroup", content, { width = 210, nodes = categoryNodes() })
    tree:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -4, -10)
    tree:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 120)
    self.tree = tree

    local rows = {}
    for i = 1, 60 do
        rows[i] = {
            name = "Sample item " .. i, icon = 134400, quality = i % 6, quantity = (i * 7) % 200 + 1,
            price = i * 12345, timeLeft = i % 4,
        }
    end
    local grid = W:Create("ScrollTable", content, {
        emptyText = "No rows",
        columns = {
            { key = "name", title = "Item", type = "item", flex = 2 },
            { key = "quantity", title = "Qty", width = 60, align = "RIGHT" },
            { key = "price", title = "Price", type = "money", width = 150 },
            { key = "timeLeft", title = "Time", width = 90, format = timeLeftText },
        },
        data = rows,
    })
    grid:SetPoint("TOPLEFT", tree, "TOPRIGHT", 10, 0)
    grid:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 120)

    local check = W:Create("CheckButton", content, { text = "CheckButton", point = { "BOTTOMLEFT", 4, 84 } })
    local slider = W:Create("Slider", content, { min = 1, max = 20, value = 5, text = "Slider", width = 200,
        point = { "LEFT", check, "RIGHT", 130, 0 } })
    local money = W:Create("MoneyInput", content, { copper = 123456, point = { "LEFT", slider, "RIGHT", 40, 0 } })
    W:Create("EditBox", content, { width = 120, text = "EditBox", point = { "LEFT", money, "RIGHT", 24, 0 } })

    local itemButton = W:Create("ItemButton", content, { point = { "BOTTOMLEFT", 4, 34 } })
    itemButton:SetItem(6948)
    local moneyDisplay = W:Create("MoneyDisplay", content, { copper = 987654321, point = { "LEFT", itemButton, "RIGHT", 12, 0 } })
    local bar = W:Create("StatusBar", content, { width = 200, point = { "LEFT", moneyDisplay, "RIGHT", 24, 0 } })
    bar:SetProgress(0.6, 1, "60%")
    local label = W:Create("Label", content, { text = "Label", point = { "LEFT", bar, "RIGHT", 16, 0 } })

    W:Create("TabGroup", content, {
        tabs = { { key = "one", text = "TabGroup A" }, { key = "two", text = "TabGroup B" } },
        width = 300, point = { "BOTTOMLEFT", 4, 0 },
    })

    search:On("Search", function(_, text) label:SetText("Search: " .. text) end)
    tree:On("Selected", function(_, node) label:SetText("Category: " .. tostring(node.text)) end)
    grid:On("RowClick", function(_, row) label:SetText("Row: " .. row.name) end)
    button:On("Click", function() W:Confirm("Widgets:Confirm works.", function() label:SetText("Confirmed") end) end)
    check:On("Changed", function(_, checked) label:SetText("Checked: " .. tostring(checked)) end)
    money:On("Changed", function(_, copper) label:SetText("Money: " .. Util.FormatMoney(copper, true)) end)
    dropdown:On("Changed", function(_, value) label:SetText("Dropdown: " .. tostring(value)) end)

    return window
end

function Gallery:Toggle()
    self.window = self.window or self:Build()
    self.window:SetShown(not self.window:IsShown())
end

function Gallery:OnInitialize()
    nite:RegisterCallback("Attached", function()
        if self.tree and self.isEnabled then self.tree:SetNodes(categoryNodes()) end
    end)
end

function Gallery:OnDisable()
    if self.window then self.window:Hide() end
end

nite:RegisterCommand("gallery", function() Gallery:Toggle() end, "toggle the widget gallery", Gallery)

---------------------------------------------------------------------------
-- Window: the Auctionite window (/nite show)
---------------------------------------------------------------------------

local Window = Frame:NewComponent("Window", {
    deps = { "Widgets" },
    description = "/nite show toggles the Auctionite window",
    defaults = { Point = "CENTER", X = 0, Y = 0 },
})

function Window:Get()
    if self.frame then return self.frame end
    local frame = W:Create("Window", UIParent, { name = "AuctioniteWindow", title = "Auctionite", width = 600, height = 420 })
    local pos = self.config
    frame:ClearAllPoints()
    frame:SetPoint(pos.Point, UIParent, pos.Point, pos.X, pos.Y)
    frame:HookScript("OnDragStop", function(f)
        local point, _, _, x, y = f:GetPoint(1)
        pos.Point, pos.X, pos.Y = point, x, y
    end)
    self.frame = frame
    return frame
end

function Window:Toggle()
    local frame = self:Get()
    frame:SetShown(not frame:IsShown())
end

nite:RegisterCommand("show", function() Window:Toggle() end, "toggle the Auctionite window", Window)
