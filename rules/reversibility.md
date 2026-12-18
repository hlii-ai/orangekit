---
paths:
  - "src/**"
  - "app/**"
  - "packages/**"
  - "apps/**"
  - "services/**"
  - "ios/**"
  - "android/**"
  - "supabase/**"
  - "**/migrations/**"
  - "dev/active/**"
---
<!-- orangekit-rule-version: 3.57.10 -->

# The Work Axis — reversibility

Do not classify by size (S/M/L). Size demands human judgement, so it drifts, and
**it watches the wrong variable** — a 5-line migration is more dangerous than a 400-line refactor.

## Class Decision (path-based, no model judgement required)

**This table is the canonical source for the deciding paths** (moved here from T0 in 1.25.0 — T0 keeps only the absolute standard).

| Class | Deciding path | Requirement — who does it |
| --- | --- | --- |
| **Irreversible** | `**/migrations/**` · auth/RLS · payments·settlement · production data · `supabase/` schema | `orangekit-reviewer` multi-lens fan-out (correctness·security·reversibility) + user confirmation + a rollback procedure |
| **Costly** | shared packages · public API · type contracts · `**/api/**` · `**/actions.ts` · `**/middleware.ts` · generated files | `orangekit-reviewer` is mandatory — **self-review is not a substitute**. Present the impact scope (call sites) |
| **Reversible** | everything else, test code included (default) | Proceed directly. Closing documentation is `/completion-review` |

**If two or more apply, follow the higher one.** When it is ambiguous, treat it as Costly.
This card's user confirmations · choices, in a **run with nobody to answer**, leave the options and the recommendation as a `[question]` and proceed as the documents decided (as recommended if they did not) — never write that it was confirmed.

**Access policy decision point** — the patterns below look like code changes but are in essence **UX/access policy decisions**.
Judge them on the auth axis (Irreversible), present the real difference between the options, and let the user choose:

- Adding/moving/removing a route guard (`redirect` → login, the `(protected)` group, a layout guard)
- Creating a new route group (the `(protected)` / `(public)` / `(auth)` directories)
- Changing the auth gate (the guard branch in `middleware.*`)
- Changing the exposure policy for unauthenticated/anonymous users

> Real incident: a guard move was filed as "code refactoring", so an access policy change
> went through with no user confirmation. It is a blind spot hidden behind the planning/technical abstraction.

## The Four Entry Conditions

These are **states**, not Phases. They have no order, and you fill only the unmet ones.
This table is the canonical source. If two or more are unmet, or the impact radius is unclear, `orangekit-planner` diagnoses it. **Intent alone belongs to the user** — if intent is not clear, ask.

| State | How to check | If unmet |
| --- | --- | --- |
| Intent clear | Can you say in one sentence what you are building and why | Confirm with the user |
| Context current | Do the documents/code you are relying on reflect HEAD | Check with `git log` |
| Impact radius known | Which files·domains·schemas change | Find the call sites with grep |
| Verification path exists | How will you know it worked (build/test/manual check) | Define the verification method first |

> **All four met means zero preparation. Implement straight away.**
> Do not create documents for items already met — do not write a PRD·plan just to record what you already know.

## Stages (unnumbered, each callable on its own)

| Stage | When | Output |
| --- | --- | --- |
| `understand` | When the impact radius is unclear | Exploration results (file list·call relationships) |
| `plan` | When two or more entry conditions are unmet | A plan — written to a file only when it spans sessions |
| `build` | Always | Code |
| `verify` | Costly or higher | Review results |
| `cross-check` | **Irreversible only** | Independent multi-lens verification results |

Do not number them. Numbers create obligations, and obligations create paperwork.

## Workspace

Create `dev/active/<slug>/` **only when the work spans sessions**.
Do not create a workspace for work that finishes within one session.
Prove closure by **moving** it to `dev/archive/<slug>/` — by a directory move, not by a status label.

## Decision Records — `docs/decisions.md`

At a decision point (a decision that is hard to reverse or affects the user's workflow), if what the user chose is **Costly or higher**, record that choice.
Where `lessons.md` holds *mistakes*, this holds *choices* — they are different things, and mixing them
makes both unusable. **Do not record trivial decisions.**

```markdown
## [decision: <slug>] <one-line title>

- Date: YYYY-MM-DD
- Situation: what had to be decided
- Options: A / B (/ C) — **what each one gives up**
- Choice: <what was picked> — user decision | automatic determination (only for choices the input · PRD · plan did not settle — a choice that changes something already settled is the user's decision alone)
- Rationale: why that one
- Reversal: <the cost of undoing this decision. If it cannot be undone, write that>
```

**An entry with no options written down is not a decision record but a reflection.** What whoever reads this
file later needs is not what was picked but **what was dropped and why**.

The readers are `orangekit-planner` (checking prior decisions before planning) and `/pr-prep` (the Decisions line of a PR body).
When quoting, apply the four axes of "Reference Freshness" — the canonical source may have moved since the decision, and
**a quotation that was not re-verified is not evidence.**

Ceiling: 30 entries. Past that, **move** the oldest ones to `docs/decisions-archive.md` first.
An entry whose premise has become void (a stack swap·a withdrawn requirement) is a move target regardless of age.

## cross-check: multi-lens fan-out

An Irreversible change is **verified independently through different lenses**. Not the same lens N times, but N different lenses.

- **correctness** — does the logic match the spec, what about the edge cases
- **security** — permissions·RLS·input validation·secret exposure
- **reversibility** — is a rollback actually possible on failure, where are the data loss points

Each lens decides independently, and **it passes only when a majority finds no problem**.
Calling an external model is optional — lens diversity is the essence, model diversity is incidental.

**How to launch them — independence lives in the verdict, not in repeated reading.** Measured (benchmark B2, 6 runs): at each
migration step the three lenses read the same files with 40–50% overlap, and a review cut off by a usage limit was relaunched from scratch —
the reviewer accounted for about 80% of the tokens above the no-harness baseline.

1. **One context pack** — write the diff range (or the changed-file list), where the spec/contract lives (file · section), and the
   invariants to uphold once, and hand it to all three lenses as **the same text**. Put the lens name on the first line (`Lens: correctness`)
2. **All three in one message, in the foreground** — launch them in the background and end the turn, and you add a turn just to wake up for the results
3. **Resume a cut-off lens** — continue it with SendMessage to the same agent, and do not rerun a lens that finished.
   Only when it cannot be resumed, launch that one lens fresh
