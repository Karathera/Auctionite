local nite = Auctionite
local Util = nite.Util
local Debug = nite.Module.Debug

-- WARN: AuctioniteFrame may load after this module; Widgets is resolved in OnInitialize.
local W ---@type Auctionite.Widgets

---@class Auctionite.Gallery : Auctionite.Component
---@field window Auctionite.Widget?
---@field tree Auctionite.Widget? the category TreeGroup
local Gallery = Debug:NewComponent("Gallery", {
   deps = { "Frame.Widgets" },
   toggleable = true,
   enabledByDefault = false,
   description = "/nite gallery opens a window that shows every widget",
})

function Gallery:OnInitialize()
   W = nite.Module.Frame.Widgets
end

local PLACEHOLDER_NODES = { { key = "none", text = "Open the Auction House once to load categories" } }

-- WARN: AH belongs to the AuctioniteAuctions module, which may not be loaded; resolve it at call time.
---@return Auctionite.AH?
local function GetAH()
   return nite.Module.Auctions and nite.Module.Auctions.AH
end

---@return table[]
local function categoryNodes()
   local AH = GetAH()
   return AH and AH:GetCategoryTree() or PLACEHOLDER_NODES
end

---@param band integer
---@return string
local function timeLeftText(band)
   local AH = GetAH()
   return AH and AH.TimeLeftText(band) or tostring(band)
end

---@return Auctionite.Widget # the window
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
   self.window = self.window or self:OwnFrame(self:Build())
   self.window:SetShown(not self.window:IsShown())
end

-- WARN: Attached is declared by AuctioniteAuctions; when that module is not installed the message does not
-- exist and registering it would assert.
function Gallery:OnEnable()
   if not nite.Available.Auctions then return end
   self:RegisterMessage("Attached", function()
      if self.tree then self.tree:SetNodes(categoryNodes()) end
   end)
end

-- WARN: hidden here, before the core releases the window, so enabling again does not show it: /nite gallery
-- runs on the change to debug mode on and toggles it.
function Gallery:OnDisable()
   if self.window then self.window:Hide() end
end

nite:RegisterCommand("gallery", function() Gallery:Toggle() end, "toggle the widget gallery", Gallery)
