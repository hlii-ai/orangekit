---
name: dev-docs-generator
description: Creates the dev doc set (plan, context, tasks) in dev/active/ just before implementation, breaking the work into phases and a checklist. Use right after the PRD is settled, before starting a feature, extension, or refactoring that will span several sessions, or when asked for "an implementation plan" or to "break the work down". For tidying docs after implementation is done, use /completion-review.
---

# Dev Docs Generator

A skill that creates the dev docs (plan, context, tasks) in the `dev/active/` folder.

## Handling the input

| Invocation context                                       | Input                         | Behavior                                        |
| -------------------------------------------------------- | ----------------------------- | ----------------------------------------------- |
| Called from orangekit-planner with a PRD path            | PRD file path + requirements  | Generate the dev docs against the PRD           |
| Called directly by the user via `/dev-docs-generator` (refactoring, etc.) | User requirements only | Generate from project analysis alone, no PRD |
| A PRD already exists                                     | The `dev/docs/prd/` path      | Find the existing PRD automatically and use it  |

## Workflow

Copy this checklist into your response to show progress.

```
- [ ] 1 Decide whether it is needed and the document scope
- [ ] 2 Check existing dev/active and archive
- [ ] 3 Contract (if both sides), create the three docs, Read first per slice
- [ ] 3.5 Design review (if there is a Costly-or-higher slice)
- [ ] 4 User confirmation + artifact verification
```

### Step 1: Identify the work type and decide the document scope

**Decide whether it is needed at all first**: if the work finishes in one session, do not create a workspace
(reversibility.md — "only when it spans sessions"). Continue below only when it spans sessions:

| Work type | Documents to create |
| --- | --- |
| New feature (PRD exists) | plan + context + tasks |
| Refactoring/extension | plan + tasks (context once decisions start accumulating) |
| Bug fix (multi-session) | tasks only |

### Step 2: Check for existing documents

If the same slug already exists in `dev/active/`, update the existing documents instead of creating new ones.
If a similar piece of work exists in `dev/archive/`, point to it as a reference.

### Step 3: Create the folder and documents

**When both sides are in play, the contract comes before the slices.** If this work builds both the frontend and the backend from scratch,
pull steps 1 and 2 of "the inner order of a single feature" in `workflow-routing.md` forward to here — read the screen × field table
(service plan Step 4-4, or pull it from the screens section of the PRD if there is none) and write `dev/docs/api/wire-contract.md`.

- For the form, use the **§0-§5 section titles and the "contract values only in lists and table rows" rule** from
  `${CLAUDE_PLUGIN_ROOT}/skills/stack-guide-generator/assets/wire-contract.template.md` as they are. That file's preamble (isolated guide
  generation, gate comparison) and its `exampleDomain` instruction are for guide generation, so do not carry them over. Fill in §6 auth
  surface only when the backend does its own authentication.
- **If it already exists, do not rewrite it** — add only this feature's entities, endpoints, and error codes to §0 and §4.
- The domain model is covered to the logical level by contract §0 plus the screen × field table.
- **If the feature creates or changes tables**, make the first item of the backend slice in tasks.md
  "DB design `dev/docs/database/<slug>.md` → migration". Write the physical design into that document,
  table by table — writing a design from your head straight into the migration means no rule card reaches it
  (a `paths:` card comes up only when read). The moment you write to that path, the `data-modeling` card is summoned.

Create them in `dev/active/<slug>/` using the three forms in `assets/doc-templates.md`.
`assets/doc-templates.md` is a strict format. The **Scope** section of tasks.md is mandatory — orangekit-reviewer checks compliance with Scope.

**If the input has a Figma URL but there is no bundle, call `/figma-asset-extractor` first** — the screen map table and "Read first" are filled by reading the bundle
(a document written without a bundle leaves the table empty, so screen conformance cannot be done). If the bundle was **received outside the standard place (`dev/docs/design/figma/*/`)**, do not treat it as
absent — use it where it is: pass `--bundle <directory>` to the commands.

**If a design bundle (`dev/docs/design/figma/*/manifest.json`) or a `MASTER.md` exists**, fill the "Screen map" table in tasks.md with every bundle
screen (screens you will not build get `excluded: <basis>` (`PRD <id>` · `decision YYYY-MM-DD "<user's words>"` · `scope: <text>` · `mismatch: A ↔ B → the chosen one` — an exclusion with no basis · explanatory text is unfinished. A draft · variant of another screen names that screen's id and closes through that screen's comparison)), and make the first slice W0 design system (tokens -> theme · font loading · asset paths).
Put that screen's `screens/**.md`, the **preview PNG path**, and `tokens.json` in each screen slice's "Read first" — reading the bundle README and obeying it
differed in an observed failure, so point at the files to read slice by slice. The "Completion evidence" of a screen slice is the comparison evidence of `/design-conformance`
(the S1 · last-slice lines of the template) — the first cell of a screen map row must start with the bundle's screen id so the evidence attaches to the row. The last slice's completion evidence includes
the asset audit's evidence line (`conformance.sh assets` — latest line exit code 0) and one design-lens pass by the reviewer. "Check exclusions" may drop individual elements with a
reason, but **it cannot drop the "whole comparison" because of the environment (no browser and the like)**.

**If a design bundle exists, fill in the "Live functions" table too** — go through PRD §3.2 and the bundle's screen and image lists together, and for every device, OS or external function
the design drew as a picture, write the API that will actually be called and the test that proves it (how to judge: `${CLAUDE_PLUGIN_ROOT}/skills/prd-generator/references/behavior-contract.md`). Shared input components
(text · date · select · phone number …) are built once in W0 and screens use them — a PRD `Catalog: <id>` item has its acceptance scenarios from `${CLAUDE_PLUGIN_ROOT}/guides/catalog/<id>.md` moved into tests, and the component is built from the pack recipe (`common-fields.md` · `common-ui.md`) —
input fields built anew per screen that could not be pressed is an observed failure.

