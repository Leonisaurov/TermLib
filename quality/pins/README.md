# Campaign pins

`<profile>.pin` (shell `KEY=VALUE` lines) fixes the exact commits a campaign
audits. The workflow sources
the file of the profile being run (see `.github/workflows/quality.yml`) and
exports the values as `PRODUCT_REF`, `LUANC_REF` and `INTEROP_REF`; the
provenance record names the pin file and its SHA-256, so a run can never be
confused with a run at another revision.

Without a pin file a run follows the branch tips and is **exploratory**.

## Three independent categories (never mixed)

1. **Historical baseline** - the Q2 pins (`quality/reports/*.json` committed
   with their campaign): what was known then. It is never overwritten by a new
   campaign.
2. **Latest exploratory revision** - a moving tip. A program that reaches a
   later stage before failing is *progress*, not a passed test.
3. **Pinned publication candidate** - one commit per component, with its own
   campaign run. Only this category can be accepted, and only with its pinned
   run green.

## Rules

- One commit per component, written in full (never a branch name).
- Optional `OFFICIAL_MODES` ("strict", "dynamic" or both) selects the
  official-suite modes of the campaign; strict is the AOT contract, dynamic is
  Native Dynamic.
- Update a pin only with a new commit and a new tag; an old tag keeps the pins
  of its own commit.
- A pin is not an acceptance: the candidate's run decides.
- Corrected findings stay in the mandatory set: a pinned candidate that
  regresses one is NEW.
