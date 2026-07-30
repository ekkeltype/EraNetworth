local addonName, ns = ...

-- ============================================================================
-- UI: the NetWorth window -- a FauxScrollFrame list of aggregated items
-- (Item / Qty / Value / Total) with a grand total, cash line, refresh button,
-- and a right-click-to-set-floor popup.
-- ============================================================================

ns.UI = {}

local LP         = 14          -- frame left/right padding
local SW         = 400         -- scroll frame width
local IW         = 378         -- inner row width (leaves room for scrollbar)
local NUM_ROWS   = 15
local ROW_HEIGHT = 18

-- column right-edge offsets (from row/header left)
local COL_QTY   = 190
local COL_VALUE = 282
local COL_TOTAL = 378

local frame, scroll, rows, totalFS, cashFS, noticeFS
local built = false            -- true only once Build() has created every widget
local data = {}                -- current row array (set by SetData)
local lastGrand, lastCash      -- totals as of the last SetData (for export)

-- ---- helpers ---------------------------------------------------------------

local function QualityColor(quality)
	local col = quality and ITEM_QUALITY_COLORS[quality]
	if col then return col.r, col.g, col.b end
	return 1, 1, 1
end

local function UpdateList()
	if not scroll then return end
	local offset = FauxScrollFrame_GetOffset(scroll)
	for i = 1, NUM_ROWS do
		local row = rows[i]
		local entry = data[i + offset]
		if entry then
			row.dataIndex = i + offset
			row.icon:SetTexture(entry.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
			row.icon:Show()
			row.name:SetText(entry.name)
			row.name:SetTextColor(QualityColor(entry.quality))
			row.qty:SetText(entry.qty)
			row.value:SetText(ns.FormatMoneyNoCopper(entry.unit))
			row.total:SetText(ns.FormatMoneyNoCopper(entry.total))
			row:Show()
		else
			row.dataIndex = nil
			row:Hide()
		end
	end
	FauxScrollFrame_Update(scroll, #data, NUM_ROWS, ROW_HEIGHT)
end

-- ---- floor-price popup -----------------------------------------------------

StaticPopupDialogs["NETWORTH_SET_FLOOR"] = {
	text = "Floor price for %s\n(e.g. 1g50s, 6s, 250c -- leave blank to clear):",
	button1 = ACCEPT,
	button2 = CANCEL,
	hasEditBox = 1,
	maxLetters = 20,
	editBoxWidth = 160,
	OnShow = function(self)
		-- New GameDialog popups expose the box as self.EditBox; older ones self.editBox.
		local eb = self.EditBox or self.editBox
		if eb then
			eb:SetText("")
			eb:SetFocus()
		end
	end,
	OnAccept = function(self)
		local entry = self.data
		if not entry then return end
		local eb = self.EditBox or self.editBox
		local copper = ns.ParseMoney(eb and eb:GetText())
		if copper and copper > 0 then
			ns.db.floors[entry.itemID] = copper
		else
			ns.db.floors[entry.itemID] = nil   -- blank / 0 clears the floor
		end
		if ns.Options and ns.Options.Refresh then ns.Options.Refresh() end
		ns.Recalc()
	end,
	EditBoxOnEnterPressed = function(editBox)
		local parent = editBox:GetParent()
		StaticPopupDialogs["NETWORTH_SET_FLOOR"].OnAccept(parent)
		parent:Hide()
	end,
	EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
	timeout = 0, whileDead = 1, hideOnEscape = 1, exclusive = 1,
}

local function OnRowClick(self, button)
	local entry = data[self.dataIndex]
	if not entry then return end
	if button == "RightButton" then
		local dialog = StaticPopup_Show("NETWORTH_SET_FLOOR", entry.name)
		if dialog then dialog.data = entry end
	end
end

local function OnRowEnter(self)
	local entry = data[self.dataIndex]
	if entry and entry.link then
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink(entry.link)
		GameTooltip:Show()
	end
end

local function OnRowLeave() GameTooltip:Hide() end

-- ---- header + rows ---------------------------------------------------------

local function MakeHeader(text, isLeft, xRight)
	local fs = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	fs:SetText(text)
	fs:SetTextColor(1, 0.82, 0)
	if isLeft then
		fs:SetPoint("TOPLEFT", frame, "TOPLEFT", LP + 6, -52)
		fs:SetJustifyH("LEFT")
	else
		fs:SetPoint("TOPRIGHT", frame, "TOPLEFT", LP + xRight, -52)
		fs:SetJustifyH("RIGHT")
	end
end

local function CreateRow(i)
	local row = CreateFrame("Button", nil, frame)
	row:SetSize(IW, ROW_HEIGHT)
	row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	local hl = row:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.10)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
	row.icon:SetPoint("LEFT", row, "LEFT", 2, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)   -- trim the default icon border

	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
	row.name:SetWidth(COL_QTY - 60)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)

	row.qty = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.qty:SetPoint("RIGHT", row, "LEFT", COL_QTY, 0)
	row.qty:SetJustifyH("RIGHT")

	row.value = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.value:SetPoint("RIGHT", row, "LEFT", COL_VALUE, 0)
	row.value:SetJustifyH("RIGHT")

	row.total = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.total:SetPoint("RIGHT", row, "LEFT", COL_TOTAL, 0)
	row.total:SetJustifyH("RIGHT")

	row:SetScript("OnClick", OnRowClick)
	row:SetScript("OnEnter", OnRowEnter)
	row:SetScript("OnLeave", OnRowLeave)
	return row
