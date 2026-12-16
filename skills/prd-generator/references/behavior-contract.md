# Behavior contract — read the design's pictures as a working service

## Contents

Order of judgment · Who fills the data · Interaction quality baseline · Signals · Device and platform functions · What not to do · What you leave behind

A design file and a planning document show **one moment of the service while it works**. A designer does not write down that a calendar icon opens a calendar
or that a capture screen opens a camera — everyone knows it. Copying only the picture because it is not written down yields a product that looks the same and does nothing.
(Measured 2026-12: in an app whose home screen nearly matched the design and that passed some 1,700 tests, half of the input fields could not be pressed, the country-code ▼ was decoration, and the capture screen was a single photo of food.)

**The default is "it works", and "it is decoration" is the side that has to give a reason.**

## Interaction quality baseline — the default behavior of shared functions

- A requirement · policy the input (planning document · design) states is built as it is, at the same quality. This table does not change it.
- For an element that is common to many services, when the input does not state the details, use the defaults below (the side that is easiest for the user) — write them as `Assumption (quality baseline: <element type>)`, and if they collide with the input, `[question]`.
- The defaults only decide **how an element that exists behaves**. They do not build a function that is not in the input.

The **canonical source of the behavior spec · acceptance scenarios of the shared functions is the catalog** (`${CLAUDE_PLUGIN_ROOT}/guides/catalog/INDEX.md`, 18 items) — this table is a summary and keeps no copy. Read only the item files for the elements the product has, and write `Catalog: <id>` on the F-/C- rows.

| Element type | Default behavior | Catalog |
| --- | --- | --- |
| Text · number input in general | **Block at the input** (character kinds · maximum length · keyboard · autofill) · format notices are immediate · even after an error the input stays and only that field is fixed · mobile input text 16px or larger (if the design drew it smaller, keep the input at 16px and write `Assumption (quality baseline: input)`) | INDEX "Common to inputs" |
| Phone · email · name · date · address · password | field · keyboard · format · the way to fix it | `phone` `email` `name` `birthdate` `address` `password` |
| Code · PIN · OTP group | Pressing a filled group clears it and takes input again · paste distributes · the reason for a lock | `code-input` |
| Login · authentication | Only the buttons for the methods the input names · the failure reason and a way to try again | `login` |
| Select (list · radio · chip) | The current value is visible and pressing again changes it · search when there are many | `picker` |
| Submit · primary button | No disabled state without a reason · double-submit prevention · progress shown · on failure keep the input and try again · a fixed button at the very bottom · the tab bar leaves `env(safe-area-inset-bottom)` margin | `exit-confirm` (leaving) |
| List · async | Empty · loading · error (retry) · offline · load more | `states` · `toast` |
| Permission · device | Denied · permanently denied · no device each get a notice plus an alternative, the real hardware | `permission` `camera` `location` |
| Display language · regional format | The display language is **one**, from the input (PRD `Display language:`) · wording in another language is a `[question]` · dates · numbers · currency use that region's format | — |
| Navigation · back · close | A way out that fits the screen's nature (stacked screen -> back, modal · sheet -> close, step flow -> previous step, tab root -> no back). A screen that is not a tab root gets a **visible back button**. PRD §3.1 writes each screen's nature and way out as a `.nav` row | `back-header` `close` `tabbar` |
| Consistency | The same data · the same action is the same function on every screen. A shared function is **one component** that every screen imports (do not rebuild it per screen). If it is drawn differently from screen to screen, take the description with the most functions as the recommendation and raise a `[question]` | — |
| Screen (every screen) | reachable · real screen size · keyboard · covered · overflow | INDEX "Screen common" |

The numbers of a rule (length · range) are written in the PRD §3.4 rule table under an R- id, and the FR body points at that id.

## Order of judgment — per screen

1. **The screen's job** — write in one sentence what the user is *actually* trying to do here. Not "look at the capture screen" but "photograph the food in front of me".
2. **What each element is** — ask for every element: *when I meet this in a shipped app of the same kind, what do I expect it to do?* The answer is one of four.

   | What it is | Meaning | In the product |
   | --- | --- | --- |
   | Control | You press it, type in it, pick with it | Its whole usual behavior works |
   | Live area | The device, the OS or an external party fills its content at that moment | Do not use the picture; open that function |
   | Data | A value somebody fills — who fills it decides the states to handle (see "Who fills the data" below) | The real value at that moment, not the example value |
   | Decoration | Pressing it does nothing and it is always the same for everyone | The picture as it is |

