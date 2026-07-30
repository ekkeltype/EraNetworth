# NetWorth Soulbound Toggle — Design Spec

- **Date:** 2026-07-26
- **Status:** Approved (semantics + default confirmed by user; implementation proceeding without further review per working agreement).
- **Base:** NetWorth v1.1 + export feature (`2026-07-24-networth-design.md`, `2026-07-25-export-design.md`).

## Purpose

Soulbound items in bags — BoE gear that was equipped, BoP drops, quest rewards — still get AH prices from Auctionator even though they can never be auctioned, inflating net worth. An **"Include soulbound"** checkbox on the main window controls whether they count.

## Decisions (locked with user)

| Decision | Choice |
|---|---|
| Unchecked semantics | Soulbound items are **excluded entirely** from the list and the total (not re-valued at vendor price — that alternative was considered and rejected as more UI/code for marginal value) |
| Mixed stacks | Bound state is per bag slot; a partially bound aggregate counts **only its unbound copies** when unchecked |
| Default | **Unchecked** (`include.soulbound = false`) — the skew is the complaint, so the fix is on by default; existing DBs pick it up via `ApplyDefaults` |
| Placement | Checkbox on the **main window**, bottom-right above the Export/Refresh buttons (not the Options panel — user explicitly wants it on the form) |

## Changes by file

- **`Scan.lua`** — each aggregate gains `boundQty`: the sum of `stackCount` over slots where `info.isBound` is true. `qty` stays the count of all copies. Shape: `{ [itemID] = { link, name, quality, icon, qty, boundQty } }`.
- **`Core.lua`** — defaults: `include.soulbound = false`. In `Recalc`, compute the effective quantity first: `qty - boundQty` when soulbound excluded; skip the item when it reaches 0. Pricing, the `<1s` line filter, and sorting all operate on the effective quantity/total, so a stack can drop below the 1-silver threshold once its bound copies are removed — that is correct, not a bug.
- **`UI.lua`** — `UICheckButtonTemplate` checkbox `NetWorthSoulboundCheck`, label "Include soulbound", anchored bottom-right above the button row. Checked state initialized from `ns.db.include.soulbound` at Build; `OnClick` saves and calls `ns.Recalc()`.
- **Untouched:** `Pricing.lua` (resolution rule unchanged), `Export.lua` (mirrors the window's rows by design, so exports automatically respect the toggle), `Options.lua`.
- **`CLAUDE.md`** — ScanBags shape + display-rules notes updated.

## API note (flagged for in-game confirmation)

`info.isBound` is a documented field of the `C_Container.GetContainerItemInfo` return table, but the v1 verification marked it "documented but not corpus-exercised" in this client. The code treats a nil/false value as unbound (fail-open: item still counted), so a missing field degrades to today's behavior rather than hiding items. **First in-game check: uncheck the box and confirm a known soulbound item disappears.** If `isBound` turns out to be absent in Era, fallback is tooltip scanning for `ITEM_SOULBOUND` — not built unless needed.

## Edge cases

- **All copies bound** → effective qty 0 → row absent entirely when unchecked.
- **Effective total < 1s** → excluded by the existing filter (e.g. 3 copies at 60c with 2 bound → 60c line → hidden).
- **Toggle with dialog open:** export dialog content refreshes on next Open/format-toggle; the window itself recalcs immediately.
- **`boundQty` nil** (stale data from a pre-change scan can't happen — rows are rebuilt every Recalc — but the code still guards with `or 0`).

## Testing

Harness (Lua 5.1 via lupa, as for the export feature):
1. Compile all six files.
2. Execute `Scan.lua` with a stubbed `C_Container` bag layout (split stacks, bound + unbound slots of the same itemID) → assert `qty`/`boundQty` aggregation.
3. Execute `Core.lua` with stubbed `CreateFrame`/`ns.UI`/`ns.ScanBags`/`ns.GetUnitPrice`, fire `ADDON_LOADED` → assert `include.soulbound` defaults false; run `Recalc` both toggled states → assert rows, effective quantities, sort order, `<1s` interaction, grand totals.

In-game: the `isBound` sanity check above; checkbox persists across `/reload`; export matches the window in both states.
