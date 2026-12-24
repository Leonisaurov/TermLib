# Integration handoff — Product Engineering integration

Branch: `integration/g10-luanc`. This is the resumable integration summary;
exact component identity, CI evidence, security status and blockers live in
[INTEGRATION_LEDGER.md](INTEGRATION_LEDGER.md), release gates in
[RELEASE_READINESS.md](RELEASE_READINESS.md), and exact CI runs/archive
hashes in `PRODUCT_PROVENANCE.md` (excluded from archives). Nothing is merged
into `main`, no tag/release/publication has been created.

## Done in this integration round

1. **Integrated the validated Product Engineering candidate.**
   - Validated branch head: `feat/product-engineering`
     `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` (code
     `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4`), own CI green at
     `2c3eefa`: `matrix` `51666706397` (10/10) and `G10 integration`
     `51666712992` (4/4).
   - Integration merge: `0653e0166f60a2e0653483137c042b5bd3c8baeb` (`--no-ff`
     over base `79b4cc0f843703625baf041d4576785b3799e7db`; tree identical to
     `2c3eefa`).
   - Integration-only packaging fix:
     `3e18505f14dca1268539ac8b974103df0bfa9984`: exclude generated
     `compile_commands.json` basenames from source archives (the product
     branch's `394355f6...`/420-file hash was contaminated by ignored
     `examples/reference/*/compile_commands.json` files), add a probe in
     `tests/dist_product.py`, ignore `termlib-native-*.tar.gz` in conventional
     package checks, and assert in `g10.yml` that archive `SHA256SUMS` stay
     identical after reference-app/budget steps.
   - Compiler subtree unchanged vs `79b4cc0`: **DYNABI 6**
     (`luanc-dynamic-6`), integrated runtime `e15efcb726b4e995`, header
     `ce4f032c1d64eb6c`.
2. **Reconciled documentation.** Updated
   `INTEGRATION_LEDGER.md`, added `RELEASE_READINESS.md` and
   `HANDOFF_INTEGRATION.md`, updated `Q13_PRODUCT_VALIDATION_REQUEST.md`
   (repin requirement), `distribution.md`, `PRODUCT_BUDGETS.md`,
   `testing.md`, `SECURITY_BOUNDARIES.md`, `pending.md`,
   `HANDOFF_PRODUCT_ENGINEERING.md`, historical G14 handoff/readiness notes
   and `CHANGELOG.md`; product branch record preserved as historical.
3. **Regenerated distribution provenance.** Archives are rebuilt from the
   clean integrated tree with the fix; exact final sizes/member counts/SHA-256
   are in `PRODUCT_PROVENANCE.md`, and the old product hash is marked
   historical/not clean-tree.
4. **Q13 coordination handoff documented.** Quality Lab's observed
   `q13.pin`/`q13-security.pin` (origin `a1a8bbb`) name
   `PRODUCT_REF=133a110` (pre-stabilization) and LuaNC `LUANC_REF=b9ef892`.
   Q13 must repin the product to the integrated commit (`0653e01` +
   `3e18505`) before Q13 can accept the transactional installers; Q13
   security keeps LuaNC `b9ef892` as its separate pin.
5. **Evaluated subsequent candidates without integrating them.**
   - **LuaNC** `feat/lua-native-compiler` tip `c50acb9` (implementation
     `b9ef892`, CI fix `f75dd7a`): own CI green at `f75dd7a` (`luanc`
     `51665295924`, `matrix` `51665295841`); `c50acb9` runs were
     queued/in progress at observation. Not independently accepted:
     Q12/Security Lab confirmed SEC-007 (High) and SEC-008 (Medium) at
     `007d5f4`; Q13 Security Lab is evaluating `b9ef892` with no verdict;
     Strict AOT and Native Dynamic remain REJECTED. Not integrated.
   - **LÖVE Android** `feat/love-android-native` docs head `2107035`, code
     `aa51255`: owner handoff complete in `docs/ANDROID_NATIVE.md` on that
     branch; owner CI `love-android` run `51664101263` and `matrix` run
     `51664101285` green at `aa51255` (x86_64 API 34 emulator native +
     conventional, native APK audits, metrics comparison). No independent
     Quality Lab validation, no physical ARM64 device run, no ARM64 emulator
     claim, no coroutine+JNI probe, no release keystore policy. Not integrated
     and not part of any release claim.

## Verified evidence available now

- Product branch CI at `2c3eefa`: `matrix` `51666706397` **success**,
  `G10 integration` `51666712992` **success** (distribution job includes
  `dist_product.py`, `reference_apps.py`, `native_install_check.py`, 45
  budgets; native-distribution job includes reference via `luanc-run`).
- Local integration checks after fix `3e18505`:
  `python3 tests/dist_product.py` — all checks pass (including the
  generated `compile_commands.json` exclusion probe).
- Integrated head CI runs and exact clean-tree archive hashes are recorded in
  `PRODUCT_PROVENANCE.md`; check there for the authoritative result of the
  pushed integration head.
- Historical Q9/Q11/Q12 evidence remains unchanged; Q9 product `2c4f2f8`
  (DYNABI 4), Q11 focused at `eb797c0` (DYNABI 6 + Interop, Linux x86-64),
  Q12/Security at standalone LuaNC `007d5f4`.

## Pending external work (actionable handoffs, no polling needed)

1. **Quality Lab (Q13 owner):** repin `quality/pins/q13.pin` and
   `q13-security.pin` product revision from `133a110` to the integrated
   candidate containing merge `0653e01` + fix `3e18505`; run the Q13 product
   audit against that tree; record a separate historical report with exact
   candidate, commands/evidence, per-scope result and confirmation Q9/Q11/Q12
   and SEC-007/SEC-008 status are unchanged. Qualify the archive fix
   (clean tree, packaging before/after `reference_apps.py`). Do not claim
   compiler acceptance from product Q13.
2. **LuaNC owner + Q13 Security Lab:** complete Q13 security/sanitizer
   evidence for remediation `b9ef892` (or a successor pinned explicitly);
   publish a clean green owner CI checkpoint and completed handoff closing/
   addressing SEC-007, SEC-008, SEC-001–003/006, QA-003/035/036,
   `errors:46`/`gc:122`. Until an independent gate approves, Strict AOT and
   Native Dynamic stay rejected and the compiler is not integrated.
3. **LÖVE Android owner + Quality Lab:** obtain independent validation of
   the `aa51255`/`2107035` handoff; run the exact ARM64 APK on a physical
   device and attach logcat/screenshots/save/dumpsys evidence; add the
   coroutine+JNI-backed LÖVE API probe and controlled release keystore
   policy if publication is proposed. Until then it remains unintegrated and
   experimental.
4. **Release owner:** after Q13 acceptance on the integrated tree and green
   integrated CI, decide whether to authorize merge to `main`, a version tag
   and publication (none authorized/performed here). At a release tag,
   regenerate archives from the tagged tree and record final hashes.

## Reproduction commands (light/local; heavy builds stay in CI)

```sh
python3 tests/dist_product.py                 # clean archives, installers, upgrade, concurrency
lua5.4 tools/dist.lua package                 # reproducible conventional archives
lua5.4 tests/run.lua                          # 781 passed expected
python3 tests/reference_apps.py               # greeter + tasks; LuaNC SKIP without compiler
python3 tools/check_product_budgets.py --repeat 2   # 45 budgets (CI recommended)
# full mandatory validation: GitHub Actions G10 integration + matrix on the pushed head
```

Do not merge into `main`, create tags, publish releases, weaken gates or
modify another front's branch without explicit owner authorization.
