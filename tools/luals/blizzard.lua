---@meta
-- Stand-ins for lua-language-server: the Blizzard types the annotations name, and the globals the code reads through
-- _G on older clients. Fields are open ([string] any), since no WoW API annotations are installed.

---@class Frame
---@field [string] any

---@class CheckButton : Frame

---@class GameTooltip : Frame

---@class ItemKey
---@field itemID number
---@field itemLevel number
---@field itemSuffix number
---@field battlePetSpeciesID number

---@class ItemKeyInfo
---@field [string] any

---@class ItemLocation
---@field [string] any

---@class AuctionHouseSortType
---@field sortOrder number
---@field reverseSort boolean

---@class BrowseResultInfo
---@field [string] any

---@class CommoditySearchResultInfo
---@field [string] any

---@class ItemSearchResultInfo
---@field [string] any

---@class AuctionInfo
---@field [string] any

---@class OwnedAuctionInfo
---@field [string] any

---@class BidInfo
---@field [string] any

---@type Frame?
AuctionHouseFrame = nil

---@type fun(...): any
GetAddOnMetadata = nil
---@type fun(...): any
GetNumAddOns = nil
---@type fun(...): any
GetAddOnInfo = nil
---@type fun(...): any
IsAddOnLoadOnDemand = nil
---@type fun(...): any
IsAddOnLoaded = nil
---@type fun(...): any
LoadAddOn = nil
---@type fun(...): any
GetAddOnEnableState = nil
---@type fun(...): any
GetAutoCompleteRealms = nil
---@type fun(...): any
GetItemQualityColor = nil
---@type fun(...): any
GetItemInfo = nil
---@type fun(...): any
GetItemInfoInstant = nil
---@type fun(...): any
IsIgnored = nil
---@type fun(...): any
SendAddonMessage = nil
---@type fun(...): any
RegisterAddonMessagePrefix = nil
---@type fun(...): any
InChatMessagingLockdown = nil
