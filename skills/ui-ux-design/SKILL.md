---
name: ui-ux-design
description: Sets a screen's visual direction and builds a design system — UI style, color palette, font pairing, industry-specific tone, chart types, component styling. Use when building a landing page, dashboard, or new screen, when the user says "it looks flat" or "make it more polished", and when choosing dark-mode contrast, color, typography, or layout. For making images such as pictures and icons use /image-generator; for diagrams use diagram-design; for screen structure and user flows use /service-planner; for comparing a design you were given (a Figma bundle) with the implemented screen use /design-conformance.
---

# UI/UX Design Intelligence

A design intelligence skill built on a BM25 search engine. Generates an optimal design system from industry-specific reasoning rules and a CSV database.

> `${CLAUDE_SKILL_DIR}` in the commands below is **substituted by Claude Code** — do not fill the path in by hand.
> (Hardcoding a project override path fails in a plugin-only install)

**Source**: [nextlevelbuilder/ui-ux-pro-max-skill](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) v2.2.1

## Search domains

| Domain | Data | Use |
|--------|--------|------|
| `product` | products.csv (100+) | UI patterns by product category |
| `style` | styles.csv (67) | visual style recommendations |
| `color` | colors.csv (96) | color palettes |
| `typography` | typography.csv (57) | font pairings |
| `landing` | landing.csv | landing page patterns |
| `chart` | charts.csv (25) | data visualization |
| `ux` | ux-guidelines.csv (99) | UX best practices |
| `react` | react-performance.csv | React performance optimization |
| `web` | web-interface.csv | web interface patterns |
| `icons` | icons.csv | icon library recommendations |

## Workflow

### Step 1: Identify the task type

Identify the task type from the user's request and branch to the matching Step:

| Task type | Identifying condition | Steps to run |
|----------|----------|----------|
| Design system generation | new project, full style guide, design renewal | Step 2 → 2.5 → **2.6 → 2.7** → 3 → 4 → 5 |
| Per-page design | designing a specific page/screen | Step 2 (page mode) → 2.5 → **2.6 → 2.7** → 3 → 5 |
| Domain search | only need information on one area (color, typography, style, etc.) | Step 3 |
| Stack guidelines | need a framework-specific implementation guide | Step 4 |

Information to extract from the requirements — if `dev/docs/service/service-plan-<name>.md` exists,
**read the screen list and user flows from there** (the P0-D artifact). Otherwise pull them from the user's request:
- **Product type**: e-commerce, SaaS, etc. (default: E-commerce)
- **Style keywords**: minimal, modern, glassmorphism, etc.
- **Industry/domain**: e-commerce, community, services, etc.
- **Stack**: nextjs, shadcn, react, html-tailwind (default: nextjs + shadcn)

### Step 2: Generate the design system

Pass the project name to the `-p` option (e.g. `-p "MyProject"`).

Full design system:

```bash
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<product type> <industry> <keywords>" --design-system -p "<project name>" -f markdown
```

persist mode (for ongoing reference):

```bash
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<query>" --design-system --persist -p "<project name>" -o dev/docs/design
```

Per-page override:

```bash
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<query>" --design-system --persist -p "<project name>" -o dev/docs/design --page "<page name>"
```

Output structure:
```
dev/docs/design/<project-slug>/
├── MASTER.md          # the full design system
└── pages/
    └── <page>.md      # per-page overrides
```

### Step 2.5: Direction review (the gate before writing code)

Do not move the generated result straight into code. Put it through the review in `.claude/rules/ui-design.md`:

- **Did it land on one of the 3 default clusters** (cream+serif+terracotta / near-black+acid accent / ruled multi-column) —
  if the brief did not specify it and it landed there anyway, that is a default, not a choice
- Is the **signature element** named — the one thing this screen will be remembered for
- **Does a similar brief produce the same answer** — if so, fix it and state what was changed and why

A search score is keyword match, not fitness to the brief. **Being ranked first is not a basis.**
If you saved with `--persist`, fill in the `## Signature` and `## Direction review` fields of `MASTER.md`.

