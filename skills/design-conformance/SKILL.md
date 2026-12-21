---
name: design-conformance
description: Compares each implemented screen side by side with the design you were given (the Figma bundle preview) and the planning documents, fixes what is out of line, audits whether the design assets were actually used, and leaves comparison evidence. Use in a project that has a design bundle or planning documents, right after building or changing a screen, before closing a slice, and for "it doesn't match the Figma", "match the design", "compare the screens", "you didn't use the assets". For setting a direction when there is no design use /ui-ux-design; for extracting a bundle from Figma use /figma-asset-extractor; for wrapping up the documents of finished work use /completion-review.
---

# Design Conformance

**Drawn != the same as the design.** Tests and browser scenarios check whether a screen *works*; this skill checks whether the screen is
*what the received design and plan say*. The standard is the input the project received — the bundle's screen documents and preview PNGs,
and the screen elements in the PRD and planning documents. Do not "fix" what is not in the input to suit your taste.

Copy this checklist into your response to show progress:

```
- [ ] 1 Confirm the inputs (bundle · screen map table · planning documents)
- [ ] 2 Comparison plan — conformance.sh plan
- [ ] 3 For each screen: bring it up → compare → open the composite PNG → fix → compare again → update the table
- [ ] 4 Asset audit — conformance.sh assets
- [ ] 5 Planned-element comparison
- [ ] 6 Status and report — conformance.sh status
```

## 1. Confirm the inputs — which path is this

| Inputs you have | What to do |
| --- | --- |
| A design bundle (`manifest.json` · `screens/**.md` · `assets/screens/*.png`) + the tasks.md "Screen map" table | all of 2–6 |
| A bundle but no "Screen map" table | make the table first — the tasks.md template of `/dev-docs-generator`. Comparing without a table leaves no record of what was not looked at |
| Only planning documents or a PRD, no bundle | skip 2–4 and do only 5 (planned-element comparison) |
| Neither | not this skill's job — to set a direction use `/ui-ux-design` |

The default bundle location is `dev/docs/design/figma/*/`. If you received it somewhere else, pass `--bundle <directory>` to every command.

## 2. Comparison plan

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/conformance.sh" plan
```

It lists the rows that are not excluded and have no comparison evidence, with the preview PNG path. If you are closing a single slice, only that slice's
rows are the target; if you are closing the whole work, all of them are. Run the script (no need to read it) — options are in `--help`.
A row closes only when the picture was taken **at that row's route** — `compare` records the address at the moment the picture was taken, and leaves the row open when it differs from the route cell, even if the picture matches.

A bundle holds drafts · platform variants · old versions together — `plan` shows the remaining rows with the same name · route in groups. If they look the same, compare one as the representative and write the
other rows as `same screen: <representative id>`. Such a row closes **only through the representative's latest evidence** — the route cell must equal the representative's,
and it is not accepted if the representative is itself a same screen (a chain). The old `excluded: same screen as <id>` follows the same rule. Screens in a different state (empty list · error · open sheet) are compared separately.
If many rows remain after grouping (roughly 40 or more), split them by route group among several delegates — each delegate uses its own app run (its own port · its own test DB) and the same
`--setup` state preparation, and the evidence lines all append to the same `conformance.log`. When closing your group, run `plan` again and check that no row is left for those routes.

## 3. For each screen — compare → fix → compare again

Bring the app up with the built-in `/run` (this skill does not start a server). Then, one screen at a time:

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/conformance.sh" compare --screen <screen id> --url <that screen's URL>   # declare 4xx responses the screen emits on purpose as code:path-prefix, e.g. --allow-status 423:/api/,429:/api/ (a code with no prefix does not apply to images · fonts · scripts — so a missing asset is not hidden)
```

`<screen id>` is exactly the first token of the table's first cell (e.g. `376:9168`). The script composes the implementation screenshot and the preview into one
image, **really clicks the input fields with the mouse**, and leaves an evidence line. **Open the composite PNG yourself with the Read tool** — the script does not judge
(a pixel diff only breeds false positives from data and font differences). Keep the screen document (`screens/**.md`) beside it and write down the differences:

