# AuctioniteConfig — Design

AuctioniteConfig is a **load-on-demand Auctionite Module** that provides the
settings panel for the core addon. Keeping it separate means its UI code isn't
loaded until someone actually opens the settings.

See `Auctionite/DESIGN.md` for the core architecture, module system and
saved variables.

## Files

| File | Purpose |
|---|---|
| `AuctioniteConfig.toc` | `## Dependencies: Auctionite`, `## LoadOnDemand: 1`, load order. |
| `Frames/ConfigPanel.xml` | Virtual frame template `AuctioniteConfigPanelTemplate` (layout only). |
| `Config.lua` | Module registration, widget behaviour, binding to `Nite.Config`. |

Load order: `Frames/ConfigPanel.xml` → `Config.lua`. Here the XML must come
first, because `Config.lua` instantiates the template as soon as the module
initializes.

References:
[TOC format](https://warcraft.wiki.gg/wiki/TOC_format),
[LoadOnDemand addons (C_AddOns.LoadAddOn)](https://warcraft.wiki.gg/wiki/API_C_AddOns.LoadAddOn).

## When it loads

The addon never loads at login. The core (`Auctionite/Core.lua`) loads it with
`Nite:LoadConfig()` when:

1. the Blizzard **Settings window** is shown (`SettingsPanel` `OnShow` hook),
2. the **Auctionite main window** is shown,
3. the Auctionite Settings canvas itself is shown (fallback),
4. the player types `/nite` or `/nite config` (`Nite:OpenConfig()`).

`Nite:LoadAllModules()` (driven by `ModuleLoadPolicy`) deliberately skips this
addon, since it has its own triggers.

Because the **core** registers the "Auctionite" Settings category with an empty
canvas, the category is listed in the Settings window before this addon is
loaded. This addon only fills the canvas.

Since the load happens as the Settings window opens, if the Auctionite page is
the one shown at that moment, its controls may appear a frame late.

References:
[ScriptObject:HookScript](https://warcraft.wiki.gg/wiki/API_ScriptObject_HookScript),
[Settings API](https://warcraft.wiki.gg/wiki/Settings_API).

## Globals

None of its own. It reads the core through the `Auctionite` global
(`local Nite = Auctionite`) and its panel is an unnamed frame. The template
name `AuctioniteConfigPanelTemplate` lives in the template registry, not `_G`.

## Module lifecycle

```lua
local addonName = ...
local Nite = Auctionite
local ConfigModule = Nite:NewModule(addonName)
```

| Hook / method | When | What |
|---|---|---|
| `ConfigModule:OnInitialize()` | After this addon's `ADDON_LOADED` (during `LoadAddOn`) | `CreatePanel()`, then `Refresh()`. |
| `ConfigModule:Open()` | On request | Delegates to `Nite:OpenConfig()`. |
| `ConfigModule:Refresh()` | Panel `OnShow`, after reset | Syncs widgets with `Nite.Config`. |

`ADDON_LOADED` fires synchronously inside `LoadAddOn`, so the panel exists by
the time `Nite:OpenConfig()` calls `Settings.OpenToCategory`.

References:
[ADDON_LOADED](https://warcraft.wiki.gg/wiki/ADDON_LOADED),
[Settings.OpenToCategory](https://warcraft.wiki.gg/wiki/API_Settings.OpenToCategory).

## Panel

`CreatePanel()` does
`CreateFrame("Frame", nil, Nite.SettingsCanvas, "AuctioniteConfigPanelTemplate")`
and `SetAllPoints()` to fill the core's canvas.

Template children (`parentKey`):

| Key | Type / template | Bound to |
|---|---|---|
| `Title`, `Version` | FontString | "Auctionite", `Nite.Version` |
| `ShowLoginMessage` | CheckButton / `UICheckButtonTemplate` | `Config.ShowLoginMessage` (boolean) |
| `LogLevelLabel`, `LogLevelDropdown` | FontString, DropdownButton / `WowStyle1DropdownTemplate` | `Config.LogLevel` (`Enum.LogLevel`) |
| `LoadPolicyLabel`, `LoadPolicyDropdown` | FontString, DropdownButton / `WowStyle1DropdownTemplate` | `Config.ModuleLoadPolicy` (`Enum.ModuleLoadPolicy`) |
| `ResetButton` | Button / `UIPanelButtonTemplate` | `Nite:ResetConfig()` |

Layout uses `relativeKey="$parent.<Key>"` anchors, so the XML needs no
named frames.

References:
[XML user interface](https://warcraft.wiki.gg/wiki/XML_user_interface),
[CreateFrame](https://warcraft.wiki.gg/wiki/API_CreateFrame).

## Binding settings

Changes are applied immediately to `Nite.Config`, which **is**
`AuctioniteDB.Config`, so they are saved without an explicit commit step. After
each change the module fires the core message `CONFIG_CHANGED` with
`(key, value)` so other modules can react.

### Enum dropdowns

`SetupEnumDropdown(dropdown, enum, labels, configKey)` builds a radio menu from
any `Nite.Enum` table:

- values are sorted numerically so the menu order follows the enum,
- `labels` maps enum values to display text (falls back to the enum key),
- each entry uses `rootDescription:CreateRadio(text, isSelected, setSelected, value)`.

This uses the menu system introduced in **11.0** (`DropdownButton`,
`WowStyle1DropdownTemplate`, `SetupMenu`, `GenerateMenu`), which replaced
`UIDropDownMenu`. It is **retail only**; Classic clients would need
`UIDropDownMenu` instead.

References:
[Patch 11.0.0/API changes](https://warcraft.wiki.gg/wiki/Patch_11.0.0/API_changes).

## Client compatibility

| Requirement | Since |
|---|---|
| Settings API (`Settings.*`, `SettingsPanel`) | Retail 10.0 |
| Menu system (`DropdownButton`, `WowStyle1DropdownTemplate`) | Retail 11.0 |

`## Interface: 120000` — set to your client's build.
