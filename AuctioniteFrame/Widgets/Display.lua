local nite = Auctionite
local Util = nite.Util
local W = nite.Module.Frame.Widgets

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

   ---@param value string?
   function frame:SetText(value)
      text:SetText(value or "")
      self:SetSize(opts.width or math.max(text:GetStringWidth(), 1), math.max(text:GetStringHeight(), 1))
   end
   ---@return string
   function frame:GetText() return text:GetText() end
   ---@param r number
   ---@param g number
   ---@param b number
   ---@param a number?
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

   ---@param value number?
   ---@param max number? a new maximum
   ---@param text string?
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

   ---@param copper number?
   function frame:SetCopper(copper)
      self.copper = copper or 0
      self.Text:SetText(Util.FormatMoney(self.copper))
      if not opts.width then self:SetWidth(math.max(self.Text:GetStringWidth(), 1)) end
   end
   ---@return number
   function frame:GetCopper() return self.copper end

   if opts.width then frame:SetWidth(opts.width) end
   frame:SetCopper(opts.copper or 0)
   return W.Finish(frame, { point = opts.point, tooltip = opts.tooltip, on = opts.on }, true)
end)
