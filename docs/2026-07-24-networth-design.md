# NetWorth — Design Spec (v1)

- **Date:** 2026-07-24
- **Status:** Design decisions locked and approved. Classic Era API specifics pending verification workflow `wj02q4fvo` (results folded in before implementation).
- **Target:** WoW Classic Era (game version 1.15.x, "vanilla" flavor).

## Purpose

A lightweight addon that shows your current **net worth** from the value of items you own, using **Auctionator** as the price source. v1 covers **carried bags + cash on hand**. Bank is deferred to v2.

## Non-goals (v1)

- No bank scanning/snapshot (that is v2 — see "Deferred").
- No cross-character or account-wide aggregation.
- No auction posting and no price history — NetWorth *consumes* Auctionator, it does not replace it.
- No standalone price database of our own.

## User-facing behavior

A window listing each **unique** item you carry, aggregated across all bags:

| Column | Meaning |
|--------|---------|
| Item   | icon + name, quality-colored |
| Qty    | total count across all bags |
| Value  | resolved **per-unit** price |
| Total  | `Qty × Value` |

- Rows sorted by line **Total**, descending (most valuable first).
- A grand **TOTAL** row at the bottom.
- When **Include Cash** is enabled, a **"Cash on hand"** line contributes to the grand total.
- A **Refresh** button forces a recalc.
- **Right-click a row** → popup to set or clear that item's floor price.

## Price resolution (per unique item)

