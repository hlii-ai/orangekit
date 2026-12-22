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
- Shared run: {the build, start and stop commands, each in backticks, plus the address. "none" if there is nothing to start} — build and start happen once per source state, and subagents use this address (they do not start their own). Only tests that change global state (the clock, production data) use their own DB. If you delegate slices in parallel with git worktrees, write that on the line as "worktree" — screen slices build and start in their own worktree (own port · own DB · rebuild only when the source changes, stop only your own) and go as far as comparison and flow tests, slices with no screen go only as far as tests, and the integrated start is done once by the main session after the merge using the commands above
- Intermediate artifacts location: {a path outside the repository that survives a cut session} — generator scripts, logs, comparison results. `/tmp` disappears when the session is cut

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
- Format: 2

## Scope — required
- In: {what this work touches}
- Excluded: {what it does not touch — prevents scope creep}

## FR mapping — required when a PRD exists
<!-- List every FR id in the PRD. Which slice, endpoint (screen), and test satisfies each FR — no cell may be empty for the work to be done — /completion-review cross-checks it.
     "The tests are green" is not a completion condition. Finishing without implementing an FR written in the PRD is a failure observed repeatedly. -->
<!-- If PRD §3.1 has state rows (FR-316.empty · .added …), each of those ids gets a row too — the evidence is a test that actually produced that state and checked it.
     For operator data, .empty · .added start from an empty DB with no demo, put the data in through the admin path, and check it on the user screen -->
<!-- **Every id a PRD table defines in its first cell gets one row, whatever its prefix** — not only features: decisions that span several screens (X- : language · notation · lock · retention) · device behavior (D-) · non-functional requirements (NFR-) · invariants (INV-) are requirements too.
     The stop gate cross-checks the PRD's id set against this table's first cell and counts what is missing as a "Plan gap" (questions Q- and rows whose content is none are excluded). run11: the display language (X-12) was not in the plan, so the web screens kept the language drawn in the design -->
<!-- **Every F- (field) and R- (rule) id of the PRD §3.4 behavior table gets a row too**, in the first cell (PRD form 2). Test cell = the path of a test that proves that field or rule **from the user's side** (input -> what the user sees) —
     "asserts only disabled" is not proof. If it is server-only and has no screen, it is a test that proves the server response. Exclusions are the same `excluded: … — reason` as the other rows. -->
<!-- If an FR's acceptance criteria in the PRD have two or more numbered items (`1) 2) 3)`), **one row per item** `FR-{id}/{k}` — the test that proves that item is the test cell. A group `FR-119/1,2,3` is accepted only when one row's test cell proves every item; `FR-119/*` is not accepted. An item you will not do: `excluded: FR-119/2 — reason`. The stop gate does not cross-check it (PRD form 2) — these rows are a record of the plan. -->
| FR | Slice | Endpoint / screen | Test |
| --- | --- | --- | --- |
| FR-{id} | S1 | | |
| FR-{id}/1 | S1 | | |
| FR-{id}.empty | S1 | | |
| F-{id} | S1 | | |
| R-{nn} | S1 | | |
| X-{nn} | S1 | | |

## Field components — required when the PRD §3.4 has a field dictionary (F- rows)
<!-- Make one component file per field (F-), and every screen that uses the field **imports that component** — redrawn per screen, one screen blocks the input and another does not.
     Component = 1 source file path, screens that use it = a list of paths (comma-separated). A field with no screen (server-only) gets `n/a: <reason>`.
     The 4th column `Catalog` = the catalog item id the component implements (conformance reads only the first three cells). W0 builds the component from the item's guide-pack recipe (the pack's common-fields · common-ui resources) and moves the item's acceptance scenarios (`<id>.<n>`) into tests — **a test name starts with the scenario id** (`phone.3 · violation …`; `conformance.sh fields` checks that the scenario ids of the items the PRD attached are in the test files · a scenario you will not build goes in tasks.md as `excluded: <id>.<n> — <reason>`) — for a stack with no recipe, implement it directly from `${CLAUDE_PLUGIN_ROOT}/guides/catalog/<id>.md`.
     `conformance.sh fields` (which `assets` runs along with it) cross-checks: is there a row · does the component file exist · does a screen source exist and import the component · is there an unused component. -->
