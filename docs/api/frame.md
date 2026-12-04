# Auctionite API: AuctioniteFrame

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteFrame (`Auctionite.Module.Frame`)

Load-on-demand. `## Dependencies: Auctionite`; `## X-Auctionite-Commands: show, gallery`. Loaded by its dependants (AuctioniteAuctions), by the load policy, or by `/nite show` and `/nite gallery`. Files (one per component): `Frames/Templates.xml`, `Widgets.lua`, `Gallery.lua`, `Window.lua`.

| Component | Toggleable | Command |
|---|---|---|
| `Widgets` | no | - |
| `Gallery` | yes (on) | `/nite gallery` |
| `Window` | no | `/nite show` |

## 1.1 Component Widgets (`Auctionite.Module.Frame.Widgets`)

Widget toolkit. Defined in `AuctioniteFrame/Widgets.lua`; no dependencies; not toggleable. Structure (frames, textures, font strings) is declared in `AuctioniteFrame/Frames/Templates.xml`; the Lua only adds behaviour. None of these widgets are used by the three tab containers; they are building blocks for the tab UI.

### 1.1.1 Component functions and fields

#### `Widgets.registry` : `table<string, function>`

Constructor per widget name.

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.registry.Button ~= nil)
```

#### `Widgets.order` : `string[]`

Widget names in registration order.

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.order[1])
```

#### `Widgets.Mixin` : `table`

