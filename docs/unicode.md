# Unicode handling

TermLib treats text as **extended grapheme clusters** (UAX #29), not
codepoints. Editing, cursor movement, truncation and rendering all operate on
whole clusters, so `"é"` (e + combining acute), `"👍🏽"` (thumb + skin tone),
`"👨‍👩‍👧"` (ZWJ family) and `"🇪🇸"` (two regional indicators) each count as one
unit.

## Segmentation

`termlib.unicode.clusters(s)` implements the UAX #29 rules:

| Rule | Behaviour |
| --- | --- |
| GB3 | CR × LF (kept together) |
| GB4/GB5 | break before and after control characters |
| GB6–GB8 | Hangul L/V/T/LV/LVT sequences |
| GB9 | attach Extend and ZWJ to the previous cluster |
| GB9a | attach SpacingMark |
| GB9b | Prepend × |
| GB11 | emoji ZWJ sequences (`ExtPict Extend* ZWJ × ExtPict`) |
| GB12/13 | pair regional indicators (flags) |
| GB999 | otherwise break |

The **algorithm** is complete for these rules; the **property tables** are a
compact approximation shipped in `unicode.lua` and `wcwidth.lua`. Combining
marks, variation selectors, emoji modifiers, Hangul jamo, common Indic spacing
marks, regional indicators and the main pictographic ranges are covered. Exotic
scripts or newly assigned codepoints may be classified as `Other`, which can
split a cluster that the full Unicode database would join.

No Unicode data files are read at runtime: the tables are part of the source.

## Width policy

Display width is configurable per call:

```lua
local narrow = { ambiguous = "narrow", emoji = "wide" }  -- default
local wide   = { ambiguous = "wide",   emoji = "wide" }
local plain  = { ambiguous = "narrow", emoji = "narrow" }

tui.unicode.strwidth("α", narrow) -- 1
tui.unicode.strwidth("α", wide)   -- 2
tui.unicode.strwidth("🎮", plain) -- 1
```

- `ambiguous`: East Asian Ambiguous characters (Greek, Cyrillic, box drawing,
  many symbols) are 1 cell when `narrow`, 2 when `wide`. The ambiguous table is
  a representative approximation, not the full EastAsianWidth database.
- `emoji`: emoji clusters are 2 cells when `wide`, 1 when `narrow`.

A cluster never exceeds 2 cells. A screen can set its own policy with
`screen:set_width_policy(policy)`; the default policy is
`termlib.unicode.policy` (ambiguous narrow, emoji wide), matching most modern
Linux terminals.

## Text helpers

| Function | Purpose |
| --- | --- |
| `unicode.clusters(s)` | iterator: `cluster, start_byte, end_byte` |
| `unicode.split(s)` | array of clusters |
| `unicode.len(s)` | number of clusters |
| `unicode.width(cluster, policy)` | cells of one cluster |
| `unicode.strwidth(s, policy)` | cells of a string |
| `unicode.truncate(s, maxw, policy)` | cut without splitting clusters |
| `unicode.fit(s, width, align, policy)` | truncate or pad to exactly width |
| `unicode.slice(s, startw, maxw, policy)` | display-column substring |

`termlib.utf8` remains available for raw codepoint work and `termlib.wcwidth`
for the low-level per-codepoint width approximation.

## Known limitations

- Property tables are approximated (see above); there is no full Unicode
  database in the source tree.
- Zero-width joiner handling outside emoji follows GB9 (the ZWJ attaches to
  the previous cluster and the next character starts a new one).
- Width is a terminal convention: terminals disagree about emoji width, which
  is why the policy is configurable instead of hard-coded.
