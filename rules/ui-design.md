---
paths:
  - "**/components/**"
  - "**/*.{css,scss}"
  - "**/app/**/page.{tsx,jsx}"
  - "**/app/**/layout.{tsx,jsx}"
  - "**/{pages,screens,views,features,routes}/**/*.{tsx,jsx,vue,svelte}"
  - "**/design/**"
---
<!-- orangekit-rule-version: 3.57.25 -->
<!--
  Why paths was narrowed. `**/*.{tsx,jsx,vue,svelte}` is **nearly every frontend file**
  in React·Next, so this card came in on every edit, including ones with nothing to do with deciding
  direction. What this card keeps is "the step that asks whether the choice is specific to this brief",
  and that step is needed in three places — ⓐ components ⓑ stylesheets ⓒ **screen-level files** (`page`·`layout`).
  ⓒ was missed in the first narrowing and an independent pre-release review caught it: the card never
  appeared when `app/dashboard/page.tsx` was redesigned with Edit. The hook's UI-review summons looks only at
  `Write` + a **new** file, so it cannot cover that spot — redesigning an existing screen is exactly where
  direction gets decided. Greenfield (a brand-new first screen) is the spot paths, which matches at read time,
  never covered, and there the hook's summons (Write + new + a UI extension) covers precisely. Together the two
  keep the reach, and only the blanket load of every ordinary component·utility tsx whose direction is already settled was dropped.
  The `app/**/page` in ⓒ is only the screen-file spot of Next.js. In stacks that put screens under `pages/` · `screens/` · `views/` ·
  `features/` · `routes/` (Vite + React Router · React Native · Vue · SvelteKit) the screen files matched none of this card's paths —
  measured 2026-12: in a project whose screens lived in `features/*/XPage.tsx`, only 1 of 27 implementation subagents received this card,
  and §0 (the bundle comparison) reached nobody. So five screen-level directories were added. This is not a return to the blanket
  (`**/*.tsx`) — utilities · hooks · api are still left out.
-->

# UI Design Judgement Card

Loaded when you build UI or decide a visual direction. It does not carry design common sense —
only **the step that asks whether the choice is specific to this brief** stays. Without that step,
whatever search ranked first becomes the result.

Boundaries: **picking** a style·palette·font **out of data** is the `ui-ux-design` skill,
**framework practice** (the Server/Client boundary·class merging·file placement) is the existing code and `stack-frontend-*.md` (`frontend-guide` if the detailed guide is installed),
and this card handles the **judgement** — before writing, §1~§5 (is that choice specific to this brief),
after writing, §6 (did it come out as planned).

## 0. If a design bundle exists — the bundle is the primary source

If `dev/docs/design/figma/<slug>/` (figma-asset-extractor) or `dev/docs/design/<slug>/MASTER.md` (ui-ux-design) exists, the direction review
of §1~§3 is already done. The job then is **not choosing but transplanting**, and the table below is the default.
Rationale: two deliverables built from the same bundle (2026-12) split opposite ways — one kept the tokens, illustrations and icons but dropped screens
and elements and let a fixed bar hide content; the other implemented every screen but discarded the typeface, icons and illustrations, leaving system fonts and broken glyphs.
The bundle README told both to "never hardcode tokens, use them by name" and **what they read and what they obeyed differed** — so the rule gets a check attached.