Inputs per item:
- `ah` — Auctionator AH price in copper (nil if Auctionator has no data or isn't loaded)
- `floor` — per-item configured floor in copper (nil if unset)
- `vendor` — vendor sell price in copper (nil if the item can't be vendored)

Rule:

```
if floor is set:   unit = max(floor, ah or 0)   -- floor is a guaranteed minimum; a higher AH still wins
elseif ah:         unit = ah
else:              unit = vendor or 0
line  = unit * qty
grand = sum(line for all items) + (cash if Include Cash enabled)
```

Notes:
- Floor guarantees a **minimum**: `floor 6s + AH 3g → 3g`; `floor 50s + AH 20s → 50s`; `floor 50s + no AH → 50s`.
- When a floor is set and there is no AH price, the floor is used — vendor is **not** reached.
- Vendor is only the fallback when there is **no floor and no AH**.
- Items with no floor, no AH, and no vendor value → `0` (still listed; sort to the bottom).

## Components (small, focused files)

- **`NetWorth.toc`** — metadata, `## OptionalDeps: Auctionator`, `## SavedVariables: NetWorthDB`, load order.
- **`Core.lua`** — addon namespace table, event frame, SavedVariables init + defaults, money formatter, recalc orchestration, `/networth` slash command (toggle window).
- **`Scan.lua`** — enumerate carried bags → aggregate into `{ itemID → { link, name, quality, qty } }`; read `GetMoney()`.
- **`Pricing.lua`** — resolve unit price via the rule above; Auctionator wrapper (presence guard + `pcall`); vendor-price source.
- **`UI.lua`** — window frame, scrolling recycled-row list, columns, total line, Refresh button, right-click floor popup.
- **`Options.lua`** — Settings-panel page: Include Bags, Include Cash, Use vendor fallback; list to review/remove configured floors.

## Data model (SavedVariables)

`NetWorthDB` (account-wide):

```lua
{
  include        = { bags = true, cash = true },
  vendorFallback = true,
  floors         = { [itemID] = copper, ... },
  ui             = { point = "CENTER", x = 0, y = 0, shown = false },
}
```

No per-character SavedVariables in v1; added in v2 for the bank snapshot.

## Events / refresh

- `ADDON_LOADED` → init SavedVariables + defaults.
- `PLAYER_LOGIN` → build UI (hidden), register runtime events.
- `BAG_UPDATE_DELAYED` → recalc **if the window is shown** (throttled batch event, so one recalc per loot burst).
- `PLAYER_MONEY` → update the cash line if the window is shown and cash is enabled.
- Manual **Refresh** button → full recalc.

Recalc is gated on window visibility to avoid needless work when hidden.

## Auctionator integration

- Guard before every call: `Auctionator and Auctionator.API and Auctionator.API.v1`.
- `Auctionator.API.v1.GetAuctionPriceByItemLink("NetWorth", link)` → copper or nil.
- Vendor fallback via `Auctionator.API.v1.GetVendorPriceByItemLink("NetWorth", link)` and/or `GetItemInfo` sellPrice (final choice per verification).
- Wrap price lookups in `pcall` — one bad item must never break the whole scan.
- If Auctionator is absent: run on **vendor + floors only** and show a one-line notice in the window.

## Edge cases

- Uncached item info (`GetItemInfo` returns nil on first sight) → prefer the container's own item link (available immediately); refresh on `GET_ITEM_INFO_RECEIVED` if needed.
- Zero-value items are still listed (sorted last).
- Empty bags → total = cash (if enabled) else 0.
- Large totals → format as gold/silver/copper via a coin helper.

## Testing (manual, in-game — no Lua runtime available in this environment)

1. `/reload`; open the window; spot-check totals against a hand calculation of a few items.
2. Toggle **Include Cash**; loot/sell an item → total updates on `BAG_UPDATE_DELAYED`.
3. Set a floor **above** and **below** an item's AH price; confirm `max()` behavior.
4. Disable Auctionator; confirm graceful vendor-only mode + notice.

## Deferred (v2)

- **Bank snapshot:** cache last-seen bank contents (bank is only readable while the bank frame is open) in a per-character SavedVariable; add an **Include Bank** toggle and a "Bank (snapshot, age)" line; register bank events.

## Classic Era API specifics — VERIFIED

Confirmed by verification workflow `wj02q4fvo` (9 agents, cited against the installed addon corpus). Full report archived with the run.

**TOC / lifecycle**
- `## Interface: 11508, 11509` (1.15.8/1.15.9). Never copy Auctionator's full retail-style list.
- Namespace: first line of every file `local addonName, ns = ...` (shared private table).
- `NetWorthDB` populated at `ADDON_LOADED` (arg1 == addonName); default with `X = X or {}`. Cross-addon/UI init at `PLAYER_LOGIN`. `## OptionalDeps: Auctionator` for load order (still guard presence).

**Namespace drift (must use new form; bare global is nil → the crash class we already hit)**
- `IsAddOnLoaded → C_AddOns.IsAddOnLoaded` (we sidestep via the Auctionator table-chain guard).
- `GetContainerItemInfo / GetContainerItemLink / GetContainerNumSlots → C_Container.*`. **`GetContainerItemInfo` returns a single TABLE** (`.itemID`, `.stackCount`, `.hyperlink`, `.quality`, `.iconFileID`) or nil — not the old multi-return tuple.
- No reagent bank in Era (`REAGENTBANK_CONTAINER` / `PLAYERREAGENTBANKSLOTS_CHANGED` are nil). Irrelevant to v1 anyway.
- Legacy `InterfaceOptions_AddCategory` / removed checkbox templates → use `Settings.*` + `UICheckButtonTemplate`.
- Stay global (do NOT namespace): `GetMoney()` (integer copper), `GetItemInfo`, and all events (`BAG_UPDATE*`, `PLAYER_MONEY`, `GET_ITEM_INFO_RECEIVED`).

**Scanning / pricing**
- Carried bags = `for bag = 0, NUM_BAG_SLOTS` (0..4). Do not use retail's 0..5.
- `GetItemInfo(link)`: index 3 = quality, index 11 = vendor sellPrice. Whole tuple is nil for uncached items → guard on first return; refresh on `GET_ITEM_INFO_RECEIVED`.
- Auctionator: guard `Auctionator and Auctionator.API and Auctionator.API.v1 and ...GetAuctionPriceByItemLink`; `GetAuctionPriceByItemLink(callerID, link)` → copper or nil (errors only on bad arg *types*, which we guarantee). `RegisterForDBUpdate` is per-flavor — guard existence, use it to refresh after AH scans.

**UI**
- Scroll list: `FauxScrollFrameTemplate` + `FauxScrollFrame_GetOffset/Update/OnVerticalScroll`, fixed recycled row-button pool; `_Update` 4th arg (row height) must equal `_OnVerticalScroll` 3rd arg.
- Right-click: `row:RegisterForClicks("LeftButtonUp","RightButtonUp")`; handler tests `button == "RightButton"`.
- Floor input: `StaticPopupDialogs` with `hasEditBox = 1`. **Correction (found in-game):** this client's newer `Blizzard_StaticPopup_Game/GameDialog` system exposes the box as `self.EditBox` (capital), not the `self.editBox` the verification inferred from Postal. Access defensively: `self.EditBox or self.editBox`. Value is a string (we parse g/s/c → copper).

**Display rules (v1.1)**
- Copper denomination is dropped from all displayed amounts (`FormatMoneyNoCopper`, gold+silver only; sub-silver shows `<1s`).
- Item stacks worth under 1 silver (line total < 100c) are excluded from both the list and the grand total.
- Money display: `GetCoinTextureString(copper)` (localize defensively with `C_CurrencyInfo.GetCoinTextureString` fallback); embeds coin icons, not plain text.
- Options: set `panel.name`, `Settings.RegisterCanvasLayoutCategory(panel, name)` → `(category, layout)`, pass **category** to `Settings.RegisterAddOnCategory`; open via `Settings.OpenToCategory(category:GetID())`; define empty `OnCommit/OnDefault/OnRefresh`.

**In-game verification items (flagged as gaps by the critic)**
- `info.isBound` documented but not corpus-exercised (v1 doesn't use it).
- Confirm `SetBackdrop`/`BackdropTemplate` present (we guard the call).
- Confirm `Settings` canvas panel renders and opens.
