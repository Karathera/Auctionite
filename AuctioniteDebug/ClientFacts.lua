local _, ns = ...

-- What tests/harness.lua assumes about the client. The self-test checks each fact in game, and tests/test_debug.lua
-- runs the same self-test against the mock, so a fact the mock gets wrong fails there and one the client gets wrong
-- fails in game.
-- INFO: an entry's clients lists the GameClient keys it holds on (every client without it). module names the
-- Auctionite module that must be loaded to check it. A path starting with API. is read from Auctionite.API.

local MODERN = { "Mainline", "Forever", "Mists" }

---@class Auctionite.ClientFacts
---@field Globals table[] { path, type }: the value exists and has that type
---@field Values table[] { path, value }: the value equals it
---@field Calls table[] { path, args, returns }: the types of the call's returns; "a|b" allows either
---@field Templates table[] { name, frameType, keys }: a frame made from the template has these keys
---@field Events table[] { event }: RegisterEvent accepts it
ns.ClientFacts = {
   Globals = {
      { "C_AddOns.GetAddOnMetadata", "function" }, { "C_AddOns.GetNumAddOns", "function" },
      { "C_AddOns.GetAddOnInfo", "function" }, { "C_AddOns.IsAddOnLoaded", "function" },
      { "C_AddOns.IsAddOnLoadOnDemand", "function" }, { "C_AddOns.GetAddOnEnableState", "function" },
      { "C_AddOns.DoesAddOnExist", "function" }, { "C_AddOns.LoadAddOn", "function" },
      { "C_Timer.After", "function" }, { "C_Timer.NewTimer", "function" }, { "C_Timer.NewTicker", "function" },
      { "C_ChatInfo.RegisterAddonMessagePrefix", "function" }, { "C_ChatInfo.InChatMessagingLockdown", "function" },
      { "C_ChatInfo.SendAddonMessage", "function" }, { "C_FriendList.IsIgnored", "function" },
      { "C_PlayerInteractionManager.IsInteractingWithNpcOfType", "function" },
      { "CreateFrame", "function" }, { "hooksecurefunc", "function" }, { "wipe", "function" },
      { "strjoin", "function" }, { "tostringall", "function" }, { "geterrorhandler", "function" },
      { "Mixin", "function" }, { "CreateFromMixins", "function" }, { "CopyTable", "function" },
      { "StaticPopup_Show", "function" }, { "StaticPopup_Hide", "function" },
      { "GetTime", "function" }, { "date", "function" }, { "debugprofilestop", "function" },
      { "GetFramerate", "function" },
      { "GetServerTime", "function" }, { "GetNormalizedRealmName", "function" }, { "GetRealmName", "function" },
      { "GetCurrentRegionName", "function" }, { "UnitFactionGroup", "function" }, { "UnitName", "function" },
      { "InCombatLockdown", "function" }, { "IsInInstance", "function" }, { "IsInGuild", "function" },
      { "IsInRaid", "function" }, { "IsInGroup", "function" }, { "GetNumGroupMembers", "function" },
      { "API.GetItemInfo", "function" }, { "API.GetItemInfoInstant", "function" },
      { "API.GetAutoCompleteRealms", "function" },
      { "API.UpdateAddOnMemoryUsage", "function" }, { "API.GetAddOnMemoryUsage", "function" },
      { "bit.band", "function" }, { "bit.bxor", "function" }, { "bit.rshift", "function" },
      { "SlashCmdList", "table" }, { "StaticPopupDialogs", "table" }, { "UISpecialFrames", "table" },
      { "YES", "string" }, { "NO", "string" }, { "WOW_PROJECT_ID", "number" },
      { "C_AuctionHouse", "table", clients = MODERN },
   },
   Values = {
      { "Enum.SendAddonMessageResult.Success", 0 },
      { "Enum.SendAddonMessageResult.AddonMessageThrottle", 3 },
      { "Enum.SendAddonMessageResult.ChannelThrottle", 8 },
      { "Enum.PlayerInteractionType.Auctioneer", 21 },
   },
   Calls = {
      { "C_AddOns.GetAddOnInfo", { "AuctioniteDebug" }, { "string", "string", "string", "boolean" } },
      { "C_AddOns.GetAddOnMetadata", { "AuctioniteDebug", "Version" }, { "string" } },
      { "C_AddOns.GetNumAddOns", {}, { "number" } },
      { "C_AddOns.IsAddOnLoaded", { "AuctioniteDebug" }, { "boolean", "boolean" } },
      { "C_AddOns.IsAddOnLoadOnDemand", { "AuctioniteDebug" }, { "boolean" } },
      { "C_AddOns.DoesAddOnExist", { "AuctioniteDebug" }, { "boolean" } },
      { "C_FriendList.IsIgnored", { "Auctionite-NoSuchPlayer" }, { "boolean" } },
      { "C_ChatInfo.InChatMessagingLockdown", {}, { "boolean" } },
      { "C_PlayerInteractionManager.IsInteractingWithNpcOfType", { 21 }, { "boolean" } },
      { "API.GetItemInfoInstant", { 6948 }, { "number", "string", "string", "string", "number", "number", "number" } },
      { "API.GetAutoCompleteRealms", {}, { "table|nil" } },
      { "API.GetAddOnMemoryUsage", { "Auctionite" }, { "number" } },
      { "GetServerTime", {}, { "number" } },
      { "GetTime", {}, { "number" } },
      { "debugprofilestop", {}, { "number" } },
      { "GetFramerate", {}, { "number" } },
      { "GetNormalizedRealmName", {}, { "string" } },
      { "GetRealmName", {}, { "string" } },
      { "GetCurrentRegionName", {}, { "string" } },
      { "UnitFactionGroup", { "player" }, { "string", "string" } },
      { "UnitName", { "player" }, { "string" } },
      { "InCombatLockdown", {}, { "boolean" } },
      { "IsInInstance", {}, { "boolean" } },
      { "IsInGuild", {}, { "boolean" } },
      { "IsInRaid", {}, { "boolean" } },
      { "IsInGroup", {}, { "boolean" } },
      { "GetNumGroupMembers", {}, { "number" } },
   },
   Templates = {
      { "UICheckButtonTemplate", "CheckButton", { "Text" } },
      { "AuctioniteConfigPanelTemplate", "Frame", { "Title", "Version", "LogLevelLabel", "LoadPolicyLabel",
         "ShowLoginMessage", "ShowLoginMessage.Text", "LogLevelDropdown", "LoadPolicyDropdown", "ResetButton" } },
      { "AuctioniteWindowTemplate", "Frame", { "TitleText", "Content" }, module = "Frame" },
      { "AuctioniteAuctionFrameTemplate", "Frame", { "BuyTab", "SellTab", "AuctionsTab", "MergedTab",
         "BuyTab.DebugBackground", "SellTab.DebugBackground", "AuctionsTab.DebugBackground",
         "MergedTab.DebugBackground" }, module = "Auctions" },
   },
   Events = {
      { "ADDON_LOADED" }, { "PLAYER_LOGIN" }, { "PLAYER_LOGOUT" }, { "AUCTION_HOUSE_SHOW" },
      { "AUCTION_HOUSE_CLOSED" }, { "CHAT_MSG_ADDON" }, { "GROUP_ROSTER_UPDATE" }, { "IGNORELIST_UPDATE" },
      { "PLAYER_REGEN_ENABLED" },
      { "REPLICATE_ITEM_LIST_UPDATE", clients = MODERN },
   },
}
