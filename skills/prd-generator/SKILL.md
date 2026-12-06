---
name: prd-generator
description: Creates a PRD (product requirements document) for a feature that has none yet in dev/docs/prd/, as a single or modular PRD depending on scale. Use when the feature and screens are settled and a spec document is needed to hand to the dev team, or when the user says "write a PRD". To check an existing PRD use /prd-reviewer; for the implementation plan that follows a PRD use /dev-docs-generator.
---

# PRD Generator

## Handling the input

| Invocation context | Behavior |
|----------|------|
| Called from orangekit-planner with enhanced requirements | Build the PRD on those (skip the Step 2 collection) |
| Called directly by the user via `/prd-generator` | Collect from the user directly in Step 2 |
| Anything else | Collect only what is missing |

## Core workflow

Copy this checklist into your reply and tick it off as you go.

```
- [ ] 1 Search existing PRDs
- [ ] 2 Collect requirements
- [ ] 3 Decide the mode
- [ ] 4 Generate the PRD (S or M)
- [ ] 5 Save
- [ ] 6 User confirmation
```

### Step 1: Search for an existing PRD and decide

Search `dev/docs/prd/` by feature name and keyword. If a related PRD exists, **do not create a new one** —
propose an update and hand off to prd-reviewer.

### Step 2: Input ledger → questions → FR

**The ledger comes first.** Put the input you received — a planning document, a design bundle, the conversation — into one table **without omission**, then ask, and pull the FRs from the ledger.
Three PRDs built from the same input diverged to 166 · 203 · 124 FRs (2026-11), and the cause was not the quality of the questions but a scope that was "written only as far as it was read".
**An exclusion is a decision — a blank cell is undecided.**

| Column | Content |
| --- | --- |
| Input unit | One planning-document table-of-contents item · one design-bundle screen id · one user utterance — the source of the rows is the planning document's table of contents and the design bundle's screen list |
| Source | file path · page (section) · screen id |
| Handling | `FR-nnn` (several joined with `·`) or `Excluded: <reason>` — **no blanks** |
| Question | the number of the question asked of the PO because of that row, `-` if none |

- Location: a single PRD uses template §7, a modular PRD uses `shared/input-ledger.md` (the phase documents only reference the ledger)
- **A Figma URL is an input row too** — put the design file (URL) you were given on the ledger as a row. If the bundle (`dev/docs/design/figma/*/manifest.json`) does not exist yet,
  **extract it first with `/figma-asset-extractor` before building the ledger** — the screen-id rows and the screen elements (values · wording · buttons) come from the bundle's screen documents.
  A PRD written without a bundle covers only "what was read". If the bundle was received outside the standard place, read it where it is
- **Go down to the elements of a screen** — a design-bundle screen row does not hang only the screen name on an FR. Pull out the **values · wording · buttons (actions)** visible on that screen,
  write which FR's acceptance criteria each one is in, and if none, add it to an FR or close it with `Excluded: <reason>`. A run that hung a group of screens on a group of FRs
  dropped screen elements — the nutrients of a list row, an achievement banner, the destination screen of a notification — with no requirement behind them (2026-12). A sentence that only lists several values
  ("Title: A / B / C") states the condition for **when it is which value**
- **For what you cannot use, change only the source — keep the screen** — if an external capability (a recognition model · a device sensor · an outbound send) cannot be used because of the environment or the schedule,
  replace only the **source of that value** (user input · a mock value · a fixed table). The design's screens · displayed items · buttons stay in the FR as they are. A run that turned the constraint into a feature
  removal ("recognition is unavailable, so no result screen") had its lowest screen against the design in exactly that place. Write `Substituted: <what by what>` on the substituted FR,
  and take out a screen or an element only with `Excluded: <reason>` + a user decision
- Ask **one topic at a time, pointing at a ledger row** — "§3.2 referral reward: what is the reward on a duplicate signup?". Do not ask what the ledger already filled in
  (the same principle as the four entry-condition states). Write the answer straight into the ledger's handling column and the FR's acceptance criteria
- Ask only when the items below are still empty after reading the ledger:

| Item | Example question |
| --- | --- |
| Problem definition | Who is inconvenienced, and by what |
| Goals / non-goals | What is being done this time and what is explicitly not |
| Core features | Can it be compressed to three or fewer Musts |
| Constraints | Technical, schedule, and cost constraints |

### Step 3: Decide the PRD mode

| Condition | Mode | Output |
|------|------|--------|
| Two or more Phases / more than 20 FRs / cross-domain | **Modular** | prd-overload + Phase Sub PRDs + Shared |
| None of the above | **Single** | One PRD file |

### Step 4-S: Generate a single PRD

Follow the form of `assets/prd-template.md` **exactly** (a strict template). **Every run must produce the same structure** —
add a section the template does not have only when the user asks for it.

### Step 4-M: Generate a modular PRD

- `prd-overload.md`: overall summary + the Phase list + dependencies between Phases
- `phases/phase-N-<name>.md`: template §3-§5 repeated per Phase
- `shared/`: shared data model · vocabulary · `input-ledger.md` (the Step 2 ledger). **One place is the original, the rest reference it** (no duplicated description)

### Step 5: Save the files

- Single: `dev/docs/prd/prd-<feature-name>.md`
- Modular: overload + phases/ + shared/ under `dev/docs/prd/<feature-name>/`

### Step 6: Confirm with the user

Present a generation summary (mode · FR count · Must count · open-question count · **ledger row count and exclusion count**) and get it confirmed. If the ledger has a blank handling cell, do not take confirmation.
If the PRD is edited after confirmation, point the user to prd-reviewer's "verification after edits".

## Using the project context

When generating the PRD, consult `CLAUDE.md`, `dev/docs/`, and `.claude/rules/`. Read the template `assets/prd-template.md` in Step 4.