Do not write code toward a direction that did not pass the review.

### Step 2.6: Draft canvas — invoked by default

If Step 2.5 passed and **there is at least one new or redesigned screen, make a canvas.** It is the
default, not an option — it is where the direction is agreed before code, and deferring it to P4 means
the argument happens in the most expensive place.

**There are only two cases for skipping**: ⓐ `/design` is unavailable or saving is disabled —
**that is undecidable, not a defect**, go to Step 4 without a canvas ⓑ the user explicitly declines.
Neither of them blocks implementation.

**Invoke it only after Step 2.5.** `/design` does not know the 3-default-cluster calibration in
`.claude/rules/ui-design.md` §1 — give it only the brief and out come exactly the cream+serif,
near-black+acid accent and ruled multi-column the review meant to stop. Pass the tokens **pinned to settled values**:

```
/design <project> N screens — <screen1> · <screen2> · <screen3>

Pinned tokens (do not invent new ones) — carried over from MASTER.md:
- Color: <4–6 named hex values>
- Type: display <font> / body <font>
- Layout: <the one sentence from pass 1>
- Signature: <the single one named in §2> — spend the boldness only here and keep the rest quiet
Spec: <390x844, etc.>
Use real copy (no lorem). Include empty, loading and error states as artboards too.
```

The last line **pulls the "3 states" of Step 6 forward, ahead of implementation** — right now those
three are only discovered at the render proof.

The user edits the canvas directly and saves. **What they fixed by hand is the final design decision.**

### Step 2.7: Write-back + comparison

Do this immediately after the canvas is settled. A decision that lives only in the canvas can be
neither grepped nor diffed, and so does not exist in the next session.

1. Read the published Artifact and take it down as local HTML.
2. Update four places in `dev/docs/design/<project>/MASTER.md`:

| What to update | With what |
|----------|--------|
| `### Color Palette` · `### Typography` | the hex values and fonts changed in the canvas |
| `## Signature` | a new naming if the signature changed |
| `## Direction review` | one line on what was changed and why |
| `## Canvas` **(create it if absent)** | canvas URL · date settled · artboard list |

The `## Canvas` section is **the only path by which the next session finds the screen composition**.
Without this section the canvas is ruled not to exist (the script below reads it that way).

3. Compare — **exit 0 is this Step's termination predicate**:

```bash
bash ${CLAUDE_SKILL_DIR}/scripts/design-sync.sh --master dev/docs/design/<project>/MASTER.md --canvas <downloaded.html>
```

| Exit code | Meaning | Action |
|----------|-----|------|
| 0 | colors and fonts match | compare only the signature by eye and move to the next Step |
| 1 | mismatch | **the write-back is not finished.** Report the diff to the user and take their judgement — do not block |
| 2 | undecidable | if "no canvas used", proceed as is · if "declared but unreachable", report that fact |

The script looks at colors and fonts, and **a person looks at the signature** — it is prose, so set operations are impossible.
Do not write that you confirmed by eye something that could have been measured.

**If Step 2.6 was skipped, skip Step 2.7 too** — there is nothing to write back. Instead go to Step 4
with one layout item from direction review pass 1 left per screen.

### Step 3: Supplementary search by domain

When detailed information on a specific area is needed:

```bash
# Style search
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "modern e-commerce card" --domain style

# Color palette
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "trust marketplace" --domain color

# UX guidelines
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "group buying flow" --domain ux

# Chart recommendations
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "progress tracker" --domain chart

# Font pairing
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "modern clean korean" --domain typography
```

### Step 4: Apply the stack guidelines

> The stack guidelines support **only 4**: `nextjs` · `shadcn` · `react` · `html-tailwind`.
> For any other stack (Vue, Svelte, vanilla, etc.) skip this Step and use only Steps 1–3 —
> style, palette, typography and UX rules are stack-invariant and remain valid as they are.