| What to look for | What it usually looks like |
| --- | --- |
| Missing element | a section · card · badge · background of the design is not on the screen |
| Extra element | a section or button is on the screen that is in neither the design nor the plan |
| Wrong picture | a placeholder · emoji · a different asset, a whole sheet where a crop belongs |
| Hidden · cut off | a card covered by a fixed bar, text that overflows and is cut |
| Layout | a big difference in section order · alignment · overlap (a card over a background) · spacing |
| A function turned into a picture | the design's example picture sits where a camera screen · a map · an OS window should be — the more alike it looks, the more suspect it is |

Then check that screen's **behavior** — for each row of PRD §3.1 Screen behavior (if there is none, the decision order in `${CLAUDE_PLUGIN_ROOT}/skills/prd-generator/references/behavior-contract.md`),
see whether a journey test exists that presses the place the user presses, and write it if not. ui-probe presses only the input fields — buttons · pickers · device functions are proven by this test.

**Fix the differences, then compare again with the same command.** If `compare` ended with ui-probe defects (exit 1), that is not a comparison that closes the row —
evidence carries the result, so if the **latest line** is a defect code the row is "defects left after comparison" (fix and run the same command again → the new line is the latest). When no difference is left, change that row of the table to `done · compared YYYY-MM-DD`.
A difference you leave on purpose is written `missing elements: <what> — <reason>`, a screen you will not build `excluded: <reason>`, and a screen that looks the same as its representative `same screen: <representative id>`.
The canonical notation is `.claude/rules/ui-design.md` §0.

- A difference that comes from data (names · numbers · dates) is not a difference. Look at structure · pictures · layout
- A state a URL cannot reach (after login · a sheet · a modal) is measured by **going** to that state: `--state <storageState.json>` (login) · `--setup <go.mjs>`
  (`export default async (page, { url }) => { … }` — press as a user would). For screens that call the camera or location, `--devices fake`
- Only a screen the browser cannot open (a native app · mid-animation) is left as a screenshot: `compare --screen <id> --shot <screenshot.png> --acted <test file that presses that screen>`.
  Take native screens in a simulator (iOS: `xcrun simctl io booted screenshot` · location with `simctl location`). In an environment with no simulator, leave the row as `unverified: simulator required — <unit test · type check path>` and do not close it — do not move it to the web to compare.
  Open the two PNGs separately. The test must contain the screen id and a real pressing call. Without `--acted` it only looked at the shape, so it does not close, and one picture cannot serve two screens
- If the browser (playwright · chromium) is missing, **the tool installs it by itself** (ui-probe does so once, into `.claude/.orangekit/tools`) — "no browser" is not a reason to
  skip. If `compare` still cannot judge (exit 2), read the "auto-install" reason in the output, try the documented manual install (`npm i -D playwright && npx playwright install chromium`),
  and run it again. If even that fails, no evidence is left — that row has not been compared: do not write "compared" in the table, report it as
  "blocked", and leave the row open (do not close it)
- **After comparing, a screen edit means compare again — the evidence must be later than the last edit.** If a screen source (tsx · jsx · vue · svelte · css · scss) was edited after the evidence line, that evidence is stale (the same holds for follow-up changes after the work was archived). The end-of-turn gate checks that every design screen has a passing conformance record (`compare`) — an `excluded` in the table does not make it pass. If an edit does not change how the screen looks, report it as such
- If differences remain after fixing the same screen 3 times, stop and write the remaining differences in the table and the report

