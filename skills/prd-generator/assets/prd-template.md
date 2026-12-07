# PRD: {feature name}

- Date: {YYYY-MM-DD} · Status: Draft · Mode: {single | modular}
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

<!-- Required if there are screens. One row for every control and live area (a repeated element gets one shared row); decoration is not listed. How to judge: references/behavior-contract.md of prd-generator -->
| Screen | Element | What it is | What happens on press · typing (including cancel · invalid value · unavailable state) | Source (input place / usual / Assumption: basis / Conflict: A ↔ B → chosen) |
| --- | --- | --- | --- | --- |
| {screen} | {element} | {control / live area / data} | {what happens} | {source} |

### 3.2 Device and platform functions

<!-- One row each if a screen's job needs a device or the OS, "none" if not. A device missing from the verification environment is not a reason to leave it out -->
| Job | Screen | What is actually called | On denial · non-support | How to verify without a device |
| --- | --- | --- | --- | --- |
| {job} | {screen} | `{API}` | {alternative} | {method} |

## 4. Non-functional requirements

| ID | Category | Criterion | Measurement |
| --- | --- | --- | --- |
| NFR-001 | {performance/security/accessibility} | {a numeric threshold} | {how it is measured} |

## 5. Reversibility class notes

| Area | Class | Rationale |
| --- | --- | --- |
| {e.g. schema change} | {Irreversible/Costly/Reversible} | {the path that decides it} |

## 6. Open items

<!-- What must be closed before implementation — decisions left while writing and findings from the review both live here. Close one with [x] and the chosen value. At 0 [ ], change the status at the top to `Reviewed YYYY-MM-DD` -->
- [ ] {what diverges — the two readings · recommendation}

## 7. Input ledger

<!-- One row per input received (planning-document table-of-contents item · design-bundle screen id · user utterance), without omission. A blank handling cell is undecided — /prd-reviewer checks it.
     A modular PRD keeps this in one place, shared/input-ledger.md, instead of this section. -->
| Input unit | Source | Handling (FR or `Excluded: reason`) |
| --- | --- | --- |
| {planning doc §n.m title} | {file · page} | FR-001 |
| {screen id} | {design bundle path} | Excluded: {reason} |