3. **Usual behavior, all the way** — a control does not end at "it opens". Fill in opening · picking · cancel · an invalid value · when a value already exists · the unavailable state.
   The whole visible frame is the pressable area, and an icon inside the frame does that frame's job.
4. **Does the platform already do it?** — if so, use it (date · select · file · share · autofill · keyboard type). Building it yourself takes on all of 3.
5. **Write the source** — if the input has it, that place; if not, `usual` or `Assumption: … — basis: …`.

## Who fills the data

The data in a design is **an example from one moment**. Reproducing that scene is not the requirement; the requirement is that the screen follows correctly while whoever fills it puts values in, changes them and removes them.

| Filled by | Example | States that must be handled | Starting point in production |
| --- | --- | --- | --- |
| User | my records · my profile | 0 · some · many | 0 |
| Operator | notices · banners · products · events | 0 · after the operator adds · edited · taken down (period over) | 0 — so **the empty screen is the screen on launch day** |
| Reference | terms · code tables · calculation bases | always there | put in at deploy |
| External | the response of an integrated service | arrives · late · fails | the integration as it is |

- If the operator fills anything, **the way to put it in is part of the product** — write who adds, edits and takes down (permission · audit record · posting period) as rows.
- Do not read the operator content drawn in the design as "values that must be there from the start". If the design comparison · a demo needs it, put in **demo rows that carry a source label** only in the development · test settings (template §3.3).

## Signals — what the shape tells you

The rows below are **examples, not a list.** An element that is not here is also decided by question 2.

| What you see | Usually |
| --- | --- |
| A frame like an input field · a ▼ next to a value · a > at the end of a row · a handle | Control — pick, open or toggle |
| An icon inside an input frame | Control — another way to enter that value (calendar · scan · current location) or handling the value (show · clear) |
| A value labeled "default" | Control — it means another value can be chosen |
| Several of the same shape with one emphasized | Control — the others can be chosen too |
| A shutter · a viewfinder · a recording time · a current-location dot · an OS window · another app's screen | Live area |
| A photo that only makes sense if it differs per user · place · moment | Live area or data |
| An example photo in the capture **guide** · a character on an empty screen | Decoration — the same photo has a different identity when the screen's job differs |

## Device and platform functions

If the screen's job needs a device, **call that platform's real function** — mobile and PC alike. "It is a browser app" is not a reason.

| Job | Web (mobile · PC) | Native app | On denial · non-support | Automatic verification without a device |
| --- | --- | --- | --- | --- |
| Photo · video · scan | `getUserMedia` -> a `<video>` on the screen, capture with a canvas · `MediaRecorder` | The camera module | The reason plus how to change the setting, plus a file picker | A fake camera (`ui-probe --devices fake`) |
| Location · route | `geolocation` (`watchPosition`) + a real map library | The location · map module | Manual entry · address search | Inject a location |
| Identity verification (face · fingerprint) | `navigator.credentials` (a WebAuthn platform authenticator) | The biometric authentication module | Password · PIN | Chromium's virtual authenticator (CDP `WebAuthn.addVirtualAuthenticator`) |
| Notification · share · copy · motion | The matching Web API | The OS module | In-app notification · copy the link · manual entry | Grant the permission and check the call |

- **The alternative is chosen at run time** — call the function first, and show the alternative only when it is denied or absent. Do not build only the alternative from the start.
  Do not lay an example picture under the preparing · denied · unsupported states either — it makes the function look open.
- **"The verification environment has no device" is not a reason to substitute** — verify with the last column. Dropping it is the user's decision.
- **The platform is the same** — do not move what the stack set as native screens to the web. In an environment with no simulator, verify native code through unit tests · type checks · a bundle build, and hand the screen check over to where a simulator · device exists (until then `unverified: simulator needed`).
- Write the secure origin (https · localhost) and the moment of the permission request (the instant the user tries to use that function) into the contract. Check the API's support range against the official documentation before writing.

## What not to do

- Do not **narrow** an input — "default country" into "the only country", "calendar" into "typing digits".
- Do not **swap a function for another** — capture for a file upload, biometric authentication for a "success/failure" button window.
- Do not **demote an element that has a job to decoration** — if there is really only one thing to choose, remove the shape that looks choosable.

## What you leave behind

PRD "Screen behavior" (template §3.1): `| ID | Screen | Element | Kind | State | What is seen · what happens | Source |` — every control · live area · data (data is one row per state), one shared row when the same element repeats.
PRD "Device and platform functions" (§3.2): `| ID | Job | Screen | Calls | On denial · non-support | Verification |` — the tasks.md "Live functions" table only points at this ID, and `conformance.sh assets` cross-checks **this row** against the code (editing the task table does not change the promise).
