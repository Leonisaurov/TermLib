# Security remediation and re-verification workflow

This is the documented cycle for an open Security Lab finding (`SEC-xxx` or
an inherited QA finding). The Security Lab never edits an owner branch and
never marks a fix from source inspection alone.

1. **Report and pin** — record the finding in `../reports/SECURITY_FINDINGS.md`
   with ID, severity, affected component, exact revision, defensive
   reproduction, trust boundary, raw evidence path and owner request in
   `../reports/SECURITY_REMEDIATION_REQUEST.md`. Create a new immutable pin
   (for example `quality/pins/q13-security.pin`); never overwrite an
   historical pin or evidence directory.
2. **Owner remediation** — the component owner fixes the defect on its own
   branch and publishes a new commit with a green owner CI checkpoint and a
   request for re-validation. The request names the exact implementation
   commit, docs commit and expected ABI/runtime/header identities.
3. **Independent execution** — Quality Lab dispatches the focused profile in
   GitHub Actions against the materialized pin. For runtime/JIT findings:
   both clang and gcc ASan+UBSan at `-O0` across dynamic tests, cache tests,
   runtime matrix, fuzz, JIT harness and the triage matrix, preserving raw
   stdout/stderr. For product/installer findings: adversarial manifest,
   installer, process and PTY checks plus the product suites and budgets.
4. **Triage and classification** — compare with historical evidence:
   - `FIXED/VERIFIED` only when the targeted reproducer and the full focused
     gate pass at the new pin with no sanitizer diagnostic;
   - `STILL OPEN` when the reproducer fails or a sanitizer diagnostic remains
     (source changes or a green unrelated CI job do not close it);
   - `PARTIAL` when only part of the documented hardening surface changed
     (record the remaining gap and keep the finding open or downgrade with a
     reason).
5. **Close the loop** — update `SECURITY_FINDINGS.md`, the revision security
   assessment and the handoff with exact run/job IDs, artifact names, raw log
   paths, measurements and a verdict that separates Strict AOT, Native
   Dynamic, security, performance and ecosystem acceptance. Any fix touching
   generated code or the runtime repeats the blocking criteria in
   `RELEASE_BLOCKING_CRITERIA.md`.
6. **Regression discipline** — keep the reproducer in the mandatory suite;
   never relax assertions, hide a sanitizer finding in a baseline, or treat
   an unsanitized pass as memory-safety evidence. A clean round does not
   close intermittent semantic findings (QA-003/QA-035/QA-036) without a
   cause or zero-rate proof.
