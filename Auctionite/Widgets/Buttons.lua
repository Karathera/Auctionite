local nite = Auctionite
---@class Auctionite.Widgets
local W = nite.Widgets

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

-- INFO: the toolkit holds no Auction House code; the module that owns the AH wrappers sets the resolver.
---Sets the lookup SetItemKey uses. It returns ItemKeyInfo (iconFileID, quality, isPet, battlePetLink), or nil
---until the client has the item data.
---@param resolver fun(itemKey: ItemKey): table?
function W:SetItemKeyResolver(resolver)
   nite:Assert(type(resolver) == "function", "Widgets", "SetItemKeyResolver expects a function")
   self.itemKeyResolver = resolver
end

-- WARN: ItemButton is a native frame type; SetItem(itemIDOrLink), SetItemLocation, Reset,
-- WARN: the globals SetItemButtonTexture, SetItemButtonQuality and SetItemButtonCount exist on every client
-- (on Retail they forward to ItemButtonMixin); classic clients have no mixin methods. Do not redefine them.
W:Register("ItemButton", function(parent, opts)
   local frame = CreateFrame("ItemButton", W:NextName("ItemButton"), parent, "AuctioniteItemButtonTemplate")
   if opts.size then frame:SetSize(opts.size, opts.size) end

   ---@param itemKey ItemKey
   ---@param count number?
   function frame:SetItemKey(itemKey, count)
      local resolve = nite:Assert(W.itemKeyResolver, "Widgets",
         "SetItemKey needs an item key resolver (Widgets:SetItemKeyResolver)")
      ---@cast resolve -nil
      self:Reset()
      self.itemKey = itemKey
      local info = resolve(itemKey)
      if info then
         SetItemButtonTexture(self, info.iconFileID)
         SetItemButtonQuality(self, info.quality, info.isPet and info.battlePetLink or itemKey.itemID)
         SetItemButtonCount(self, count)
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