| Area | Default | Check |
| --- | --- | --- |
| Tokens | Generate `tokens.json` (or the MASTER palette) into **one theme place** (CSS variables · a theme file) and components use token names only. `offToken` goes to `nearest` | `design-sync.sh --bundle` — a defect when hex outside the tokens outnumber hex inside |
| Typeface | **Load the token's font family as a web font** and make it the first value of `font-family`. A system font is only the fallback | Same check — a token font with no declaration in the code is a defect · a font that fails to load in `ui-probe` is a defect |
| Icons · images | Use the bundle's `assets/icons` (or the Iconify name), `assets/images` and the `drawn look` of library part lines (`assets/instances/` — a picture part) as they are (a `reference look` is a text and shape part: build it in code and compare). Do not substitute emoji, text glyphs or placeholders (only an **asset to receive** in the PRD ledger gets a test stand-in in its place). If the bundle provides cropped pieces (`assets/images/crops/`), **use those pieces** — where the design shows a piece of a sheet, do not draw the whole sheet | A broken image or a **wrongly placed image** (distorted · a whole sheet in a small box) in `ui-probe` is a defect · an upscaled raster or an excessive crop is a WARN |
| Assembled pictures | A picture that shows chosen parts together (avatar · character customization · product option combinations · space decoration) is made of **separate assets built on one shared reference (skeleton · attach points · the same canvas)**, and the screen shows one fitted result — whether it shows only the chosen parts from one file or merges them on choice, **the way the input decided** (if the input names more than one way, `[question]`). Do not layer shop-list pictures at guessed positions. **A state the design draws (the worn look · a chosen combination) is input** — that picture in the bundle is the answer for that state. Assets to receive are only the formats · combinations the design does not draw (a 3D model · an animation), and their stand-in is the file at the place where the asset will arrive | `/design-conformance` brings up and captures **two or more chosen at once** alongside the single-item states the design drew, and checks each part sits in place |
| Screens | One route per `screens/**.md` (or MASTER `pages/`). In the **"## Screen map" table** of `dev/active/<slug>/tasks.md` write screen id ↔ route · component ↔ status, and mark screens you will not build `excluded: <basis>` (`PRD <id>` · `decision YYYY-MM-DD "<user's words>"` · `scope: <text>` · `mismatch: A ↔ B → the chosen one` — an exclusion with no basis · explanatory text is unfinished. A draft · variant of another screen names that screen's id and closes through that screen's comparison) | Same check — a bundle screen missing from the table is a defect. The end-of-turn gate looks for a `compare` pass record per bundle screen — `excluded: <basis>` only for a screen you decided not to build (the reason is read by a reviewer); a same-appearance variant of the same route is not an exclusion but `same screen: <representative id>` (it closes only through the representative's latest comparison record) |
| Elements inside a screen | Assemble every section and instance of the screen document in place (do not defer elements such as a secondary section, a status badge or an empty-state note to "later"). For every screen, **look at the implementation side by side with the preview PNG** — `/design-conformance` is that procedure: the script composes one image with `ui-probe --compare` and leaves an **evidence line** (the machine), and **the model opens that PNG itself** (the judgement). No pixel diff: data and fonts differ and it only breeds false positives. What to look for with your eyes: missing elements · wrong, placeholder or whole-sheet images · hidden or cut-off content · elements the design does not have · wrongly chosen icons | **A screen map `Status` becomes `done · compared YYYY-MM-DD` only once a comparison record exists** (for a screen the stack decided is native, built where there is no simulator: `unverified: simulator needed — <unit-test · type-check path>` — do not port it to web to compare. This is the only unverified reason — what the design draws is in the bundle, so "the asset is missing" is unfinished, not unverified, and a screen of a truly missing asset to receive is reported as left) — the record is both the text in the table and the evidence line `conformance.sh compare` left (a row with only a date is counted as not compared). Without a record, write the missing elements instead of `done`. Nobody looks at the composite on their own — hand the composite PNG paths as a brief to the reviewer (the design lens of `orangekit-reviewer`) to have them read |
| Where assets live | The assets the app uses (images · icons · fonts) are **committed inside the app** (`public/` · `assets/` and the like). The input bundle may not exist in another environment (CI · another teammate · a deployment build), and an app that references the bundle path loses its images there. The bundle is the original you copy from | With the input bundle directory removed, **the build succeeds** and `ui-probe` broken images are 0 |
| Screen basics | A design is a picture at one size. The catalog INDEX "Screen common" (reachable · fit the real screen · keyboard · nothing covered · nothing overflows) is the default even when the input does not say it, and what is obviously true of any service is provided the same way even if unlisted (do not build features) | The usage test · `ui-probe` use it like a person — press only what is visible, drag to reach, look on a shorter screen too. An unreachable action · a covered action is a defect |
| Behavior | A design is a picture of one moment while it works. For each element, fix what it is by asking "what do I expect when I meet this in a shipped app of the same kind", and build **its usual behavior all the way through** — if PRD §3.1 exists, that row; if not, the default is still "it works". The whole visible input frame is the pressable area (wrap the input in a `<label>` or fill the frame), and an icon inside the frame does its job. Use platform controls and shared components first | `ui-probe` actually presses every input — a place with no reaction or a dead box that looks like an input field is a defect |
| Behavior first | **Prove behavior first; visual comparison comes after** — fields · rules · errors and the fix path must work before checking the picture matches. A matching picture does not substitute for functional verification. Mobile input text is **16px or larger** (below that iOS zooms the screen on input and does not zoom back) | `ui-probe` interaction exploration (on by default): typing 300 characters into a limited input with neither a length limit nor an immediate notice is a defect · mobile input under 16px is a defect · pressing the submit button twice sending the same change request twice (intercepted, response faked) is a defect · a disabled control with no reason · a code field that cannot be re-entered · mixed display languages · structural difference between same-name inputs across screens · a missing safe-area on a bottom-fixed element are WARN |
| Live area | A picture that the device or an external party fills at that moment — a camera screen, a map, an OS window — is an **example**. Do not paste the picture; open the real function in that place (an alternative only on denial or non-support). Verify with a fake device — a device missing from the environment is not a reason to substitute | tasks.md "Live functions" table <-> code (`conformance.sh assets`) · `ui-probe --devices fake` |
| Verification environment | Look at it under the runtime conditions the product declares. If the verification host is http, **the runner** treats it as a secure origin (`ui-probe --insecure-origin-ok`) — no verification bypass goes into product code | §6 |

The bundle's token names and screen ids are **that project's own**, and this card only fixes the places — the same for any product.

## 1. Default Calibration

The designs AI produces today converge on three clusters. The proof is that they appear whatever the brief says.

| Cluster | Form |
| --- | --- |
| ⓐ | cream background (around `#F4F1EA`) + a high-contrast serif display face + a terracotta accent |
| ⓑ | near-black background + an acid green/vermilion **single-color** accent |
| ⓒ | hairline rules + zero corner radius + newspaper-style multi-column |

**This is not a ban but a check on provenance.**

- If the brief named this direction, **follow it as given.** What the brief says always wins.
- If the brief left that axis blank and the result landed on one of these three, that is a default, not a choice.
  Do not spend that axis's freedom on a default.

**That search recommended it is not evidence.** The `ui-ux-design` data **ships these three as recommended styles** —
`Nature Distilled` (terracotta + soft cream) in `styles.csv` is ⓐ, `Editorial Grid` (drop caps·serif body) is ⓒ,
and `Dark Mode (OLED)`·`Cyberpunk UI` are ⓑ. A BM25 score is **keyword overlap**, not fitness to the brief.
"Because it ranked first in search" is not a justification.

What you draw from the subject's own world beats a default — that field's materials·tools·outputs·idiom are the source of concrete choices.

## 2. The Signature Element

Name the **one thing** this screen will be remembered for. Spend boldness only there and keep the rest quiet.

- With no signature, that screen is a well-made template
- Boldness scattered across several places means none of it is remembered
- Strip ornament that does not serve the brief. **Take one thing away at the end**
- Taking no risk is itself a risk — a pile of safe choices is exactly what a default is

## 3. The Two-Pass Review (before writing code)

**Pass 1 — the token plan.** Settle four things first.

| Item | Form |
| --- | --- |
| Color | 4~6 named hex values |
| Type | Two or more roles — a distinctive display face used sparingly + body. A utility face for captions·figures if needed |
| Layout | A canvas draft (`ui-ux-design` Step 2.6) by default. Without a canvas, **one line per screen**; an ASCII wireframe when a comparison is needed — either way, do not write code with this item left empty |
| Signature | That one thing from §2 |

**Pass 2 — the review.** Check the plan against the brief.

> **Would a similar brief arrive at the same answer?**

If so, that part is your default rather than this brief's choice. Fix it, and **state in one line what you changed and why.**
A pass with no statement is not a review.

**Write code only after it passes.** Derive every color·type decision from the plan — do not invent a new color while writing code.

Use structural devices (numbers·eyebrows·rules·labels) **only when they encode something true** about the content.
`01 / 02 / 03` is right only when the content really is a sequence — if the order is not information, it is ornament.

Match complexity to the direction. Maximalism demands elaborate execution; minimalism demands precision in spacing·type·detail.

## 4. UX Writing

Copy is not ornament but **design material**. Write it with the same degree of intent as spacing·color.
Ask before writing — what must this screen say, and how must it say it for a person to find their way.

| Rule | Example |
| --- | --- |
| Call it by the name the user operates and recognizes — not the system's implementation term | "Notifications" ○ / "Webhook settings" ✗ |
| Active voice. A control says exactly what happens when it is pressed | "Save changes" ○ / "Submit" ✗ |
| One action keeps the same name across the whole flow | a "Publish" button → a "Published" toast |
| Write what it does, not what it sells. Specificity over cleverness | "Export to PDF" ○ / "Experience the magic" ✗ |

- **Errors do not apologize.** Say what happened and how to fix it. In the interface's voice,
  not a person's. Do not leave a vague failure message behind
- **An empty screen is an invitation, not a mood.** Offer the first action
- One element does one job — a label labels, an example exemplifies. Do not quietly make one moonlight as the other
- Sentence case, no padding. Match the tone to the brand and the user

## 5. Record the Review Result

If you generated a design system with the `ui-ux-design` skill, fill in the `## Signature` and
`## Direction review` fields of the artifact (`dev/docs/design/<project>/MASTER.md`).
Leave them empty and the next session runs the same review from scratch.

**If you made a canvas draft, jurisdiction splits** — it does not create two copies.

| | Jurisdiction | Drift |
| --- | --- | --- |
| `MASTER.md` | tokens (color·font·spacing·shadow) · signature · direction review · anti-patterns | — |
| Canvas | element placement · hierarchy · the actual copy · what empty/loading/error look like | — |
| **The overlapping three** | color · font · signature | **this is the only place they diverge** |

- **Write-back**: what the user fixed by hand is the final decision. Right after the canvas is finalized, update the three fields above and
  `## Canvas` (URL·date finalized). A decision that stays only on the canvas does not exist in the next session
- **Reading**: when implementing, read tokens from `MASTER.md`, and placement·hierarchy·copy·the three states from the canvas.
  The entry point is the `## Canvas` section of `MASTER.md`, and **if that section is missing, there is no canvas** —
  then `MASTER.md` (+`pages/`) is the only canonical source, composition included
- **A mismatch among the overlapping three is a defect, not something tolerated.** Do not cover it with "trust the canonical source"; report it
  as a diff — color·font are compared by `design-sync.sh` in `ui-ux-design`, the signature by a person

## 6. Render Proof (after writing code)

A passing build is not proof that a screen appears. `tsc` passes a blank screen and a screen whose console is exploding alike.

**Scout, then act** — do not guess selectors. Operate **only after finding them** in the rendered state.

**Waiting discipline** (in the order people get it wrong)

| Rank | Method | Note |
| --- | --- | --- |
| 1 | Visibility-based — until that element is visible | The only one that can be trusted |
| ✗ | A fixed-time wait | The main cause of flakiness. Do not use it |
| Last resort | `networkidle` | Playwright discourages it — with polling·SSE·websockets it never finishes |

**Three proofs** — ⓐ render screenshots (mobile·desktop) ⓑ **zero console errors·uncaught exceptions·failed requests·broken images·wrongly placed images·fonts that fail to load**
ⓒ is the signature from §2 actually present on screen (if a bundle exists, the §0 screen map is that place). Only all three together amount to "verified".
An element hidden behind a fixed bar is a WARN but **must be 0 to finish** — a hidden button is a button the user does not have.

**Verify under the runtime conditions the product declares** — if the verification host is http (a name other than localhost), pass `--insecure-origin-ok`.
That keeps correct code that uses secure-context-only APIs such as `crypto.subtle`, geolocation and the clipboard from breaking only in verification.
Do not put a "bypass when testing" into product code — environments are split by configuration and the code path is one.

**Actually render the three states** — empty·loading·error. Looking only at the success path is looking at half.

**Undecidable is not a defect** — if there is no browser or the server cannot be brought up, **write that fact down.**
Do not write "verified". The Playwright install command is in Step 6 of the `ui-ux-design` skill
(the plugin does not install it automatically — only the projects that need it install it explicitly).

Execution is Step 6 of the `ui-ux-design` skill — bring it up with the built-in `/run` and point `ui-probe` at that URL.

---

*§1~§4 are adapted from Anthropic's `frontend-design` skill (Apache-2.0, `anthropics/skills`), and
§6 from the `webapp-testing` skill — the waiting discipline was inverted to match what was measured.*
