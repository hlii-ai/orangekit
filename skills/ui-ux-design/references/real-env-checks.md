# Real runtime · usage test

This widens the render proof of Step 6 to **the browser engine and the flow the user actually uses**. A parts · screens check on desktop Chromium does not do what iOS does with input zoom · the bottom bar · the safe area,
and even when every screen is fine on its own, using them in sequence turns up places where it gets stuck. The script makes the verdict but uses the product **the way a person does** (see "Use it like a person" below) — the harness's share goes as far as the test inside this team (the browser) — a person trying out the result themselves is the person's share, so at the end it asks once in which environment they will look (`/completion-review`).

## 1. Target platform runtime — `ui-probe.sh --platform`

| Target | Runtime | How it is decided |
| --- | --- | --- |
| Mobile web (iPhone) | **WebKit + iPhone device description** (390 wide) | `--platform ios` · an iOS · iPhone cue in the PRD, or "mobile" on the `Target platform` line |
| Android | Chromium + Pixel device description (390 wide) | `--platform android` · when the PRD has only an Android cue |
| Desktop | Chromium · no device description (1280 wide) | `--platform desktop` · a PRD with no mobile cue |

If the PRD has a `Target platform: <value>` line (Korean `대상 플랫폼:` is read too), that line beats the body cues. Words are read at boundaries (the `ios` in scenarios is not iOS) · Safari exists on desktop too, so it is not a cue (iPhone · iOS are the cues) ·
if the line declares several platforms, **all** are tested (`ui-probe.sh --print-platforms` → `ios android`). A product used as web on mobile is measured on both the desktop and the mobile viewport.
If webkit is missing, one automatic install is attempted. If it is still missing, an explicit `--platform ios` is exit 2 "unverified: no webkit + the install command", and auto falls back to Chromium + the iPhone device description
and leaves "unverified" in the memo of the summary line (iOS Safari's own behaviour is not judged by that result). `--devices fake` (a fake camera · location) is Chromium-only — measure camera · location screens separately with `--platform android`.

## 2. Usage test — `usage-test.sh`

```bash
bash ${CLAUDE_SKILL_DIR}/scripts/usage-test.sh --scaffold --prd dev/docs/prd > dev/active/<task>/usage-flows.json     # a skeleton from the PRD
# the model fills in the TODO slots (selectors · values · happy-path steps) — while any remain, it does not run
bash ${CLAUDE_SKILL_DIR}/scripts/usage-test.sh --flows dev/active/<task>/usage-flows.json --base http://localhost:3000 --report dev/active/<task>/usage-test-report.md
```

**The PRD decides the scope.** The skeleton makes one flow per "Screen" cell of §3.1, and a mistake-path slot (`wrong` · `fix`, `"field":"F-…"`) per input field of §3.4 (an F- whose input-form cell is not empty).
Write the PRD ids (FR · F-) in a flow's `covers` — an id that is in no flow's `covers` and not in the top-level `excluded` (`{"id","reason"}` · **a reason is required**), and an input field that no `wrong`/`fix` points at, are "not covered" and this run is exit 1.
If there is no PRD (§3.1 · §3.4 tables), it is skipped as undecidable (not a defect).
When one screen implements several FRs (including aliases, where another phase document writes the same feature under a different id), write **all** of them in that flow's `covers` — an operator screen passed with 15 flows still left 4 aliases "left" because they were never written down (run10).

Mistake paths are derived from the behavior-contract "interaction quality baseline" and the shared-function catalog (wrong value · fixing for phone · email · PIN, back for a stacked screen, pressing twice when there is a submit, re-login when there is a login, denial when there is a device permission).

| Mistake path `{"mistake":…}` | Arguments | What is taken as failure |
| --- | --- | --- |
| `wrong` | `field` · `target` · `value` · `submit` (blur if absent) · `expect` (error text) · `advances` — for a non-text input (choice cards · slider · stepper · list · date), `steps` (the wrong-action steps) instead of `target`/`value` | **no visible error text** (aria-invalid · a red border · the browser's default validation alone are not enough · text inside a webview iframe is checked too) · the screen advances · the typed value is erased · the submit is disabled with no reason |
| `fix` | `field` · `target` (selectors of several cells for a code) · `value` · `times` · `formatted` — for a non-text input, `steps` (the steps that change the choice) + `expect` (the changed result) | cannot be erased with Backspace · cannot be entered again after erasing (a PIN cannot be corrected) · picking again leaves the result unchanged |
| `back` | `via` (button·history) · `restore` · `preserve` | the screen does not change · it is not the previous screen · a blank screen · with `preserve`, the input of the **previous screen** returned to (and of this screen after going forward) disappears |
| `leave` | `target` · `value` · `to` · `preserve` | a different screen after leaving and returning · a blank screen · the input is lost |
| `reload` | `expect` | a blank screen · a different screen · a dead-end screen after reload |
| `offline` | `trigger` · `waitMs` | pressing offline gives no response · an error page · no way to try again |
| `double` | `target` | pressing twice sends the same change request (POST·PUT·PATCH·DELETE) 2 or more times |
| `deny` | `trigger` · `expect` | permission not granted and no notice · no control left (it runs in a context with no permission given) |
| `relogin` | `expect` · `steps` · `expectAfter` | clearing the session does not go to login · logging in again does not come back |

**Environment inputs** — a flow's `"env"`: `geolocation` (location) · `permissions` · `devices:"fake"` (fake camera · microphone) · `video:"<.y4m>"` (the video the camera sees — open states such as a recording that starts only when a face · a pulse wave is present with this instead of the test pattern. "The runner cannot supply it" is not a reason to exclude) · `authenticator:true` (a virtual biometric authenticator, WebAuthn).
**Real conditions** — location · camera · biometrics work only on a secure connection (https or localhost). A flow that ran on any other address (`http://<IP>` on the same network, etc.) is `unverified` — a "no camera" screen may be caused by the address, not the device (run11). Steps `{"upload":…,"files":[…]}` (photo · file — paths relative to the flow file) · `{"geo":{…}}` (move). Fake devices and the authenticator are Chromium-only, so in an iOS run only that flow runs in Chromium and a memo is left.
What a browser truly cannot do (the device's own biometric prompt · receiving a push · API fields with no screen) goes in `excluded` with a reason — it is not a pass; the closing gate shows it separately under what is left, as "excluded with a reason".

**Automatic judgments — they run without being written in the flow.** (1) Judged by the screen: if the server rejected after a press (including a response let through by `--allow-status`) but the screen stays the same, it fails — a person knows neither that it failed nor what to do next. (2) Re-entering: at the end of the flow it reloads · goes back · reopens, and fails if the screen is blank or something the flow made disappear (`expect.absent`) comes back — a skipped tutorial · a finished onboarding · a deleted item coming back to life (run11). (3) If a press sent a mutating request and the flow has no `double`, it fails. So "finished · gone" is written as `expect.absent`. What the plan says comes back (a lock on every app open, …) gets `"returns":{"on":["reload","reopen"],"why":"<the plan's basis>"}` in that expect — skipped only on that re-entry, with the basis kept. Do not write it to dodge a failure without a basis in the plan.
**Dead-end states** are measured at each `{"screen":"name"}` marker: `no-controls` · `only-disabled` (the only controls left are disabled with no reason) · `no-way-back` (not a top level, and no back · close · navigation).
An **intended** dead-end screen such as done · an error terminus is waived with `deadEndOk: "reason"`, and to switch the screen sweep off use `"sweep": false` — both leave a **count** in the summary line (the stop gate does not look at this count — the person is the one who reads whether the reason is right).
**Use it like a person** — every action of both runners passes through one set of "hands" (the hands block of `usage-test.browser.mjs`). It presses only visible controls, goes to what is off screen by dragging with the wheel (desktop) or a finger drag (touch), and cannot press what is covered (`covered`) — there are no shortcuts such as auto-scroll · value injection · synthetic events. Text is typed by clicking the field, select-all + clear + type, long text is pasted, and a slider is set with keys (Home · arrows). Only the pickers the browser draws outside the page (select · date · time · color · file) are checked for reachability and then given the value (the only exception). Mobile WebKit has no wheel or drag, so it uses the same decision rule (only what can scroll moves) — the self-test proves the rule gives the same verdict as a real drag — and that fact is left in the "unverified memo".
**Each screen marker is checked for reachability at two heights** (mobile 844 → 667 · desktop default → 600, restored afterwards). An action that does not move the screen when a person drags (scroll locked · height fixed) is the fourth type of dead end, `unreachable`, and it is not waived by `deadEndOk` — the flow fails through the existing dead-end count column (the summary line columns are unchanged). If it is unreachable only at the lower height, "the height is fixed to the design dimensions". ui-probe measures I12 "unreachable controls" with the same hands (a defect when clear-cut · otherwise WARN).
If each screen's URL can be opened directly, the ui-probe sweep (I1~I12) is run for the same platform (a screen that could not run is "sweep not run" — not a pass).
When the flow ends, one screen sheet (`contact.png`) is made — the input by which the model, when evaluating, looks at "where a first-time user would get stuck or confused" (the gate does not enforce it).
**Fix a defect in the same run and re-test with the same command** (the new line becomes the latest). If the same flow fails for the same reason twice, stop retrying and classify the cause (product · flow definition · environment) — if the flow definition is wrong, fix the definition, not the verdict.

**The evidence is tied to the current flow and a real run.** The `usage-test.log` summary line (15 cells):
`ts|flow id|pass or fail|screen count|dead-end count|mistake paths failed/total|runtime error count|platform:engine|unverified memo|flow hash|dead-end waiver count|sweep-off screen count|not-covered count|PRD exclusion count|run id`.
With `usage-test.sh --settled`, for each FR · F- id of the PRD, the stop gate looks at whether the latest line of a flow covering that id is **that flow's current hash · pass · a matching run record (`usage-runs/<run id>.json`)** — only the flow you changed is run again. Once every feature passes, `--recheck` (the script re-runs a random sample) must be run once after the source edit.
If each flow needs a fresh account · a one-time token · values to fill, do not make copies: run with `--setup <command>` (it takes the flow id and prints `{"vars":{…},"state":…}`) · `--vars` · `--ids`. **If the checker does not fit, do not fix or rewrite the evidence lines** — wrap this script, and if that still fails leave `harness defect: …` in the completion report (a line with no run record is not counted). An id dropped via a flow's `excluded` is not counted as covered (it is a record of a decision, not a pass of the absolute standard).
