---
name: completion-review
description: Wraps up the documentation for finished work — updates and checks off context and tasks in dev/active, refreshes the related architecture and API docs, and archives the completed work. Use right after a feature is implemented, or when the user says "I'm done, tidy up the docs". For a PR body to hand to reviewers use /pr-prep; review of shared-contract, API, or migration changes belongs to orangekit-reviewer.
---

# Completion Review

A skill that brings documentation up to date and archives the work once development is done.

Copy this checklist into your response to show progress:

```
- [ ] Step 1 Decide work type and scope
- [ ] Step 2 Dev docs, Step 3 Project docs
- [ ] Step 4.5 Self-check (do not archive if it fails)
- [ ] Step 4 Archive
- [ ] Step 5 Completion report
```

## Workflow

### Step 1: Identify the work type and decide the update scope

| Work type                                | Step 2 (dev docs)              | Step 3 (project docs)                  | Step 4 (archive) |
| ---------------------------------------- | ------------------------------ | -------------------------------------- | ---------------- |
| New feature                              | Update context + tasks in full | Check PRD, CLAUDE.md, all of dev/docs/ | Yes              |
| Extend/modify/delete an existing feature | Update context + tasks         | The dev/docs/ related to what changed  | Yes              |
| Bug fix                                  | tasks only (if dev docs exist) | Minimal update (only if needed)        | May be skipped   |
| Refactoring                              | Update context + tasks         | Focus on the architecture docs         | Yes              |

### Step 2: Update the dev docs

Update the documents in `dev/active/<feature-name>/`.

### Step 3: Update the project docs

Analyze the changes that came up during implementation and update the documents they affect.

### Step 4: Archive

```bash
git mv dev/active/<feature-name> dev/archive/<feature-name>
```

### Step 4.5: Verify the artifact itself

Archiving is awkward to undo (paths change after `git mv`). Check **before** moving anything —
if even one check fails, do not archive and report that item instead:

- [ ] Are there zero unchecked items in `tasks.md`, or does every remaining item carry a reason for exclusion?
- [ ] Was SESSION PROGRESS in `context.md` **appended** to (are the earlier session records still there)?
- [ ] Were the project documents named by the Step 1 table actually updated (or, if no update was needed, is that judgement written down)?
- [ ] If the implementation diverged from the PRD anywhere, was it reported to the user (no automatic fixes)?
- [ ] Is every cell of the **FR mapping** in `tasks.md` filled in? — an FR left empty is reported as "not implemented" and the work is not archived (even if the tests are green)
- [ ] Is **every** FR id the PRD defines present in `tasks.md`? — an id that is missing gets its decision written as a mapping row or `Excluded: FR-nnn — reason` (the closing gate makes the same comparison)
- [ ] Did you leave the **FR cross-check table as a file** — `dev/active/<feature-name>/fr-check.md`: `| FR | test · demo path | result (pass/fail/not implemented) |`. Copy the result column from the tests · demos **actually run this time**. If even one is a fail or not implemented, do not archive
- [ ] Does the `Completion evidence` of every Costly-or-above slice (the `Reversibility class` line) carry a review record (`Review: orangekit-reviewer …`)? — if not, report it as "unreviewed". When the record names the plugin reviewer, also look for the **trace of the call** — is there an `agent:…reviewer` line in `.claude/.orangekit/skilluse.log` (`track-skill` leaves one for every subagent call)? If the log exists but the line does not, report "a record exists but the reviewer was not called" (if there is no log file, nothing is judged · the record of a human reviewer is not judged)
- [ ] If a design bundle or MASTER.md exists, does `design-sync.sh --bundle <bundle> --src <web root> --tasks <tasks.md>` report 0 defects (every screen in the screen map table · token fonts declared · colors outside the tokens not the majority), and does the last `ui-probe` report show 0 defects and 0 fixed-bar occlusions? — if not, report "screens unfinished" and do not archive
- [ ] If the work has a design bundle, do not trust the text of the screen map table — **count the evidence**: does `conformance.sh status --closing` of the `design-conformance` skill report 0 defects (0 rows closed as `done` with no evidence line · **0 rows whose latest evidence line is a defect code** · 0 unfinished rows · asset-check evidence present), and does `conformance.sh assets` report 0 defects with its evidence line (`@assets … 0`) being the latest? If not, compare with `/design-conformance` and run it again — do not pass by writing only a date in the table. Evidence counts the **result**, not the run: if the last comparison run reported defects, it was not a comparison
- [ ] For every row of PRD §3.1 Screen behavior, is there a test that **presses the place the user presses**, and are the §3.2 device functions called through the real API? — if not, report "not implemented" (a matching look is not a working feature)
- [ ] For bug or report-fix work, was an entry for this report added to `docs/lessons.md` (`git diff --stat HEAD -- docs/lessons.md`)? — 0 lessons after handling defect reports is a failure observed in all three runs

```bash
grep -n '^- \[ \]' dev/active/<feature-name>/tasks.md   # unchecked remainder
git diff --stat HEAD -- dev/docs/                        # project docs really were updated
grep -nE '^\| FR-[^|]*\|( *\|){3}' dev/active/<feature-name>/tasks.md   # empty cells in the FR mapping (must be 0 lines)
grep -hoE '^\| *FR-([A-Z][A-Z0-9]*[-_])*[0-9]+' dev/docs/prd/**/*.md docs/prd/**/*.md 2>/dev/null | tr -d '| ' | sort -u | while read -r id; do grep -q "$id" dev/active/<feature-name>/tasks.md || echo "unmapped $id"; done
grep -cE 'not implemented|fail' dev/active/<feature-name>/fr-check.md     # archive only when 0
bash "${CLAUDE_PLUGIN_ROOT}/skills/ui-ux-design/scripts/design-sync.sh" --bundle dev/docs/design/figma/<slug> --src <web root> --tasks dev/active/<feature-name>/tasks.md   # when a bundle exists
```

### Step 5: Report completion to the user

Four lines. This skill closes out Reversible changes, so a long report is itself a cost.

```
Updated: <N files> (dev docs N · project docs N) · FR cross-check <pass N / total M> (fr-check.md)
Archived: dev/active/<name> → dev/archive/<name>   (or: skipped — reason)
Remaining: <unchecked items and their exclusion reasons, or "none">
Needs confirmation: <where the implementation diverged from the PRD, or "none">
```

If "Needs confirmation" is not empty, **stop there and let the user choose** —
this skill does not decide whether the implementation or the PRD is right.

## Pitfalls

The Step 4.5 checks are the pitfall list. Add just one: an implementation that differs from the PRD is not fixed automatically, because only the user can decide which side is right.