```bash
# Next.js specific guidelines
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<query>" --stack nextjs

# shadcn/ui specific guidelines
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<query>" --stack shadcn

# Tailwind CSS guidelines
python3 ${CLAUDE_SKILL_DIR}/scripts/search.py "<query>" --stack html-tailwind
```

### Step 5: Linking to the frontend guidelines

Implementation **reads two documents** — jurisdiction is split, so reading only one loses the other:

| What you read | Where |
|---------|--------|
| Color · font · spacing · shadow · signature · anti-patterns | `MASTER.md` |
| Element placement · hierarchy · real copy · what empty/loading/error look like | **the canvas** (pointed to by `## Canvas`) |

If there is no `## Canvas` section, there is no canvas, and `MASTER.md` (+ `pages/`) is the only
canonical source, composition included — do not go hunting for a canvas.

The canonical source for stack practice (component boundaries, class merging, file placement) is the
project's existing code and `.claude/rules/stack-frontend-*.md`, plus the `frontend-guide` skill if the detailed guide
is installed. Example (the Next.js combination):
- Server/Client Component separation
- Component declarations with the `function` keyword
- The `cn()` utility + Tailwind CSS styling
- Use of shadcn/ui components
- The `@/` path alias

### Step 6: Render proof (after the code is written)

If Step 2.5 is the gate **before writing**, this is the gate **after writing**. Passing a typecheck is
not evidence that a screen appears — the canonical source for the ruling norms is `.claude/rules/ui-design.md` §6.

**Prior install (once, if this project does not have it yet)** — the plugin does not install Playwright
automatically (so that a Chromium download is not forced on every consumer project).
Run the following at the project root as it is:

```bash
npm i -D playwright && npx playwright install chromium
```

On a pnpm/yarn project, run the same two commands through that package manager instead.

Comparing the screen with a design you were given (the bundle preview) is done not by this skill but by `/design-conformance` — it calls this probe's `--compare` and leaves the evidence. This skill looks only at render defects.

Bring the server up with the built-in `/run` (this skill does not manage servers). Point the probe at that URL:

```bash
bash ${CLAUDE_SKILL_DIR}/scripts/ui-probe.sh --url http://localhost:3000 --ready "main"
```

Give `--ready` a selector that means rendering is complete — **visibility-based waiting is the most reliable.**
If you need to find a selector, widen the inventory with `--recon` (the default is 8 per kind, to save context).
A console error, uncaught exception, failed request, **broken image, wrongly placed image or font that fails to load** means exit 1.
A wrongly placed image loaded but is drawn wrong — an image whose aspect ratio is squashed, or a whole sheet put into a small icon slot.
**An input that does nothing when clicked** is also exit 1 (for each input, six points of its frame are really clicked with the mouse). For after login · a sheet use `--state` · `--setup`, for screens that call the camera or location use `--devices fake`.
An upscaled raster or an excessive crop is a WARN. If a design preview exists, `--compare <preview.png>` gives you a PNG that puts the implementation (left) and the design (right)
side by side at the same width — **open that PNG yourself** — there is no pixel-diff verdict (differences in data and fonts are the source of false positives). Quality measurements and
**elements hidden behind a fixed bar** are WARN and do not raise the exit code, but hidden elements must be 0 to finish.
No browser means exit 2 — **undecidable, not a pass.** If the verification host is http (a name other than localhost), pass
`--insecure-origin-ok` — so correct code that uses secure-context-only APIs does not break only in verification.

