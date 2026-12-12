# PRD: {feature name}

- Date: {YYYY-MM-DD} · Status: Draft · Mode: {single | modular} · Format: 2
- Related documents: {service-plan · research paths, or "none"}

## 1. Problem definition

- **Who**: {the users affected}
- **What is painful**: {the current pain point}
- **Why now**: {why it is urgent}

## 2. Goals and non-goals

| Goals (doing this time) | Non-goals (explicitly not doing) |
| --- | --- |
| {stated measurably} | {the point is to prevent scope creep} |

## 3. Functional requirements

| ID | Requirement | Priority | Acceptance criteria |
| --- | --- | --- | --- |
| FR-001 | {a concrete requirement} | Must | {GWT or a checklist} |

### 3.1 Screen behavior

<!-- Required if there are screens. Controls · live areas · data are all rows (a repeated element gets one shared row); decoration is not listed. How to judge: references/behavior-contract.md of prd-generator
     Data is one row per state — the ID is the FR id plus a suffix. Suffixes the machine reads: .empty (0 items) · .added (after the operator adds) · .ended (taken down · period over) · .admin (the path the operator uses to add).
     A data(operator) element always has .empty · .added rows, and if there is even one such element there must be an .admin row (permission · audit record · posting period · edit · take down).
     Each screen has one .nav row (prd-lint L6): the State cell = the screen's nature (tab root · stacked screen · modal · sheet · step flow), the happens cell = the ways out (back button · edge swipe · system back · close · unsaved-input confirmation).
     If the input does not say, use the defaults of behavior-contract "Navigation · back · close", and the source is `Assumption: quality baseline (navigation)`. -->
| ID | Screen | Element | Kind | State | What is seen · what happens (including cancel · invalid value · unavailable state) | Source (input place / usual / Assumption: basis / Conflict: A ↔ B → chosen) |
| --- | --- | --- | --- | --- | --- | --- |
| FR-001 | {screen} | {element} | {control / live area} | - | {what happens} | {source} |
| FR-002.empty | {screen} | {element} | {data(user) / data(operator) / data(reference) / data(external)} | 0 items | {what is seen on the empty screen} | {source} |
| FR-002.added | {screen} | {element} | data(operator) | after the operator adds | {what appears on the user screen} | {source} |
| FR-001.nav | {screen} | Exit path | control | {stacked screen} | {back button (left of the header row) · left-edge swipe · system back -> previous screen, input · scroll kept} | {Assumption: quality baseline (navigation)} |
| FR-003.admin | {admin screen · API} | {element} | control | - | {who adds, edits and takes down · permission · audit record · posting period} | {source} |

### 3.2 Device and platform functions

<!-- One row each if a screen's job needs a device or the OS, "none" if not. A device missing from the verification environment is not a reason to leave it out.
     The ID starts with D- and is unique across the whole PRD — the tasks.md "Live functions" table and conformance.sh assets read this row by that ID (change the header line `ID | Job | Screen | Calls` and they cannot read it). To drop one, write `Excluded: decision "<user's words>" YYYY-MM-DD` in the "Calls" cell — both the quoted quote and the date -->
| ID | Job | Screen | Calls (what is actually called) | On denial · non-support | How to verify without a device |
| --- | --- | --- | --- | --- | --- |
| D-01 | {job} | {screen} | `{API}` | {alternative} | {method} |

### 3.3 Data sources

<!-- Where the data shown on screens comes from in each environment. Production is the baseline — demo · mock · test values exist only in the development · test settings, and the production settings do not have that key -->
| Data | Who fills it | Starting point in production | Development · test environment |
| --- | --- | --- | --- |
| {terms · code tables} | reference | put in at deploy (idempotent command) | the same |
| {notices · products} | operator | 0 items — the operator adds them (FR-003.admin) | demo rows (with a source label) can be put in by a dedicated command |

### 3.4 Behavior table

<!-- Required in form 2. Headings of an English document: `### 3.4 Behavior table` · `Display language: <language>` · field dictionary header `ID | Data | Input | Blocked at input | Shown immediately | Correction | Disabled reason | Rules | Screens` · rule table header `ID | Rule | Enforced at | User message | Server response | Basis`.
     If there is no user input at all, one line `none: <reason>` instead of the tables. Fields · rules come from the input; for shared functions (phone · email · login · address · PIN · date · select · submit · list · permission) fill the details the input does not state from behavior-contract "Interaction quality baseline", and write `Assumption (quality baseline: <element type>)` as the basis. Do not build a function that is not in the input.
     A shared-function item ends its `Input` cell with `Catalog: <id>` (several: comma-separated) — the id is an item of `guides/catalog/INDEX.md` (prd-lint L7) and its "screens that use it" must exist in §3.1 · the FRs of this PRD (do not attach it to an element the product does not have). A field row that shows a catalog cue (phone · email · password …) but does not use one writes `No catalog: <reason>` in the same cell (prd-lint L7b). The back · close · tab bar · notice · state rows of §3.1 also write it in the `Source` cell, like `Catalog: back-header`.
     Do not leave blocked-at-input · shown-immediately · correction empty (if none, `n/a: <reason>`). The rules cell is a comma-separated list of R- ids or `-`. Enforced at = input · immediate · submit · server, comma-separated. Basis = an input place marker | Assumption (quality baseline: <element type>) | Decision "<quote>" YYYY-MM-DD.
     Numeric rules (length · range · count) go in the rule table, not in the FR body, and the FR points at the R- id. -->
