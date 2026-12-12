---
name: test-driven-development
description: Implements new behavior test-first (red-green-refactor) — pins the expected result in a failing test, passes it with minimal code, picks where the test goes (the seam), and avoids worthless tests. Use when adding a new rule or feature to code that has a test runner or changing its behavior, and for TDD requests. Not for one-line bug fixes, adding a single test, prototypes, config, generated code, or docs.
---

# Test-Driven Development (TDD)

## Overview

Write the test first. Watch it fail. Write minimal code to pass.

**Core principle:** If you didn't watch the test fail, you don't know if it tests the right thing.


## When to Use

**Always:** New features, Bug fixes, Refactoring, Behavior changes

**Exceptions (ask your human partner):** Throwaway prototypes, Generated code, Configuration files

## The Iron Law

```
NO PRODUCTION CODE WITHOUT A FAILING TEST FIRST
```

Write code before the test? Delete it. Start over. No exceptions.

## Red-Green-Refactor

Copy this checklist into the reply for each cycle:

```
- [ ] Seam agreed
- [ ] RED: test written, seen failing for the right reason
- [ ] GREEN: minimal code, whole suite passes
- [ ] REFACTOR: tests still green
```

### RED - Write Failing Test

Write one minimal test showing what should happen. One behavior, clear name, real code.
Mock only at **system boundaries** (see [Seams](#seams--where-tests-go)).

### Verify RED - Watch It Fail

Confirm the test fails, and that it fails *because the feature is missing* — not because of a
typo or a bad import. A test you never saw fail is a test you cannot trust; skipping this step
is what makes the whole loop decorative.

### GREEN - Minimal Code

Write simplest code to pass the test. Don't add features, refactor other code, or "improve" beyond the test.

### Verify GREEN - Watch It Pass

Confirm the new test passes **and the rest of the suite still does** — the second half is the
point. Passing in isolation while breaking a neighbour is a regression you shipped yourself.

### REFACTOR - Clean Up

After green only: Remove duplication, improve names, extract helpers. Keep tests green. Don't add behavior.

## Seams — where tests go

A **seam** is the public boundary you observe behaviour at, without reaching inside.
Tests live at seams, never against internals.

**Agree the seams before writing the first test.** You cannot test everything; naming the
seams up front is how the effort lands on critical paths instead of every edge case.
State them, get confirmation, then start the loop. No test at an unconfirmed seam.

- **The interface is the test surface.** Callers and tests cross the same boundary.
  If you must test *past* the interface to see the behaviour, the module is the wrong shape.
- **Prefer an existing seam to a new one, and the highest one that still shows the bug.**
  Fewer seams is better; one is ideal.
- **Mock only at system boundaries** — third-party APIs, clocks, randomness, the network.
  Never mock your own modules or internal collaborators. If a mock is needed to reach
  the behaviour, the seam is in the wrong place.
- **Rules get a pure-function seam; flows get the app seam.** A rule (validation, reward calculation,
  whether a state transition is allowed) is tested as a pure function with no DB; a flow (ledger, idempotent
  replay, refund) is tested through the app with the DB. If a rule cannot be tested without the DB, the
  decision and the storage call are not yet separated — split them before writing the test.

### The flow seam ends where the user sees the result

A flow test that stops at "the write succeeded" (status 200, the row exists, the setting survives a reload of the *same* form) has not
shown the feature works. Follow the value to **the screen where the user reads it**: save an outfit → the character screen shows it;
log an entry → the list, the total and the home card show it. One product passed 21 browser journeys while a saved look never appeared
on the screen it was for, because every journey asserted the save and none asserted the display (2026-12).

**Press where the user presses.** Component tests have no layout, and `fill()` or a label lookup writes the value without touching the
screen — both pass on a field nobody can tap. In at least one browser journey per screen, click the visible control (the middle of the
field, the icon, the picker) and then type; open the camera, location or biometric prompt through a fake device instead of stubbing the
feature away. One app passed 1,700 tests while half of its inputs ignored clicks (2026-12).

For anything with a **range, limit or window** (history ranges, pagination, expiry, quotas, sync look-back), include one datum just
outside and one just inside the boundary — an old record, the last item of a page, the instant before expiry. A list that only ever
holds today's data cannot fail.

**Operator content is made through the operator path.** Banners, notices, products and events start at zero in production. Test
the empty screen from an empty database, then create the item through the admin API or screen and assert it appears where the user
reads it. Creating data in a test is normal; seeding the design's example rows so the screen "looks done" hides both states (2026-12).

**Policy rules get three cases; the violation case asserts what the user sees.** Each policy rule (R-) needs a normal, a boundary and a
violation case. The violation case asserts the message shown, the input that was blocked and the value that was preserved so the user can
fix it. "The button is disabled" alone is forbidden: it freezes a dead end with no way out. Field components (F-) are tested once at the
component level plus one screen-level use, not once per screen.

**One test per acceptance item.** When a PRD FR lists numbered acceptance items (`1) 2) 3)`), each item is proved by its own test and mapped as `FR-n/k` in tasks.md (`FR-119/1,2,3` is allowed only when one row's test column really covers each); no wildcard, and a dropped item is `excluded: FR-n/k — reason`.

**Wait for state, not time.** Assert after the condition the user would see (k positions processed, the value rendered), never after a
fixed delay. Compare boundaries on the source value, not the rounded display. The test owns the clock, the location and the network:
inject them. External services get a fixed response in the test profile; one separate smoke test touches the real thing, and global
"no browser errors" assertions count only failures from our own origins.

**When a test fails, classify before you rerun** — product defect, test defect (timing · order · external dependency) or environment
(resources). The class decides what to fix. The same failure twice means diagnose, not retry; never cover it with `retries`. A failure
in an area this change did not touch: run that one file on the commit before the change once to see whether it is a regression.

## Test quality — three ways a passing test is worthless

A green suite proves nothing if the tests cannot disagree with the code.
Check each new test against all three before moving on.

| Anti-pattern | The tell | Fix |
| --- | --- | --- |
| **Implementation-coupled** | Test breaks on a refactor although behaviour did not change | Assert through the interface, not on internals, call counts, or the database |
| **Tautological** | The expected value is computed the way the code computes it, so it passes by construction | Expected values come from an independent source — a known literal, a worked example, the spec |
| **Horizontal slicing** | All tests written first, then all implementation | One test → one implementation → repeat. Each test is a tracer bullet that answers to what the last cycle taught you |

```typescript
// BAD — tautological: recomputes the implementation
const expected = items.reduce((sum, i) => sum + i.price, 0);
expect(calculateTotal(items)).toBe(expected);

// GOOD — independent literal
expect(calculateTotal([{ price: 10 }, { price: 5 }])).toBe(15);
```

Mock-specific failure modes (asserting on mock behaviour, test-only production methods,
incomplete mocks, over-complex mocks) are catalogued with gate functions in
[testing-anti-patterns.md](testing-anti-patterns.md). Read it when a test needs a mock.

## Common Rationalizations

| Excuse | Reality |
| ------ | ------- |
| "Too simple to test" | Simple code breaks. Test takes 30 seconds. |
| "I'll test after" | Tests passing immediately prove nothing. |
| "Already manually tested" | Ad-hoc is not systematic. |
| "Deleting X hours is wasteful" | Sunk cost fallacy. |
| "TDD will slow me down" | TDD faster than debugging. |

## Project Test Strategy

### Checking the test infrastructure

The project's test command is read from `techStack.commands.test` in `orangekit.config.json`.
If it is absent, check `package.json` scripts (JS/TS) or `pyproject.toml` (Python), and
if it is not there either, **propose setting up the test infrastructure first** — TDD without a verification path does not exist.

Harness enforcement: the `build-gate` hook (Stop) blocks a turn that changed source without running the build/tests.
**"If you changed it, run it" is already enforced by that hook and the T0 "verification" norm** — this skill adds
"was there a failing test **before** you ran it?" on top. The same thing is not said three times.

### Test priority (when expanding coverage)

| Rank | Target | Why |
| ---- | ---- | ---- |
| 1 | Business logic (actions · services · domain functions) | The cost of failure is highest |
| 2 | Shared utilities/hooks | Many call sites, so regressions spread widely |
| 3 | API handlers/routers | Detects contract violations |
| 4 | Type guards/converters | Safety of boundary data |

The concrete paths follow the test placement of the existing code. If the detailed guide skills (frontend/backend-guide) are installed, follow them.