**Measure with the target platform's runtime** — mobile web is run by the engine the user has, not by desktop Chromium: `--platform ios` (WebKit + iPhone device description — input zoom · bottom bar · safe area) · `android` (Chromium + Pixel) · `desktop` (1280 wide). `auto` decides from the PRD `Target platform:` line or from mobile cues, and when the line declares several platforms ("iOS and Android") the usage test runs once for each declared platform.
Without webkit the result is "unverified: no webkit + the install command" (not a pass). A **flow**, rather than a screen, is looked at in the browser by `usage-test.sh` (happy path + mistake path · dead-end detection) —
even when the parts and screens pass, using it from start to end turns up where it gets stuck. Both tools are used with **a person's hands**, not code — press only what is visible, drag to reach, look on a shorter screen too (an unreachable action is an `unreachable` · I12 defect). **The PRD decides what to test**: `usage-test.sh --scaffold --prd <PRD>` makes a slot for a flow per screen in §3.1 and a slot for a mistake path (`wrong` · `fix`) per input field in §3.4, and the model fills in only the selectors and values.
If no flow covers an FR or input field of the PRD, `usage-test.sh` fails it as "not covered", and the stop gate accepts an FR id only when the latest line of a flow covering it is a pass (one whose run record this script made matches) — if the checker does not fit, do not fix the evidence lines: wrap the run with `--setup` · `--vars` · `--ids`, or report it as a `harness defect:`. `excluded` records a decision to exclude — the stop gate does not count it as covered. Details · arguments · format: [references/real-env-checks.md](references/real-env-checks.md)

If a design bundle (`dev/docs/design/figma/<slug>/`) exists, also run the bundle-to-code cross-check — colors outside the tokens, undeclared fonts, screens missing from the screen map table:

```bash
bash ${CLAUDE_SKILL_DIR}/scripts/design-sync.sh --bundle dev/docs/design/figma/<slug> --src apps/web --tasks dev/active/<slug>/tasks.md
```

## Quality checklist (Pre-Delivery)

The items `ui-probe` measures in Step 6 are marked *(measured)* — a person looks at the rest.
**Do not write that you confirmed by eye something that could have been measured.**

- [ ] Text contrast ratio 4.5:1 or higher *(measured)*
- [ ] Touch targets at least 44x44px *(measured · mobile viewport)*
- [ ] Hover state must not shift the layout
- [ ] cursor-pointer on interactive elements *(measured)*
- [ ] SVG icons used (no emoji) · 0 broken or wrongly placed images *(measured)* · 0 fonts that fail to load *(measured)*
- [ ] An input responds wherever in its visible frame it is clicked · 0 dead boxes that look like an input *(measured)*
- [ ] 0 elements hidden behind a fixed bar (bottom nav · header) *(measured)*
- [ ] If a bundle exists: colors outside the tokens < colors inside · token fonts declared · every screen in the screen map table *(measured · design-sync --bundle)*
- [ ] Mobile-first responsive (min 16px body text) *(measured · body median)*
- [ ] Keyboard navigation possible
- [ ] prefers-reduced-motion checked *(measured)*

## Reference documents

The scripts (`search.py` · `ui-probe.sh` · `usage-test.sh` · `design-sync.sh`) are **run, not read** — `--help` shows usage.
Without `python3`, the searches in Steps 2, 3 and 4 cannot run. In that case tell the user and use `references/quick-reference.md` instead.

- Quick reference: [references/quick-reference.md](references/quick-reference.md) — when you need to skim style, palette, and font candidates without searching
- Frontend guidelines: `.claude/skills/frontend-guide/SKILL.md` (when the detailed guide was installed as opt-in)
- Design judgement norms: `.claude/rules/ui-design.md` (auto-loaded when editing UI files) — §6 is the canonical source for the render proof
- Render probe: [scripts/ui-probe.sh](scripts/ui-probe.sh) (`--help` for usage)
- Token comparison: [scripts/design-sync.sh](scripts/design-sync.sh) (`--help` for usage)
- Usage test: [scripts/usage-test.sh](scripts/usage-test.sh) (`--help` for usage)
- Design output: `dev/docs/design/`

## Project custom resources

> If `.md` files exist at the paths below, they are referenced automatically when the design system is generated. If the files do not exist, this section is ignored.

| Category | Path | Use in this skill |
|---------|------|-------------------|
| Design principles | `.claude/resources/design-principles/` | applying brand guides and design principles to UI/UX decisions |
| Domain knowledge | `.claude/resources/domain-knowledge/` | reflecting domain-specific UX patterns and industry-specific design rules |