**If there are screens, define the usage-test flows too** — make `dev/active/<work>/usage-flows.json` in this step (if it is made after the implementation, the test gets fitted to the implementation). Put one `flows[]` entry per flow of PRD §3.1 (`id` = that flow's FR id),
and **derive the mistake paths from the violation · fix scenarios of the `Catalog: <id>` item of the F-/C- rows** (`${CLAUDE_PLUGIN_ROOT}/guides/catalog/<id>.md`; for an input not in the catalog, behavior-contract "Interaction quality baseline"). File format · running:
`${CLAUDE_PLUGIN_ROOT}/skills/ui-ux-design/references/real-env-checks.md` §2; put "usage-test.sh passes (latest line)" in the completion evidence of the last slice. The stop gate checks, for every FR · F- id of the PRD, that the latest line of a flow covering that id is a pass —
without this file, or with an id no flow covers (`excluded` is not covering), finishing is blocked. The skeleton is pulled from the PRD by `usage-test.sh --scaffold --prd <PRD>` — fill in only the selectors · values.

For each slice, fill in **Read first** — pass the file paths that slice will create or edit to
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/security-check.sh" --owning <path…>` and the rule cards and skills that own them come out, (it is only a lookup and blocks nothing — do not write a copy of that judgement by hand). Read them when you start the slice,
and you will not learn a rule late in the middle of writing and have to rewrite. Do not read them all at session start —
the farther they are from the point of writing, the more the rules get buried.
- The paths are **not only code** — also include the design and contract documents (`dev/docs/**`) and the migrations that slice will edit.
  If the cards that own documents (doc-dependency · data-modeling) are missing, the write is sent back the moment a document is written (benchmark B5: 3 of the 5 stage-4 send-backs)
- The `/skill` lines in the output are **not something to read but something to invoke with the Skill tool** — if you read only the cards and skip the skill, the first new source file
  is sent back (benchmark B5: 3 cases of `/test-driven-development`)

Group the checklist into **vertical slices** — each slice cuts thinly through every layer so it can be demonstrated on its own,
fits into a single fresh context, and declares its predecessor slices under `Blocked by`. A wide refactoring is
the exception to this rule and is arranged as expand → migrate → contract. The form and the criteria are in the template file.

### Step 3.5: Design review — when there is a Costly-or-higher slice

Before implementation, launch `orangekit-reviewer` through three lenses — correctness · security · reversibility — to review the plan · tasks · contract · schema documents,
reflect the findings in the documents, and then **have the same reviewer confirm again that they were reflected** (resolved / partial / unresolved). A design defect is cheapest to fix in the document — the run
that was told to do this step closed 39 of 45 findings before implementation, and the run without the instruction went into implementation with no design review. Leave one line in plan.md:
`Design review: <date> · resolved n · remaining …`.

### Step 4: Confirm with the user

Present the list of generated documents plus the approach summary from the plan, and get it confirmed. If the run is one that no human answers, proceed without waiting for confirmation, but write that fact in plan.md.

## Artifact verification

After generating, check the items below, fix any that fail, and check once more. If they still fail, report to the user — this is a structural check, so repeating the same fix gives the same result, and a remaining failure is a problem with the template or the input.

- Do the three documents have the template's required sections?
- Does tasks.md have a Scope section?
- Does each slice state `Blocked by`, and does one slice fit into a single fresh context?
- If the work touches both frontend and backend, does `dev/docs/api/wire-contract.md` exist with this feature's endpoints in §4?
- Is the plan's verification path an executable command?
- Does each slice have `Read first` (if the `--owning` output is empty, "none") — was it computed with the `dev/docs/**` paths that slice will edit included?
- Does each slice have `Reversibility class` and `Completion evidence` lines — does the test path in the completion evidence match a row of the plan.md test-strategy table?
- Does the FR mapping table have a row for **every id a PRD table defines, whatever its prefix**? — decisions that span several screens (X-) · device behavior (D-) · non-functional requirements (NFR-) also need a slice and a test from the user's point of view (stop gate "Plan gap" · run11: the display-language decision was not in the plan)
- Does the FR mapping table have the numbered items of the PRD acceptance criteria (`1) 2) 3)`, for an FR with two or more) as `FR-n/k` rows, one each? (a group `FR-n/1,2,3` only when each item is proved · no wildcard · what is not done is `excluded: FR-n/k — reason`)
- If there are two or more slices, is the last slice "Integration verification · close" (full re-verification · FR cross-check · full screen-map comparison with `/design-conformance` · `/completion-review`)?
- If a design bundle exists, is there a "Live functions" table — look again through the screen documents for pictures that read as capture · a map · an OS window · another app's screen, and check that no row is missing (if there are none, one "none" row)
- If a design bundle or `MASTER.md` exists, does the "Screen map" table have as many rows as the bundle has screens, and is the W0 slice the first slice (`design-sync.sh --bundle … --tasks` reports "0 screens missing from the table"), and does each screen slice have the screen document and preview PNG in "Read first" and `/design-conformance` in "Completion evidence"?
- Does plan.md have the rule-placement table and the test-strategy table (for work with business rules, is the placement table non-empty)?

## Reference documents

- Document templates: [assets/doc-templates.md](assets/doc-templates.md) — read it in Step 3
- Contract form: `${CLAUDE_PLUGIN_ROOT}/skills/stack-guide-generator/assets/wire-contract.template.md` — do not keep a copy
- Existing active work: `dev/active/` · archive: `dev/archive/`