| Field | Component | Screen sources that use it | Catalog |
| --- | --- | --- | --- |
| F-{id} | `{src/…/component.tsx}` | `{src/…/screen.tsx}`, `{…}` | {the PRD's `Catalog: <id>` as it is · - if none} |

## Shared components — required when there are two or more screens
<!-- An interface shared by several screens is **one component · one look · one behavior** — built per screen, even a back button differs in look and behavior from screen to screen.
     From the shared elements of behavior-contract "Interaction quality baseline", the ones this product has become C- rows: C-back (header row · back button · edge swipe) · C-close (close a modal · sheet) ·
     C-tabbar · C-toast (notification) · C-empty (empty state) · C-loading · C-error (error · retry) · C-confirm (leave · delete confirmation) · C-code-input (PIN · OTP) …
     If PRD §3.1 has a stacked-screen · step-flow `.nav`, C-back (or C-header) is **required**; if it has a modal · sheet `.nav`, C-close (or C-modal · C-sheet) is.
     `conformance.sh fields` cross-checks it the same way as the field components, and reports a screen that built its own back button instead of importing the shared back component as a defect. -->
| Component | Component file | Screen sources that use it | Catalog |
| --- | --- | --- | --- |
| C-back | `{src/…/BackHeader.tsx}` | `{src/…/screen.tsx}`, `{…}` | back-header |

## Screen map — required when a design bundle or MASTER.md exists
<!-- Every bundle screen (manifest.json screens · screens/**.md · MASTER pages/) as a row. Screens you will not build get `excluded: <basis>` (`PRD <id>` · `decision YYYY-MM-DD "<user's words>"` · `scope: <text>` · `mismatch: A ↔ B → the chosen one` — an exclusion with no basis · explanatory text is unfinished. A draft · variant of another screen names that screen's id and closes through that screen's comparison).
     Blank rows and missing screens are cross-checked by /completion-review and design-sync.sh --bundle, and the stop gate looks for a conformance pass record (`conformance.sh compare`) per bundle screen — not at the text in the table. `excluded: <basis>` is only for a screen you will not build — a same-appearance variant of the same route is `same screen: <representative id>` (it closes only through the representative's latest comparison record).
     One of two deliverables built from the same bundle finishing with elements such as a check-in and a podium missing is an observed failure. -->
| Screen id · name | Route · component | Status (todo / done · compared YYYY-MM-DD / same screen: <representative id> / excluded: <basis> / missing elements: …) |
| --- | --- | --- |
| {id} {name} | {/route} | todo |
<!-- The canonical status notation is the "Elements inside a screen" row of `.claude/rules/ui-design.md` §0 — the status in the table is text — the stop gate looks not at the table but at the pass record in conformance.log per screen (`same screen:` goes by the representative's record).
     The first token of the first cell is the screen id (the bundle manifest's / screen document's Figma id as it is) — the evidence line of `/design-conformance` attaches to the row by this id. -->

## Live functions — required when a design bundle exists
<!-- One row per row of PRD §3.2 — the first cell is that row's ID. What is called is set by the PRD and this table does not restate it (editing here does not change the promise).
     `conformance.sh assets` reads that row of the PRD and cross-checks it: does product code call the API written there · does the proof file exist · is the example picture unused on screen.
     If none apply, one row `| none | - | - |`. Dropping one is done in the PRD row (`Excluded: decision "<user's words>" YYYY-MM-DD`) — a device missing from the verification environment is not a reason.
     The cross-check is per identifier (`getUserMedia(…)` is looked up as `getUserMedia`, `<video …>` as `<video`). A tag that could stand in for another function (`<input` · `<button` …) must be there exactly as the PRD wrote it, attributes included — so that a file picker cannot replace the camera. -->
| PRD row (D-nn · what it does) | Example picture (bundle file, - if none) | Proof (test file) |
| --- | --- | --- |
| D-01 {what it does} | `{file}` | `{path}` |

## Asset exclusions — only when there are design pictures you do not use
<!-- A picture a screen document points at but the product does not use. If there is a basis, `conformance.sh assets` counts it as passing — do not write a whole screen as an exclusion (that screen was implemented).
     The basis takes one of four forms: `PRD <id>` (the ID of the PRD table row that removed that element) · `decision YYYY-MM-DD "<user's words>"` (a quoted quote — the quote must exist in a user-utterance row of the PRD ledger or a §6 `decision:` line) ·
     `Scope: <text>` (the text is inside the `- Excluded:` line of "Scope" above) · `Mismatch: <A> ↔ <B> → <chosen>` (the inputs disagree with each other).
     Write the picture as the whole bundle path, and the screen ids for every screen that requires the picture (several, comma-separated) — if any requiring screen is missing, it is still an unused picture on that screen -->
| Picture (bundle path) | Screen id | Basis |
| --- | --- | --- |
| `{assets/…}` | {id} | {basis} |

## Usage test — required when there are screens
<!-- The flow definition is `usage-flows.json` in the same folder (this document only points at it). One `flows[]` entry per flow of PRD §3.1 (id = the flow's FR id), with mistake paths inserted between the steps of the normal path —
     mistake paths are derived from the violation · fix scenarios of the `Catalog: <id>` item of the F-/C- rows (if it is not in the catalog, behavior-contract "Interaction quality baseline"). Format · running: ui-ux-design skill real-env-checks.md §2.
     For every FR · F- id of the PRD, the stop gate checks that a flow covering that id passes under `usage-test.sh --settled` (the latest line · the hash of that flow · the run record) — it blocks if a line is missing or is fail, that flow changed, or the id is not covered (`excluded` is not covering). -->
| Flow id | Mistake paths (catalog item · scenario id) | Run |
| --- | --- | --- |
| {FR-001} | {phone.3 wrong value · fix …} | usage-test.sh passes |

## Slices
Whoever finishes a slice turns on its checks — only boxes whose completion evidence exists, and only those boxes if just part is done (in a worktree, this file on your own branch). Do not attach a "status" sentence in place of a check.
<!-- Cut each slice vertically — through schema, API, UI, and tests, so it demonstrates behavior by itself.
     Cutting one layer horizontally (all the models, then all the APIs) leaves nothing to show in between. -->

### W0. Design system (only when a bundle or MASTER.md exists — the first slice)
- Read first: `tokens.json` (or MASTER.md) · the bundle README · `.claude/rules/ui-design.md` §0
- What works when it is done: tokens are generated into one theme place, the token fonts load as web fonts, and the icon · image pipeline uses the bundle assets. The input kinds that appear in the design (text · date · select · phone number …) exist as working shared components. If the PRD §3.4 has a field dictionary, **one field component per field (F-)** (the component file of the "Field components" table) and **one shared component (C-) per shared interface** (the "Shared components" table) are built here together with the visual components — the screens of later slices import those components and do not build the same thing again
- Completion evidence: `design-sync.sh --bundle` token · font checks pass · `ui-probe` fonts that fail to load 0
- [ ] tokens -> theme generation · [ ] font loading · [ ] icon · image paths · [ ] shared input components (the whole frame is the pressable area · an icon inside the frame does its job) · [ ] field components (one per F- — block at input · immediate notice · down to the way to fix it; a `Catalog:` item is built from the recipe and its acceptance scenarios are moved into tests) · [ ] shared components (C- — back header · close · tab bar · notice · empty state · error · confirm. Every screen uses only these)

### S1. {slice title}
- Blocked by: none — can start immediately
- Read first: {the rule cards and skills that own the files this slice will create or edit — the output of `security-check.sh --owning <path…>` · for a screen slice, this slice's screen document (`screens/…md`) and preview PNG path for each screen, and that screen's row of PRD §3.1 Screen behavior — a subagent reads only what is written here}
- Reversibility class: {Reversible / Costly / Irreversible — decided by path. For Costly or above, the completion evidence must carry a review record}
- What works when it is done: {what becomes functional from the user's point of view}
- Contract: {only when both sides are in play — which row of wire-contract.md §4 it uses}
- Completion evidence: {the test file path per layer (a row of the plan.md test-strategy table) · for Costly or above `Review: orangekit-reviewer <date>` · the demo path · for a screen slice, `/design-conformance` — the comparison evidence line of this slice's screen + the screen map row `done · compared <date>` + `ui-probe` 0 defects (including the result of actually pressing the inputs) · 0 occlusions + the path of a journey test that checks the Screen behavior rows by **pressing the place the user presses**}
- [ ] {task item — with a clear completion condition} · {for a screen slice} [ ] `/design-conformance` — this slice's screens (by whoever built them, on the stack they ran)

### S2. {slice title}
- Blocked by: S1
- What works when it is done: {…}
- [ ] {…}

### S{last}. Integration verification · close (always when there are two or more slices — the last slice)
- Blocked by: every slice before it
- Reversibility class: Reversible (verification) — a fix that comes out of here follows the class of the slice it belongs to
- What works when it is done: everything is checked again **after** the last fix, anything out of line has been fixed, and the work is closed
- Completion evidence: `full verification @ <commit>` (if the source changes after that commit, this cell is unfinished again) · the full test suite · a re-run log of the browser journeys (after the last fix) · the usage test — the latest `usage-test.sh` line is pass for every flow (after the last edit of the screen sources) · `/design-conformance` over everything — `conformance.sh status --closing` 0 defects (the **latest** comparison evidence line of every row has exit code 0) · `conformance.sh assets` 0 defects (evidence line `@assets … 0` — including the cross-check of the "Live functions" · "Asset exclusions" · "Field components" · "Shared components" tables) · the composite PNG handed once to `orangekit-reviewer` (design lens), Important and above fixed, then compared again · a build that succeeds without the input bundle · the `/completion-review` result (the FR cross-check table · review records · document cross-check — Step 4.5 of that skill is canonical)
- [ ] re-run the full verification (in an empty environment) · [ ] `conformance.sh status --closing` 0 defects — compare only the screens the slices left with `/design-conformance` and fix them · [ ] build without the input bundle · [ ] show plan.md "Check exclusions" to the reviewer · [ ] `/completion-review` — fix the reported unimplemented and unreviewed items and run it again
```

### Slice rules

| Rule | Content |
| --- | --- |
| Vertical | Cut thinly through every layer, not one layer. When it is done it must be **demonstrable and verifiable on its own** |
| Size | **As much as fits in a single fresh context**. If it exceeds that, split it |
| Blocked by | Name the slices that must be finished before this one starts. If none, write "none" |
| Read first | Read it **when you start** the slice (not at session start — the closer to the point of writing, the better the rules are kept). If it is empty you learn the rules late and rewrite — `security-check.sh --owning` finds the paths (a lookup only, it blocks nothing) |
| Contract | A slice that adds a new endpoint writes five things in its contract row — an idempotency key for side-effect mutations · `limit` + cursor on lists · uniform filter names · every possible 4xx/5xx declared · batch for bulk writes (`.claude/rules/backend-design.md`) |
| Brief | **The slice block is the subagent brief.** With two or more slices the main session is an orchestrator (routing card P4) — hand the subagent **only the slice id and the path of tasks.md**, and the one who takes it reads the block in its original text. Do not copy or summarize the block (an unverified premise got in where it was copied — 2026-12). Main itself does only contract · integration · verification |
| Completion evidence | Tick the box **only after the completion-evidence line is filled** — the moment tasks.md is edited, the same judgment as the end check tells whether the screens of a checked slice (the screen ids · preview files the block points to) have comparison evidence and the FR-mapping features of that slice have a passing usage test. A Costly-or-above slice is finished only when it has a `Review: <reviewer> YYYY-MM-DD` line — without it the review was skipped (the stop gate does not look, so keep this line yourself) |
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
