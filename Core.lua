local addonName, ns = ...

-- ============================================================================
-- NetWorth -- shows your net worth from the value of items you carry.
-- Core: namespace, saved variables, money helpers, event wiring, recalc.
-- ============================================================================

ns.ADDON = addonName
ns.CALLER_ID = addonName          -- Auctionator API callerID (any non-empty string)

-- GetCoinTextureString exists both as a bare global and under C_CurrencyInfo in
-- Era; localize defensively (this is the IsAddOnLoaded->C_AddOns hazard waiting
-- to happen -- see verification notes).
local GetCoinTextureString = GetCoinTextureString
	or (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString)

-- Account-wide saved defaults.
local defaults = {
	include        = { bags = true, cash = true, soulbound = false },
	vendorFallback = true,
	floors         = {},          -- [itemID] = copper
	ui             = { shown = false, exportFormat = "json" },
}

-- Fill in any missing default keys without clobbering saved values.
local function ApplyDefaults(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			ApplyDefaults(dst[k], v)
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
	return dst
end

-- ---- Money helpers ---------------------------------------------------------

-- Format a copper amount for display (coin-icon string when available).
function ns.FormatMoney(copper)
	copper = math.floor((copper or 0) + 0.5)
	if GetCoinTextureString then
		return GetCoinTextureString(copper)
	end
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = copper % 100
	return string.format("%dg %ds %dc", g, s, c)
end

-- Coin icons for a copper-free display (gold + silver only).
local GOLD_ICON   = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"

-- Format copper for the table: gold + silver only, copper dropped.
-- Amounts that round below a silver show "<1s"; zero shows "0".
function ns.FormatMoneyNoCopper(copper)
	copper = math.floor(copper or 0)
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	if g > 0 then
		-- Always show silver (zero-padded) next to gold so exact-gold values align.
		return g .. GOLD_ICON .. " " .. string.format("%02d", s) .. SILVER_ICON
	elseif s > 0 then
		return s .. SILVER_ICON
	elseif copper > 0 then
		return "<1" .. SILVER_ICON
	end
	return "0"
end

-- Parse a user-entered money string into copper.
-- Accepts "1g50s20c", "6s", "250c", any subset, or a bare number (= copper).
-- Returns nil for empty/unparseable input.
function ns.ParseMoney(str)
	if not str then return nil end
	str = str:gsub("%s+", ""):lower()
	if str == "" then return nil end
	if str:match("[gsc]") then
		local g = tonumber(str:match("(%d+)g")) or 0
		local s = tonumber(str:match("(%d+)s")) or 0
		local c = tonumber(str:match("(%d+)c")) or 0
		return g * 10000 + s * 100 + c
	end
	local bare = tonumber(str)
	if bare then return math.floor(bare) end
	return nil
end

-- ---- Recalc orchestration --------------------------------------------------

-- Recompute the item list + totals and push them to the UI.
-- Cheap enough to run on each BAG_UPDATE_DELAYED while the window is open.
function ns.Recalc()
	if not (ns.UI and ns.UI.IsShown and ns.UI.IsShown()) then return end

	local rows, grand = {}, 0

	if ns.db.include.bags then
		local items = ns.ScanBags()   -- { [itemID] = { link, name, quality, qty, boundQty } }
		for itemID, it in pairs(items) do
			-- Soulbound copies can't be auctioned; drop them unless included.
			local qty = it.qty
			if not ns.db.include.soulbound then
				qty = qty - (it.boundQty or 0)
			end
			if qty > 0 then
				local unit, source = ns.GetUnitPrice(itemID, it.link)
				local total = unit * qty
				-- Exclude stacks worth under 1 silver from both the list and the total.
				if total >= 100 then
					grand = grand + total
					rows[#rows + 1] = {
						itemID  = itemID,
						link    = it.link,
						name    = it.name,
						quality = it.quality,
						icon    = it.icon,
						qty     = qty,
						unit    = unit,
						total   = total,
						source  = source,
					}
				end
			end
		end
	end

	-- Most valuable first; stable tie-break by name.
	table.sort(rows, function(a, b)
		if a.total ~= b.total then return a.total > b.total end
		return (a.name or "") < (b.name or "")
	end)

	local cash
	if ns.db.include.cash then
		cash = GetMoney() or 0
		grand = grand + cash
	end

	ns.UI.SetData(rows, grand, cash)
end

-- Coalesce bursty recalc triggers into one call on the next frame.
local recalcPending = false
function ns.RequestRecalc()
	if recalcPending then return end
	recalcPending = true
	C_Timer.After(0.1, function()
		recalcPending = false
		ns.Recalc()
	end)
end

-- ---- Event wiring ----------------------------------------------------------

local dirtyBags = {}
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == addonName then
			NetWorthDB = NetWorthDB or {}
			ns.db = ApplyDefaults(NetWorthDB, defaults)
			self:UnregisterEvent("ADDON_LOADED")
		end
		return
	end

	if event == "PLAYER_LOGIN" then
		ns.hasAuctionator = ns.AuctionatorReady()
		ns.UI.Build()
		ns.Options.Build()

		self:RegisterEvent("BAG_UPDATE")
		self:RegisterEvent("BAG_UPDATE_DELAYED")
		self:RegisterEvent("PLAYER_MONEY")
		self:RegisterEvent("GET_ITEM_INFO_RECEIVED")

		-- Refresh when Auctionator finishes an AH scan (per-flavor API; guard).
		if ns.hasAuctionator and Auctionator.API.v1.RegisterForDBUpdate then
			Auctionator.API.v1.RegisterForDBUpdate(ns.CALLER_ID, function()
				ns.RequestRecalc()
			end)
		end

		if ns.db.ui.shown then ns.UI.Show() end
		return
	end

	if event == "BAG_UPDATE" then
		if arg1 then dirtyBags[arg1] = true end   -- accumulate only; do not recalc here
	elseif event == "BAG_UPDATE_DELAYED" then
		wipe(dirtyBags)
		ns.RequestRecalc()
	elseif event == "PLAYER_MONEY" then
		ns.RequestRecalc()
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		-- An item we listed may have just resolved its name/vendor price.
		if ns.UI and ns.UI.IsShown and ns.UI.IsShown() then ns.RequestRecalc() end
	end
end)

-- ---- Slash command ---------------------------------------------------------

SLASH_NETWORTH1 = "/networth"
SLASH_NETWORTH2 = "/nw"
SlashCmdList["NETWORTH"] = function(msg)
	msg = (msg or ""):gsub("%s+", ""):lower()
	if msg == "options" or msg == "config" or msg == "opt" then
		ns.Options.Open()
	else
		ns.UI.Toggle()
	end
end
