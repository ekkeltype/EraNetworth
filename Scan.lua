local addonName, ns = ...

-- ============================================================================
-- Scan: enumerate carried bags and aggregate identical items by itemID.
-- Classic Era: bags 0..NUM_BAG_SLOTS (0..4). C_Container.GetContainerItemInfo
-- returns a TABLE (or nil), not the old multi-return tuple.
-- ============================================================================

local C = C_Container
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

-- Returns { [itemID] = { link = , name = , quality = , qty = , boundQty = } }
-- boundQty counts soulbound copies (info.isBound per slot; nil-safe: absent
-- means unbound, so a missing field fails open to counting the item).
function ns.ScanBags()
	local items = {}
	for bag = 0, (NUM_BAG_SLOTS or 4) do
		local numSlots = C.GetContainerNumSlots(bag)
		for slot = 1, numSlots do
			local link = C.GetContainerItemLink(bag, slot)
			if link then
				local info = C.GetContainerItemInfo(bag, slot)
				if info and info.itemID then
					local id = info.itemID
					local count = info.stackCount or 1
					local entry = items[id]
					if entry then
						entry.qty = entry.qty + count
						if info.isBound then
							entry.boundQty = entry.boundQty + count
						end
					else
						local name = GetItemInfo(link)
						items[id] = {
							link     = link,
							name     = name or link:match("%[(.-)%]") or ("item:" .. id),
							quality  = info.quality,
							icon     = info.iconFileID,
							qty      = count,
							boundQty = info.isBound and count or 0,
						}
					end
				end
			end
		end
	end
	return items
end
