# Behavior contract — read the design's pictures as a working service

A design file and a planning document show **one moment of the service while it works**. A designer does not write down that a calendar icon opens a calendar
or that a capture screen opens a camera — everyone knows it. Copying only the picture because it is not written down yields a product that looks the same and does nothing.
(Measured 2026-12: in an app whose home screen nearly matched the design and that passed some 1,700 tests, half of the input fields could not be pressed, the country-code ▼ was decoration, and the capture screen was a single photo of food.)

**The default is "it works", and "it is decoration" is the side that has to give a reason.**

## Order of judgment — per screen

1. **The screen's job** — write in one sentence what the user is *actually* trying to do here. Not "look at the capture screen" but "photograph the food in front of me".
2. **What each element is** — ask for every element: *when I meet this in a shipped app of the same kind, what do I expect it to do?* The answer is one of four.

   | What it is | Meaning | In the product |
   | --- | --- | --- |
   | Control | You press it, type in it, pick with it | Its whole usual behavior works |
   | Live area | The device, the OS or an external party fills its content at that moment | Do not use the picture; open that function |
   | Data | A value from the user or the server | The real value instead of the example value, and what it looks like when empty |
   | Decoration | Pressing it does nothing and it is always the same for everyone | The picture as it is |

3. **Usual behavior, all the way** — a control does not end at "it opens". Fill in opening · picking · cancel · an invalid value · when a value already exists · the unavailable state.
   The whole visible frame is the pressable area, and an icon inside the frame does that frame's job.
4. **Does the platform already do it?** — if so, use it (date · select · file · share · autofill · keyboard type). Building it yourself takes on all of 3.
5. **Write the source** — if the input has it, that place; if not, `usual` or `Assumption: … — basis: …`.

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
- Write the secure origin (https · localhost) and the moment of the permission request (the instant the user tries to use that function) into the contract. Check the API's support range against the official documentation before writing.

## What not to do

- Do not **narrow** an input — "default country" into "the only country", "calendar" into "typing digits".
- Do not **swap a function for another** — capture for a file upload, biometric authentication for a "success/failure" button window.
- Do not **demote an element that has a job to decoration** — if there is really only one thing to choose, remove the shape that looks choosable.

## What you leave behind

PRD "Screen behavior" (template §3.1): `| Screen | Element | What it is | What happens on press · typing | Source |` — every control and live area, one shared row when the same element repeats.
PRD "Device and platform functions" (§3.2): `| Job | Screen | What is called | On denial · non-support | Verification |` — the tasks.md "Live functions" table comes from here, and `conformance.sh assets` cross-checks it against the code.