## 4. Asset audit

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/conformance.sh" assets
```

Among the assets the documents of screens marked implemented point at (`image` · `image-crop` · icons), it lists those that are nowhere in the app source,
and those where the original sheet went in where a crop belongs. It also checks the tasks.md **"Live functions" table** — in form 2 the table points only at the row ID of PRD §3.2 and **what it calls is read from the PRD row** (fixing the task table does not pass · if the PRD is somewhere else, `--prd <path>`). Whether product code calls that API, whether the proof test exists, and whether an example picture is used on the screen.
If a picture that is not used is legitimate, write it with its basis in the tasks.md **"Asset exclusions" table** — with a basis it passes. There are four shapes of basis:
`PRD <id>` (the ID of a PRD table row) · `decision YYYY-MM-DD "<quote>"` (the quote must **exist** in a user-speech row of the PRD ledger or in a §6 `Decision:` line — words the user did not say are not a basis) ·
`Scope: <text>` (text inside a `- Excluded:` line of the "Scope" section of tasks.md) · `mismatch: A ↔ B → chosen`. Do not pass by writing a whole implemented screen as an exclusion (that is writing the status falsely). Every run leaves an evidence line (`@assets` · exit code), and the reviewer · `/completion-review` check that its **latest line is 0**. Fix the result — **copy the asset from the bundle into the app** and use it in that place
(do not reference the input bundle path directly). Go back to 3 and compare the fixed screen again.
If it cannot find the source directory, pass `--src <directory>`.

**Field components** — `assets` also runs `conformance.sh fields` (it can run alone too). For every F- of the PRD §3.4 field dictionary there is a row in the tasks.md "Field components" table, there is a component file,
and the screen source that uses it must **import that component** — if each screen draws it again, only one screen blocks input. A component that no screen uses is a defect too. An `n/a: <reason>` row is skipped. Fix a defect by changing the screen to use the component (not by editing the table to pass). The "Shared components" table (C- — back header line · close · tab bar · notice · empty state …) gets the same check; if there are sub-screens · modals, C-back · C-close are required, and building a back button directly in a screen is a defect. The optional 4th column `Catalog` is the `guides/catalog/` item id the component implements, and the check reads only the first three cells — whether the scenario ids of an item the PRD attached are in test names (test files) is checked by `fields` **against the PRD** (if not, "scenario tests missing" — a scenario you will not build goes in tasks.md as `Excluded: <id>.<n> — <reason>`). Whether it passes is for the completion evidence (`full verification`) to see.

## 5. Planned-element comparison

Look at what the bundle cannot see — the elements and behavior the PRD and planning documents require of a screen. For each screen (or slice):

1. Pull that screen's elements out of the PRD and planning documents (displayed items · buttons · states: empty · error · loading · no permission)
2. Find them one by one in the implemented screen — if absent, "missing element"; if present but in neither plan nor design, "extra element"
3. When the plan and the design differ from each other, do not choose — write the two side by side and report it (the decision belongs to the user)

Implement the missing elements, and leave what you decided not to implement in the table and the report with the reason.

## 6. Status and report

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/conformance.sh" status            # when closing a slice
bash "${CLAUDE_SKILL_DIR}/scripts/conformance.sh" status --closing  # when closing the whole work — unfinished rows are defects too
```

"Closed as done with no evidence" and "comparison defects left" must be 0, and `--closing` also looks at the asset-check evidence. The reviewer · `/completion-review` use the same
verdict — a row where only a date was written in the table and `compare` was never run is counted as not compared.

**When closing the whole work, go through one more independent pass** — hand the composite PNG paths (`.claude/.orangekit/conformance/<id>/compare-*.png`) to `orangekit-reviewer` (design lens).
Fix Important and above and compare again with the same command (a row closes when its new latest line is 0).

In the report write only what was actually done: screens compared / screens remaining, differences fixed, differences left and why, rows that were undecidable.

**A limit or a cost is not a reason to skip a row.** If a usage limit or time kept you from finishing, do not close the table as `done`;
leave the remaining rows as they are and report "N screens not compared" — an uncompared screen that looks closed is the most expensive defect.

## The evidence line

`conformance.sh compare` leaves one line per comparison in `.claude/.orangekit/conformance.log`:
`time|screen id|URL|preview|composite PNG|ui-probe exit code` (`assets` leaves `time|@assets|…|exit code`). A row closes only when field 6 of the **latest line** for its screen id is `0`, or it is a screenshot line with a control test attached (field 3 `shot:<file>` · field 6 `shot`) — and the composite PNG · screenshot that line points at must exist (otherwise "a line with no evidence file"). `look` is a line that only looked at the shape.
Do not write this file by hand — it is evidence only if it is the trace of a run.