Display language: {language}

| ID | Data | Input | Blocked at input | Shown immediately | Correction | Disabled reason | Rules | Screens |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F-{id} | {data} | {keypad · one line · select} · Catalog: {phone etc. · omit if not applicable} | {character kinds · length · keyboard} | {when · where it is shown} | {how to fix it while keeping the input} | {the reason shown when disabled · - otherwise} | R-01 | {screen id · route} |

| ID | Rule | Enforced at | User message | Server response | Basis |
| --- | --- | --- | --- | --- | --- |
| R-01 | {rule} | input, immediate | {the message the user sees} | {status code · error code} | {plan §n.m / Assumption (quality baseline: <element type>) / Decision "<quote>" YYYY-MM-DD} |

### Stack pins

<!-- Copy the versions of the stack input as they are (`latest` · * is not a pin). Target = a package name, Pin = a shape like ~57 · ^19 · 57 · 57.x · 0.86. The end-of-turn gate cross-checks it with package.json -->
| Target | Pin | Basis |
| --- | --- | --- |
| {package name} | {~57} | {the place in the stack input} |

## 4. Non-functional requirements

| ID | Category | Criterion | Measurement |
| --- | --- | --- | --- |
| NFR-001 | {performance/security/accessibility} | {a numeric threshold} | {how it is measured} |

## 5. Reversibility class notes

| Area | Class | Rationale |
| --- | --- | --- |
| {e.g. schema change} | {Irreversible/Costly/Reversible} | {the path that decides it} |

## 6. Open items

<!-- What must be closed before implementation — decisions left while writing and findings from the review both live here. Close one with [x] and the chosen value. At 0 [ ] among the ordinary items, change the status at the top to `Reviewed YYYY-MM-DD · Seal <number>`.
     An [owner] item = a proposal to drop a function · screen · element that the input decided, as a whole. It is closed only by the user's answer (`→ decision: <user's words> YYYY-MM-DD`). While it is open, that function is **built as the input says** (building only a substitute path is narrowing) — so an open [owner] item does not block the status -->
- [ ] {what diverges — the two readings · recommendation}
- [ ] [question] {what diverges — conflict · ambiguity} — options: {A} · {B} — recommend: {A} ({reason}) — until answered: proceed with {A} (assumption)
- [ ] [owner] {what is proposed to drop · the reason · the scope built in the meantime}
<!-- [question] = something where the inputs say different things or the input is ambiguous, so deciding it yourself would split the implementation. Ask a person (right away if there is someone to answer, otherwise at the start of the next conversation session).
     When the answer comes, close it as `[x] [question] … → decision: "<answer>" YYYY-MM-DD` and put that answer in the §7 ledger as a user-utterance row. Until the answer comes, proceed with the recommendation — do not stop or skip -->

### Pre-launch risks

<!-- What the launch decision needs, such as legal · data rights · cost · unverified figures. A risk is not a reason to cut scope — build the function (leaving a place to swap) and the user makes the call. "none" if there are none -->
| Risk | Source | FR it touches | What to do before launch |
| --- | --- | --- | --- |
| {e.g. commercial-use terms of an external API not checked} | {input place} | FR-{id} | {get permission or replace it} |

## 7. Input ledger

<!-- One row per input received (planning-document table-of-contents item · design-bundle screen id · stack-document item · user utterance), without omission. /prd-reviewer and prd-lint check it.
     The handling cell is one of three: an FR/NFR id (one that exists in this PRD) · `Excluded: input <place> <what that input said to drop>` · `Excluded: decision "<user's words>" YYYY-MM-DD`. No other reason can drop anything — build it.
     The place of `Excluded: input` is written as a location marker — a § · page · p. with a number · a screen id (123:456) · an input sentence copied in quotes · a backtick path. The bare word "input" is not a place.
     The quote of `Excluded: decision` must be words that stand as they are in a user-utterance row of this ledger (source cell: conversation · user) or in a `decision:` line of §6 — prd-lint cross-checks it.
     A modular PRD keeps this in one place, shared/input-ledger.md, instead of this section, and that file has a status line too. -->
| Input unit | Source | Handling |
| --- | --- | --- |
| {planning doc §n.m title} | {file · page} | FR-001 |
| {screen id} | {design bundle path} | Excluded: input {123:456 — it is in the bundle's "retired" section} |
| "{drop it this time}" | conversation · {YYYY-MM-DD} | Excluded: decision "{drop it this time}" {YYYY-MM-DD} |
