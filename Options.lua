local addonName, ns = ...

-- ============================================================================
-- Options: a Settings-panel page (modern Settings API, canvas layout).
-- Include Bags / Include Cash / vendor fallback + a floor-count summary.
-- ============================================================================

ns.Options = {}

local panel

local function CreateCheck(key, label, y, get, set)
	local name = "NetWorthOpt" .. key
	local cb = CreateFrame("CheckButton", name, panel, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", 16, y)
	_G[name .. "Text"]:SetText(label)
	cb:SetChecked(get())
	cb:SetScript("OnClick", function(self)
		set(self:GetChecked() and true or false)
		ns.Recalc()
	end)
	return cb
end

function ns.Options.Build()
	if panel then return end
	if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end

	panel = CreateFrame("Frame", "NetWorthOptionsPanel", UIParent)
	panel.name = "NetWorth"
	-- Settings canvas may invoke these; define them (empty is fine).
	panel.OnCommit  = function() end
	panel.OnDefault = function() end
	panel.OnRefresh = function() end

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("NetWorth")

	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("Net worth from the value of items you carry (prices via Auctionator).")

	CreateCheck("Bags", "Include bag items", -60,
		function() return ns.db.include.bags end,
		function(v) ns.db.include.bags = v end)

	CreateCheck("Cash", "Include cash on hand", -90,
		function() return ns.db.include.cash end,
		function(v) ns.db.include.cash = v end)

	CreateCheck("Vendor", "Use vendor price as a fallback (items with no auction data)", -120,
		function() return ns.db.vendorFallback end,
		function(v) ns.db.vendorFallback = v end)

	local floorsFS = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	floorsFS:SetPoint("TOPLEFT", 16, -165)
	panel.floorsFS = floorsFS

	local clear = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	clear:SetSize(150, 22)
	clear:SetPoint("TOPLEFT", 16, -190)
	clear:SetText("Clear all floors")
	clear:SetScript("OnClick", function()
		wipe(ns.db.floors)
		ns.Options.Refresh()
		ns.Recalc()
	end)

	local hint = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("TOPLEFT", 16, -222)
	hint:SetText("Tip: right-click an item row in the NetWorth window to set or clear its floor price.")

	ns.Options.Refresh()

	local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
	category.ID = panel.name
	Settings.RegisterAddOnCategory(category)
	ns.Options.category = category
end

function ns.Options.Refresh()
	if not (panel and panel.floorsFS) then return end
	local n = 0
	for _ in pairs(ns.db.floors) do n = n + 1 end
	panel.floorsFS:SetText(("Custom floor prices set: %d"):format(n))
end

function ns.Options.Open()
	if ns.Options.category and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(ns.Options.category:GetID())
	end
end
