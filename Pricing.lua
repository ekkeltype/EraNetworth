local addonName, ns = ...

-- ============================================================================
-- Pricing: resolve a per-unit price (copper) for an item.
--   floor set -> max(floor, ah or 0)      (floor is a guaranteed minimum)
--   else ah   -> ah
--   else      -> vendor (if fallback on) or 0
-- ============================================================================

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local SELL_PRICE_INDEX = 11   -- GetItemInfo() vendor sellPrice return index

-- True when Auctionator's price API is loaded and callable.
function ns.AuctionatorReady()
	return Auctionator and Auctionator.API and Auctionator.API.v1
		and Auctionator.API.v1.GetAuctionPriceByItemLink ~= nil
end

-- Auctionator auction price (copper) or nil. Only errors on bad arg types,
-- which we guard here, so no pcall is required.
local function AuctionPrice(link)
	if type(link) ~= "string" or not ns.AuctionatorReady() then return nil end
	return Auctionator.API.v1.GetAuctionPriceByItemLink(ns.CALLER_ID, link)
end

-- Vendor sell price (copper) or nil, straight from the client item cache.
local function VendorPrice(link)
	if type(link) ~= "string" then return nil end
	local sell = select(SELL_PRICE_INDEX, GetItemInfo(link))
	if sell and sell > 0 then return sell end
	return nil
end

-- Returns unitCopper, source ("floor" | "ah" | "vendor" | "none")
function ns.GetUnitPrice(itemID, link)
	local floor = ns.db.floors[itemID]
	local ah = AuctionPrice(link)

	if floor then
		if floor >= (ah or 0) then
			return floor, "floor"
		end
		return ah, "ah"
	elseif ah then
		return ah, "ah"
	elseif ns.db.vendorFallback then
		local v = VendorPrice(link)
		if v then return v, "vendor" end
	end

	return 0, "none"
end
