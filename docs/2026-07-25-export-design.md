# NetWorth Export — Design Spec

- **Date:** 2026-07-25
- **Status:** Approved (approach + all format decisions confirmed by user; further review waived).
- **Base:** NetWorth v1.1 (see `2026-07-24-networth-design.md` for the addon's core design and verified Classic Era API notes, which all apply here).

## Purpose

An **Export** button in the NetWorth window that presents the window's current contents as a copyable text string, in either of two formats:

- **JSON** — for storage/ingestion by an external program.
- **TSV** ("Sheets") — tab-separated rows that paste directly into Google Sheets / Excel as columns.

WoW addons cannot write to the OS clipboard. The only native mechanism is an EditBox whose text the user copies with Ctrl+C, so the button opens a dialog with the serialized text **pre-filled, focused, and fully highlighted** — one keystroke to copy. This is the established pattern (WeakAuras, TSM).

## Decisions (locked with user)

| Decision | Choice |
|---|---|
| Formats | Both JSON and TSV, switched by a toggle inside the export dialog |
| Money units | JSON: raw **copper integers** (lossless). TSV: **gold as a 4-decimal number** (`95.0000`) so Sheets can `SUM()` directly with no precision loss (1 copper = 0.0001g) |
| Metadata | Both formats carry character, realm, timestamp, cash, and grand total |
| Data scope | Exactly what the window shows: the already-computed row list (post `<1s` exclusion, most-valuable-first sort). Export totals always agree with the window |
| Format memory | Last-used format persists in `NetWorthDB.ui.exportFormat` (`"json"` \| `"tsv"`, default `"json"`; any unrecognized value is treated as `"json"`) |

## Components

### New file: `Export.lua` (loaded after `UI.lua` in the `.toc`)

Owns everything export-specific:

- `ns.Export.Open()` — build-on-first-use, then: force a recalc (window is necessarily shown — the button lives in it), pull rows via `ns.UI.GetData()`, serialize in the saved format, show the dialog, fill/highlight/focus the box. If already open, re-serializes in place.
- `ToJSON(rows, grand, cash)` / `ToTSV(rows, grand, cash)` — pure serializer functions.
- The export dialog frame (see UI below).

### Touched files

- **`UI.lua`** —
  - `SetData` additionally stores `grand` and `cash` in module locals.
  - New `ns.UI.GetData()` → `rows, grand, cash` (the same arrays/values the window is displaying; `cash` is `nil` when Include Cash is off).
  - New **Export** button (`UIPanelButtonTemplate`, 80×22) anchored `("RIGHT", refresh, "LEFT", -6, 0)`, i.e. immediately left of Refresh. `OnClick` → `ns.Export.Open()`.
- **`Core.lua`** — defaults gain `ui.exportFormat = "json"` (filled by `ApplyDefaults`, never clobbers a saved choice).
- **`NetWorth.toc`** — add `Export.lua` after `UI.lua`.
- **`CLAUDE.md`** — load order + architecture notes updated.

## Serialization formats

### JSON (copper integers)

```json
{"addon":"NetWorth","version":1,
 "character":"Denplett","realm":"Firemaw",
 "timestamp":1784990000,
 "cash":52340,
 "total":2950000,
 "items":[
   {"id":13468,"name":"Black Lotus","qty":3,"unit":950000,"total":2850000,"source":"ah"}
 ]}
```

- Single line (no pretty-printing — smaller, and line breaks add nothing for machine consumption).
- `timestamp` = `time()` (unix epoch seconds).
- `cash` field **omitted** when Include Cash is off (absent ≠ 0).
- `total` = the window's grand total (items + cash when enabled), copper.
- `items` in window order (total desc). Per item: `id`, `name`, `qty`, `unit` (copper), `total` (copper), `source` (`"floor" | "ah" | "vendor" | "none"` from `ns.GetUnitPrice`).
- Hand-rolled encoder — the WoW client ships no JSON library and the data shape is fully controlled. Only strings need escaping: backslash, double quote, and control characters (`\u00XX`). Numbers are integers via `%d`.

### TSV (gold decimals, 4 dp)

```
Character	Denplett
Realm	Firemaw
Date	2026-07-25 14:30
Cash	5.2340
Total	295.0000
Item	Qty	Unit	Total
Black Lotus	3	95.0000	285.0000
```

- Metadata as leading `key<TAB>value` rows, then the header row, then item rows; `\n` line endings.
- `Cash` row omitted when Include Cash is off.
- Gold values via `string.format("%.4f", copper / 10000)` — exact to the copper.
- `Date` via `date("%Y-%m-%d %H:%M")` (local time, human-oriented; the JSON epoch is the machine-oriented twin).
- No escaping needed: item names cannot contain tabs or newlines.
- **Known caveat:** decimal separator is always `.`. Sheets set to a comma-decimal locale (e.g. Norwegian) will read `95.0000` as text — fix by setting the spreadsheet locale to one using `.`, or by importing with Data → Split. Recorded here deliberately; revisit only if it bites.

## Export dialog UI

- `NetWorthExportFrame` — named frame, parent `UIParent`, `BackdropTemplate` with the same backdrop as the main window, ~460×340, `DIALOG` strata (above the main window's `MEDIUM`), movable, clamped, starts at `CENTER` (position not persisted — YAGNI), closes on Escape via `UISpecialFrames`.
- Title: "NetWorth Export". `UIPanelCloseButton` top-right.
- **Format toggle:** two `UICheckButtonTemplate` checks acting as radios — "JSON" and "Sheets (TSV)" (this template is verified working in this client; see Options.lua). Clicking one checks it, unchecks the other, saves `ns.db.ui.exportFormat`, and re-serializes the box content.
- **Text area:** `UIPanelScrollFrameTemplate` scroll frame; child is a multi-line `EditBox` (`ChatFontNormal`, `SetAutoFocus(false)`, `SetMaxLetters(0)`, explicit width for wrapping).
  - On fill: `SetText`, `HighlightText()`, `SetFocus()`.
  - **Read-only in effect:** `OnTextChanged(self, userInput)` — when `userInput` is true, restore the stored serialized string and re-highlight. (The programmatic restore re-fires with `userInput = false`, so no loop.)
  - `OnEscapePressed` → hide the dialog.
  - Scroll frame `OnMouseDown` → focus the edit box (clicks in the empty area below short text would otherwise do nothing).
- Hint FontString under the box: "Press Ctrl+C to copy".

## Data flow

```
[Export click] → ns.Export.Open()
  → ns.Recalc()                     (window is shown, so this refreshes rows/totals)
  → rows, grand, cash = ns.UI.GetData()
  → text = ToJSON|ToTSV(rows, grand, cash)   (per ns.db.ui.exportFormat)
  → dialog: SetText → HighlightText → SetFocus
[Toggle click] → save format → re-serialize from a fresh GetData() → refill box
```

The serializers never touch live game APIs except `UnitName("player")`, `GetRealmName()`, `time()`/`date()` — all safe globals in Era.

## Edge cases

- **Empty row list** (empty bags, or Include Bags off): still a valid export — `"items":[]` / header-only TSV, totals reflect cash only. No special casing.
- **Auctionator absent:** rows already priced by vendor/floor; `source` values just reflect that. No export-side handling.
- **Uncached item names:** `ScanBags` already falls back to the bracket name or `item:<id>`; the export uses `rows[i].name` as-is.
- **Large inventories:** ~100 unique items ≈ 10 KB JSON. Multi-line EditBoxes handle far larger strings (WeakAuras exports are 100s of KB). `SetMaxLetters(0)` = unlimited.
- **Export clicked twice / dialog already open:** `Open()` just refreshes content in place.
- **Non-integral copper values:** `unit` comes from Auctionator/floors/vendor as integer copper; `%d` truncates defensively if an upstream ever returns a float.

## Testing (manual, in-game)

1. `/reload`, open window, click **Export** → dialog opens, JSON pre-filled and highlighted; Ctrl+C → paste into a JSON validator → valid; `total` matches the window's Total (in copper).
2. Toggle **Sheets (TSV)** → box refills; paste into Google Sheets → metadata rows + columns split correctly; `SUM` of the Total column + Cash = Total row exactly.
3. Close and reopen the dialog → last-used format remembered (also across `/reload`).
4. Type into the box → text snaps back to the export string, still highlighted.
5. Escape closes the dialog (and only the dialog — main window stays).
6. Edge: empty bags, Include Cash off (no `cash`/Cash row), Auctionator disabled.

## Out of scope

- Auto-clipboard (impossible in the WoW sandbox), CSV variant, export of bank/other characters (belongs to the v2 bank feature), persisting dialog position, import.
