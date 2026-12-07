# The three dev document templates (plan · context · tasks)

## Contents

- plan.md — approach · impact radius · verification path · rule-placement table · test-strategy table
- context.md — SESSION PROGRESS · decision record
- tasks.md — Scope · FR mapping · screen map (if a bundle exists) · slices (including the brief lines; if a bundle exists, W0 design system is the first slice)
- Slice rules · exception: a wide refactoring

## plan.md

```markdown
# Plan: {feature name}
- Source document: {PRD path, or "none (straight to Reversible)"}
- Reversibility class: {verdict + the path that justifies it}

## Approach
{How it will be implemented — 3-7 lines. If alternatives were considered, one line each on why they were rejected}

## Impact radius
| File/domain | Nature of the change |
| --- | --- |

## Verification path
{How you will know it worked — build/test/manual check commands. If `commands.verify` in `orangekit.config.json` exists, that}

## Rule-placement table
<!-- For each business rule, which layer enforces it. A rule in two layers means one layer is a copy. If it is empty, the rules get scattered across handlers -->
| Rule | Enforcing layer (DB constraint / domain pure function / service / handler) | File |
| --- | --- | --- |

## Test-strategy table
<!-- For each layer, what test form proves it — a slice's "Completion evidence" points at a row of this table -->
| Layer | Test form | File path convention |
| --- | --- | --- |
| domain | pure-function unit test, no DB | `domain/<module>.test.ts` |
| service · route | real-DB integration (`app.inject` etc.) | |
| screen | component · E2E | |
```

## context.md

```markdown
# Context: {feature name}

## SESSION PROGRESS (append-only — do not overwrite earlier records)
- {YYYY-MM-DD} {what was done / what is next / what is blocked}

## Decision record
| Decision | Rationale | Date |
| --- | --- | --- |
```

## tasks.md

```markdown
# Tasks: {feature name}

## Scope — required
- In: {what this work touches}
- Out: {what it does not touch — prevents scope creep}

## FR mapping — required when a PRD exists
<!-- List every FR id in the PRD. Which slice, endpoint (screen), and test satisfies each FR — no cell may be empty for the work to be done — /completion-review cross-checks it.
     "The tests are green" is not a completion condition. Finishing without implementing an FR written in the PRD is a failure observed repeatedly. -->
| FR | Slice | Endpoint / screen | Test |
| --- | --- | --- | --- |
| FR-{id} | S1 | | |

## Screen map — required when a design bundle or MASTER.md exists
<!-- Every bundle screen (manifest.json screens · screens/**.md · MASTER pages/) as a row. Screens you will not build get `excluded: reason`.
     Blank rows and missing screens are cross-checked by /completion-review and design-sync.sh --bundle, and if the table itself is missing the end-of-turn gate blocks.
     One of two deliverables built from the same bundle finishing with elements such as a check-in and a podium missing is an observed failure. -->
| Screen id · name | Route · component | Status (todo / done · compared YYYY-MM-DD / excluded: reason / missing elements: …) |
| --- | --- | --- |
| {id} {name} | {/route} | todo |
<!-- The canonical status notation is the "Elements inside a screen" row of `.claude/rules/ui-design.md` §0 — the end-of-turn gate counts a "done" with no comparison record, and `todo`, as unfinished.
     The first token of the first cell is the screen id (the bundle manifest's / screen document's Figma id as it is) — the evidence line of `/design-conformance` attaches to the row by this id. -->

## Live functions — required when a design bundle exists
<!-- What do the device, OS and external functions the design showed as pictures (capture · a map · identity verification · sharing …) open as in the product? Fill it in by going through PRD §3.2 and the screen documents together.
     `conformance.sh assets` cross-checks it: does product code call the API you wrote · does the proof file exist · is the example picture unused on screen. If none apply, one row `| none | - | - | - |`.
     To drop one, write `excluded: <reason> (user decision YYYY-MM-DD)` in the third cell — a device missing from the verification environment is not a reason. -->
| Place (screen id · what it does) | Example picture (bundle file, - if none) | What is actually called | Proof (test file) |
| --- | --- | --- | --- |
| {id} {what it does} | `{file}` | `{API}` | `{path}` |

## Slices
<!-- Cut each slice vertically — through schema, API, UI, and tests, so it demonstrates behavior by itself.
     Cutting one layer horizontally (all the models, then all the APIs) leaves nothing to show in between. -->

### W0. Design system (only when a bundle or MASTER.md exists — the first slice)
- Read first: `tokens.json` (or MASTER.md) · the bundle README · `.claude/rules/ui-design.md` §0
- What works when it is done: tokens are generated into one theme place, the token fonts load as web fonts, and the icon · image pipeline uses the bundle assets. The input kinds that appear in the design (text · date · select · phone number …) exist as working shared components
- Completion evidence: `design-sync.sh --bundle` token · font checks pass · `ui-probe` fonts that fail to load 0
- [ ] tokens -> theme generation · [ ] font loading · [ ] icon · image paths · [ ] shared input components (the whole frame is the pressable area · an icon inside the frame does its job)

### S1. {slice title}
- Blocked by: none — can start immediately
- Read first: {the rule cards and skills that own the files this slice will create or edit — the output of `security-check.sh --owning <path…>` · for a screen slice, this slice's screen document (`screens/…md`) and preview PNG path for each screen, and that screen's row of PRD §3.1 Screen behavior — a subagent reads only what is written here}
- Reversibility class: {Reversible / Costly / Irreversible — decided by path. For Costly or above, the completion evidence must carry a review record}
- What works when it is done: {what becomes functional from the user's point of view}
- Contract: {only when both sides are in play — which row of wire-contract.md §4 it uses}
- Completion evidence: {the test file path per layer (a row of the plan.md test-strategy table) · for Costly or above `Review: orangekit-reviewer <date>` · the demo path · for a screen slice, `/design-conformance` — the comparison evidence line of this slice's screen + the screen map row `done · compared <date>` + `ui-probe` 0 defects (including the result of actually pressing the inputs) · 0 occlusions + the path of a journey test that checks the Screen behavior rows by **pressing the place the user presses**}
- [ ] {task item — with a clear completion condition}

### S2. {slice title}
- Blocked by: S1
- What works when it is done: {…}
- [ ] {…}

### S{last}. Integration verification · close (always when there are two or more slices — the last slice)
- Blocked by: every slice before it
- Reversibility class: Reversible (verification) — a fix that comes out of here follows the class of the slice it belongs to
- What works when it is done: everything is checked again **after** the last fix, anything out of line has been fixed, and the work is closed
- Completion evidence: the full test suite · a re-run log of the browser journeys (after the last fix) · `/design-conformance` over everything — `conformance.sh status --closing` 0 defects (the **latest** comparison evidence line of every row has exit code 0) · `conformance.sh assets` 0 defects (evidence line `@assets … 0` — including the cross-check of the "Live functions" table) · the composite PNG handed once to `orangekit-reviewer` (design lens), Important and above fixed, then compared again · a build that succeeds without the input bundle · the `/completion-review` result (the FR cross-check table · review records · document cross-check — Step 4.5 of that skill is canonical)
- [ ] re-run the full verification (in an empty environment) · [ ] full screen-map comparison with `/design-conformance` — fix the screens that are out of line · [ ] build without the input bundle · [ ] show plan.md "Check exclusions" to the reviewer · [ ] `/completion-review` — fix the reported unimplemented and unreviewed items and run it again
```

