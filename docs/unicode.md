# Unicode handling

TermLib implements **Unicode 15.1.0** grapheme cluster segmentation. The
version is pinned: property tables live in
`src/termlib/unicode_tables.lua`, generated from the official UCD files in
`data/ucd/15.1.0/` by `tools/gen_unicode.lua`. No Unicode data is read at
runtime.

## Five distinct concepts

| Concept | API | Example: `"👨‍👩‍👧"` |
| --- | --- | --- |
| UTF-8 bytes | `#s` | 18 |
| Code points | `termlib.utf8.chars` | 5 |
| Grapheme clusters | `termlib.unicode.clusters/split/len` | 1 |
| Logical edit positions | widget cursor columns | counts clusters |
| Physical terminal columns | `termlib.unicode.width/strwidth` | 2 |

A grapheme may occupy 0, 1 or 2 columns. Editing and wrapping must use
clusters; only the renderer decides columns.

## Segmentation (UAX #29)

`unicode.clusters(s)` implements the extended grapheme cluster rules:
GB3 (CRLF), GB4/GB5 (controls), GB6-GB8 (Hangul), GB9 (Extend/ZWJ),
GB9a (SpacingMark), GB9b (Prepend), **GB9c** (Indic conjuncts, Unicode 15.1),
GB11 (emoji ZWJ sequences), GB12/GB13 (regional indicator pairs), GB999.

Conformance is verified against the official `GraphemeBreakTest.txt`:

```
GraphemeBreakTest 15.1.0: 1187 cases, 0 skipped (surrogates), 0 failed
```

(Test cases containing lone surrogates are not representable in valid UTF-8;
the harness reports how many it skips - currently none appear in the file.)

## Width policy

```lua
local narrow = { ambiguous = "narrow", emoji = "wide" }  -- default
local wide   = { ambiguous = "wide",   emoji = "wide" }
local plain  = { ambiguous = "narrow", emoji = "narrow" }

tui.unicode.strwidth("α", narrow) -- 1
tui.unicode.strwidth("α", wide)   -- 2
```

Widths come from `EastAsianWidth.txt` (W/F = 2 cells, A follows the policy),
grapheme properties (Extend/ZWJ = 0), and emoji presentation:
`Emoji_Presentation` or VS16 makes a cluster 2 cells (`policy.emoji`), VS15
forces text presentation (1 cell), and a cluster is capped at 2 cells.

Terminals disagree about emoji and ambiguous widths; the policy makes this
explicit instead of pretending there is one truth. A screen can set its own
policy with `screen:set_width_policy(policy)`.

## Text helpers

| Function | Purpose |
| --- | --- |
| `unicode.clusters(s)` | iterator: `cluster, start_byte, end_byte` |
| `unicode.split(s)` | array of clusters |
| `unicode.len(s)` | number of clusters |
| `unicode.property(cp)` | grapheme break property |
| `unicode.incb(cp)` | Indic conjunct break property |
| `unicode.width(cluster, policy)` | cells of one cluster |
| `unicode.strwidth(s, policy)` | cells of a string |
| `unicode.truncate(s, maxw, policy)` | cut without splitting clusters |
| `unicode.fit(s, width, align, policy)` | truncate or pad |
| `unicode.slice(s, startw, maxw, policy)` | display-column substring |

`termlib.utf8` remains for raw code point work and `termlib.wcwidth` for the
low-level per-codepoint approximation used by legacy call sites.

## Wide-grapheme handling in the renderer

A wide cluster occupies a lead cell plus a continuation cell. Overwriting
either half clears both. Clipping refuses the half outside the region. Tests
cover CJK, combining marks, ZWJ families, variation selectors, regional
indicators, Indic conjuncts, decomposed Hangul, invalid UTF-8, clipping,
overwriting and column slicing.

## Known limitations

- Width is a terminal convention; some terminals render emoji or ambiguous
  characters differently. Use the policy.
- No emoji keycap/flag-specific width heuristics beyond the rules above.
- `wcwidth` (legacy helper) is still an approximation; `unicode` is the
  authoritative module.
