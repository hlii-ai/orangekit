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

## 4. Non-functional requirements

| ID | Category | Criterion | Measurement |
| --- | --- | --- | --- |
| NFR-001 | {performance/security/accessibility} | {a numeric threshold} | {how it is measured} |

## 5. Reversibility class notes

| Area | Class | Rationale |
| --- | --- | --- |
| {e.g. schema change} | {Irreversible/Costly/Reversible} | {the path that decides it} |

## 6. Open questions

- {a decision to resolve before implementation, owner: user/AI}

## 7. Input ledger

<!-- One row per input received (planning-document table-of-contents item · design-bundle screen id · user utterance), without omission. A blank handling cell is undecided — /prd-reviewer checks it.
     A modular PRD keeps this in one place, shared/input-ledger.md, instead of this section. -->
| Input unit | Source | Handling (FR or `Excluded: reason`) | Question |
| --- | --- | --- | --- |
| {planning doc §n.m title} | {file · page} | FR-001 | - |
| {screen id} | {design bundle path} | Excluded: {reason} | Q1 |
