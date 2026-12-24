# Integration ledger (G14)

One row per front. "Verified checkpoint" means its own CI is green at that
exact commit and, for the integrated tree, the four contract modalities and
the native distribution also passed there. A branch tip whose CI is red is a
candidate, never a checkpoint.

| Front | Agent responsibility | Source branch | Exact source commit | Last independently verified checkpoint | Runtime signature / ABI | Outstanding dependencies | Integration readiness | Known limitations |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **TermLib / LuaMake / Studio (integration)** | product, LuaMake, Studio, distribution, integration contract | `integration/g10-luanc` (PR #1) | `ab7bb60` (then the G14 Studio round) | `ab7bb60`: G10 integration 51478937079, matrix 51478937037/51478943539, Quality lab workflow 51478943446, luanc 51478943475 all success | integrated compiler subtree = LuaNC `978df44` + 3 integration patches (`emit.lua` runtime search, `luanc_rt.c` sibling compiler, `pty_apps.py` torn-path); **DYNABI 5** (`luanc-dynamic-5`); runtime signature `a2196fc9fa193f59`, header `e053f7989797ee44` | Quality Lab Q10 on the new head; an Interop green checkpoint for G14.2 | **validated** (conventional alpha approved by Q5/Q9; native distribution accepted) | QA-021 (environment: lua-language-server missing from PATH in the lab's g11 step; reproduced); QA-020 probe fixed, lab re-execution pending; native launcher, LuaNC and LÖVE Native outside the alpha claim |
| **LuaNC compiler** | compiler, runtime, ABI, official suite | `feat/lua-native-compiler` (PR #3) | `02223a0` (G12.6 candidate) | `978df44`: luanc 51424255080 + matrix 51424255103 green | **DYNABI 5**; upstream runtime signature `8afbff04b0be6792` (differs from the integrated one by the two integration patches; modules are never shared across trees) | `02223a0`'s `luanc` run 51476303995 fails native differential (gcc) and ASan+UBSan; next green checkpoint required before any further merge | **none pending** (no new green checkpoint since `978df44`, which is merged) | Q9: AOT strict 9/32, Native Dynamic 15/32; QA-003/023/025/026/031/032/033/035/036 per Q9 |
| **Interop / LÖVE Native** | native SDK, authentic LÖVE engine, AOT registry, packaging | `feat/luanc-interop` (PR #4) | `4bcb547` | `9e300d8` (last green; SDK approved in its own scope in Q4/Q6; Q9: not verified) | branch is still **DYNABI 4**; must rebase onto a `978df44`-family runtime (DYNABI 5) before integration | mandatory CI green (matrix 51483378488 fails Bionic; `luanc-interop` 51483378532 in progress; recent LOVE Windows jobs red); rebase to DYNABI 5 | **not ready**; the LuaMake front-end (`luamake love check`) already validates their example manifests and the contract is documented (`docs/love-native.md`) | LÖVE Native experimental; L3/thread APIs not implemented; no independent lab execution yet |
| **Quality Lab** | independent conformance verdicts, gate, pins | `feat/quality-lab` (PR #2) | `2b18ee9` (Q9) | Q9 report and verdicts consolidated | n/a | Q10 pinned to the new integration head and to `978df44` (not to the moving compiler tip); QA-021 re-run with the server actually on PATH | independent gate available | Q9: conventional alpha APROBAR CON CONDICIONES (QA-021); native launcher, LuaNC AOT strict, Native Dynamic rejected; Interop not verified; LÖVE Native rejected as experimental |

## Rules kept

- Only a consolidated, green checkpoint is merged; tips are not chased.
- Nothing from another front's worktree is touched; sources are read through
  `git show`/`git archive` of the remote branch.
- Independent verdicts and pins belong to Quality Lab and are not edited
  here; this ledger records them as observed.
- The integrated compiler is the merge of the checkpoint plus the minimal
  integration patches; it is never presented as byte-identical to upstream.
