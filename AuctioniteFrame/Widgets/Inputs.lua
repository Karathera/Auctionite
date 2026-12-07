local nite = Auctionite
local Util = nite.Util
local W = nite.Module.Frame.Widgets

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
   ---@param copper number?
   function frame:SetCopper(copper) MoneyInputFrame_SetCopper(self, copper or 0) end
   ---@return number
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

   ---@return any
   function frame:GetValue() return self.value end

   ---@param value any
   ---@param silent boolean? no Changed event
   function frame:SetValue(value, silent)
      self.value = value
      self:GenerateMenu()
      if silent then return end
      for _, option in ipairs(self.options) do
         if option.value == value then return self:Emit("Changed", value, option) end
      end
      self:Emit("Changed", value)
   end

   ---@param list any[]? { text, value } tables or plain values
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
   ---@param value number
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
