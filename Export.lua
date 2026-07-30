local addonName, ns = ...

-- ============================================================================
-- Export: serialize the window's current rows to a copyable string (JSON or
-- Sheets-ready TSV) shown in a highlight-and-Ctrl+C dialog. Addons cannot
-- write the OS clipboard, so a pre-selected EditBox is the whole mechanism.
--   JSON: copper integers + unix timestamp (machine-oriented).
--   TSV:  gold as 4-decimal numbers + local date (Sheets-oriented).
-- ============================================================================

ns.Export = {}

-- ---- serializers -----------------------------------------------------------

-- Escape for a JSON string literal: backslash, quote, control chars.
local function JsonEscape(s)
	s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
	return (s:gsub("%c", function(c) return string.format("\\u%04x", c:byte()) end))
end

-- Copper -> gold string with full copper precision (1c = 0.0001g).
local function Gold(copper)
	return string.format("%.4f", (copper or 0) / 10000)
end

local function ToJSON(rows, grand, cash)
	local out = {}
	out[#out + 1] = string.format(
		'{"addon":"NetWorth","version":1,"character":"%s","realm":"%s","timestamp":%d',
		JsonEscape(UnitName("player") or "?"), JsonEscape(GetRealmName() or "?"), time())
	if cash then
		out[#out + 1] = string.format(',"cash":%d', cash)
	end
	out[#out + 1] = string.format(',"total":%d,"items":[', grand or 0)
	local items = {}
	for i, r in ipairs(rows) do
		items[i] = string.format(
			'{"id":%d,"name":"%s","qty":%d,"unit":%d,"total":%d,"source":"%s"}',
			r.itemID or 0, JsonEscape(r.name or ""), r.qty or 0,
			r.unit or 0, r.total or 0, r.source or "none")
	end
	out[#out + 1] = table.concat(items, ",")
	out[#out + 1] = "]}"
	return table.concat(out)
end

local function ToTSV(rows, grand, cash)
	local lines = {}
	lines[#lines + 1] = "Character\t" .. (UnitName("player") or "?")
	lines[#lines + 1] = "Realm\t" .. (GetRealmName() or "?")
	lines[#lines + 1] = "Date\t" .. date("%Y-%m-%d %H:%M")
	if cash then
		lines[#lines + 1] = "Cash\t" .. Gold(cash)
	end
	lines[#lines + 1] = "Total\t" .. Gold(grand)
	lines[#lines + 1] = "Item\tQty\tUnit\tTotal"
	for _, r in ipairs(rows) do
		lines[#lines + 1] = string.format("%s\t%d\t%s\t%s",
			r.name or "?", r.qty or 0, Gold(r.unit), Gold(r.total))
	end
	return table.concat(lines, "\n")
end

-- ---- dialog ----------------------------------------------------------------

local frame, editBox, jsonCheck, tsvCheck
local currentText = ""

-- Saved format, defaulting anything unrecognized to "json".
local function CurrentFormat()
	return ns.db.ui.exportFormat == "tsv" and "tsv" or "json"
end

local function Refresh()
	local rows, grand, cash = ns.UI.GetData()
	if CurrentFormat() == "tsv" then
		currentText = ToTSV(rows, grand, cash)
	else
		currentText = ToJSON(rows, grand, cash)
	end
	editBox:SetText(currentText)
	editBox:HighlightText()
	editBox:SetFocus()
end

local function SetFormat(fmt)
	ns.db.ui.exportFormat = fmt
	jsonCheck:SetChecked(fmt == "json")
	tsvCheck:SetChecked(fmt == "tsv")
	Refresh()
end

local function MakeFormatCheck(name, label, fmt)
	local cb = CreateFrame("CheckButton", name, frame, "UICheckButtonTemplate")
	_G[name .. "Text"]:SetText(label)
	cb:SetScript("OnClick", function() SetFormat(fmt) end)
	return cb
end

local function Build()
	if frame then return end

	frame = CreateFrame("Frame", "NetWorthExportFrame", UIParent, "BackdropTemplate")
	frame:SetSize(460, 340)
	frame:SetFrameStrata("DIALOG")   -- above the main window (MEDIUM)
	frame:SetToplevel(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetClampedToScreen(true)
	frame:SetPoint("CENTER")

	if frame.SetBackdrop then
		frame:SetBackdrop({
			bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 11, right = 12, top = 12, bottom = 11 },
		})
	end

	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "NetWorthExportFrame")

	local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOP", frame, "TOP", 0, -14)
	title:SetText("NetWorth Export")

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)

	jsonCheck = MakeFormatCheck("NetWorthExportJSON", "JSON", "json")
	jsonCheck:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -36)
	tsvCheck = MakeFormatCheck("NetWorthExportTSV", "Sheets (TSV)", "tsv")
	tsvCheck:SetPoint("LEFT", jsonCheck, "RIGHT", 70, 0)

	local scroll = CreateFrame("ScrollFrame", "NetWorthExportScroll", frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -74)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -38, 40)

	editBox = CreateFrame("EditBox", nil, scroll)
	editBox:SetMultiLine(true)
	editBox:SetFontObject(ChatFontNormal)
	editBox:SetWidth(400)
	editBox:SetAutoFocus(false)
	editBox:SetMaxLetters(0)
	editBox:SetScript("OnEscapePressed", function() frame:Hide() end)
	-- Effectively read-only: any user edit snaps back to the export string.
	-- (The programmatic SetText re-fires this with userInput=false -- no loop.)
	editBox:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(currentText)
			self:HighlightText()
		end
	end)
	scroll:SetScrollChild(editBox)

	-- Clicks in the empty area below short text should still focus the box.
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseDown", function() editBox:SetFocus() end)

	local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 20)
	hint:SetText("Press Ctrl+C to copy")
end

-- Open (or refresh in place) with the window's current rows.
function ns.Export.Open()
	Build()
	ns.Recalc()   -- window is shown (the button lives in it), so rows are fresh
	local fmt = CurrentFormat()
	jsonCheck:SetChecked(fmt == "json")
	tsvCheck:SetChecked(fmt == "tsv")
	frame:Show()
	Refresh()
end