end

-- ---- build -----------------------------------------------------------------

function ns.UI.Build()
	if frame then return end

	frame = CreateFrame("Frame", "NetWorthFrame", UIParent, "BackdropTemplate")
	frame:SetSize(LP + SW + LP, 410)
	frame:SetFrameStrata("MEDIUM")
	frame:SetToplevel(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetClampedToScreen(true)

	if frame.SetBackdrop then
		frame:SetBackdrop({
			bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 11, right = 12, top = 12, bottom = 11 },
		})
	end

	-- restore / default position
	local u = ns.db.ui
	if u.point then
		frame:SetPoint(u.point, UIParent, u.relPoint or u.point, u.x or 0, u.y or 0)
	else
		frame:SetPoint("CENTER")
	end

	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		u.point, u.relPoint, u.x, u.y = point, relPoint, x, y
	end)

	frame:Hide()   -- start hidden BEFORE wiring OnHide so we don't clobber saved state
	frame:SetScript("OnShow", function() ns.Recalc() end)
	frame:SetScript("OnHide", function() ns.db.ui.shown = false end)

	-- close via Escape
	tinsert(UISpecialFrames, "NetWorthFrame")

	local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOP", frame, "TOP", 0, -14)
	title:SetText("NetWorth")

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
	close:SetScript("OnClick", function() ns.UI.Hide() end)

	noticeFS = frame:CreateFontString(nil, "ARTWORK", "GameFontRedSmall")
	noticeFS:SetPoint("TOP", frame, "TOP", 0, -34)
	if not ns.hasAuctionator then
		noticeFS:SetText("Auctionator not found -- using vendor prices & floors only.")
	else
		noticeFS:SetText("")
	end

	MakeHeader("Item", true, nil)
	MakeHeader("Qty", false, COL_QTY)
	MakeHeader("Value", false, COL_VALUE)
	MakeHeader("Total", false, COL_TOTAL)

	scroll = CreateFrame("ScrollFrame", "NetWorthScroll", frame, "FauxScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", LP, -68)
	scroll:SetSize(SW, NUM_ROWS * ROW_HEIGHT)
	scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, UpdateList)
	end)

	-- mouse wheel anywhere over the window scrolls the list
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		local bar = _G["NetWorthScrollScrollBar"]
		if bar then bar:SetValue(bar:GetValue() - delta * ROW_HEIGHT * 3) end
	end)

	rows = {}
	for i = 1, NUM_ROWS do
		rows[i] = CreateRow(i)
	end

	local refresh = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	refresh:SetSize(80, 22)
	refresh:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -LP, 14)
	refresh:SetText("Refresh")
	refresh:SetScript("OnClick", function() ns.Recalc() end)

	local export = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	export:SetSize(80, 22)
	export:SetPoint("RIGHT", refresh, "LEFT", -6, 0)
	export:SetText("Export")
	export:SetScript("OnClick", function() ns.Export.Open() end)

	local sbCheck = CreateFrame("CheckButton", "NetWorthSoulboundCheck", frame, "UICheckButtonTemplate")
	sbCheck:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(LP + 118), 32)
	_G["NetWorthSoulboundCheckText"]:SetText("Include soulbound")
	sbCheck:SetChecked(ns.db.include.soulbound)
	sbCheck:SetScript("OnClick", function(self)
		ns.db.include.soulbound = self:GetChecked() and true or false
		ns.Recalc()
	end)

	totalFS = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	totalFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", LP + 4, 16)

	cashFS = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	cashFS:SetPoint("BOTTOMLEFT", totalFS, "TOPLEFT", 0, 4)

	built = true   -- set last: a half-built window is never treated as ready/shown
end

-- ---- data / visibility -----------------------------------------------------

function ns.UI.SetData(rowData, grand, cash)
	data = rowData or {}
	lastGrand, lastCash = grand or 0, cash
	if not built then return end
	if cash then
		cashFS:SetText("Cash on hand: " .. ns.FormatMoneyNoCopper(cash))
		cashFS:Show()
	else
		cashFS:Hide()
	end
	totalFS:SetText("Total: " .. ns.FormatMoneyNoCopper(grand or 0))
	UpdateList()
end

function ns.UI.Show()
	if not frame then return end
	ns.db.ui.shown = true
	frame:Show()         -- OnShow triggers Recalc
end

function ns.UI.Hide()
	if frame then frame:Hide() end   -- OnHide sets ns.db.ui.shown = false
end

function ns.UI.Toggle()
	if frame and frame:IsShown() then ns.UI.Hide() else ns.UI.Show() end
end

function ns.UI.IsShown()
	return built and frame and frame:IsShown()
end

-- The rows/totals currently displayed (cash is nil when Include Cash is off).
function ns.UI.GetData()
	return data, lastGrand or 0, lastCash
end
