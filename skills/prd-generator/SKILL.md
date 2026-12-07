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
- [ ] 2 Input → ledger → FR
- [ ] 3 Decide the mode
- [ ] 4 Generate the PRD (S or M)
- [ ] 5 Save (Status: Draft)
- [ ] 6 Review → user confirmation
```

### Step 1: Search for an existing PRD and decide

Search `dev/docs/prd/` by feature name and keyword. If a related PRD exists, **do not create a new one** —
propose an update and hand off to prd-reviewer.

### Step 2: Input → ledger → FR

**Analyzing the input is this step.** Go **straight** from the input you received (planning document · design bundle · tech stack · conversation) to requirements. Do not produce analysis notes or a
decision log first and write the PRD from those — a guess in a note becomes the "basis" of the next document, and the guess beats the original (2026-12: seven screen analyses left before this skill
was loaded, settled a map as a fixed picture and a country picker as a single entry, and the PRD cited those notes as its source).

1. If you were given a Figma URL and there is no bundle (`manifest.json`), extract it first with `/figma-asset-extractor`. If the bundle is outside the standard place, read it where it is
2. **Ledger** — put every input into one table without omission. Rows are planning-document table-of-contents items · bundle screen ids · tech-stack items · user utterances, and the handling is `FR-nnn` or
   `Excluded: <reason>` (a blank is undecided). It lives in template §7 for a single PRD, `shared/input-ledger.md` for a modular one
3. **FRs and screen behavior** — if there are screens, read [references/behavior-contract.md](references/behavior-contract.md) first, then move the visible values · wording · controls of each screen into
   acceptance criteria and template §3.1 · §3.2. A sentence that only lists values ("A / B / C") states when it is which
4. If there is a lot, **hand out rows of the ledger** — whoever takes them calls this skill and writes the result of 2 and 3 directly into their own Phase document, and does not delegate again

**The only source is the input the user gave.** A document an AI wrote is not a source. The state of the input decides what to write:

| The input | What goes into the PRD |
| --- | --- |
| says it, in words or in a picture | As it is — the source is that place (file · section · screen id). Do not narrow it or swap it for another function |
| does not say | What that kind of service usually does — `Assumption: <what was decided> — basis: <why>`. Do not ask row by row |
| says two different things | The wider one if it holds both; if they cannot stand together, the one that records it as a decision on that topic — `Conflict: <A> ↔ <B> → <chosen>`, also listed in §6 |
| is not supported by the environment you build and verify in | The product stays as the input says — the environment is not a source of requirements. Only the **response** of an external service with no contract or key is mocked at the integration boundary (`Substituted: …`); with no device or network, change how it is verified |
| should be left out this time | `Excluded: <reason>` — taking out a screen · an element · a function is the user's decision |

Ask the user only when the problem definition · goals/non-goals · core features · constraints are still empty after reading the ledger. With nobody to answer, write `Assumption:` and continue.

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
- `phases/phase-N-<name>.md`: the template's top line (`Status: Draft`) and §3-§6 repeated per Phase (including §3.1 Screen behavior · §3.2 device functions)
- `shared/`: shared data model · vocabulary · `input-ledger.md` (the Step 2 ledger). **One place is the original, the rest reference it** (no duplicated description)

### Step 5: Save the files

- Single: `dev/docs/prd/prd-<feature-name>.md`
- Modular: overload + phases/ + shared/ under `dev/docs/prd/<feature-name>/`

### Step 6: Review → confirm with the user

A PRD you just wrote is a draft. Run `/prd-reviewer` until it reads `Status: Reviewed YYYY-MM-DD`, then present a summary (mode · FR count · ledger row count and exclusion count · what §6 settled by default)
and get it confirmed. Do not stack design or plans on a Draft PRD — the stop gate looks at the status of the PRDs this session wrote.

## Using the project context

When generating the PRD, consult `CLAUDE.md`, `dev/docs/`, and `.claude/rules/`. Read the template `assets/prd-template.md` in Step 4.
