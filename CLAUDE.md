# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

NetWorth is a World of Warcraft **Classic Era** (1.15.x, "vanilla") addon that shows the player's net worth from items in their carried bags plus cash on hand, using **Auctionator** as the price source (optional dependency — the addon degrades to vendor prices + floors without it). The full design spec, including v2 deferred work (bank snapshot), lives in `docs/2026-07-24-networth-design.md`.

## Development workflow

There is no build, lint, or automated test step — no Lua runtime is available in this environment. Files are loaded directly by the WoW client from this directory (it sits inside `Interface\AddOns\`).

- Testing is **manual, in-game**: `/reload` to pick up file changes, then `/networth` (or `/nw`) to toggle the window, `/nw options` to open the settings panel. See the "Testing" section of the design doc for the manual test checklist.
- Lua errors at load/runtime appear in-game; the WoW UI itself can't be exercised locally.
- **Headless logic verification is possible and expected before claiming work done:** Python + `lupa` (`pip install lupa`, then `from lupa.lua51 import LuaRuntime` — Lua 5.1 is exactly what WoW runs). Compile-check every file with `loadstring`, and execute non-UI logic (Scan aggregation, Recalc math, Export serializers) by calling the chunk with `("NetWorth", ns)` varargs after stubbing the WoW globals it touches (`CreateFrame`, `C_Container`, `C_Timer`, `GetMoney`, `wipe`, `SlashCmdList`, …). Files only touch UI APIs inside functions, so loading them headless is safe; validate exported JSON with Python's `json` module. Write harnesses to the session scratchpad, not the repo.
- New files must be added to `NetWorth.toc` (load order matters — see below).

## Architecture

Load order (from `NetWorth.toc`): `Core.lua` → `Scan.lua` → `Pricing.lua` → `UI.lua` → `Export.lua` → `Options.lua`. Every file starts with `local addonName, ns = ...` — `ns` is the shared private namespace table through which all cross-file APIs flow (`ns.Recalc`, `ns.ScanBags`, `ns.GetUnitPrice`, `ns.UI`, `ns.Options`, `ns.db`, …). Nothing is exported globally except the slash command and named frames.

Data flow for a refresh:

1. Events (`BAG_UPDATE_DELAYED`, `PLAYER_MONEY`, `GET_ITEM_INFO_RECEIVED`, Auctionator DB update) call `ns.RequestRecalc()` (Core.lua), which coalesces bursts via a 0.1s `C_Timer` debounce.
2. `ns.Recalc()` is **gated on window visibility** — it returns immediately if the window is hidden. `BAG_UPDATE` only accumulates dirty-bag flags; the real work happens on `BAG_UPDATE_DELAYED`.
3. `ns.ScanBags()` (Scan.lua) aggregates bag contents into `{ [itemID] = { link, name, quality, icon, qty, boundQty } }` (`boundQty` = soulbound copies, from per-slot `info.isBound`).
4. `ns.GetUnitPrice(itemID, link)` (Pricing.lua) resolves each item's per-unit copper price and its source (`"floor" | "ah" | "vendor" | "none"`).
5. `ns.UI.SetData(rows, grand, cash)` (UI.lua) renders into a fixed pool of recycled rows under a `FauxScrollFrameTemplate`.

`Export.lua` (`ns.Export.Open()`, design in `docs/2026-07-25-export-design.md`) serializes the window's current rows — read back via `ns.UI.GetData()` — to JSON (copper integers) or Sheets-ready TSV (gold as 4-decimal numbers) in a pre-highlighted, effectively read-only EditBox dialog for Ctrl+C copying; the WoW sandbox has no clipboard API, so that dialog is the only export mechanism.

### Price resolution rule (Pricing.lua — do not change without updating the design doc)

```
floor set:  unit = max(floor, ah or 0)   -- floor is a guaranteed MINIMUM; higher AH wins
else ah:    unit = ah
else:       unit = vendor (only if vendorFallback enabled) or 0
```

Vendor is only reached when there is no floor **and** no AH price.

### Display rules

- Copper is never displayed (`ns.FormatMoneyNoCopper`: gold+silver only, sub-silver shows `<1s`).
- Item stacks with line total < 100 copper are excluded from both the list and the grand total (filter in `ns.Recalc`).
- Soulbound copies are excluded from quantities and totals unless the main window's "Include soulbound" checkbox is on (`include.soulbound`, default off — design in `docs/2026-07-26-soulbound-design.md`). The exclusion happens in `ns.Recalc` before pricing and the <1s filter.

### SavedVariables

`NetWorthDB` (account-wide only): `include.bags`, `include.cash`, `include.soulbound`, `vendorFallback`, `floors[itemID] = copper`, `ui` (position + shown state + export format). Initialized at `ADDON_LOADED` via `ApplyDefaults` (fills missing keys without clobbering saved values). UI/cross-addon setup happens at `PLAYER_LOGIN`.

## Classic Era API constraints (verified — see end of design doc)

These are the crash-class gotchas this codebase was built around; follow them in any new code:

- `## Interface: 11508, 11509`. Never copy retail-style interface lists.
- Container API is namespaced: `C_Container.GetContainerNumSlots/GetContainerItemLink/GetContainerItemInfo`. `GetContainerItemInfo` returns a **single table** (`.itemID`, `.stackCount`, `.hyperlink`, `.quality`, `.iconFileID`) or nil — not the old multi-return tuple.
- Carried bags are `0 .. NUM_BAG_SLOTS` (0–4), not retail's 0–5. No reagent bank in Era.
- `GetItemInfo` returns nil (whole tuple) for uncached items — always guard, prefer the container's own item link, and refresh on `GET_ITEM_INFO_RECEIVED`. Vendor sellPrice is return index 11.
- Globals that moved get defensive localization at the top of the file (`C_Item.GetItemInfo or GetItemInfo`, `GetCoinTextureString or C_CurrencyInfo.GetCoinTextureString`). Still plain globals: `GetMoney()`, all event names.
- Auctionator: guard the full chain (`Auctionator and Auctionator.API and Auctionator.API.v1 and <fn>`) before every call — `ns.AuctionatorReady()` does this. API calls take `(callerID, link)`; `RegisterForDBUpdate` is per-flavor, guard its existence.
- Options use the modern `Settings.*` API (`RegisterCanvasLayoutCategory` → pass the **category** to `RegisterAddOnCategory`; open via `OpenToCategory(category:GetID())`), not legacy `InterfaceOptions_*`. Canvas panels should define empty `OnCommit/OnDefault/OnRefresh`.
- `StaticPopupDialogs` edit box: this client exposes it as `self.EditBox` (capital) while older code paths use `self.editBox` — access defensively with `self.EditBox or self.editBox`.
- `FauxScrollFrame`: the row height passed to `FauxScrollFrame_Update` (4th arg) must equal the one in `FauxScrollFrame_OnVerticalScroll` (3rd arg).
