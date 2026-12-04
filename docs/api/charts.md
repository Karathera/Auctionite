# Auctionite API: AuctioniteCharts

Terms, conventions, the core and the component object are in [core.md](core.md). Blizzard APIs are in [blizzard-api.md](../blizzard-api.md).

## 1. Module AuctioniteCharts (`Auctionite.Module.Charts`)

Load-on-demand; no `X-Auctionite-LoadOn`, so it loads with the load policy or as a dependency of another module. `## Dependencies: Auctionite`. Files: `Chart.lua` (component) with its helper library `Braille.lua`, `Frames/Chart.xml`, `Fonts/`.

### 1.1 Component Chart (`Auctionite.Module.Charts.Chart`)

A braille chart widget that fills its parent container. Settings: `AuctioniteCFG.Charts.Chart.FontSize` (default `12`).

| Member | Description |
|---|---|
| `Chart:Create(parent, style?)` | Creates a chart named `Auctionite.Util.NextFrameName("Chart")` from `AuctioniteChartTemplate`, filling `parent`. |
| `Chart:Attach(frame)` | Applies `ChartMixin` (called by the template's `OnLoad`). |
| `Chart.ChartMixin`, `Chart.Braille`, `Chart.FontPath`, `Chart.Palette` | Mixin, braille library, bundled font path, default colours (`"RRGGBB"`). |

| Chart method | Description |
|---|---|
| `SetSeries(index, values, color?)` | Sets a series; lower indexes draw first. `values.n` allows `nil` gaps. `color`: `"RRGGBB"`, `"AARRGGBB"`, a `ColorMixin`, `{ r, g, b }` or `{ r =, g =, b = }`. |
| `SetData(values, color?)` | Replaces all series with one. |
| `RemoveSeries(index)`, `ClearSeries()` | Remove data. |
| `SetStyle(style)` | `Enums.ChartStyle`; asserts on invalid values. |
| `SetRange(min?, max?)`, `GetRange()` | Fix or read the value range (bar charts start at 0 unless a minimum is fixed). |
| `SetFontSize(size)` | Larger font, fewer cells. |
| `GetGridSize()` | `cols, rows, pixelWidth, pixelHeight`. |
| `Layout()`, `Draw()`, `MeasureCell()`, `ApplyFont()`, `Init()` | Internal; `Layout` runs on `OnSizeChanged` and `OnShow`. |

```lua
local Chart = Auctionite.Module.Charts.Chart
local chart = Chart:Create(container, Auctionite.Enums.ChartStyle.Line)
chart:SetSeries(1, { 10, 12, 9, 15 })
chart:SetSeries(2, { 11, 11, 11, 11 }, "FFCC33")
```

```xml
<Frame parentKey="Chart" inherits="AuctioniteChartTemplate"/>
```

**Braille library** (`Chart.Braille`, plain Lua): `Encode(mask)`, `Glyphs[0..255]`, `Blank`, `Full`, `NewCanvas(cols, rows)`. Canvas methods: `Resize`, `Clear`, `SetDot(x, y, color?)`, `Line`, `VLine`, `Render(colorize)`, `ScaleX(i, n)`, `ScaleY(value, min, max)`, `PlotLine`, `PlotPoints`, `PlotBars` (`(values, n, min, max, color)`). Fields `Cols`, `Rows`, `Width` (cols x 2), `Height` (rows x 4).

```lua
local Braille = Auctionite.Module.Charts.Chart.Braille
local canvas = Braille.NewCanvas(20, 5)
canvas:PlotLine({ 1, 3, 2, 5, 4 }, 5, 1, 5)
print(canvas:Render(false))
```