### Slice rules

| Rule | Content |
| --- | --- |
| Vertical | Cut thinly through every layer, not one layer. When it is done it must be **demonstrable and verifiable on its own** |
| Size | **As much as fits in a single fresh context**. If it exceeds that, split it |
| Blocked by | Name the slices that must be finished before this one starts. If none, write "none" |
| Read first | Read it **when you start** the slice (not at session start — the closer to the point of writing, the better the rules are kept). If it is empty, the prior-knowledge gate sends the write back once right before the write |
| Contract | A slice that adds a new endpoint writes five things in its contract row — an idempotency key for side-effect mutations · `limit` + cursor on lists · uniform filter names · every possible 4xx/5xx declared · batch for bulk writes (`.claude/rules/backend-design.md`) |
| Brief | **The slice block is the subagent brief.** With two or more slices the main session is an orchestrator (routing card P4) — hand each slice's block (read first · contract · reversibility class · completion evidence) to a subagent as it is, and main itself does only contract · integration · verification. Do not write a different brief on the fly |
| Completion evidence | Tick the box **only after the completion-evidence line is filled**. A Costly-or-above slice is finished only when it has a `Review: <reviewer> YYYY-MM-DD` line — without it the end-of-turn gate sends it back as "unreviewed" |
| Journey tests | The journey tests in the completion evidence follow "The flow seam ends where the user sees the result" in `/test-driven-development` (through to the screen where the result shows · one datum outside the boundary) |
| Check exclusions | If you drop anything from a lint, accessibility, contrast or render check, write the rule · screen · reason in plan.md "Check exclusions". An exclusion that is not written down does not exist — one run switched off the contrast check itself and let unreadable tab text pass. Dropping one element with a reason is fine, but **dropping the "whole screen comparison" because of the environment (no browser · network) is not** — install the tool, and if that fails leave it open and report it as "blocked" |
| Last slice | With two or more slices put **Integration verification · close** last. If verification is scattered inside the implementation, nobody "looked at the whole again after the last fix" — both runs ended with this step left undone |
| Preparatory work | If a prefactor makes the implementation easier, put it in as the **first slice** |
| Inner order | Follow "the inner order of a single feature" in `workflow-routing.md` — contract → mock UI verification → backend → remove the mock. Do not restate it here |
| Done | "Demonstrable on its own" **does not mean demonstrable on top of a mock** — if the mock this slice stood up in place of the contract is still there, it is not done. Permanent test doubles such as payments or email do not count |

**The task order is a frontier** — any slice whose blockers are all finished can be picked up.
The numbering is dependency order, not mandatory order.

### Exception: a wide refactoring is not cut vertically

Work where **one mechanical edit breaks thousands of call sites at once** — renaming a column, changing a shared type —
cannot land any vertical slice green. Do not force it into a tracer bullet; arrange it as
**expand → migrate → contract**.

| Stage | Content | Blocked by |
| --- | --- | --- |
| ① Expand | Add the new shape **next to the old one** — nothing breaks | none |
| ② Migrate | Move call sites in blast-radius units (per package, per directory). The old shape is still there, so CI is green after every batch | ① |
| ③ Contract | Delete the old shape once the remaining call sites reach zero | every batch of ② |

If even a batch cannot be green on its own, keep the order but share an integration branch and
promise green **only at the final integration and verification slice**.