Methods mixed into every widget: `On`, `Emit`, `SetHoverTooltip`, `SetEnabledState` (see [6.2](#112-methods-every-widget-has)).

```lua
local W = Auctionite.Module.Frame.Widgets
print(W.Mixin.On ~= nil)
```

#### `Widgets:NextName(prefix)`

Returns a unique frame name `"Auctionite" .. prefix .. n` from `Auctionite.Util.NextFrameName` (one counter shared by all modules). Every widget frame, and every frame a widget creates internally (scroll box, scroll bar, table header, cells), is named with it.

> **WARN:** Rows of `ScrollTable` and `TreeGroup` are created by Blizzard's ScrollBox pool and are not named by Auctionite ([naming rule](../../DESIGN.md#51-the-global)).

| Parameter | Type | Description |
|---|---|---|
| `prefix` | `string` | Name part. |

**Returns:** `string`

```lua
local W = Auctionite.Module.Frame.Widgets
print(W:NextName("Thing"))
```

#### `Widgets:Register(name, constructor)`

Registers a widget constructor. Constructors receive `(parent, opts)` and must return a frame, ideally through `Widgets.Finish`.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string` | Widget name. |
| `constructor` | `fun(parent: Frame, opts: table): Frame` | Constructor. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Frame.Widgets
local Frame = Auctionite.Module.Frame
W:Register("Spacer", function(parent, opts)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(opts.width or 10, opts.height or 10)
    return W.Finish(frame, opts)
end)
```

#### `Widgets:Create(name, parent, opts)`

Creates a registered widget and sets `widget.widgetType = name`.

> **WARN:** Raises an error for unknown names.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string` | Widget name. |
| `parent` | `Frame` | Parent frame. |
| `opts` | `table?` | Widget options. |

**Returns:** `Frame`

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Hi", point = { "CENTER" } })
```

#### `Widgets:List()`

Names of all registered widgets.

**Returns:** `string[]`

```lua
local W = Auctionite.Module.Frame.Widgets
print(table.concat(W:List(), ", "))
```

#### `Widgets.Finish(frame, opts, skipSize)`

Applies the common options to a widget frame: mixes in `Widgets.Mixin`, sets `width` / `height` (unless `skipSize`), `point`, `tooltip`, and binds `opts.on` and `opts.onXxx` handlers.

> **WARN:** `opts.onThing` becomes the handler for event `"Thing"`; any function-valued option whose name matches `on` + uppercase letter is bound.

| Parameter | Type | Description |
|---|---|---|
| `frame` | `Frame` | Widget frame. |
| `opts` | `table` | Options table. |
| `skipSize` | `boolean?` | Do not apply `opts.width` / `opts.height` (for widgets that size themselves). |

**Returns:** `Frame`: `frame`.

```lua
local W = Auctionite.Module.Frame.Widgets
local Frame = Auctionite.Module.Frame
local frame = CreateFrame("Frame", nil, UIParent)
W.Finish(frame, { width = 100, height = 20, point = { "CENTER" }, onThing = function() end })
```

#### `Widgets.CreateScrollList(parent, rowHeight, rowTemplate, initializer)`

Builds a virtualized list: a container holding a `WowScrollBoxList` and a `MinimalScrollBar`. Used by `ScrollTable` and `TreeGroup`.

> **WARN:** The initializer runs for reused rows, so one-time setup must be guarded (both built-in widgets use a `built` flag on the row).

| Parameter | Type | Description |
|---|---|---|
| `parent` | `Frame` | Parent. |
| `rowHeight` | `number` | Fixed row height. |
| `rowTemplate` | `string` | XML template for rows (`AuctioniteRowTemplate` or `AuctioniteTreeRowTemplate`). |
| `initializer` | `fun(row: Button, elementData: any)` | Runs every time a pooled row is (re)used. |

**Returns:** `Frame`: container with `ScrollBox`, `ScrollBar` and `SetData(array, retainScroll)`.

```lua
local W = Auctionite.Module.Frame.Widgets
local list = W.CreateScrollList(UIParent, 20, "AuctioniteRowTemplate", function(row, data)
    if not row.built then
        row.built = true
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.text:SetPoint("LEFT", 4, 0)
    end
    row.text:SetText(data.name)
end)
list:SetSize(200, 300)
list:SetPoint("CENTER")
list:SetData({ { name = "one" }, { name = "two" } })
```

#### `Widgets:Confirm(text, onAccept, onCancel)`

Shows a confirm popup (`AUCTIONITE_CONFIRM`) with Accept and Cancel.

| Parameter | Type | Description |
|---|---|---|
| `text` | `string` | Message. |
| `onAccept` | `function?` | Run on Accept. |
| `onCancel` | `function?` | Run on Cancel. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Frame.Widgets
W:Confirm("Buy 20 for 5g?", function() print("bought") end, function() print("cancelled") end)
```

### 1.1.2 Methods every widget has

Mixed in by `Widgets.Finish`.

#### `widget:On(event, handler)`

Adds a handler for a widget event. Handlers are called as `handler(widget, ...)`.

| Parameter | Type | Description |
|---|---|---|
| `event` | `string` | Event name (see each widget). |
| `handler` | `fun(widget: Frame, ...)` | Handler. |

**Returns:** `Frame`: the widget, for chaining.

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Go", point = { "CENTER" } })
button:On("Click", function(self, mouseButton) print(mouseButton) end)
```

#### `widget:Emit(event, ...)`

Calls the widget's handlers for `event`. Widgets call it themselves; use it for custom events.

| Parameter | Type | Description |
|---|---|---|
| `event` | `string` | Event name. |
| `...` | `any` | Passed after the widget. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Frame.Widgets
local label = W:Create("Label", UIParent, { text = "x" })
label:On("Ping", function(self, n) print(n) end)
label:Emit("Ping", 1)
```

#### `widget:SetHoverTooltip(title, text)`

Shows a `GameTooltip` while the mouse is over the widget. `title` may be a function `fun(widget): title, text`; a single string argument is the body text.

| Parameter | Type | Description |
|---|---|---|
| `title` | `string\|function\|nil` | Title, body (when `text` is omitted) or provider function. |
| `text` | `string?` | Body text. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Hover", point = { "CENTER" } })
button:SetHoverTooltip("Title", "Body text")
```

#### `widget:SetEnabledState(enabled)`

Calls `SetEnabled` when the frame has it, otherwise dims the widget to alpha 0.5.

| Parameter | Type | Description |
|---|---|---|
| `enabled` | `boolean` | New state. |

**Returns:** `nil`

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Off", point = { "CENTER" } })
button:SetEnabledState(false)
```

### 1.1.3 Common options

Every widget accepts these (some widgets size themselves and ignore `width` / `height`; noted per widget).

| Option | Type | Description |
|---|---|---|
| `width`, `height` | `number?` | Frame size. |
| `point` | `table?` | Arguments for `SetPoint`, for example `{ "TOPLEFT", parent, "TOPLEFT", 10, -10 }`. |
| `tooltip` | `string|table?` | `"text"` or `{ "title", "text" }` for `SetHoverTooltip`. |
| `on` | `table<string, function>?` | Event handlers by event name. |
| `onXxx` | `function?` | Shorthand for `on = { Xxx = fn }` (`onClick`, `onChanged`, ...). |

### 1.1.4 Widgets

All examples create the widget on `UIParent`; in practice the parent is a tab container. The example for each widget calls every method and binds every event the widget has.

#### `Panel`

Container with an optional title. `style = "inset"` wraps Blizzard's `InsetFrameTemplate`; `"flat"` is a translucent black background.

| Option | Type | Default | Description |
|---|---|---|---|
| `style` | `"inset"\|"flat"` | `"inset"` | Visual style. |
| `title` | `string?` | - | Shows `panel.Title` and moves `panel.Content` down. |
| `width` | `number` | 200 |  |
| `height` | `number` | 100 |  |

| Method | Description |
|---|---|
| `panel.Title` | `FontString`, hidden until `title` is set |
| `panel.Content` | `Frame` inset 6px inside the panel; the parent for child widgets |

```lua
local W = Auctionite.Module.Frame.Widgets
local panel = W:Create("Panel", UIParent, { title = "Filters", width = 220, height = 120, point = { "CENTER" } })
W:Create("Label", panel.Content, { text = "inside", point = { "TOPLEFT" } })
```

#### `Label`

Text label that sizes itself to its text (or wraps at `width`).

> **WARN:** `height` is ignored because the label sizes itself.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string?` | - | Initial text. |
| `font` | `string?` | `GameFontHighlight` | Font object name. |
| `justify` | `"LEFT"\|"CENTER"\|"RIGHT"` | `"LEFT"` | Horizontal justification. |
| `color` | `number[]?` | - | `{ r, g, b, a? }`. |
| `width` | `number?` | - | Fixes the width and enables wrapping. |

| Method | Description |
|---|---|
| `SetText(text)` | Sets the text and resizes the frame. |
| `GetText()` | Returns the text. |
| `SetTextColor(r, g, b, a?)` | Sets the color. |

```lua
local W = Auctionite.Module.Frame.Widgets
local label = W:Create("Label", UIParent, { text = "Hello", point = { "CENTER" } })
label:SetText("Hello world")
label:SetTextColor(1, 0.82, 0)
print(label:GetText())
```

#### `Divider`

Thin horizontal line.

| Option | Type | Default | Description |
|---|---|---|---|
| `thickness` | `number` | 1 | Height in pixels. |
| `width` | `number` | 100 |  |

```lua
local W = Auctionite.Module.Frame.Widgets
W:Create("Divider", UIParent, { width = 200, thickness = 2, point = { "CENTER" } })
```

#### `StatusBar`

Progress bar with centered text.

| Option | Type | Default | Description |
|---|---|---|---|
| `min` | `number` | 0 |  |
| `max` | `number` | 1 |  |
| `value` | `number` | 0 |  |
| `color` | `number[]` | `{ 0.2, 0.6, 1 }` | `{ r, g, b }`. |
| `width` | `number` | 200 |  |
| `height` | `number` | 16 |  |

| Method | Description |
|---|---|
| `SetProgress(value, max?, text?)` | Sets value, optionally a new max and the centered text. |

```lua
local W = Auctionite.Module.Frame.Widgets
local bar = W:Create("StatusBar", UIParent, { point = { "CENTER" } })
bar:SetProgress(0.6, 1, "60%")
```

#### `MoneyDisplay`

Coin-icon money text.

| Option | Type | Default | Description |
|---|---|---|---|
| `copper` | `number` | 0 | Initial amount. |
| `font` | `string?` | `GameFontHighlight` |  |
| `justify` | `"LEFT"\|"CENTER"\|"RIGHT"` | `"LEFT"` |  |
| `width` | `number?` | fits text | Fixes the width. |
| `height` | `number` | 16 |  |

| Method | Description |
|---|---|
| `SetCopper(copper)` | Sets and renders the amount. |
| `GetCopper()` | Returns the amount. |

```lua
local W = Auctionite.Module.Frame.Widgets
local money = W:Create("MoneyDisplay", UIParent, { copper = 123456, point = { "CENTER" } })
money:SetCopper(987654321)
print(money:GetCopper())
```

#### `Button`

Blizzard panel button.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string` | `""` |  |
| `width` | `number` | 120 |  |
| `height` | `number` | 24 |  |

| Event | Arguments | Fired when |
|---|---|---|
| `Click` | `mouseButton: string` | left or right mouse button released |

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("Button", UIParent, { text = "Go", point = { "CENTER" } })
button:On("Click", function(self, mouseButton) print("clicked", mouseButton) end)
```

#### `CheckButton`

Check box with a label.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string` | `""` | Label text (`widget.Text`). |
| `checked` | `boolean` | `false` | Initial state. |

| Method | Description |
|---|---|
| `SetChecked(checked) / GetChecked()` | Blizzard `CheckButton` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `checked: boolean` | the user clicks it |

```lua
local W = Auctionite.Module.Frame.Widgets
local check = W:Create("CheckButton", UIParent, { text = "Only mine", point = { "CENTER" } })
check:On("Changed", function(self, checked) print(checked) end)
check:SetChecked(true)
print(check:GetChecked())
```

#### `ItemButton`

Blizzard `ItemButton` (native frame type) with an item tooltip on hover.

> **WARN:** `SetItem`, `Reset`, `SetItemButtonCount` and the other `ItemButtonMixin` methods are Blizzard's and keep their names; only `SetItemKey` is Auctionite's. Classic clients have no `SetItemButtonTexture` or `SetItemButtonQuality` method, so `SetItemKey` calls the globals of the same names (`SetItemButtonTexture(button, texture)`), which every client has. `SetItemKey` does nothing visible until the item data is cached.

| Option | Type | Default | Description |
|---|---|---|---|
| `size` | `number?` | 37 | Width and height. |

| Method | Description |
|---|---|
| `SetItemKey(itemKey, count?)` | Resets the button and shows the icon, quality border and count for an auction `ItemKey` (via `AH:GetItemKeyInfo`). Errors when `AuctioniteAuctions` is not loaded, because `Auctionite.Module.Auctions.AH` is resolved at call time. |
| `SetItem(itemIDOrLink)` | Blizzard `ItemButtonMixin`: shows an item by id or link. |
| `Reset()` | Blizzard `ItemButtonMixin`: clears the button. |

| Event | Arguments | Fired when |
|---|---|---|
| `Click` | `mouseButton: string` | clicked |

```lua
local W = Auctionite.Module.Frame.Widgets
local button = W:Create("ItemButton", UIParent, { point = { "CENTER" } })
button:SetItem(6948)
button:SetItemKey(Auctionite.Module.Auctions.AH:MakeItemKey(6948), 5)
button:On("Click", function(self, mouseButton) print(mouseButton) end)
button:Reset()
```

#### `EditBox`

Single-line input.

| Option | Type | Default | Description |
|---|---|---|---|
| `text` | `string?` | - | Initial text. |
| `numeric` | `boolean` | `false` | Digits only. |
| `maxLetters` | `number?` | - |  |
| `width` | `number` | 150 |  |
| `height` | `number` | 22 |  |

| Method | Description |
|---|---|
| `GetText() / SetText(text)` | Blizzard `EditBox` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `text: string, userInput: boolean` | text changes |
| `Enter` | `text: string` | Enter is pressed |

```lua
local W = Auctionite.Module.Frame.Widgets
local edit = W:Create("EditBox", UIParent, { text = "abc", point = { "CENTER" } })
edit:On("Changed", function(self, text, userInput) print(text, userInput) end)
edit:On("Enter", function(self, text) print("enter", text) end)
edit:SetText("xyz")
print(edit:GetText())
```

#### `SearchBox`

Search input with a clear button and placeholder; debounced.

> **WARN:** Auctionite uses `HookScript` on the box so the template's own scripts (clear button, placeholder) keep working; never replace its scripts with `SetScript`.

| Option | Type | Default | Description |
|---|---|---|---|
| `placeholder` | `string?` | `SEARCH` | Placeholder text (`widget.Instructions`). |
| `delay` | `number` | 0.35 | Seconds of typing pause before `Search` fires; `0` = Enter only. |
| `width` | `number` | 200 |  |
| `height` | `number` | 22 |  |

| Method | Description |
|---|---|
| `Search()` | Fires `Search` now with the current text. |
| `GetText() / SetText(text)` | Blizzard `EditBox` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Search` | `text: string` | Enter is pressed, typing pauses, or the box is cleared with the X button |

```lua
local W = Auctionite.Module.Frame.Widgets
local search = W:Create("SearchBox", UIParent, { placeholder = "Item name", point = { "CENTER" } })
search:On("Search", function(self, text) print("search", text) end)
search:SetText("linen")
search:Search()
```

#### `MoneyInput`

Gold, silver and copper boxes.

| Option | Type | Default | Description |
|---|---|---|---|
| `copper` | `number?` | - | Initial amount. |

| Method | Description |
|---|---|
| `SetCopper(copper)` | Sets the amount. |
| `GetCopper()` | Returns the total in copper. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `copper: number` | a value changes |

```lua
local W = Auctionite.Module.Frame.Widgets
local money = W:Create("MoneyInput", UIParent, { copper = 123456, point = { "CENTER" } })
money:On("Changed", function(self, copper) print(copper) end)
money:SetCopper(5000)
print(money:GetCopper())
```

#### `Dropdown`

Blizzard dropdown button with radio options.

| Option | Type | Default | Description |
|---|---|---|---|
| `options` | `(string\|{text: string, value: any})[]?` | `{}` | Plain strings use the string as text and value. |
| `value` | `any?` | - | Initial selection (no event). |
| `placeholder` | `string` | `""` | Text shown when nothing is selected. |
| `width` | `number` | 160 |  |

| Method | Description |
|---|---|
| `SetOptions(list)` | Replaces the options. |
| `SetValue(value, silent?)` | Selects a value; `silent` skips the event. |
| `GetValue()` | Current value. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `value: any, option: table?` | a value is selected (by the user or `SetValue`) |

```lua
local A = Auctionite
local W = Auctionite.Module.Frame.Widgets
local dropdown = W:Create("Dropdown", UIParent, {
    options = { { text = "Price", value = "price" }, "Name" },
    placeholder = "Sort by",
    point = { "CENTER" },
})
dropdown:On("Changed", function(self, value, option) print(value, option and option.text) end)
dropdown:SetOptions({ "A", "B" })
dropdown:SetValue("B")
print(dropdown:GetValue())
```

#### `Slider`

Horizontal slider with low/high labels and a value title.

| Option | Type | Default | Description |
|---|---|---|---|
| `min` | `number` | 0 |  |
| `max` | `number` | 100 |  |
| `step` | `number` | 1 |  |
| `value` | `number` | `min` |  |
| `text` | `string?` | - | Title prefix. |
| `format` | `fun(value: number): string` | 2-decimal rounding | Title value formatter. |
| `width` | `number` | 180 |  |

| Method | Description |
|---|---|
| `GetValue() / SetValue(value)` | Blizzard `Slider` methods. |

| Event | Arguments | Fired when |
|---|---|---|
| `Changed` | `value: number` | the value changes |

```lua
local W = Auctionite.Module.Frame.Widgets
local slider = W:Create("Slider", UIParent, { min = 1, max = 20, value = 5, text = "Qty", point = { "CENTER" } })
slider:On("Changed", function(self, value) print(value) end)
slider:SetValue(10)
print(slider:GetValue())
```

#### `Window`

Draggable top-level window, hidden until shown. Always named and added to `UISpecialFrames`, so Escape closes it.

| Option | Type | Default | Description |
|---|---|---|---|
| `name` | `string?` | `NextName("Window")` | Frame name. Auctionite's own windows use `AuctioniteWindow` and `AuctioniteGallery`. |
| `title` | `string?` | - | Title text. |
| `width` | `number` | 400 |  |
| `height` | `number` | 300 |  |
| `shown` | `boolean` | `false` | Show on creation. |

| Method | Description |
|---|---|
| `SetTitle(text)` | Sets the title. |
| `window.Content` | `Frame` inside the inset; the parent for child widgets |
| `window.TitleText / window.CloseButton` | Blizzard parent keys from `BasicFrameTemplate` |

```lua
local W = Auctionite.Module.Frame.Widgets
local window = W:Create("Window", UIParent, { title = "Hello", point = { "CENTER" } })
window:SetTitle("Hello again")
W:Create("Label", window.Content, { text = "content", point = { "TOPLEFT" } })
window:Show()
```

#### `TabGroup`

Row of Blizzard tabs; optionally shows and hides a content frame per tab.

| Option | Type | Default | Description |
|---|---|---|---|
| `tabs` | `{ key: string?, text: string, content: Frame? }[]?` | - | `key` defaults to `text`. |
| `selected` | `string?` | first tab | Initially selected key. |
| `width` | `number` | 300 |  |
| `height` | `number` | 32 |  |

| Method | Description |
|---|---|
| `SetTabs(tabs)` | Replaces the tabs. |
| `SelectTab(key, silent?)` | Selects a tab; `silent` skips the event. |
| `GetSelected()` | Selected key. |

| Event | Arguments | Fired when |
|---|---|---|
| `Selected` | `key: string` | a tab is selected by the user or `SelectTab` |

```lua
local A = Auctionite
local W = Auctionite.Module.Frame.Widgets
local Frame = Auctionite.Module.Frame
local pageA, pageB = CreateFrame("Frame", nil, UIParent), CreateFrame("Frame", nil, UIParent)
local tabs = W:Create("TabGroup", UIParent, {
    tabs = { { key = "a", text = "A", content = pageA }, { key = "b", text = "B", content = pageB } },
    point = { "CENTER" },
})
tabs:On("Selected", function(self, key) print(key) end)
tabs:SelectTab("b")
print(tabs:GetSelected())
tabs:SetTabs({ { text = "Only" } })
```

#### `ScrollFrame`

Blizzard scroll frame with a scroll child. For long lists of rows use `ScrollTable` or `TreeGroup` instead.

> **WARN:** The template creates its own scroll bar next to the frame; leave room for it.

| Option | Type | Default | Description |
|---|---|---|---|
| `width` | `number` | 300 |  |
| `height` | `number` | 200 |  |
| `contentHeight` | `number` | 1 | Initial scroll child height. |

| Method | Description |
|---|---|
| `scrollFrame.content` | `Frame` scroll child; its width follows the frame |
| `SetContentHeight(height)` | Sets the scroll child height. |

```lua
local W = Auctionite.Module.Frame.Widgets
local scroll = W:Create("ScrollFrame", UIParent, { width = 200, height = 150, point = { "CENTER" } })
scroll:SetContentHeight(600)
W:Create("Label", scroll.content, { text = "long content", point = { "TOPLEFT" } })
```

#### `Stack`

Vertical or horizontal layout container.

> **WARN:** `Layout()` must be called after a child's size changes.

| Option | Type | Default | Description |
|---|---|---|---|
| `direction` | `"vertical"\|"horizontal"` | `"vertical"` |  |
| `spacing` | `number` | 4 |  |
| `padding` | `number` | 0 |  |
| `width` | `number` | 200 |  |
| `height` | `number` | 200 |  |

| Method | Description |
|---|---|
| `Add(widget, itemOpts)` | Parents and lays out a child. `itemOpts`: `{ size: number?, grow: number?, stretch: boolean? }`; fixed `size` (default: the widget's current size) or `grow` weight for leftover space; `stretch` (default `true`) fills the cross axis. |
| `Clear()` | Hides and removes all children. |
| `Layout()` | Re-runs the layout (also runs on resize). |

```lua
local W = Auctionite.Module.Frame.Widgets
local stack = W:Create("Stack", UIParent, { direction = "vertical", spacing = 6, width = 200, height = 120, point = { "CENTER" } })
stack:Add(W:Create("Button", stack, { text = "Fixed" }), { size = 24 })
stack:Add(W:Create("Panel", stack, {}), { grow = 1 })
stack:Layout()
stack:Clear()
```

#### `ScrollTable`

Virtualized, sortable, column-based table.

> **WARN:** Sorting is stable and `nil` values always sort last. Rows are used as list elements by reference, so mutate and call `Refresh`. Column width comes from the scroll box; before the first layout it falls back to the table width minus the scroll-bar gutter.

| Option | Type | Default | Description |
|---|---|---|---|
| `columns` | `Column[]?` | - | See the column table below. |
| `data` | `table[]?` | - | Row tables. |
| `rowHeight` | `number` | 22 |  |
| `headerHeight` | `number` | 22 |  |
| `showHeader` | `boolean` | `true` |  |
| `selectable` | `boolean` | `true` | Left click selects a row. |
| `sortable` | `boolean` | `true` | Header clicks sort. |
| `manualSort` | `boolean` | `false` | Only emits `SortChanged`; the caller sorts the data. |
| `emptyText` | `string?` | - | Shown when there are no rows. |
| `width` | `number` | 400 |  |
| `height` | `number` | 300 |  |

| Method | Description |
|---|---|
| `SetColumns(columns)` | Sets the columns and re-renders. |
| `SetData(rows, retainScroll?)` | Sets the rows. |
| `GetData()` | Rows as given. |
| `Refresh(retainScroll?)` | Re-sorts and re-renders. |
| `SetSort(id, ascending?)` | Sorts by a column id. |
| `GetSelected()` | Selected row table. |
| `SetSelected(row, silent?)` | Selects a row. |
| `ClearSelection()` | Clears the selection. |
| `SetRowTooltip(fn)` | `fn(tooltip, row)` fills `GameTooltip` on hover. |
| `ScrollToTop()` | Scrolls to the first row. |
| `ScrollToRow(row)` | Scrolls a row into view. |
| `GetColumn(id)` | Column by id. |
| `Layout()` | Recomputes column widths (runs on resize). |

| Event | Arguments | Fired when |
|---|---|---|
| `RowClick` | `row: table, mouseButton: string, rowFrame: Button` | a row is clicked |
| `RowDoubleClick` | `row, mouseButton, rowFrame` | a row is double clicked |
| `RowEnter` | `row, rowFrame` | mouse enters a row |
| `RowLeave` | `row, rowFrame` | mouse leaves a row |
| `SelectionChanged` | `row: table?` | the selection changes |
| `SortChanged` | `columnId: string, ascending: boolean` | a header is clicked |
| `ScrolledToEnd` | `-` | scrolled to 97% or more (once per `Refresh`) |

```lua
local W = Auctionite.Module.Frame.Widgets
local grid = W:Create("ScrollTable", UIParent, {
    width = 420, height = 240, point = { "CENTER" }, emptyText = "No rows",
    columns = {
        { key = "name", title = "Item", type = "item", flex = 2 },
        { key = "qty", title = "Qty", width = 60, align = "RIGHT" },
        { key = "price", title = "Price", type = "money", width = 140 },
    },
    data = { { name = "Linen Cloth", icon = 132889, quality = 1, qty = 20, price = 1200 } },
})
grid:On("RowClick", function(self, row, mouseButton, rowFrame) print(row.name) end)
grid:On("RowDoubleClick", function(self, row) print("double", row.name) end)
grid:On("RowEnter", function(self, row) end)
grid:On("RowLeave", function(self, row) end)
grid:On("SelectionChanged", function(self, row) print(row and row.name) end)
grid:On("SortChanged", function(self, id, ascending) print(id, ascending) end)
grid:On("ScrolledToEnd", function(self) print("end") end)
grid:SetRowTooltip(function(tooltip, row) tooltip:AddLine(row.name) end)
grid:SetColumns(grid.columns)
grid:SetData({ { name = "Mageroyal", icon = 134400, quality = 1, qty = 5, price = 300 } }, true)
grid:SetSort("price", false)
grid:SetSelected(grid:GetData()[1])
print(grid:GetSelected().name, grid:GetColumn("price").title)
grid:ClearSelection()
grid:Refresh(true)
grid:Layout()
grid:ScrollToTop()
grid:ScrollToRow(grid:GetData()[1])
```

##### ScrollTable column fields

| Field | Type | Description |
|---|---|---|
| `key` | `string?` | Row field to show and sort by. |
| `getter` | `fun(row): any` | Alternative to `key`. |
| `id` | `string?` | Column id for `SetSort` / `SortChanged`; defaults to `key`, then `"columnN"`. |
| `title` | `string?` | Header text. |
| `width` | `number?` | Fixed pixel width. |
| `flex` | `number?` | Share of leftover width when `width` is absent (default 1). |
| `minWidth` | `number?` | Minimum width for flex columns (default 30). |
| `align` | `"LEFT"|"CENTER"|"RIGHT"` | Text alignment (default `"RIGHT"` for `money`, else `"LEFT"`). |
| `type` | `"text"|"money"|"icon"|"item"` | `money` formats copper; `icon` shows `row[key]` as a texture; `item` shows `row[iconKey]` and the name colored by `row[qualityKey]`. |
| `iconKey`, `qualityKey` | `string?` | Row fields for `item` columns (defaults `"icon"`, `"quality"`). |
| `format` | `fun(value, row): string` | Text formatter for `text` and `item` columns. |
| `render` | `fun(cell, value, row)` | Full control: `cell` is a frame with `Text` and `Icon`. Replaces the type logic. |
| `font` | `string?` | Font object for the cell text. |
| `sortable` | `boolean?` | `false` disables sorting this column. |
| `sortValue` | `fun(row): any` | Value used for sorting instead of the shown one. |
| `defaultDescending` | `boolean?` | First header click sorts descending. |

##### ScrollTable internal methods

Used by the widget itself; call them only when extending it.

| Method | Purpose |
|---|---|
| `ApplySort()` | Builds `displayData` from `data` according to `sortId` / `sortAscending` (no-op with `manualSort`). |
| `UpdateHeaders()` | Shows and flips the sort arrow on the sorted column header. |
| `OnHeaderClick(column)` | Header click handler: toggles or sets the sort and fires `SortChanged`. |
| `LayoutRow(row)` | Anchors a row's cells to the computed column slots. |
| `InitRow(row, data)` | List initializer: wires scripts once, fills cells, applies layout and selection. |
| `UpdateRowSelection(row)` | Shows or hides the selection highlight on a row. |

```lua
local grid = W:Create("ScrollTable", UIParent, { columns = { { key = "name", title = "Name" } }, data = { { name = "a" } } })
grid.sortId, grid.sortAscending = "name", false
grid:ApplySort()
grid:UpdateHeaders()
grid:OnHeaderClick(grid:GetColumn("name"))
grid.list.ScrollBox:ForEachFrame(function(row, data)
    grid:InitRow(row, data)
    grid:LayoutRow(row)
    grid:UpdateRowSelection(row)
end)
```

#### `TreeGroup`

Collapsible tree (virtualized).

> **WARN:** Only expanded branches are flattened into the list, but every node is indexed by `key`, so `Select` works on collapsed branches. A missing `key` falls back to `text`, then a path-based key.

| Option | Type | Default | Description |
|---|---|---|---|
| `nodes` | `TreeNode[]?` | - | Root nodes. |
| `rowHeight` | `number` | 20 |  |
| `indent` | `number` | 14 | Pixels per depth level. |
| `toggleOnClick` | `boolean` | `true` | Clicking a parent toggles it. |
| `width` | `number` | 200 |  |
| `height` | `number` | 300 |  |

| Method | Description |
|---|---|
| `SetNodes(nodes)` | Replaces the tree and indexes every node by key. |
| `GetNode(key)` | Node by key. |
| `GetSelected()` | Selected node. |
| `Select(key, silent?)` | Selects a node and expands its ancestors. |
| `Expand(key) / Collapse(key) / Toggle(key)` | Change one node. |
| `SetExpanded(key, expanded)` | Set one node. |
| `ExpandAll() / CollapseAll()` | Change every node. |
| `Refresh(retainScroll?)` | Re-flattens and renders. |

| Event | Arguments | Fired when |
|---|---|---|
| `Selected` | `node: TreeNode` | a node is selected |
| `Toggled` | `node: TreeNode` | a node is expanded or collapsed |

```lua
local W = Auctionite.Module.Frame.Widgets
local tree = W:Create("TreeGroup", UIParent, {
    width = 200, height = 220, point = { "CENTER" },
    nodes = { { key = "a", text = "Parent", children = { { key = "b", text = "Child" } } } },
})
tree:On("Selected", function(self, node) print(node.key) end)
tree:On("Toggled", function(self, node) print(node.key, node.expanded) end)
tree:SetNodes({ { key = "x", text = "X", children = { { key = "y", text = "Y" } } } })
tree:Select("y")
tree:Collapse("x"); tree:Expand("x"); tree:Toggle("x"); tree:SetExpanded("x", true)
tree:CollapseAll(); tree:ExpandAll()
print(tree:GetNode("x").text, tree:GetSelected().key)
tree:Refresh(true)
```

##### TreeGroup internal methods

| Method | Purpose |
|---|---|
| `Index(list, parentNode)` | Assigns missing keys and fills `nodesByKey` and `parents` recursively. |
| `Flatten(list, depth)` | Appends the visible (expanded) nodes to `flat` as `{ node, depth }`. |
| `UpdateRowSelection(row)` | Shows or hides the selection highlight on a row. |
| `InitRow(row, entry)` | List initializer: wires the click script once, positions toggle, icon and label. |

```lua
local tree = W:Create("TreeGroup", UIParent, { nodes = { { key = "a", text = "A", children = { { key = "b", text = "B" } } } } })
wipe(tree.nodesByKey); wipe(tree.parents)
tree:Index(tree.nodes)
wipe(tree.flat)
tree:Flatten(tree.nodes, 0)
tree.list.ScrollBox:ForEachFrame(function(row, entry)
    tree:InitRow(row, entry)
    tree:UpdateRowSelection(row)
end)
```

`TreeNode`: `{ key: string?, text: string?, icon: string|number?, data: any?, expanded: boolean?, children: TreeNode[]? }`. `AH:GetCategoryTree()` returns nodes of this shape.

## 1.2 Component Gallery (`Auctionite.Module.Frame.Gallery`)

Defined in `AuctioniteFrame/Gallery.lua`.

Depends on `Widgets` only; enabled by default. A standalone window showing every widget with sample data, useful to check that each widget works on the current client, and as copy-paste reference. Command (while enabled): `/nite gallery`.

> **WARN:** The category tree and the time-left column use `AH` only when `AuctioniteAuctions` is loaded; otherwise the tree shows a placeholder node and the column shows the raw number.

#### `Gallery.window` : `Frame?`

The gallery window (`AuctioniteGallery`) once built.

```lua
local Gallery = Auctionite.Module.Frame.Gallery
print(Gallery.window)
```

#### `Gallery.tree` : `Frame?`

The gallery's `TreeGroup` (refreshed on `Attached` so real categories appear once `AuctioniteAuctions` is loaded and attached).

```lua
local Gallery = Auctionite.Module.Frame.Gallery
print(Gallery.tree)
```

#### `Gallery:Build()`

Creates the gallery window (hidden).

**Returns:** `Frame`: the window.

```lua
local Gallery = Auctionite.Module.Frame.Gallery
local window = Gallery:Build()
window:Show()
```

#### `Gallery:Toggle()`

Builds the window on first use and hands it to the core with `OwnFrame`, then toggles it. Turning Gallery off hides the window; turning it on shows it again if it was open.

**Returns:** `nil`

```lua
local Gallery = Auctionite.Module.Frame.Gallery
Gallery:Toggle()
```

#### `Gallery:OnEnable()`

Lifecycle hook: when AuctioniteAuctions is installed (`Auctionite.Available.Auctions`), registers the `Attached` message that fills the tree with real categories. The core removes it on disable.

**Returns:** `nil`

## 1.3 Component Window (`Auctionite.Module.Frame.Window`)

Defined in `AuctioniteFrame/Window.lua`. Depends on `Widgets`. The Auctionite window: a `Widgets` `Window` named `AuctioniteWindow` (Escape closes it), created on first use; its position is saved in `AuctioniteCFG.Frame.Window` (`Point`, `X`, `Y`; defaults `"CENTER"`, `0`, `0`). Command: `/nite show`.

| Member | Description |
|---|---|
| `Window:Get()` | Creates (once) and returns the window frame. |
| `Window:Toggle()` | Shows or hides it. |
| `Window.frame` | The frame, once created. |

```lua
local Window = Auctionite.Module.Frame.Window
Window:Get().Content:SetAlpha(0.9)
Window:Toggle()
```
