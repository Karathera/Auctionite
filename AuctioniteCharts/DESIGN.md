# AuctioniteCharts — Design

AuctioniteCharts is an **Auctionite Module** that provides a charting widget
drawn with Unicode braille characters. The widget fills its parent XML
container and sizes its braille grid from the container's width and height.

See `Auctionite/DESIGN.md` for the core architecture and module system.

## Files

| File | Purpose |
|---|---|
| `AuctioniteCharts.toc` | `## Dependencies: Auctionite`, `## LoadOnDemand: 1`, load order. |
| `Braille.lua` | Pure-Lua braille canvas: UTF-8 encoding, dots, lines, plotting, rendering. Uses no WoW API, so it can be tested with plain Lua 5.1. |
| `Charts.lua` | Module registration, `Nite.Enum.ChartStyle`, the chart mixin and public API. |
| `Frames/Chart.xml` | Virtual frame template `AuctioniteChartTemplate`. |
| `Fonts/DejaVuSansBraille.ttf` | Bundled font containing only the braille block. |
| `Fonts/LICENSE-DejaVu.txt` | Font license. |

Load order: `Braille.lua` → `Charts.lua` → `Frames/Chart.xml`. The template is
only instantiated later, after all Lua has loaded.

Reference: [TOC format](https://warcraft.wiki.gg/wiki/TOC_format).

## Loading

The addon is load-on-demand, so it costs nothing until something needs it:

- an addon that lists `AuctioniteCharts` in its `## Dependencies` loads it
  automatically,
- the core loads it with the other modules according to `ModuleLoadPolicy`
  (by default when the Auction House opens),
- or `Auctionite:LoadModule("AuctioniteCharts")`, or `/nite load AuctioniteCharts`.

## Braille encoding

Unicode braille patterns (U+2800–U+28FF) are 2×4 grids of dots. The code point
is `U+2800 + mask`, where each dot is one bit:

```
col 0      col 1
1 = 0x01   4 = 0x08   row 0
2 = 0x02   5 = 0x10   row 1
3 = 0x04   6 = 0x20   row 2
7 = 0x40   8 = 0x80   row 3
```

So a grid of `cols × rows` characters gives `(cols × 2) × (rows × 4)` pixels.

WoW strings are UTF-8 bytes and the client's Lua 5.1 has no `utf8` library, so
each character is encoded by hand as three bytes:

```lua
string.char(0xE2, 0xA0 + floor(mask / 64), 0x80 + mask % 64)
```

All 256 characters are precomputed in `Braille.Glyphs[0..255]`. Empty cells use
U+2800 (blank braille), not a space, so every column has the same width.

Plain Lua 5.1 has no bit library either (WoW has `bit`, plain Lua doesn't), so
`SetDot` tests and sets bits with arithmetic, which keeps `Braille.lua` portable.

## The font

**WoW's default fonts most likely don't include braille characters**, so they
would render as missing characters. The addon bundles `DejaVuSansBraille.ttf`:
DejaVu Sans cut down to U+2800–U+28FF plus space (about 23 KB). All 256 glyphs
have the same width (1500/2048 em), so columns line up even though the font isn't
monospace. DejaVu Sans Mono was not used because it has no braille glyphs.

The font is applied per FontString with `FontString:SetFont(path, size, "")`
instead of a named `<Font>` object, because a named font object would add a global.

The DejaVu license allows redistribution and modification; the license is in
`Fonts/LICENSE-DejaVu.txt`.

References:
[FontInstance:SetFont](https://warcraft.wiki.gg/wiki/API_FontInstance_SetFont),
[DejaVu fonts](https://dejavu-fonts.github.io/).

## Sizing from the parent container

`AuctioniteChartTemplate` uses `setAllPoints="true"`, so the chart is anchored to
all four corners of its parent and is always the parent's size.

`ChartMixin:Layout()` runs on `OnSizeChanged` and `OnShow`:

1. Measure one braille character with the hidden `Measure` FontString:
   - width = `GetUnboundedStringWidth()` of 10 characters ÷ 10,
   - line height = height of two lines − height of one line.
2. `cols = floor(width / charWidth)`, `rows = floor(height / lineHeight)`.
3. Resize the canvas if the grid changed, then redraw.

If measuring returns 0 (for example before the font has loaded), it falls back to
`size × 1500/2048` for width and `size` for line height. Measuring runs on every
layout, so a later resize corrects it. Leftover space is split evenly because the
text block is centered in the container.

References:
[XML user interface](https://warcraft.wiki.gg/wiki/XML_user_interface),
[FontString:GetUnboundedStringWidth](https://warcraft.wiki.gg/wiki/API_FontString_GetUnboundedStringWidth),
[FontString:GetStringHeight](https://warcraft.wiki.gg/wiki/API_FontString_GetStringHeight),
[OnSizeChanged](https://warcraft.wiki.gg/wiki/UIHANDLER_OnSizeChanged).

## Globals

None of its own. The template's `OnLoad` reaches the module through the core
global:

```xml
<OnLoad>Auctionite:GetModule("AuctioniteCharts"):Attach(self);</OnLoad>
```

`Attach` applies `ChartMixin` with Blizzard's `Mixin()` and initializes the frame.
This avoids the usual `mixin="GlobalMixinName"` XML attribute, which needs a
global table. The template name lives in the template registry, not `_G`.

Reference: [Mixin](https://warcraft.wiki.gg/wiki/API_Mixin).

## Enum

```lua
Nite.Enum.ChartStyle = {
    Line    = 0, -- connected line; nil values leave gaps
    Scatter = 1, -- one dot per value
    Bar     = 2, -- vertical bars from the baseline
}
```

Defined by this module on the core's `Nite.Enum` table when it loads.

## Usage

From XML, inside any container:

```xml
<Frame parentKey="PriceHistory">
    <Size x="300" y="120"/>
    <Frames>
        <Frame parentKey="Chart" inherits="AuctioniteChartTemplate"/>
    </Frames>
</Frame>
```

From Lua:

```lua
local Nite = Auctionite
local Charts = Nite:GetModule("AuctioniteCharts")
local chart = Charts:Create(container, Nite.Enum.ChartStyle.Line)

chart:SetSeries(1, prices)               -- palette color
chart:SetSeries(2, average, "FFCC33")    -- explicit color
```

### Chart API

| Method | Description |
|---|---|
| `SetSeries(index, values, color?)` | Set or replace a series. Lower indexes draw first. For nil gaps, set `values.n`. |
| `SetData(values, color?)` | Replace all series with one. |
| `RemoveSeries(index)`, `ClearSeries()` | Remove data. |
| `SetStyle(style)` | `Nite.Enum.ChartStyle`; asserts on invalid values. |
| `SetRange(min?, max?)` | Fix the value range; nil for a bound computes it from the data. |
| `GetRange()` | The range actually used, e.g. for axis labels. |
| `SetFontSize(size)` | Bigger font = fewer, larger braille cells. |
| `GetGridSize()` | `cols, rows, pixelWidth, pixelHeight`. |
| `Layout()`, `Draw()` | Re-measure and redraw; called automatically. |

Colors may be `"RRGGBB"`, `"AARRGGBB"`, a `ColorMixin`, or `{ r, g, b }` /
`{ r =, g =, b = }` with 0–1 components.

Module API: `Charts:Create(parent, style?)`, `Charts:Attach(frame)`,
`Charts.Palette`, `Charts.Braille` (the raw canvas, for custom drawing).

## Drawing

- **Scaling:** value `v` maps to pixel row
  `floor((max − v) / (max − min) × (height − 1) + 0.5)`, clamped to the canvas.
  Point `i` of `n` maps to column `floor((i − 1) × (width − 1) / (n − 1) + 0.5)`.
  If `min == max`, values sit on the middle row.
- **Line:** Bresenham lines between consecutive points; a nil value breaks the line.
- **Scatter:** one dot per value.
- **Bar:** every pixel column belongs to one value; bars grow from 0 if 0 is in
  range, else from the bottom. Bars 3 or more pixels wide get a 1-pixel gap. An
  unfixed range starts at 0 for bar charts.
- **Color:** a whole braille character has one color, since it's one glyph. When
  series overlap in a character, the dots combine and the last series drawn sets
  the color. Rendering wraps runs of the same color in `|cffRRGGBB … |r` escapes;
  blank characters don't break a run.

Reference: [UI escape sequences](https://warcraft.wiki.gg/wiki/UI_escape_sequences).

## Saved settings

`AuctioniteDB.Modules.AuctioniteCharts` via `Nite:GetModuleConfig`:

| Key | Default | Meaning |
|---|---|---|
| `FontSize` | `12` | Default font size for new charts. |

## Testing outside the game

`Braille.lua` only needs Lua 5.1. Load it with a namespace table:

```lua
local ns = {}
local Braille = loadfile("AuctioniteCharts/Braille.lua")("AuctioniteCharts", ns)
local canvas = Braille.NewCanvas(20, 5)
canvas:PlotLine({ 1, 3, 2, 5, 4 }, 5, 1, 5)
print(canvas:Render(false))
```

## Limitations

- Braille dots are not square on screen: the cell aspect ratio depends on the
  font, so slopes look slightly stretched.
- Rows may have a small gap between them, depending on the font's line height.
- A braille character can only have one color, so overlapping series share it.
- There are no axes or labels; use `GetRange()` to add your own.
