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
decision log first and write the PRD from those — a guess in a note becomes the "basis" of the next document, and the guess beats the original (case: `docs/lessons.md` 2026-12-07).

1. If you were given a Figma URL and there is no bundle (`manifest.json`), extract it first with `/figma-asset-extractor`. If the bundle is outside the standard place, read it where it is.
   If the bundle has a `conflicts.md` (a table of input conflicts), read it and move each row into a PRD conflict / `[question]` candidate — for a difference in input structure, the recommendation (the description with the most functions) becomes the single F- definition for every screen (linked to a catalog item), and a mixture of languages is settled by one `Display language:` line. Ask the person once, as one bundle, and proceed with the recommendation until the answer. Write a row's `CF-xxxx` id as it is in one of: a §6 `[question]` line · a `decision:` line · a §3.4 row (prd-lint L8 counts a missing id as a defect)
   Turn a PDF · HTML input into text that keeps the page · section numbers **once** and put it in `dev/docs/input-text/` (outside the PRD folder — it is a copy of the input, not a PRD) — the ledger cites that place, and the next step does not extract the original again
2. **Ledger** — put every input into one table without omission. Rows are planning-document table-of-contents items · bundle screen ids · tech-stack items · user utterances, and the handling is one of three — `FR-nnn` · `Excluded: input <the place where that input said to drop it>` · `Excluded: decision <user's words> YYYY-MM-DD` (a blank is undecided).
   The **runtime assets** the input documents use (images · sounds · models · animations · fonts · data files) are rows too — if the input has one, that file — **what the design draws is in the bundle, so it is in the input** (including the worn look · a chosen combination · a picture drawn per state; write the bundle path as the row's source). If not, one of two: an asset whose look the input fixes but whose file in that format is missing (a 3D model · an animation · a combination the design does not draw) is an **asset to receive** (`[question]`); otherwise make it with the generation · conversion tools in the environment and mark it `made from the input`. For an asset to receive, set the place it will arrive (path · name · format) and prove the behavior with a test stand-in in that place — a missing asset never changes the format or the way it is drawn.
   It lives in template §7 for a single PRD, `shared/input-ledger.md` for a modular one
3. **FRs and screen behavior** — if there are screens, read [references/behavior-contract.md](references/behavior-contract.md) first, then move the visible values · wording · controls of each screen into
   acceptance criteria and template §3.1 · §3.2. A sentence that only lists values ("A / B / C") states when it is which
4. **§3.4 behavior table** — from the input, pull the fields (data · input form) and the rules (length · format · policy) and write the field dictionary and the rule table. For shared functions (phone · email · login · address · PIN · date · select · back · close · permission …), look up **only the elements the product has** in the item table of `${CLAUDE_PLUGIN_ROOT}/guides/catalog/INDEX.md`, read only that item file, and write `Catalog: <id>` on the F-/C- rows — an F- row that is a candidate (phone · email · password …) but does not use one must write `No catalog: <reason>` (L7b) (fill the details the input does not state from the item's spec · scenarios, and if the input differs, the input wins). Fill an element that is not in the catalog from the defaults of behavior-contract "Interaction quality baseline" and write `Assumption (quality baseline: <type>)` as the basis. If it collides with the input, `[question]`. The defaults only decide how an element that exists behaves — do not build a function that is not in the input. Write the way out of each screen (back · close · step move) on that screen's row of §3.1 too, from the "Navigation · back · close" default of the same table — even when the input does not say, according to the screen's nature (stacked screen · modal · step flow · tab root)
   - Settle the **display language** as one, the majority language of the input, write it on the `Display language:` line, and put wording in another language into a `[question]`
   - If the same data is drawn differently from screen to screen, take the description with the most functions as the recommendation and raise a `[question]`
   - Numeric rules go in the rule table (R-) and the FR body points at the R- id. The **stack pins** table copies the versions of the stack input as they are (no "latest")
5. If there is a lot, **hand out rows of the ledger** — whoever takes them calls this skill and writes the result of 2 · 3 · 4 directly into their own Phase document, and does not delegate again

**The only source is the input the user gave.** A document an AI wrote is not a source. The state of the input decides what to write:

| The input | What goes into the PRD |
| --- | --- |
| says it, in words or in a picture | As it is — the source is that place (file · section · screen id). Do not narrow it or swap it for another function |
| does not say | What that kind of service usually does — `Assumption: <what was decided> — basis: <why>`. Do not ask row by row |
| says two different things | First look for a **design that satisfies both** (e.g. "the server approves payment" ↔ "ordering works offline" -> queue on the device and the server approves once connected). Only when there is none, pick the one that records it as a decision on that topic — `Conflict: <A> ↔ <B> → <chosen>`. Deleting a function is not resolving a conflict |
| is not supported by the environment you build and verify in | The product stays as the input says — the environment is not a source of requirements. Only the **response** of an external service with no contract or key is mocked at the integration boundary (`Substituted: …`); with no device or network, change how it is verified. **The platform the stack set is input too** — if it settled on native screens, build native even if it cannot be run in this environment (moving it to the web is narrowing). Verification splits in two: unit tests · type checks · a bundle build in this environment, and screen checks where a simulator · device exists |
| should be left out this time | If the user said so, `Excluded: decision <words> YYYY-MM-DD`. If the AI wants to drop or change it (risk · cost · difficulty), raise it in §6 as an `[owner]` item and **build it as the input says in the meantime** — building only a substitute path (web fallback · external link · mock) is not "building it", it is narrowing. Write the risk in §6 "Pre-launch risks" |

**The AI decides only two things** — what the input does not say (`Assumption:`) and, in a conflict, a design that satisfies both. It does not decide to reduce or drop what the input said (`[owner]`).

**Ask a person about what would split the implementation if you decided it yourself** — a conflict with no design that satisfies both, two readings of the same sentence, a value not in the input whose scope · cost · legal meaning is large. Write it in §6 as `[question]` with options · a recommendation · "until answered", and:

| Situation | What to do |
| --- | --- |
| A conversation session (a question tool exists and a person answers) | After the ledger is done, ask **once, as a bundle** — up to 4 at a time, the recommendation as the first option, each question readable on its own. Do not ask row by row. Close the answer with `decision:` and put it in the ledger as a user-utterance row |
| A non-conversation session · no answer | Proceed with the recommendation (leave it as an `Assumption:` · an open `[question]`) — neither stop nor skip. List it in the completion report, and let the briefing of the next conversation session ask first |

Do not ask what the input answers or what that kind of service usually does (`Assumption:`).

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
- `phases/phase-N-<name>.md`: the template's top line (`Status: Draft`) and §3-§6 repeated per Phase (including §3.1 Screen behavior · §3.2 device functions · §3.4 behavior table)
- `shared/`: shared data model · vocabulary · `input-ledger.md` (the Step 2 ledger). **One place is the original, the rest reference it** (no duplicated description)

### Step 5: Save the files

- Single: `dev/docs/prd/prd-<feature-name>.md`
- Modular: overload + phases/ + shared/ under `dev/docs/prd/<feature-name>/`

### Step 6: Review → confirm with the user

A PRD you just wrote is a draft. Run `/prd-reviewer` until it reads `Status: Reviewed YYYY-MM-DD`, then present a summary (mode · FR count · ledger row count and exclusion count · what was settled by default · open `[question]` · `[owner]` items · pre-launch risks)
and get it confirmed. The "defaults" in the summary hold only what was chosen in a conflict and the assumptions — an open `[owner]` item is shown separately as a list. Do not stack design or plans on a Draft PRD.

## Using the project context

When generating the PRD, consult `CLAUDE.md`, `dev/docs/`, and `.claude/rules/`. Read the template `assets/prd-template.md` in Step 4.
