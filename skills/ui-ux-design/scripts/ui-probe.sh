#!/bin/bash
# skills/ui-ux-design/scripts/ui-probe.sh — render proof
#
# Opens an already-running screen once and collects **recon and evidence in the same pass**.
# It does not start the server — the built-in /run does that. This script takes that URL.
#
#   ui-probe.sh --url <URL> [options]
#
#   --url <URL>         http(s):// or file://  (required)
#   --ready <selector>  wait until this element is visible — **the most reliable wait there is**
#   --viewport <list>   default mobile,desktop  (mobile 390x844 · tablet 768x1024 · desktop 1440x900)
#   --out <dir>         where evidence is stored. Default .claude/.orangekit/ui-probe/ (keeps only the last 5 runs)
#   --ignore <regex>    exclude from failed requests and console (favicon.ico is excluded by default)
#   --recon             emit up to 40 recon inventory entries per kind (default 8)
#   --timeout <sec>     default 15
#   --quality off       turn off the quality measurements (the WARN axis)
#   --interaction off   turns off the interaction sweep (see "Interaction sweep" below) — on by default. With it off, behaviour is the same as before (the JSON has no interaction.sweep key either)
#   --insecure-origin-ok  treat an http verification host as a secure origin — for when the product's test environment is http, so
#                       secure-context-only APIs (crypto.subtle, geolocation) are blocked. The runner reproduces the condition, not the product code
#   --compare <PNG>     put the design preview PNG next to the implementation screenshot at the same width and make one compare-<viewport>.png
#                       (based on the first viewport — if the design is mobile, --viewport mobile). There is no pixel-diff verdict: differences in data and font
#                       rendering are the source of false positives, so the composite is **evidence the reviewer looks at with their eyes**. If the file is missing it is only reported as undecidable
#   --state <JSON>      Playwright storageState file — opens in a logged-in state
#   --setup <mjs>       `export default async (page, { url }) => { … }` — goes to a state a URL alone cannot reach (after login · a sheet · a modal) and measures there.
#                       It presses and types as a user would. If it fails, the result is undecidable (exit 2). So the setup is not repeated, **only the first viewport** is measured
#   --display-lang <code|name>  the baseline language for I8 (mixed display languages) — the PRD's `Display language:` line. `id` · `ko` · `Bahasa Indonesia` · `Korean`. Without it: <html lang>, and failing that the screen's majority language
#   --also-url <URL[,URL…]>  more screens to open for I10 (structure differences of same-name inputs between screens) — opened at the first viewport, collecting only the input structure (--state applies · --setup does not). Can be repeated. With only one screen, I10 is skipped
#   --devices fake      attaches a fake camera · microphone · location — opens a screen that calls real device functions in an environment with no device (for an http host add --insecure-origin-ok too)
#   --allow-status <code[:path-prefix],…>  a declared, intended response is not counted as a failed request — for screens where the contract returns a 4xx (empty state · no permission).
#                       `401` · `404:/api/` (only for responses under that path prefix). **A code with no path prefix does not apply to image · font · script · style · media requests** —
#                       so a 404 for a missing asset is not hidden by one declaration (to exempt assets too, give the scope as `404:/path/`).
#                       net::ERR_ABORTED is exempted only when a main-frame navigation (page move · path change) came **after** that request — a request cancelled without a navigation is a defect
#   --platform <ios|android|desktop|auto>  **which runtime to measure in** (3.57.0 · H3). Mobile web is measured on the engine the user actually uses — desktop Chromium's mobile emulation
#                       does not do what iOS does with input zoom · the bottom bar · the safe area. ios = WebKit + iPhone device description (playwright devices) · android = Chromium + Android device description ·
#                       desktop = same as before (Chromium · no device description). The device description is attached only to mobile · tablet viewports and the size stays at 390x844.
#                       auto (default — if the environment variable ORANGEKIT_PLATFORM is set, that value) = read from the project PRD (dev/docs/prd/**/*.md): the `Target platform:` line (Korean `대상 플랫폼:`) if there is one,
#                       otherwise ios when the body has a mobile cue (mobile · iOS · iPhone · Android · Safari · expo · react-native …) (android if there is only an Android cue), and desktop when there is no cue or no PRD.
#                       **If webkit is missing**: an explicit `--platform ios` is exit 2 — "unverified: no webkit" + the install command (if it still fails after one automatic install attempt). An ios chosen by auto falls back to Chromium + the iPhone device description,
#                       measures, then leaves an "unverified: iOS WebKit …" line in the report (platform.unverified in the JSON) — it is counted neither as a defect nor as a pass.
#                       `--devices fake` is Chromium-only, so it is not switched on in a webkit run (it is left in platform.notes) — measure camera · location screens separately with android
#   --engine <chromium|webkit>  chooses only the engine directly (no device description). If --platform is given, that wins
#   --print-platform    prints only the platform decided by the rules above (ios · android · desktop) and exits — so other scripts use the same rules. If several are declared, one, in the order ios > android > desktop
#   --print-platforms   **all** the platforms the PRD declares (a space-separated list) — `Target platform: iOS and Android` gives `ios android`. An explicit --platform is that one alone. The usage test · the exit gate require every declared one
#                       Words are read at boundaries (the ios in scenarios is not iOS) · Safari exists on desktop too, so it is not a cue (iPhone · iOS are the cues) · the generic word "mobile" on a `Target platform` line is cancelled by a negation on the same line (out of scope · excluded · not …)
#   --json              one unformatted blob of JSON
#   --self-test         self-test with fixtures
#   -h, --help
#
# Verdict: console errors, uncaught exceptions, failed requests, **broken images, and fonts that fail to load** are defects.
#       **A wrongly placed image** is also a defect — it loads fine but is drawn wrong: a squashed image (aspect off from the original by more than 10%) ·
#       a sheet or large original put whole into a small box (<=96px) (downscale 16x or more + piece-shaped). A stretched raster · a large original in a small box (over 4x) ·
#       an excessive cover crop are WARN (SVG is out of scope). The basis for the thresholds is the comment on inPageImageAudit in ui-probe.browser.mjs.
#       **An input field that does nothing when pressed** is also a defect — on the first viewport, six points of each input's visible frame are really pressed with the mouse (focus or a picker).
#       A dead box that looks exactly like a working input field and even has a cue that it can be pressed (next to an input field · an expand icon · a cursor) is also a defect (without a cue it is a WARN), and a trailing icon inside the frame that is not a control is a WARN. Read-only ones are left out.
#       Buttons are not pressed (side effects) — what a button does is proven by a journey test.
#       An element hidden behind a fixed bar (bottom nav, header) is a WARN — some screens deliberately cover content with an overlay, so it does not become a block.
#       **Interaction sweep** (on by default · once on the first viewport · no submit · no Enter · typed values are restored) — checks by value whether a screen drawn as designed works. The result is the interaction.sweep array in the JSON and a separate section:
#         I1 defect (exit 1) — a tel · number · email · numeric/tel/decimal inputmode · one-time-code/tel* autocomplete input accepts 300 characters as is, and within 500ms of blur there is none of
#            aria-invalid · a linked error message (aria-describedby changes or aria-errormessage) · a nearby role=alert → "no length limit and no immediate alert" (not a target if maxlength<300)
#         I2 WARN — a visible disabled submit · primary button has neither an aria-describedby text nor a visible error · hint text inside the same form → "disabled with no visible reason"
#         I3 WARN — after a code group (4~8 sibling maxlength=1 inputs · or a maxlength 4~8 numeric input split into cells) is filled to the end, pressing it must clear it → "a filled code cell cannot be entered again after pressing it"
#         I4 defect (exit 1) — **on a mobile viewport (width < 600) only**: if the text of a focusable input · textarea · select is under 16px, "input text under 16px — iOS zooms the screen in when typing and does not zoom back out"
#            (transparent · off-screen · 1px hidden inputs are counted too · read-only · disabled · display:none are left out · desktop is not looked at)
#         I5 WARN — a visible modal · sheet (role=dialog · aria-modal · dialog[open]) has no accessible close · cancel button and does not close on Escape either → "modal with no way to close"
#            (Escape is pressed only when there is no close element and is the very last step of the sweep — if it closed, that passes, and it is not reopened)
#         I6 defect (exit 1) — the page called getUserMedia (the calls are counted) but none of the visible <video> has a live MediaStream attached and there is a non-stream video (a file such as mp4), or,
#            (when opened with --devices fake) there is only an <img> and no video → "a recording or picture used where the device function belongs". No verdict if there was no call. The evidence is the JSON's device
#            ({getUserMediaCalls, liveVideo, labels, sources, …} — the fake_device in the track label tells the environment's test pattern from a stream the app made)
#         I7 WARN — a sub-screen that is not a tab root · the first screen (/) has no visible back button (top 30% · a name that is back · previous · close · ← family). file:// only when there is a header
#         I8 WARN — the visible labels · buttons · headings (label · legend · h1-4 · button · tab · th) of one screen are mixed across two or more languages → "mixed display languages". The baseline is --display-lang → <html lang> → the screen's majority language.
#            Scripts (Hangul · kana · Han · Cyrillic · Arabic · Thai · Devanagari) are told apart by character, Latin-script languages (en · id · es · fr · de · pt) by per-language function words · lists of common UI vocabulary.
#            One-word labels · proper nouns · brands · numbers · units · phrases of unknown language are not counted, and it is reported only when phrases in other languages number two or more distinct ones
#         I9 defect (exit 1) — pressing an active submit button (type=submit · a primary button in a form) twice quickly sends the same change request (POST/PUT/PATCH/DELETE · same URL) 2 or more times → "duplicate submit".
#            **Nothing is sent to a real server** — during this sweep change requests are intercepted and only the response is imitated, and a document navigation is blocked with a 204. Disabled buttons · forms that cannot pass validation are skipped (required fields are filled with a value per type). The screen changes, so this is the very last step of the sweep
#         I11 WARN — **on a mobile viewport (width < 600) only**: for a control (button · link · input · tab) stuck to the very bottom of the screen (within 16px) by position fixed/sticky, there is no env(safe-area-inset-bottom) (or constant()) in the element · an ancestor · a descendant → "no safe-area padding on the bottom fixed element".
#            The iOS home indicator · Safari's floating bottom toolbar cover it, so pressing looks unresponsive (fine in emulation). The declaration is searched for in inline style · readable stylesheets (including inside @media), and a cross-origin stylesheet cannot be read, so that is written in the reason. Skipped on desktop
#         I12 defect (exit 1 — only what is confirmed not to move the screen when dragged · anything else is a WARN) — **unreachable controls**: can a person reach a control beyond the fold (below · above)? At the current height (mobile 844) and a lower one (mobile 667 · otherwise 600) it is actually dragged with the wheel · a finger drag
#            → "Unreachable: 「Continue」 is N px below the screen, but … the screen does not move (scroll locked: body overflow hidden)" · if only at the lower height, "the height is fixed to the design dimensions".
#            **Every action of this tool (press · type · scroll) is done only the way a person can** (the "hands" of usage-test.browser.mjs) — an input that cannot be reached by pressing is a defect, not "unmeasured". Mobile WebKit has no wheel, so it uses the same decision rule, and the self-test proves its equivalence with a real drag
#         I10 WARN — across several screens (--also-url), the structure of inputs with the same label (normalized) · the same autocomplete/type (no prefix · country select + input · fixed prefix + input · maxlength · inputmode) differs per screen → "the structure of same-name inputs differs between screens". Skipped if there is only one screen
#            (I3: if a single input is selected as a whole it passes · if the screen moves while filling, it is left as undecidable level=undecidable and I3 for that screen stops)
#       The quality measurements (contrast · touch target · body size · cursor · motion) are **WARN and do not raise the exit code** —
#       if a false positive such as text over an image spreads into a block, the user turns the guard off.
#
# Browser self-install: if playwright (or its chromium) cannot be found, it installs it by itself **once** and tries again — "no browser" is not a reason to skip
#       the screen comparison (2026-12 rehearsal: with a network available it did not install and ended with 0 comparisons). The install location is not the
#       project's package.json but a harness-owned directory `<state dir>/tools` (default .claude/.orangekit/tools — excluded from snapshots and the source-change verdict):
#       `npm i --prefix <tools> playwright` → `<tools>/node_modules/.bin/playwright install chromium`. Resolution order is cwd → tools.
#       With ORANGEKIT_UI_PROBE_NO_INSTALL=1 it does not install. If the install fails it gives exit 2 and the reason (the last line of the install command) —
#       **neither a silent pass nor a defect.** A failure is left as a tools/install-failed marker and is not retried for 1 hour (or until the marker is deleted).
#
# Exit codes: 0 = no defects · 1 = defects found · 2 = undecidable (node·playwright·connection failure)·usage error
set -uo pipefail   # no -e: run every check to the end and emit the whole report

# Windows shims (Python resolution, CRLF stripping) — canonical in <plugin>/scripts/lib/win-compat.sh
_okc="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." 2>/dev/null && pwd)/scripts/lib/win-compat.sh"; [ -f "$_okc" ] && . "$_okc"; unset _okc

FAIL=0; WARN=0; PASS=0
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_D=$'\033[2m'; C_0=$'\033[0m'
[ -t 1 ] || { C_R=""; C_G=""; C_Y=""; C_D=""; C_0=""; }

# Copies doctor.sh's conventions (not a source — lib/common.sh's set -Eeuo pipefail and its
# ERR trap conflict with the "run every check to the end" policy). return 0 is explicit:
# the original bad/warn return 1 when $2 is empty, so `... && warn ... || ok ...` runs both sides.
ok()   { PASS=$((PASS+1)); printf "  ${C_G}✓${C_0} %s\n" "$1"; return 0; }
# The detail ($2) may span several lines — indent the continuation lines too.
detail() { [ -n "${1:-}" ] || return 0; printf '%s\n' "$1" | sed "s/^/      ${C_D}/;s/\$/${C_0}/"; return 0; }
bad()  { FAIL=$((FAIL+1)); printf "  ${C_R}✗${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
warn() { WARN=$((WARN+1)); printf "  ${C_Y}!${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
skip() { printf "  ${C_D}–${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
sec()  { printf "\n${C_D}── %s ─────────────────────────────${C_0}\n" "$1"; return 0; }
num()  { local v; v=$(printf '%s' "${1:-}" | tr -d '[:space:]'); case "$v" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$v";; esac; }

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
RUNNER="$HERE/ui-probe.browser.mjs"
SELF_ABS="$HERE/$(basename "${BASH_SOURCE[0]}")"
# Harness-owned tools directory — does not touch the project's package.json. conformance.sh passes ORANGEKIT_STATE_DIR
TOOLS_DIR="${ORANGEKIT_STATE_DIR:-${CLAUDE_PROJECT_DIR:-$PWD}/.claude/.orangekit}/tools"
PROVISION_MSG=""

URL=""; READY=""; VIEWPORTS="mobile,desktop"; OUT=""; IGNORE=""; RECON=0
TIMEOUT=15; QUALITY=1; SWEEP=1; JSON_ONLY=0; MODE="run"; INSECURE_OK=0; COMPARE=""; STATE=""; SETUP=""; DEVICES=""; ALLOW_STATUS=""; DISPLAY_LANG=""; ALSO_URLS=""
PLATFORM_OPT=""; ENGINE_OPT=""; PRINT_PLATFORM=0

while [ $# -gt 0 ]; do
  case "$1" in
    --url)      URL="${2:-}"; shift 2 || exit 2 ;;
    --ready)    READY="${2:-}"; shift 2 || exit 2 ;;
    --viewport) VIEWPORTS="${2:-}"; shift 2 || exit 2 ;;
    --out)      OUT="${2:-}"; shift 2 || exit 2 ;;
    --ignore)   IGNORE="${2:-}"; shift 2 || exit 2 ;;
    --recon)    RECON=1; shift ;;
    --timeout)  TIMEOUT=$(num "${2:-15}"); shift 2 || exit 2 ;;
    --quality)  [ "${2:-}" = "off" ] && QUALITY=0; shift 2 || exit 2 ;;
    --interaction) [ "${2:-}" = "off" ] && SWEEP=0; shift 2 || exit 2 ;;
    --insecure-origin-ok) INSECURE_OK=1; shift ;;
    --compare)  COMPARE="${2:-}"; shift 2 || exit 2 ;;
    --state)    STATE="${2:-}"; shift 2 || exit 2 ;;
    --setup)    SETUP="${2:-}"; shift 2 || exit 2 ;;
    --display-lang) DISPLAY_LANG="${2:-}"; shift 2 || exit 2 ;;
    --also-url) ALSO_URLS="${ALSO_URLS:+$ALSO_URLS,}${2:-}"; shift 2 || exit 2 ;;
    --devices)  DEVICES="${2:-}"; shift 2 || exit 2 ;;
    --allow-status) ALLOW_STATUS="${2:-}"; shift 2 || exit 2 ;;
    --platform) PLATFORM_OPT="${2:-}"; shift 2 || exit 2 ;;
    --engine)   ENGINE_OPT="${2:-}"; shift 2 || exit 2 ;;
    --print-platform) PRINT_PLATFORM=1; shift ;;
    --print-platforms) PRINT_PLATFORM=2; shift ;;
    --json)     JSON_ONLY=1; shift ;;
    --self-test) MODE="selftest"; shift ;;
    -h|--help)  sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed -E 's/^#[[:space:]]?//'; exit 0 ;;
    *) printf "unknown option: %s (see --help)\n" "$1" >&2; exit 2 ;;
  esac
done

# ── Deciding the target platform (H3) ───────────────────────────────────────────
# explicit (--platform) > ORANGEKIT_PLATFORM > read from the PRD (auto). The result is PLATFORM_EFF(ios|android|desktop) · PLATFORM_EXPLICIT(1 means explicit)
PLATFORM_EFF="desktop"; PLATFORM_EXPLICIT=0; PLATFORM_WHY=""; PLATFORMS_ALL="desktop"
# Target-platform words are read at word boundaries — so `ios` does not hit scenarios · ratios, nor Safari hit desktop Safari (byte comparison with LC_ALL=C). Korean words are kept so a PRD written in Korean is read too
_T_IOS='(^|[^A-Za-z])(ios|iphone|ipad)([^A-Za-z]|$)|아이폰|아이패드'
_T_AND='(^|[^A-Za-z])android([^A-Za-z]|$)|안드로이드'
_T_DESK='(^|[^A-Za-z])(desktop|pc|windows|macos)([^A-Za-z]|$)|데스크톱|데스크탑'
_T_MOB='(^|[^A-Za-z])mobile([^A-Za-z]|$)|모바일'
_T_NEG='범위 밖|제외|않|안 한다|안한다|(^|[^A-Za-z])(not|no|without|except)([^A-Za-z]|$)|out of scope'
_has() { LC_ALL=C grep -qiE "$2" <<<"$1"; }   # $1 text $2 regex
# Read from the PRD → global PLATFORMS_ALL (a space-separated list: every one declared among ios · android · desktop) · PLATFORM_WHY
# A `Target platform:` line can declare several platforms ("iOS and Android" · "desktop web, mobile web"). The generic word "mobile" is not counted when a negation (out of scope · excluded · not …) is on the same line.
# Body cues (when there is no line) pick only one: iOS > Android > generic mobile (= ios) > desktop
platform_from_prd() {
  local root="${CLAUDE_PROJECT_DIR:-$PWD}" files line txt out=""
  PLATFORMS_ALL="desktop"
  files=$(find "$root/dev/docs/prd" -name '*.md' -type f 2>/dev/null | head -40)
  [ -n "$files" ] || { PLATFORM_WHY="no PRD"; return 0; }
  # shellcheck disable=SC2086
  line=$(LC_ALL=C grep -hiE '^[[:space:]>*-]*(대상 플랫폼|Target platform)[[:space:]]*[:：]' $files 2>/dev/null | head -1)
  if [ -n "$line" ]; then
    PLATFORM_WHY="the PRD \"Target platform\" line"
    if _has "$line" "$_T_IOS"; then out="ios"; fi
    if _has "$line" "$_T_AND"; then out="${out:+$out }android"; fi
    if [ -z "$out" ] && _has "$line" "$_T_MOB" && ! _has "$line" "$_T_NEG"; then out="ios"; fi
    if _has "$line" "$_T_DESK"; then out="${out:+$out }desktop"; fi
    PLATFORMS_ALL="${out:-desktop}"; return 0
  fi
  # shellcheck disable=SC2086
  txt=$(cat $files 2>/dev/null)
  if _has "$txt" "$_T_IOS"; then PLATFORM_WHY="an iOS cue in the PRD body"; PLATFORMS_ALL="ios"; return 0; fi
  if _has "$txt" "$_T_AND"; then PLATFORM_WHY="an Android cue in the PRD body (no iOS cue)"; PLATFORMS_ALL="android"; return 0; fi
  if _has "$txt" "$_T_MOB|expo|react[- ]native|홈 화면 추가|PWA|add to home screen"; then PLATFORM_WHY="a mobile cue in the PRD body"; PLATFORMS_ALL="ios"; return 0; fi
  PLATFORM_WHY="no mobile cue in the PRD"; return 0
}
resolve_platform() {
  local want="${PLATFORM_OPT:-${ORANGEKIT_PLATFORM:-auto}}"
  case "$want" in
    ios|android|desktop) PLATFORM_EFF="$want"; PLATFORMS_ALL="$want"; PLATFORM_EXPLICIT=1; PLATFORM_WHY="explicit" ;;
    auto|"") platform_from_prd; PLATFORM_EXPLICIT=0
      case " $PLATFORMS_ALL " in *" ios "*) PLATFORM_EFF=ios ;; *" android "*) PLATFORM_EFF=android ;; *) PLATFORM_EFF=desktop ;; esac ;;
    *) printf "unknown --platform value: %s (ios · android · desktop · auto)\n" "$want" >&2; exit 2 ;;
  esac
  # --engine given without --platform — only the engine changes (no device description)
  if [ -n "$ENGINE_OPT" ] && [ -z "$PLATFORM_OPT" ]; then PLATFORM_EFF="desktop"; PLATFORM_EXPLICIT=1; PLATFORM_WHY="--engine"; fi
  case "$ENGINE_OPT" in ""|chromium|webkit) ;; *) printf "unknown --engine value: %s (chromium · webkit)\n" "$ENGINE_OPT" >&2; exit 2 ;; esac
  ENGINE_EFF="chromium"; [ "$PLATFORM_EFF" = ios ] && ENGINE_EFF="webkit"
  [ -n "$ENGINE_OPT" ] && [ -z "$PLATFORM_OPT" ] && ENGINE_EFF="$ENGINE_OPT"
  return 0
}
if [ "$MODE" != selftest ]; then
  resolve_platform
  if [ "$PRINT_PLATFORM" -eq 1 ]; then printf '%s\n' "$PLATFORM_EFF"; exit 0; fi
  if [ "$PRINT_PLATFORM" -eq 2 ]; then printf '%s\n' "$PLATFORMS_ALL"; exit 0; fi
else
  ENGINE_EFF="chromium"
fi
FALLBACK_NOTE=""

command -v node >/dev/null 2>&1 || {
  printf "undecidable — node not found. Node.js 18+ is required.\n" >&2; exit 2; }
[ -f "$RUNNER" ] || {
  printf "undecidable — the runner is missing: %s\n" "$RUNNER" >&2; exit 2; }

# ── one probe ─────────────────────────────────────────────────────────
# stdout is JSON, stderr is the human message. Exit code 2 = undecidable.
probe() {   # $1 url  $2 outdir("" means no screenshots)  → JSON into RESULT, returns 0/2
  local url="$1" outdir="$2" cfg
  cfg=$(node -e '
    const [url,ready,vps,out,ignore,recon,timeout,quality,insecure,compare,toolsDir,state,setup,devices,allow,sweep,displayLang,also,engine,platform] = process.argv.slice(1);
    process.stdout.write(JSON.stringify({
      url, ready: ready || null, viewports: vps.split(",").map(s=>s.trim()).filter(Boolean),
      out: out || null, ignore: ignore || null, recon: recon === "1",
      timeout: Number(timeout), quality: quality === "1", sweep: sweep !== "0", insecureOriginOk: insecure === "1", compare: compare || null, toolsDir: toolsDir || null,
      state: state || null, setup: setup || null, devices: devices || null,
      engine: engine || "chromium", platform: (platform === "ios" || platform === "android") ? platform : null,
      displayLang: displayLang || null, alsoUrls: also.split(",").map(s=>s.trim()).filter(Boolean),
      allowStatus: allow.split(",").map(s=>s.trim()).filter(Boolean).map(s=>{const i=s.indexOf(":");return {code:Number(i<0?s:s.slice(0,i)),prefix:i<0?null:s.slice(i+1).trim()||null};}).filter(a=>a.code>=100&&a.code<600),
    }));
  ' "$url" "$READY" "$VIEWPORTS" "$outdir" "$IGNORE" "$RECON" "$TIMEOUT" "$QUALITY" "$INSECURE_OK" "$COMPARE" "$TOOLS_DIR" "$STATE" "$SETUP" "$DEVICES" "$ALLOW_STATUS" "$SWEEP" "$DISPLAY_LANG" "$ALSO_URLS" "$ENGINE_EFF" "$PLATFORM_EFF")
  RESULT=$(node "$RUNNER" "$cfg" 2>/dev/null)
  return $?
}

# ── browser self-install ───────────────────────────────────────────────
# Returns 0 = the install was attempted and finished (worth probing again) · 1 = not done or failed (reason in PROVISION_MSG)
_prov_fail() {   # $1 reason — leave a marker and put the reason in PROVISION_MSG
  PROVISION_MSG="$1"
  local mk="$TOOLS_DIR/install-failed"; [ "${PROV_ENGINE:-chromium}" = chromium ] || mk="$TOOLS_DIR/install-failed-$PROV_ENGINE"
  mkdir -p "$TOOLS_DIR" 2>/dev/null && printf '%s\n' "$1" > "$mk" 2>/dev/null || true
  return 1
}
provision() {   # $1 engine (chromium by default · webkit)
  local eng="${1:-chromium}"; PROV_ENGINE="$eng"
  if [ "${ORANGEKIT_UI_PROBE_NO_INSTALL:-}" = "1" ]; then
    PROVISION_MSG="auto-install is off (ORANGEKIT_UI_PROBE_NO_INSTALL=1) — install it yourself: npm i -D playwright && npx playwright install $eng"; return 1
  fi
  local mark="$TOOLS_DIR/install-failed"; [ "$eng" = chromium ] || mark="$TOOLS_DIR/install-failed-$eng"
  # Do not repeat the same failure on every call — if the marker is within 60 minutes, give its reason as it is (deleting the marker retries at once)
  if [ -f "$mark" ] && [ -z "$(find "$mark" -mmin +60 2>/dev/null)" ]; then
    PROVISION_MSG="the previous auto-install failed (not retried within 60 minutes · delete $mark to retry): $(tail -3 "$mark" 2>/dev/null | tr '\n' ' ')"; return 1
  fi
  command -v npm >/dev/null 2>&1 || { _prov_fail "npm is missing so playwright cannot be installed — install Node.js (npm)"; return 1; }
  mkdir -p "$TOOLS_DIR" 2>/dev/null || { PROVISION_MSG="cannot create the tools directory: $TOOLS_DIR"; return 1; }
  printf '*\n' > "$TOOLS_DIR/.gitignore" 2>/dev/null || true     # tools are not subject to commits or the change verdict
  printf '  %sno browser — installing one automatically, once → %s%s\n' "$C_D" "$TOOLS_DIR" "$C_0" >&2
  local log="$TOOLS_DIR/install.log" pw="$TOOLS_DIR/node_modules/.bin/playwright"
  { [ -x "$pw" ] || npm i --prefix "$TOOLS_DIR" playwright --no-audit --no-fund --loglevel=error >"$log" 2>&1; } \
    || { _prov_fail "npm i playwright failed: $(tail -3 "$log" 2>/dev/null | tr '\n' ' ')"; return 1; }
  [ -x "$pw" ] || { _prov_fail "the playwright executable was not created: $pw"; return 1; }
  "$pw" install "$eng" >>"$log" 2>&1 \
    || { _prov_fail "playwright install $eng failed: $(tail -3 "$log" 2>/dev/null | tr '\n' ' ')"; return 1; }
  rm -f "$mark" 2>/dev/null || true
  return 0
}
# If the result is "no playwright · no chromium", install once and probe again — other undecidable causes (connection failure etc.) are not solved by installing
probe_with_provision() {   # same arguments as probe → RESULT · returns 0/2
  local rc=0
  probe "$@" || rc=$?
  if <<<"$RESULT" grep -qE '"undecidable":"(playwright|chromium)'; then
    if provision chromium; then probe "$@" || rc=$?
    else return 2   # the reason (PROVISION_MSG) is printed by report
    fi
  fi
  # H3: WebKit (iOS) — if missing, one install is attempted. If that still fails, an explicit ios is undecidable (unverified), and an ios chosen by auto falls back to Chromium + the iPhone device description and leaves an unverified line
  if [ "$ENGINE_EFF" = webkit ] && <<<"$RESULT" grep -qE '"undecidable":"webkit'; then
    if provision webkit; then probe "$@" || rc=$?; fi
    if <<<"$RESULT" grep -qE '"undecidable":"webkit'; then
      WEBKIT_HINT="npx playwright install webkit   (on Linux: npx playwright install --with-deps webkit)"
      if [ "$PLATFORM_EXPLICIT" -eq 1 ] && [ -z "$ENGINE_OPT" ]; then return 2; fi
      FALLBACK_NOTE="unverified: no iOS WebKit — measured with Chromium + the iPhone device description. iOS Safari's own behaviour (input zoom · bottom bar · safe area) is not judged by this result. Install: ${WEBKIT_HINT}"
      ENGINE_EFF="chromium"; probe "$@" || rc=$?
    fi
  fi
  return $rc
}

# ── verdict + formatting ─────────────────────────────────────────────
report() {   # $1 JSON
  local j="$1"
  if ! command -v jq >/dev/null 2>&1; then
    printf "undecidable — jq is missing, so formatting and a verdict cannot be produced. Raw result:\n%s\n" "$j" >&2
    return 2
  fi

  local und; und=$(printf '%s' "$j" | jq -r '.undecidable // empty')
  if [ -n "$und" ]; then
    printf "undecidable — %s\n" "$und" >&2
    printf '%s' "$j" | jq -r '.hint // empty' >&2
    [ -n "$PROVISION_MSG" ] && printf 'auto-install: %s\n' "$PROVISION_MSG" >&2
    case "$und" in webkit*) printf 'unverified: no webkit — behaviour in iOS Safari could not be measured (this is not a pass). Install: %s\n' "${WEBKIT_HINT:-npx playwright install webkit}" >&2 ;; esac
    return 2
  fi

  local plat; plat=$(printf '%s' "$j" | jq -r '.platform // empty | "\(.requested // "desktop") · \(.engine) · \(.devices | to_entries | map("\(.key)=\(.value)") | join(","))"' 2>/dev/null)
  if [ -n "$plat" ] && [ "$PLATFORM_EFF" != desktop ]; then
    sec "Runtime environment"
    printf "  platform %s %s(%s)\n" "$PLATFORM_EFF" "$([ -n "$PLATFORM_WHY" ] && printf '· basis %s ' "$PLATFORM_WHY")" "$plat"
    [ -n "$FALLBACK_NOTE" ] && warn "$FALLBACK_NOTE"
    printf '%s' "$j" | jq -r '.platform.notes[]?' | while IFS= read -r nt; do skip "$nt"; done
  fi

  local ce pe fr
  ce=$(num "$(printf '%s' "$j" | jq -r '.runtime.consoleErrors | length')")
  pe=$(num "$(printf '%s' "$j" | jq -r '.runtime.pageErrors    | length')")
  fr=$(num "$(printf '%s' "$j" | jq -r '.runtime.failedRequests| length')")

  sec "runtime"
  if [ "$((ce+pe+fr))" -eq 0 ]; then
    ok "console errors 0 · uncaught exceptions 0 · failed requests 0"
  else
    [ "$ce" -gt 0 ] && bad "${ce} console error(s)" \
      "$(printf '%s' "$j" | jq -r '.runtime.consoleErrors[:3][] | "[\(.viewport)] \(.text)"')"
    [ "$pe" -gt 0 ] && bad "${pe} uncaught exception(s)" \
      "$(printf '%s' "$j" | jq -r '.runtime.pageErrors[:3][] | "[\(.viewport)] \(.text)"')"
    [ "$fr" -gt 0 ] && bad "${fr} failed request(s)" \
      "$(printf '%s' "$j" | jq -r '.runtime.failedRequests[:3][] | "\(.status)  \(.url)"')"
  fi
  local wt; wt=$(printf '%s' "$j" | jq -r '.wait.warning // empty')
  [ -n "$wt" ] && skip "wait: $(printf '%s' "$j" | jq -r '.wait.strategy')" "$wt"

  sec "assets · layout"
  local bi ff oc wi
  wi=$(num "$(printf '%s' "$j" | jq -r '.assets.wrongImages // [] | length')")
  bi=$(num "$(printf '%s' "$j" | jq -r '.assets.brokenImages // [] | length')")
  ff=$(num "$(printf '%s' "$j" | jq -r '.assets.failedFonts // [] | length')")
  oc=$(num "$(printf '%s' "$j" | jq -r '.layout.occluded // [] | length')")
  if [ "$bi" -eq 0 ]; then ok "broken images 0"
  else bad "${bi} broken image(s) — the file is missing or malformed" \
    "$(printf '%s' "$j" | jq -r '.assets.brokenImages[:3][] | "[\(.viewport)] \(.src)  alt=\(.alt)"')"; fi
  local iw ic; iw=$(num "$(printf '%s' "$j" | jq -r '.assets.imageWarnings // [] | length')")
  ic=$(num "$(printf '%s' "$j" | jq -r '.assets.imagesChecked // 0')")
  if [ "$wi" -eq 0 ]; then ok "wrongly placed images 0 (${ic} visible raster(s) measured)"
  else bad "${wi} wrongly placed image(s) — they load but are drawn wrong on screen (squashed · a whole sheet)" \
    "$(printf '%s' "$j" | jq -r '.assets.wrongImages[:4][] | "[\(.viewport)] \(.kind) \(.hint)  drawn \(.drawn) · original \(.natural)  \(.why)"')"; fi
  [ "$iw" -gt 0 ] && warn "image WARN ${iw} — upscaled · a large original in a small box · an excessive crop (does not raise the exit code)" \
    "$(printf '%s' "$j" | jq -r '.assets.imageWarnings[:4][] | "[\(.viewport)] \(.kind) \(.hint)  drawn \(.drawn) · original \(.natural)  \(.why)"')"
  if [ "$ff" -eq 0 ]; then ok "fonts that failed to load 0"
  else bad "${ff} font(s) failed to load — silently replaced by a system font, so the design token evaporates" \
    "$(printf '%s' "$j" | jq -r '.assets.failedFonts[:3][] | "[\(.viewport)] \(.family) \(.weight)  \(.why // "")"')"; fi
  if [ "$oc" -eq 0 ]; then ok "elements hidden behind a fixed bar 0"
  else warn "${oc} element(s) hidden behind a fixed bar (bottom nav, header) — leave bar-height padding at the end of the scroll area" \
    "$(printf '%s' "$j" | jq -r '.layout.occluded[:4][] | "[\(.viewport)] \(.name)  \(.hint)  ← \(.by)"')"; fi

  sec "control (real mouse)"
  local id iwn ick ist
  id=$(num "$(printf '%s' "$j" | jq -r '.interaction.defects // [] | length')"); iwn=$(num "$(printf '%s' "$j" | jq -r '.interaction.warnings // [] | length')")
  ick=$(num "$(printf '%s' "$j" | jq -r '.interaction.checked // 0')"); ist=$(printf '%s' "$j" | jq -r '.interaction.stopped // empty')
  if [ "$id" -gt 0 ]; then bad "${id} input(s) that do nothing when pressed — the whole frame is the place to press (wrap the input in a <label> or make the input fill the frame)" \
    "$(printf '%s' "$j" | jq -r '.interaction.defects[:8][] | "[\(.viewport)] \(.kind) \"\(.name)\"  \(.why)"')"
  elif [ "$ick" -gt 0 ]; then ok "${ick} input(s) — they respond wherever in the visible frame they are pressed"
  elif [ -n "$ist" ]; then skip "no input was pressed — this is not a pass"; else skip "no input to press"; fi
  [ "$iwn" -gt 0 ] && warn "${iwn} icon(s) · box(es) that have nothing to do when pressed" "$(printf '%s' "$j" | jq -r '.interaction.warnings[:5][] | "\"\(.name)\"  \(.why)"')"
  [ -n "$ist" ] && warn "the control measurement ran only partly — the rest is unmeasured, not a pass" "$ist"

  if [ "$SWEEP" -eq 1 ] && [ "$(printf '%s' "$j" | jq -r '.interaction.sweep // "null"')" != "null" ]; then
    sec "Interaction sweep (checked by value — I1·I4·I6·I9·I12 defects · I2·I3·I5·I7·I8·I10·I11 WARN)"
    local s1 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 s12 s12w su
    s1=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I1" and .level=="defect")]|length')")
    s2=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I2")]|length')")
    s3=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I3" and .level=="warn")]|length')")
    s4=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I4")]|length')")
    s5=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I5" and .level=="warn")]|length')")
    s7=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I7" and .level=="warn")]|length')")
    s6=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I6" and .level=="defect")]|length')")
    s8=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I8" and .level=="warn")]|length')")
    s9=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I9" and .level=="defect")]|length')")
    s10=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I10" and .level=="warn")]|length')")
    s11=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I11" and .level=="warn")]|length')")
    s12=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I12" and .level=="defect")]|length')")
    s12w=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.id=="I12" and .level=="warn")]|length')")
    su=$(num "$(printf '%s' "$j" | jq -r '[.interaction.sweep[]|select(.level=="undecidable")]|length')")
    if [ "$s1" -gt 0 ]; then bad "no length limit and no immediate alert: ${s1} — it accepts 300 characters as is and does not announce a wrong input (maxlength · immediate error text · aria-invalid)" \
      "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I1" and .level=="defect")|"[\(.viewport)] 「\(.name)」"')"
    else ok "limited inputs — a length limit or an immediate alert is present (I1)"; fi
    [ "$s4" -gt 0 ] && bad "input text under 16px: ${s4} — iOS zooms the screen in when typing and does not zoom back out (input font-size 16px or more)" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I4")|"[\(.viewport)] 「\(.name)」 \(.why)"')"
    [ "$s6" -gt 0 ] && bad "a recording or picture used where the device function belongs: ${s6} — if the camera was opened, a real stream must show in that place" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I6")|"[\(.viewport)] \(.name)  \(.why)"')"
    [ "$s9" -gt 0 ] && bad "duplicate submit: ${s9} — pressing the submit button twice quickly sends the same change request twice (lock the button at once or prevent duplicate requests)" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I9" and .level=="defect")|"[\(.viewport)] 「\(.name)」  \(.why)"')"
    [ "$s12" -gt 0 ] && bad "unreachable controls: ${s12} — a person cannot reach them even by dragging with the wheel · a finger (do not lock the scroll · do not fix the height to the design dimensions · what sticks to the top · bottom sticks to the screen edge)" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I12" and .level=="defect")|"[\(.viewport)] \(.why)"')"
    [ "$s12w" -gt 0 ] && warn "controls that are never reached even by dragging: ${s12w}" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I12" and .level=="warn")|"[\(.viewport)] \(.why)"')"
    [ "$s2" -gt 0 ] && warn "disabled with no visible reason: ${s2} — say next to it, in words, why it cannot be pressed" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I2")|"「\(.name)」"')"
    [ "$s3" -gt 0 ] && warn "a filled code cell cannot be entered again after pressing it: ${s3}" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I3" and .level=="warn")|"「\(.name)」"')"
    [ "$s7" -gt 0 ] && warn "sub-screens with no visible way back: ${s7} — a back button in the header (a web app · webview has no browser back), and on iOS an edge swipe too" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I7" and .level=="warn")|"「\(.name)」"')"
    [ "$s5" -gt 0 ] && warn "modals with no way to close: ${s5} — they must close with a close button (with an accessible name) or Escape" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I5" and .level=="warn")|"「\(.name)」"')"
    [ "$s8" -gt 0 ] && warn "mixed display languages: ${s8} — unify the labels · buttons · headings of one screen to the single display language of the PRD" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I8" and .level=="warn")|"\(.name)  \(.why)"')"
    [ "$s10" -gt 0 ] && warn "the structure of same-name inputs differs between screens: ${s10} — gather the same input into one component and use it with the same structure (prefix · maxlength · inputmode) on every screen" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I10" and .level=="warn")|"「\(.name)」 \(.why)"')"
    [ "$s11" -gt 0 ] && warn "no safe-area padding on the bottom fixed element: ${s11} — give the bottom fixed button · tab bar padding-bottom: env(safe-area-inset-bottom) (the home indicator · Safari's bottom toolbar cover it)" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.id=="I11" and .level=="warn")|"「\(.name)」 \(.why)"')"
    [ "$su" -gt 0 ] && skip "${su} sweep checks are undecidable — not a pass, they were not measured" "$(printf '%s' "$j" | jq -r '.interaction.sweep[]|select(.level=="undecidable")|"\(.id) 「\(.name)」 \(.why)"')"
  fi

  if [ "$QUALITY" -eq 1 ] && [ "$(printf '%s' "$j" | jq -r '.quality // "null"')" != "null" ]; then
    sec "quality measurements (WARN — does not raise the exit code)"
    local tt ttv; tt=$(num "$(printf '%s' "$j" | jq -r '.quality.touchTargets.checked // 0')")
    ttv=$(num "$(printf '%s' "$j" | jq -r '.quality.touchTargets.total // 0')")
    if [ "$tt" -gt 0 ]; then
      if [ "$ttv" -eq 0 ]; then ok "touch target 44px — all ${tt} satisfy it"
      else warn "touch target under 44px ${ttv}/${tt}" \
        "$(printf '%s' "$j" | jq -r '.quality.touchTargets.violations[:3][] | "\(.name)  \(.w)x\(.h)  \(.hint)"')"; fi
    fi
    local bf bok; bf=$(printf '%s' "$j" | jq -r '.quality.bodyFontSize.median // empty')
    bok=$(printf '%s' "$j" | jq -r '.quality.bodyFontSize.ok // empty')
    if [ -n "$bf" ]; then
      if [ "$bok" = "true" ]; then ok "body size median ${bf}px"
      else warn "body size median ${bf}px — 16px or more is recommended on mobile"; fi
    fi
    local cu cuv; cu=$(num "$(printf '%s' "$j" | jq -r '.quality.cursor.checked // 0')")
    cuv=$(num "$(printf '%s' "$j" | jq -r '.quality.cursor.total // 0')")
    if [ "$cu" -gt 0 ]; then
      if [ "$cuv" -eq 0 ]; then ok "cursor:pointer — all ${cu} satisfy it"
      else warn "cursor:pointer missing ${cuv}/${cu}" \
        "$(printf '%s' "$j" | jq -r '.quality.cursor.violations[:3][] | "\(.name)  cursor: \(.cursor)  \(.hint)"')"; fi
    fi
    local cc ccv; cc=$(num "$(printf '%s' "$j" | jq -r '.quality.contrast.checked // 0')")
    ccv=$(num "$(printf '%s' "$j" | jq -r '.quality.contrast.total // 0')")
    if [ "$cc" -gt 0 ]; then
      if [ "$ccv" -eq 0 ]; then ok "contrast ratio — all ${cc} meet the threshold"
      else warn "contrast ratio below threshold ${ccv}/${cc}" \
        "$(printf '%s' "$j" | jq -r '.quality.contrast.violations[:3][] | "\(.name)  \(.ratio):1 (needs \(.need):1)  \(.hint)"')"; fi
    fi
    local rm; rm=$(num "$(printf '%s' "$j" | jq -r '.reducedMotion // 0')")
    if [ "$(printf '%s' "$j" | jq -r '.reducedMotion')" = null ]; then skip "prefers-reduced-motion not measured (--setup in use)"
    elif [ "$rm" -eq 0 ]; then ok "prefers-reduced-motion — no animation running under reduced motion"
    else warn "prefers-reduced-motion ignored — ${rm} animation(s) still run under the reduced-motion setting"; fi
  fi

  sec "recon"
  printf "  %s\n" "$(printf '%s' "$j" | jq -r \
    '"buttons \(.recon.buttons.total) · links \(.recon.links.total) · inputs \(.recon.inputs.total)"')"
  printf '%s' "$j" | jq -r '
    [(.recon.buttons.items[]|"[button] \(.name)  →  \(.hint)"),
     (.recon.inputs.items[] |"[input]  \(.name)  →  \(.hint)"),
     (.recon.links.items[]  |"[link]   \(.name)  →  \(.hint)")] | .[]' \
    | sed "s/^/      ${C_D}/;s/$/${C_0}/"
  [ "$RECON" -eq 0 ] && printf "      ${C_D}(--recon for up to 40 per kind)${C_0}\n"

  local shots cmp cmps; shots=$(printf '%s' "$j" | jq -r '.screenshots[]?.path')
  cmp=$(printf '%s' "$j" | jq -r '.compare.path // empty'); cmps=$(printf '%s' "$j" | jq -r '.compare.skipped // empty')
  if [ -n "$shots" ] || [ -n "$cmp" ] || [ -n "$cmps" ]; then
    sec "evidence"
    [ -n "$shots" ] && printf '%s\n' "$shots" | sed "s/^/  /"
    [ -n "$cmp" ] && printf "  side by side (implementation left · design right): %s\n" "$cmp"
    [ -n "$cmps" ] && skip "side by side undecidable — not a pass, it was not produced" "$cmps"
  fi
  return 0
}

# ── --self-test ──────────────────────────────────────────────────────
run_self_test() {
  local fx="$HERE/../assets/probe-fixtures"
  printf "\n${C_D}ui-probe self-test${C_0}\n"

  sec "fixtures"
  [ -f "$fx/clean.html" ] && ok "clean.html" || bad "clean.html missing" "$fx"
  [ -f "$fx/broken.html" ] && ok "broken.html" || bad "broken.html missing" "$fx"
  [ -f "$fx/images-clean.html" ] && ok "images-clean.html" || bad "images-clean.html missing" "$fx"
 [ -f "$fx/fields-clean.html" ] && [ -f "$fx/fields-bad.html" ] && [ -f "$fx/fields-covered.html" ] && ok "fields-clean.html · fields-bad.html · fields-covered.html" || bad "fields-*.html missing" "$fx"
  [ -f "$fx/images-bad.html" ] && ok "images-bad.html" || bad "images-bad.html missing" "$fx"
  [ -f "$fx/sweep-clean.html" ] && [ -f "$fx/sweep-bad.html" ] && ok "sweep-clean.html · sweep-bad.html" || bad "sweep-*.html missing" "$fx"
  [ "$FAIL" -gt 0 ] && return 1

  sec "undecidable path (missing dependency → exit 2)"
  # Point cwd at an empty directory with no node_modules so playwright resolution fails.
  local empty rc; empty=$(mktemp -d)
  # These checks download nothing — they run with the self-install switched off by ORANGEKIT_UI_PROBE_NO_INSTALL=1 (hermetic)
  # (Node 24 rarely dies with 139 during shutdown after process.exit(2) — the verdict is taken from the output already produced, and only 2 · 139 are accepted as the code)
  local uo; rc=0; uo=$(cd "$empty" && ORANGEKIT_UI_PROBE_NO_INSTALL=1 node "$RUNNER" '{"url":"about:blank","viewports":["desktop"],"timeout":5}' 2>/dev/null) || rc=$?
  if { [ "$rc" -eq 2 ] || [ "$rc" -eq 139 ]; } && <<<"$uo" grep -q '"undecidable":"playwright'; then ok "playwright missing → exit 2 (undecidable, not a block)"
  else bad "playwright is missing yet exit ${rc}" "folding undecidable into a defect makes a false positive"; fi

  sec "browser self-install (proving only the branches, downloading nothing)"
  local ro
  # (a) opt-out: it does not install, gives exit 2 + the reason, and no node_modules appears in the tools directory
  rc=0; ro=$(cd "$empty" && ORANGEKIT_STATE_DIR="$empty/state" ORANGEKIT_UI_PROBE_NO_INSTALL=1 bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && <<<"$ro" grep -q 'auto-install is off' && [ ! -d "$empty/state/tools/node_modules" ]; then
    ok "ORANGEKIT_UI_PROBE_NO_INSTALL=1 → no install, exit 2 · reason 'auto-install is off'"
  else bad "the opt-out path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  # (b) resolution order: when cwd has none, the tools directory's playwright is **found and used** (the launch-failure reason of a fake package is the proof)
  mkdir -p "$empty/state/tools/node_modules/playwright"
  printf '{"name":"playwright","version":"0.0.0","main":"index.js"}\n' > "$empty/state/tools/node_modules/playwright/package.json"
  printf 'module.exports = { chromium: { launch: async () => { throw new Error("stub-launch-marker"); } } };\n' > "$empty/state/tools/node_modules/playwright/index.js"
  rc=0; ro=$(cd "$empty" && node "$RUNNER" "{\"url\":\"about:blank\",\"viewports\":[\"desktop\"],\"timeout\":5,\"toolsDir\":\"$empty/state/tools\"}" 2>/dev/null) || rc=$?
  # (Node 24 rarely dies with 139 during shutdown after process.exit(2) — the output is already out by then, so judge by the output and allow only 2 · 139 as the code)
  if { [ "$rc" -eq 2 ] || [ "$rc" -eq 139 ]; } && <<<"$ro" grep -q 'tools:playwright: stub-launch-marker'; then
    ok "resolution order cwd → tools: it finds the tools directory's playwright and tries to launch it"
  else bad "the tools directory is not in the resolution order (exit ${rc})" "$(printf '%s' "$ro" | head -c 300)"; fi
  rm -rf "${empty:?}/state"
  # (c) failure marker: a marker within 60 minutes is not retried and its reason is given (npm is not called)
  mkdir -p "$empty/state/tools"; printf 'fake install failure reason\n' > "$empty/state/tools/install-failed"
  rc=0; ro=$(cd "$empty" && ORANGEKIT_STATE_DIR="$empty/state" bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && <<<"$ro" grep -q 'fake install failure reason' && [ ! -d "$empty/state/tools/node_modules" ]; then
    ok "recent failure marker → no retry, exit 2 · the earlier reason is given as it is"
  else bad "the failure-marker path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  # (d) the path that really attempts the install — with a fake npm that fails: it tries, gives the install command's last line as the reason, leaves the marker, and exits 2 (neither a silent pass nor a defect)
  rm -rf "${empty:?}/state"; mkdir -p "$empty/bin"
  printf '#!/bin/bash\necho "fake-npm-boom" >&2\nexit 1\n' > "$empty/bin/npm"; chmod +x "$empty/bin/npm"
  rc=0; ro=$(cd "$empty" && PATH="$empty/bin:$PATH" ORANGEKIT_STATE_DIR="$empty/state" bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && <<<"$ro" grep -q 'fake-npm-boom' && [ -s "$empty/state/tools/install-failed" ]; then
    ok "a failed install attempt → exit 2 · the install command's last line is the reason · the failure marker is left"
  else bad "the install-failure path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  rm -rf "${empty:?}"

  # From here on playwright must actually be present.
  # The verdict is on **whether it is null** — a successful result also always carries the
  # "undecidable":null key, so grepping the key name alone always matches and skips the whole check.
  QUALITY=0; VIEWPORTS="desktop"; RECON=0; TIMEOUT=5
  probe "about:blank" "" || true
  if ! <<<"$RESULT" grep -q '"undecidable":null'; then
    sec "block proof"
    skip "clean/broken fixtures unverified — playwright cannot be resolved in this directory" \
      "run npm i -D playwright && npx playwright install chromium, then run again. This is unverified, not a silent pass."
    printf "\n────────────────────────────────────────────\n"
    printf "  pass %s · warn %s · fail %s\n\n" "$PASS" "$WARN" "$FAIL"
    [ "$FAIL" -gt 0 ] && return 1
    return 0
  fi

  # ① The baseline false-positive check comes first — a clean fixture must produce no defect.
  sec "baseline (no false positives)"
  probe "file://$fx/clean.html" ""
  local ce; ce=$(printf '%s' "$RESULT" | jq -r '[.runtime.consoleErrors,.runtime.pageErrors,.runtime.failedRequests,(.assets.brokenImages // []),(.assets.failedFonts // []),(.assets.wrongImages // []),(.assets.imageWarnings // []),(.layout.occluded // []),(.interaction.defects // []),(.interaction.warnings // []),(.interaction.sweep // [])]|map(length)|add')
  if [ "$(num "$ce")" -eq 0 ]; then ok "clean.html → 0 defects · 0 broken assets · 0 occlusions (no false positives)"
  else bad "${ce} defect(s) in clean.html" "a check that blocks only misses and not false positives is soon ignored"; fi

  # ② Does the fixture with a planted defect get caught **for the intended reason**?
  sec "block proof (defect fixture)"
  probe "file://$fx/broken.html" ""
  local c p f
  c=$(num "$(printf '%s' "$RESULT" | jq -r '.runtime.consoleErrors|length')")
  p=$(num "$(printf '%s' "$RESULT" | jq -r '.runtime.pageErrors|length')")
  f=$(num "$(printf '%s' "$RESULT" | jq -r '.runtime.failedRequests|length')")
  [ "$c" -gt 0 ] && ok "console error detected (${c})" || bad "console error not detected"
  [ "$p" -gt 0 ] && ok "uncaught exception detected (${p})" || bad "uncaught exception not detected"
  [ "$f" -gt 0 ] && ok "failed request detected (${f})" || bad "failed request not detected"
  local bi oc
  bi=$(num "$(printf '%s' "$RESULT" | jq -r '.assets.brokenImages // [] | length')")
  oc=$(num "$(printf '%s' "$RESULT" | jq -r '.layout.occluded // [] | length')")
  [ "$bi" -gt 0 ] && ok "broken image detected (${bi})" || bad "broken image not detected" "it must count visible img elements with naturalWidth 0"
  [ "$oc" -gt 0 ] && ok "fixed-bar occlusion detected (${oc})" || bad "fixed-bar occlusion not detected" "after scrolling to the end it must count buttons that overlap a fixed bar"
  local uf; uf=$(num "$(printf '%s' "$RESULT" | jq -r '.assets.failedFonts // [] | length')")
  [ "$uf" -gt 0 ] && ok "declared-but-unloaded font detected (${uf})" || bad "unloaded font not detected" "it must count a computed font-family first value that document.fonts never loaded"

  # ③ The wrongly placed image axis — it must be detected by name (the intended reason), and a normal asset must produce nothing.
  sec "image axis (no false positives → detection by defect name)"
  probe "file://$fx/images-clean.html" ""
  local cw cwn ci; cw=$(num "$(printf '%s' "$RESULT" | jq -r '(.assets.wrongImages // [])|length')")
  cwn=$(num "$(printf '%s' "$RESULT" | jq -r '(.assets.imageWarnings // [])|length')")
  ci=$(num "$(printf '%s' "$RESULT" | jq -r '.assets.imagesChecked // 0')")
  if [ "$cw" -eq 0 ] && [ "$cwn" -eq 0 ] && [ "$ci" -ge 3 ]; then ok "images-clean.html → ${ci} 2x assets · SVG · contain · sprites measured, 0 defects · 0 WARN"
  else bad "images-clean.html has ${cw} image defect(s) · ${cwn} WARN (${ci} measured)" "seeing a normal 2x asset as a defect soon turns the guard off. If 0 were measured, the check did not run"; fi
  probe "file://$fx/images-bad.html" ""
  local k
  for k in distorted sheet; do
    local n; n=$(num "$(printf '%s' "$RESULT" | jq -r --arg k "$k" '[(.assets.wrongImages // [])[]|select(.kind==$k)]|length')")
    [ "$n" -gt 0 ] && ok "wrongly placed image · ${k} detected (${n})" || bad "wrongly placed image · ${k} not detected" "a defect planted in images-bad.html"
  done
  local nbg; nbg=$(num "$(printf '%s' "$RESULT" | jq -r '[(.assets.wrongImages // [])[]|select(.via=="background")]|length')")
  [ "$nbg" -gt 0 ] && ok "a sheet in a CSS background image is also detected (${nbg})" || bad "CSS background sheet not detected"
  for k in upscaled cropped; do
    local n; n=$(num "$(printf '%s' "$RESULT" | jq -r --arg k "$k" '[(.assets.imageWarnings // [])[]|select(.kind==$k)]|length')")
    [ "$n" -gt 0 ] && ok "image WARN · ${k} detected (${n})" || bad "image WARN · ${k} not detected"
  done
  local jrc=0; bash "$0" --url "file://$fx/images-bad.html" --viewport desktop --quality off --json --out "$(mktemp -d)" >/dev/null 2>&1 || jrc=$?
  [ "$jrc" -eq 1 ] && ok "exit 1 even when the only defect is a wrongly placed image (--json included)" || bad "image defect but --json exit ${jrc}" "the exit code must be the same regardless of formatting"
  local cdir; cdir=$(mktemp -d)
  local prev="$fx/img/sheet.png"
  bash "$0" --url "file://$fx/images-clean.html" --viewport desktop --quality off --compare "$prev" --out "$cdir" >/dev/null 2>&1
  if [ -s "$cdir/compare-desktop.png" ]; then ok "--compare → composite PNG made (compare-desktop.png)"
  else bad "--compare did not make a composite PNG" "$cdir"; fi
  if grep -q '^file://.*images-clean.html$' "$cdir/landed-url.txt" 2>/dev/null; then ok "--compare → the address at the moment the picture was taken (landed-url.txt — design-conformance checks it against the row's route)"
  else bad "--compare left no address it was taken at" "$(cat "$cdir/landed-url.txt" 2>&1)"; fi
  local crc=0; bash "$0" --url "file://$fx/images-clean.html" --viewport desktop --quality off --compare "$cdir/missing-file.png" --out "$cdir" >/dev/null 2>&1 || crc=$?
  [ "$crc" -eq 0 ] && ok "design preview missing → reported undecidable, not a defect (exit 0)" || bad "a missing preview gave exit ${crc}" "folding undecidable into a block is wrong"
  rm -rf "$cdir"

  # (4) Control axis — 0 on a healthy field; a planted defect must match down to its kind and name
  sec "control axis (no false positives → detection by defect name)"
  VIEWPORTS=mobile; probe "file://$fx/fields-clean.html" ""
  local fd fc; fd=$(printf '%s' "$RESULT" | jq -r '[(.interaction.defects // [])[]|"\(.kind):\(.name)"]|join(", ")'); fc=$(num "$(printf '%s' "$RESULT" | jq -r '.interaction.checked // 0')")
  if [ -z "$fd" ] && [ "$fc" -ge 7 ] && [ "$(printf '%s' "$RESULT" | jq -r '.interaction.stopped')" = null ]; then ok "fields-clean.html → ${fc} input(s) measured, 0 defects (label wrapping · a filling input · an eye button · a picker · read-only · multi-line)"
  else bad "fields-clean.html false positive (${fc} measured): $fd" "$(printf '%s' "$RESULT" | jq -c '.interaction')"; fi
  probe "file://$fx/fields-bad.html" ""
  fd=$(printf '%s' "$RESULT" | jq -r '[(.interaction.defects // [])[]|"\(.kind):\(.name)"]|sort|join(", ")')
  [ "$fd" = "dead-frame:Birth date, dead-frame:Full name, dead-lookalike:+62" ] && ok "fields-bad.html → two thin inputs · one dead picker detected by name" || bad "control defect detection is off: $fd" "it must be two dead-frame (Full name · Birth date) + one dead-lookalike (+62)"
  [ "$(printf '%s' "$RESULT" | jq -r '[(.interaction.warnings // [])[]|"\(.kind):\(.name)"]|join(",")')" = "icon:Birth date,dead-lookalike:Plan: Free" ] && ok "a dead icon inside a frame · an info row with no cue → WARN (not a defect)" || bad "the dead-icon WARN is off"
  probe "file://$fx/fields-covered.html" ""
  if [ "$(printf '%s' "$RESULT" | jq -r '.interaction.checked')" = 0 ] && printf '%s' "$RESULT" | jq -r '.interaction.stopped' | grep -q '1 input(s) covered by something else'; then ok "a covered input → counted as unmeasured, not as a pass"
  else bad "an input that was never pressed was counted as a pass" "$(printf '%s' "$RESULT" | jq -c '.interaction')"; fi
  # 4-b interaction sweep — baseline 0 → the defect fixture gives I1·I2·I3 by name → with it off there is nothing
  sec "Interaction sweep (no false positives → I1~I11 detected by name → --interaction off)"
  probe "file://$fx/sweep-clean.html" ""
  local sw; sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|"\(.id):\(.level):\(.name)"]|join(", ")')
  if [ "$(printf '%s' "$RESULT" | jq -r '.interaction.sweep|type')" = array ] && [ -z "$sw" ]; then ok "sweep-clean.html → 0 sweep findings (a length limit · aria-invalid · role=alert · a disabled control with a reason · code cells that clear when pressed are not defects)"
  else bad "sweep-clean.html false positive: ${sw:-no sweep key}" "$(printf '%s' "$RESULT" | jq -c '.interaction.sweep')"; fi
  probe "file://$fx/sweep-bad.html" ""
  sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|"\(.id):\(.level):\(.name)"]|sort|join(", ")')
  [ "$sw" = "I1:defect:Phone A, I2:warn:Send, I3:warn:Code 1" ] && ok "sweep-bad.html → I1 defect (Phone A) · I2 WARN (Send) · I3 WARN (Code 1) detected by name" || bad "sweep detection is off: $sw" "it must be I1 defect Phone A · I2 WARN Send · I3 WARN Code 1"
  printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I1").why' | grep -q 'no length limit and no immediate alert' && ok "I1 reason text \"no length limit and no immediate alert\"" || bad "the I1 reason is off"
  printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I2").why' | grep -q 'disabled with no visible reason' && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I3").why' | grep -q 'a filled code cell cannot be entered again after pressing it' && ok "I2·I3 reason texts are as the contract says" || bad "the I2·I3 reason texts are off"
  # I4 — a 14px input on mobile is a defect, 16px passes, 14px on desktop has no verdict
  probe "file://$fx/sweep-font.html" ""
  sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|"\(.id):\(.level):\(.name)"]|sort|join(", ")')
  [ "$sw" = "I4:defect:Small" ] && ok "sweep-font.html (mobile) → only the 14px input (Small) is an I4 defect · 16px (Fine) passes" || bad "I4 detection is off: $sw" "it must be one I4 defect, Small"
  printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I4").why' | grep -q 'input text under 16px' && ok "I4 reason text \"input text under 16px\"" || bad "the I4 reason is off"
  VIEWPORTS=desktop; probe "file://$fx/sweep-font.html" ""; VIEWPORTS=mobile
  [ -z "$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I4")]|.[]|.name')" ] && ok "a 14px input on the desktop viewport → no I4 verdict" || bad "I4 was reported on desktop"
  # I5 — a dialog with a close button and a dialog that closes on Esc pass, with neither it is a WARN
  probe "file://$fx/sweep-modal.html" ""
  sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|"\(.id):\(.level):\(.name)"]|sort|join(", ")')
  [ "$sw" = "I5:warn:Trapped" ] && ok "sweep-modal.html → a dialog with a close button and a dialog that closes on Esc pass, only Trapped, which has neither, is an I5 WARN" || bad "I5 detection is off: $sw" "it must be one I5 WARN, Trapped"
  printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I5").why' | grep -q 'modal with no way to close' && ok "I5 reason text \"modal with no way to close\"" || bad "the I5 reason is off"
  # I7 — a way back on a sub-screen: pass if present · WARN if absent · a tab root (the navigation points at the current path) has no verdict
  probe "file://$fx/sweep-nav-back.html" ""
  [ -z "$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I7")]|.[]|.name')" ] && ok "sweep-nav-back.html → no I7 if there is a back button in the header" || bad "I7 was reported though there is a back button"
  probe "file://$fx/sweep-nav-noback.html" ""
  printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I7").why' | grep -q 'the sub-screen has no visible way back' && ok "sweep-nav-noback.html → I7 WARN \"the sub-screen has no visible way back\"" || bad "I7 did not catch a sub-screen with no back"
  probe "file://$fx/sweep-nav-tabroot.html" ""
  [ -z "$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I7")]|.[]|.name')" ] && ok "sweep-nav-tabroot.html → a tab root has no I7 even without a back" || bad "I7 was reported on a tab root"
  # I6 — a real stream passes · mp4 src + a call → defect · only img + a call → defect · no call → no verdict (--devices fake)
  DEVICES=fake
  for k in live mp4 img none; do
    probe "file://$fx/sweep-device-$k.html" ""
    sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I6")|"\(.level)"]|join(",")')
    case "$k" in
      live) [ -z "$sw" ] && [ "$(printf '%s' "$RESULT" | jq -r '.device.liveVideo')" = 1 ] && ok "a video with a MediaStream attached → pass (device.liveVideo 1 · $(printf '%s' "$RESULT" | jq -r '.device.getUserMediaCalls') calls)" || bad "a live stream did not pass: ${sw:-none}" "$(printf '%s' "$RESULT" | jq -c '.device')" ;;
      mp4)  [ "$sw" = defect ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I6").why' | grep -q 'a recording or picture used where the device function belongs' && ok "mp4 src video + a getUserMedia call → I6 defect (reason matches)" || bad "an mp4 src was not counted as a defect: ${sw:-none}" "$(printf '%s' "$RESULT" | jq -c '.device')" ;;
      img)  [ "$sw" = defect ] && ok "only img with no video + a getUserMedia call → I6 defect" || bad "a camera slot with only an img was not counted as a defect: ${sw:-none}" "$(printf '%s' "$RESULT" | jq -c '.device')" ;;
      none) [ -z "$sw" ] && [ "$(printf '%s' "$RESULT" | jq -r '.device.getUserMediaCalls')" = 0 ] && ok "no getUserMedia call → no I6 verdict" || bad "I6 was reported with no call: ${sw}" ;;
    esac
  done
  DEVICES=""
  local sj sjrc sorc
  # I8 — mixed display languages: only when phrases in languages other than the baseline (<html lang> · --display-lang · majority language) number two or more distinct ones. One word · a brand · a unit · a single phrase are not counted
  sw8() { printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I8")|"\(.level):\(.name)"]|join(",")'; }
  probe "file://$fx/sweep-lang-bad.html" ""
  [ "$(sw8)" = "warn:en (3)" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I8").why' | grep -q 'mixed display languages — baseline id(<html lang="id">)' && ok "sweep-lang-bad.html → 3 English phrases under <html lang=id> → I8 WARN \"mixed display languages\" (the one-word Email · the brand WhatsApp are not counted)" || bad "I8 detection is off: $(sw8)" "it must be warn:en (3) · baseline id(<html lang>)"
  probe "file://$fx/sweep-lang-clean.html" ""
  [ -z "$(sw8)" ] && ok "sweep-lang-clean.html → one-word labels · brands · prices · units · a single phrase in another language (Log out) give no I8" || bad "sweep-lang-clean.html false positive: $(sw8)"
  probe "file://$fx/sweep-lang-nolang.html" ""
  [ "$(sw8)" = "warn:en (2)" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I8").why' | grep -q 'majority language of the screen' && ok "sweep-lang-nolang.html → with neither lang nor an argument, the screen's majority language (Korean) is the baseline, 2 English phrases are an I8 WARN" || bad "the majority-language I8 is off: $(sw8)"
  DISPLAY_LANG=en; probe "file://$fx/sweep-lang-bad.html" ""; DISPLAY_LANG=""
  [ "$(sw8 | cut -c1-8)" = "warn:id " ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I8").why' | grep -q -- '--display-lang en' && ok "--display-lang en takes priority over <html lang> — the Indonesian phrases are caught as another language" || bad "the --display-lang priority is off: $(sw8)"
  DISPLAY_LANG="Bahasa Indonesia"; probe "file://$fx/sweep-lang-clean.html" ""; DISPLAY_LANG=""
  [ -z "$(sw8)" ] && ok "--display-lang \"Bahasa Indonesia\" (written as a name) → read as id, so a clean screen gives no I8" || bad "the language name was not read: $(sw8)"
  # I9 — duplicate submit: a defect if nothing prevents it, an immediate lock · an in-progress flag · disabled pass. The request is intercepted, so it does not go to a server
  probe "file://$fx/sweep-dup-bad.html" ""
  sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I9")|"\(.level):\(.name)"]|join(",")')
  [ "$sw" = "defect:Place order" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I9").why' | grep -q 'duplicate submit — pressing an active submit button twice quickly sent the same change request 2 times' && ok "sweep-dup-bad.html → filling the required field and pressing twice gives the same POST 2 times → I9 defect \"duplicate submit\" (an intercepted request)" || bad "I9 detection is off: ${sw:-none}" "it must be defect:Place order · the same change request 2 times"
  probe "file://$fx/sweep-dup-clean.html" ""
  sw=$(printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I9")]|length')
  [ "$sw" = 0 ] && ok "sweep-dup-clean.html → a submit with an immediate lock · an in-progress flag · disabled from the start gives no I9" || bad "sweep-dup-clean.html false positive: I9 ${sw}"
  sjrc=0; bash "$SELF_ABS" --url "file://$fx/sweep-dup-bad.html" --viewport mobile --quality off --json --out "$(mktemp -d)" >/dev/null 2>&1 || sjrc=$?
  [ "$sjrc" -eq 1 ] && ok "even only I9 gives exit 1 (including --json)" || bad "an I9 defect but --json exit ${sjrc}"
  # I12 — unreachable controls: a locked body is a defect (a person drags and nothing moves), a draggable screen · an inner scroll shell gives none — looked at at two heights (844 · 667)
  sw12() { printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I12")|"\(.level):\(.name)"]|join(",")'; }
  probe "file://$fx/sweep-reach-bad.html" ""
  [ "$(sw12)" = "defect:Continue" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I12").why' | grep -q 'Unreachable: 「Continue」 is .*px below the screen.*scroll locked: body overflow hidden' && ok "sweep-reach-bad.html → 1300px of content in body overflow hidden · a button below → I12 defect \"Unreachable … scroll locked\"" || bad "I12 detection is off: $(sw12)" "it must be defect:Continue · the scroll-locked reason"
  probe "file://$fx/sweep-reach-ok.html" ""; [ -z "$(sw12)" ] && ok "sweep-reach-ok.html → the same content on a draggable screen gives no I12 (a person drags and reaches it)" || bad "I12 on a draggable screen: $(sw12)"
  probe "file://$fx/sweep-reach-shell.html" ""; [ -z "$(sw12)" ] && ok "sweep-reach-shell.html → the body is locked but an inner area scrolls, so no I12 (shell)" || bad "I12 on an inner-scroll shell: $(sw12)"
  sjrc=0; bash "$SELF_ABS" --url "file://$fx/sweep-reach-bad.html" --viewport mobile --quality off --json --out "$(mktemp -d)" >/dev/null 2>&1 || sjrc=$?
  [ "$sjrc" -eq 1 ] && ok "even only I12 gives exit 1 (including --json)" || bad "an I12 defect but --json exit ${sjrc}"
  # hands — every action of both runners passes through the "hands" block of usage-test.browser.mjs: 0 direct calls outside the block (proof that the defect class is structurally gone)
  local hl; hl=$(cat "$HERE/usage-test.browser.mjs" "$HERE/ui-probe.browser.mjs" | awk '/^\/\/ ═══ hands start/{h=1;next} /^\/\/ ═══ hands end/{h=0;next} !h' | grep -cE '\.fill\(|\.click\(|\.check\(|scrollIntoViewIfNeeded|window\.scrollTo')
  [ "$hl" -eq 0 ] && ok "0 direct actions outside the hands — .fill( · .click( · .check( · scrollIntoViewIfNeeded · window.scrollTo are not outside the \"hands\" block in either .mjs" || bad "direct actions outside the hands: ${hl}" "$(cat "$HERE/usage-test.browser.mjs" "$HERE/ui-probe.browser.mjs" | awk '/^\/\/ ═══ hands start/{h=1;next} /^\/\/ ═══ hands end/{h=0;next} !h' | grep -nE '\.fill\(|\.click\(|\.check\(|scrollIntoViewIfNeeded|window\.scrollTo' | head -5)"
  # I10 — structure of same-name inputs across screens: WARN only when the two screens differ, none if they match · or if there is only one screen
  sw10() { printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I10")|"\(.level):\(.name)"]|join(",")'; }
  ALSO_URLS="file://$fx/sweep-sig-b.html"; probe "file://$fx/sweep-sig-a.html" ""; ALSO_URLS=""
  [ "$(sw10)" = "warn:phone number" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I10").why' | grep -q 'country select+input · maxlength 15.*fixed prefix+input · maxlength 12' && ok "sweep-sig-a (country select · 15) + sweep-sig-b (fixed prefix · 12) → I10 WARN \"the structure of same-name inputs differs between screens\"" || bad "I10 detection is off: $(sw10)" "$(printf '%s' "$RESULT" | jq -c '.interaction.sweep')"
  ALSO_URLS="file://$fx/sweep-sig-same.html"; probe "file://$fx/sweep-sig-a.html" ""; ALSO_URLS=""
  [ -z "$(sw10)" ] && ok "two screens with the same structure (an input that exists on only one screen is not compared) → no I10" || bad "sweep-sig-same.html false positive: $(sw10)"
  probe "file://$fx/sweep-sig-b.html" ""
  [ -z "$(sw10)" ] && ok "with only one screen, I10 is skipped" || bad "I10 was reported on a single screen: $(sw10)"
  # I11 — the safe area of a control fixed at the very bottom on mobile
  sw11() { printf '%s' "$RESULT" | jq -r '[(.interaction.sweep // [])[]|select(.id=="I11")|"\(.level):\(.name)"]|join(",")'; }
  probe "file://$fx/sweep-safe-bad.html" ""
  [ "$(sw11)" = "warn:Next" ] && printf '%s' "$RESULT" | jq -r '.interaction.sweep[]|select(.id=="I11").why' | grep -q 'no safe-area padding on the bottom fixed element' && ok "sweep-safe-bad.html (mobile) → the bottom fixed button Next has no env(safe-area-inset-bottom) → I11 WARN" || bad "I11 detection is off: $(sw11)"
  probe "file://$fx/sweep-safe-ok.html" ""; [ -z "$(sw11)" ] && ok "sweep-safe-ok.html → no I11 if the stylesheet has env(safe-area-inset-bottom)" || bad "I11 though safe-area is present: $(sw11)"
  probe "file://$fx/sweep-safe-none.html" ""; [ -z "$(sw11)" ] && ok "sweep-safe-none.html → no I11 if there is no bottom fixed element (only a fixed header at the top)" || bad "I11 though nothing is fixed at the bottom: $(sw11)"
  VIEWPORTS=desktop; probe "file://$fx/sweep-safe-bad.html" ""; VIEWPORTS=mobile
  [ -z "$(sw11)" ] && ok "no I11 verdict on the desktop viewport" || bad "I11 was reported on desktop"
  sorc=0; sj=$(bash "$SELF_ABS" --url "file://$fx/sweep-dup-bad.html" --viewport mobile --quality off --interaction off --json --out "$(mktemp -d)" 2>/dev/null) || sorc=$?
  [ "$sorc" -eq 0 ] && [ "$(printf '%s' "$sj" | jq -r '.interaction|has("sweep")')" = false ] && ok "--interaction off → I8~I11 are off too (the duplicate-submit fixture gives exit 0 · no sweep)" || bad "--interaction off did not switch off I8~I11 (exit ${sorc})"
  sjrc=0; bash "$SELF_ABS" --url "file://$fx/sweep-bad.html" --viewport mobile --quality off --json --out "$(mktemp -d)" >/dev/null 2>&1 || sjrc=$?
  [ "$sjrc" -eq 1 ] && ok "even only I1 gives exit 1 (including --json)" || bad "an I1 defect but --json exit ${sjrc}"
  sorc=0; sj=$(bash "$SELF_ABS" --url "file://$fx/sweep-bad.html" --viewport mobile --quality off --interaction off --json --out "$(mktemp -d)" 2>/dev/null) || sorc=$?
  if [ "$sorc" -eq 0 ] && [ "$(printf '%s' "$sj" | jq -r '.interaction|has("sweep")')" = false ]; then ok "--interaction off → no sweep result · exit 0 (same as before)"
  else bad "--interaction off did not switch off the sweep (exit ${sorc})" "$(printf '%s' "$sj" | jq -c '.interaction.sweep' 2>/dev/null)"; fi

  local sdir src; sdir=$(mktemp -d); printf 'export default async (page) => { await page.getByRole("button", { name: "Open form" }).click(); };\n' > "$sdir/ok.mjs"; printf 'export default async () => { throw new Error("setup-boom"); };\n' > "$sdir/bad.mjs"
  src=0; bash "$SELF_ABS" --url "file://$fx/fields-clean.html#closed" --viewport mobile --quality off --setup "$sdir/ok.mjs" --ready '#late' --out "$sdir" >/dev/null 2>&1 || src=$?
  [ "$src" -eq 0 ] && ok "--setup → goes to the state that only appears after a press, and measures there" || bad "the --setup path gave exit ${src}"
  src=0; bash "$SELF_ABS" --url "file://$fx/fields-clean.html" --viewport mobile --quality off --setup "$sdir/bad.mjs" --out "$sdir" >"$sdir/o" 2>&1 || src=$?
  [ "$src" -eq 2 ] && grep -q 'setup-boom' "$sdir/o" && ok "setup failure → undecidable (exit 2) · with the reason" || bad "setup failure gave exit ${src}" "$(tail -2 "$sdir/o")"
  printf 'export default async (page) => { await page.evaluate(async () => { const s = await navigator.mediaDevices.getUserMedia({ video: true }); if (!s.getVideoTracks().length) throw new Error("no track"); await new Promise((ok, no) => navigator.geolocation.getCurrentPosition(ok, (e) => no(new Error(e.message)))); }); };\n' > "$sdir/dev.mjs"
  if command -v python3 >/dev/null 2>&1; then
    local port=$((20000 + RANDOM % 20000)) pid; (cd "$fx" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) & pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do curl -fs "http://127.0.0.1:$port/fields-clean.html" >/dev/null 2>&1 && break; sleep 0.3; done
    src=0; bash "$SELF_ABS" --url "http://127.0.0.1:$port/fields-clean.html" --viewport mobile --quality off --devices fake --setup "$sdir/dev.mjs" --out "$sdir" >"$sdir/o" 2>&1 || src=$?
    [ "$src" -eq 0 ] && ok "--devices fake → receives a camera stream and a location through the real API" || bad "the device API gave exit ${src} under --devices fake" "$(tail -3 "$sdir/o")"
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  fi
  # --allow-status (code · code:path-prefix) · ERR_ABORTED (exempted only after a navigation) — proved with a local server. /gone.json · /api/x (fetch 404) · /missing.png (image 404) · /slow (never responds — for the ERR_ABORTED test)
  local adir="$sdir/allow"; mkdir -p "$adir"
  printf '<!doctype html><title>t</title><main>ok</main><img src="/missing.png" width=4 height=4><script>fetch("/gone.json").catch(()=>{});fetch("/api/x").catch(()=>{});</script>\n' > "$adir/allow.html"
  printf '<!doctype html><title>t</title><main>base</main>\n' > "$adir/base.html"
  # The cancellation is made with window.stop() (this Chromium raises no failure event for a request cut by a navigation). stop.mjs = without a navigation · stopnav.mjs = a main-frame navigation **after** the cancellation
  printf 'export default async (page) => { await page.evaluate(() => { const s = document.createElement("script"); s.src = "/slow?s"; document.head.appendChild(s); setTimeout(() => window.stop(), 100); }); await page.waitForTimeout(400); };\n' > "$adir/stop.mjs"
  printf 'export default async (page) => { await page.evaluate(() => { const s = document.createElement("script"); s.src = "/slow?s"; document.head.appendChild(s); setTimeout(() => window.stop(), 100); }); await page.waitForTimeout(400); await page.goto(new URL("/next.html", page.url()).href); };\n' > "$adir/stopnav.mjs"
  printf '<!doctype html><title>t</title><main>next</main>\n' > "$adir/next.html"
  printf 'const fs=require("fs");require("http").createServer((q,r)=>{const f=process.argv[2]+q.url;if(/^\\/[a-z]+\\.html$/.test(q.url)){r.setHeader("content-type","text/html");r.end(fs.readFileSync(f));}else if(q.url.startsWith("/slow")){}else{r.statusCode=404;r.end("no");}}).listen(Number(process.argv[3]),"127.0.0.1");\n' > "$adir/srv.cjs"
  local aport=$((20000 + RANDOM % 20000)) apid ajson n404 nabort nurl
  node "$adir/srv.cjs" "$adir" "$aport" & apid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do curl -fs "http://127.0.0.1:$aport/allow.html" >/dev/null 2>&1 && break; sleep 0.3; done
  aprobe() { ajson=$(bash "$SELF_ABS" --url "http://127.0.0.1:$aport/$1" --viewport desktop --quality off --json "${@:2}" --out "$adir/o" 2>/dev/null); }
  fr() { printf '%s' "$ajson" | jq -r "$1" 2>/dev/null; }   # apply a jq filter to failedRequests
  # Without --allow-status: all three 404s (two fetches · one image) are defects
  aprobe allow.html
  n404=$(fr '[.runtime.failedRequests[]|select(.status==404)]|length')
  if [ "$n404" = 3 ]; then ok "without --allow-status: a 404 counts as a failed request (3: gone.json · api/x · missing.png)"; else bad "a 404 response was not counted as a failed request (${n404})" "$(fr -c '.runtime.failedRequests')"; fi
  # A code with no prefix — a 404 for an asset (image) is not hidden
  aprobe allow.html --allow-status 401,404
  n404=$(fr '[.runtime.failedRequests[]|select(.status==404)]|length'); nurl=$(fr '[.runtime.failedRequests[]|select(.status==404)|.url]|join(",")')
  if [ "$n404" = 1 ] && case "$nurl" in */missing.png) true ;; *) false ;; esac; then ok "--allow-status 404 (no prefix): the fetch 404 drops out and the image request's 404 (missing.png) stays"
  else bad "a 404 declaration with no prefix hid a missing asset or failed to drop the fetch 404 (${n404}: ${nurl})" "$(fr -c '.runtime.failedRequests')"; fi
  # Path prefix — only for responses under that path
  aprobe allow.html --allow-status 404:/api/
  n404=$(fr '[.runtime.failedRequests[]|select(.status==404)]|length'); nurl=$(fr '[.runtime.failedRequests[]|select(.status==404)|.url]|sort|join(",")')
  if [ "$n404" = 2 ] && case "$nurl" in *gone.json*missing.png*) true ;; *) false ;; esac && ! printf '%s' "$nurl" | grep -q '/api/'; then ok "--allow-status 404:/api/: only the 404 under that prefix drops out (gone.json · missing.png stay)"
  else bad "the path prefix did not apply only to that path (${n404}: ${nurl})" "$(fr -c '.runtime.failedRequests')"; fi
  # Giving the scope by a prefix can exempt images too
  aprobe allow.html --allow-status 404:/api/,404:/missing
  n404=$(fr '[.runtime.failedRequests[]|select(.status==404)]|length'); nurl=$(fr '[.runtime.failedRequests[]|select(.status==404)|.url]|join(",")')
  if [ "$n404" = 1 ] && case "$nurl" in */gone.json) true ;; *) false ;; esac; then ok "--allow-status 404:/api/,404:/missing: an image 404 whose scope is given by a prefix drops out (only gone.json stays)"
  else bad "an asset 404 with a prefix was not dropped (${n404}: ${nurl})" "$(fr -c '.runtime.failedRequests')"; fi
  # ERR_ABORTED and navigation — the same cancellation (window.stop) without a navigation is a defect, and if a main-frame navigation follows it, the navigation is taken to have cancelled it
  aprobe base.html --setup "$adir/stop.mjs"
  nabort=$(fr '[.runtime.failedRequests[]|select((.status|tostring)|test("ABORTED"))]|length')
  if [ "$nabort" -ge 1 ]; then ok "ERR_ABORTED: a script request cancelled without a navigation counts as a defect (setup · window.stop)"; else bad "a cancellation with no navigation (window.stop) was not counted (${nabort})" "$(fr -c '.runtime.failedRequests')"; fi
  aprobe base.html --setup "$adir/stopnav.mjs"
  if [ "$(fr '.runtime.failedRequests|length')" = 0 ] && [ "$(fr '.undecidable')" = null ]; then ok "ERR_ABORTED: not counted if a main-frame navigation came after that request (the same cancellation · a navigation following it)"
  else bad "a cancellation after a navigation was counted as a defect" "$(fr -c '.runtime.failedRequests')"; fi
  kill "$apid" 2>/dev/null; wait "$apid" 2>/dev/null
  rm -rf "$sdir"

  # ── H3: target platform runtime ──────────────────────────────────────
  sec "Target platform runtime (H3 — WebKit + iPhone · Chromium + Android)"
  local pdir pfx plat rcp pw_real; pdir=$(mktemp -d); pfx="file://$fx"
  # (a) deciding the platform — the rules read from the PRD (no browser)
  mkdir -p "$pdir/p0" "$pdir/p1/dev/docs/prd" "$pdir/p2/dev/docs/prd" "$pdir/p3/dev/docs/prd" "$pdir/p4/dev/docs/prd" "$pdir/p5/dev/docs/prd" "$pdir/p6/dev/docs/prd" "$pdir/p7/dev/docs/prd" "$pdir/p8/dev/docs/prd"
  printf '# PRD\nInternal admin web. Used in a desktop browser.\n' > "$pdir/p1/dev/docs/prd/prd.md"
  printf '# PRD\n대상 플랫폼: 모바일 웹(iPhone Safari)\n' > "$pdir/p2/dev/docs/prd/prd.md"
  printf '# PRD\nIt is an Android app (expo).\n' > "$pdir/p3/dev/docs/prd/prd.md"
  printf '# PRD\n대상 플랫폼: 데스크톱\n모바일 앱 연동은 범위 밖. iOS 도 안 한다.\n' > "$pdir/p4/dev/docs/prd/prd.md"
  printf '# PRD\nTarget platform: desktop web (Chrome). Safari is supported too\n' > "$pdir/p5/dev/docs/prd/prd.md"
  printf '# PRD\nTarget platform: iOS and Android\n' > "$pdir/p6/dev/docs/prd/prd.md"
  printf '# PRD\nUser scenarios and conversion ratios are tracked. Admin web only.\n' > "$pdir/p7/dev/docs/prd/prd.md"
  printf '# PRD\nTarget platform: desktop web, mobile web (iPhone Safari)\n' > "$pdir/p8/dev/docs/prd/prd.md"
  local pc pcase pwant
  for pc in "p0|desktop|no PRD" "p1|desktop|a PRD with no mobile cue" "p2|ios|a Target platform line (mobile web)" "p3|android|only an Android cue" "p4|desktop|the Target platform line takes priority over body cues" "p5|desktop|\"desktop web (Chrome). Safari is supported too\" is not iOS" "p6|ios|iOS and Android declared (the representative is ios)" "p7|desktop|the ios in scenarios · ratios is not an iOS cue (word boundary)"; do
    pcase=${pc%%|*}; pwant=$(printf '%s' "$pc" | cut -d'|' -f2)
    plat=$(cd "$pdir/$pcase" && CLAUDE_PROJECT_DIR="$pdir/$pcase" bash "$SELF_ABS" --print-platform 2>/dev/null)
    [ "$plat" = "$pwant" ] && ok "automatic platform decision — $(printf '%s' "$pc" | cut -d'|' -f3) → $pwant" || bad "the platform decision is off — $(printf '%s' "$pc" | cut -d'|' -f3): ${plat:-empty} (expected $pwant)"
  done
  for pc in "p6|ios android" "p8|ios desktop" "p5|desktop" "p0|desktop"; do
    pcase=${pc%%|*}; pwant=${pc#*|}
    plat=$(cd "$pdir/$pcase" && CLAUDE_PROJECT_DIR="$pdir/$pcase" bash "$SELF_ABS" --print-platforms 2>/dev/null)
    [ "$plat" = "$pwant" ] && ok "all declared platforms — $pcase → \"${pwant}\"" || bad "--print-platforms is off — $pcase: \"${plat:-empty}\" (expected \"${pwant}\")"
  done
  plat=$(cd "$pdir/p1" && CLAUDE_PROJECT_DIR="$pdir/p1" bash "$SELF_ABS" --print-platform --platform ios 2>/dev/null)
  [ "$plat" = ios ] && ok "an explicit --platform beats the PRD decision" || bad "an explicit --platform was ignored: $plat"
  rcp=0; (cd "$pdir/p0" && bash "$SELF_ABS" --print-platform --platform windows >/dev/null 2>&1) || rcp=$?
  [ "$rcp" -eq 2 ] && ok "an unknown --platform value → exit 2 (usage error)" || bad "an unknown --platform value passed (exit $rcp)"

  # (b) the real runtime — if webkit is installed, the UA · device description are checked by value, if not it is counted as unverified (not counted as a pass)
  local ws wd wsw
  ws=$(bash "$SELF_ABS" --url "$pfx/sweep-font.html" --platform ios --viewport mobile --json 2>/dev/null); wd=$?
  if <<<"$ws" grep -q '"undecidable":"webkit'; then
    skip "iOS WebKit run proof unverified — there is no webkit browser" "run again after npx playwright install webkit. It is unverified, not a silent pass."
  else
    [ "$(printf '%s' "$ws" | jq -r '.platform.engine')" = webkit ] && printf '%s' "$ws" | jq -r '.platform.userAgent' | grep -q 'iPhone' && [ "$(printf '%s' "$ws" | jq -r '.platform.devices.mobile')" = "iPhone 15" ] \
      && ok "--platform ios → WebKit + iPhone 15 device description (iPhone in the UA)" || bad "the ios runtime is off" "$(printf '%s' "$ws" | jq -c '.platform' 2>/dev/null)"
    wsw=$(printf '%s' "$ws" | jq -r '[.interaction.sweep[]|select(.id=="I4")|.name]|join(",")')
    [ "$wd" -eq 1 ] && [ "$wsw" = "Small" ] && ok "I4 defect detected in WebKit too (14px input Small) → exit 1" || bad "I4 is off in the WebKit run (exit $wd · $wsw)"
    ws=$(bash "$SELF_ABS" --url "$pfx/sweep-clean.html" --platform ios --viewport mobile --json 2>/dev/null); wd=$?
    [ "$wd" -eq 0 ] && ok "a clean fixture in WebKit (sweep-clean) → exit 0 (no false positives)" || bad "a clean fixture came out as a defect in WebKit (exit $wd)" "$(printf '%s' "$ws" | jq -c '[.interaction.sweep[]|select(.level=="defect")]' 2>/dev/null)"
  fi
  ws=$(bash "$SELF_ABS" --url "$pfx/sweep-font.html" --platform android --viewport mobile --json 2>/dev/null); wd=$?
  if [ "$(printf '%s' "$ws" | jq -r '.platform.engine // empty')" = chromium ] && printf '%s' "$ws" | jq -r '.platform.userAgent' | grep -q 'Android' && [ "$(printf '%s' "$ws" | jq -r '.platform.devices.mobile')" = "Pixel 7" ] && [ "$wd" -eq 1 ]; then
    ok "--platform android → Chromium + Pixel 7 device description (Android in the UA) · I4 defect → exit 1"
  else bad "the android runtime is off (exit $wd)" "$(printf '%s' "$ws" | jq -c '.platform' 2>/dev/null)"; fi
  ws=$(bash "$SELF_ABS" --url "$pfx/sweep-clean.html" --platform desktop --viewport desktop --json 2>/dev/null)
  [ "$(printf '%s' "$ws" | jq -r '.platform.engine // empty')" = chromium ] && [ "$(printf '%s' "$ws" | jq -r '.platform.devices | length')" = 0 ] && ok "--platform desktop → same as before (Chromium · no device description)" || bad "desktop differs from the previous behaviour"

  # (c) no webkit — two branches proved with a fake playwright (webkit.launch throws · chromium is real)
  pw_real=$(node -e 'try{console.log(require.resolve("playwright"))}catch(e){}' 2>/dev/null)
  [ -n "$pw_real" ] || pw_real=$(ls -d "$PWD"/.claude/.orangekit/tools/node_modules/playwright 2>/dev/null | head -1)
  [ -n "$pw_real" ] || pw_real=$(ls -d "${ORANGEKIT_STATE_DIR:-$PWD/.claude/.orangekit}"/tools/node_modules/playwright 2>/dev/null | head -1)
  if [ -n "$pw_real" ]; then
    mkdir -p "$pdir/st/tools/node_modules/playwright" "$pdir/proj/dev/docs/prd"
    printf '{"name":"playwright","version":"0.0.0","main":"index.js"}\n' > "$pdir/st/tools/node_modules/playwright/package.json"
    printf 'const r=require(%s);module.exports={chromium:r.chromium,devices:r.devices,webkit:{launch:async()=>{throw new Error("stub-webkit-missing")}}};\n' "$(node -e 'console.log(JSON.stringify(process.argv[1]))' "$pw_real")" > "$pdir/st/tools/node_modules/playwright/index.js"
    printf '# PRD\nMobile web used in iPhone Safari.\n' > "$pdir/proj/dev/docs/prd/prd.md"
    local nw ne
    # an explicit ios — exit 2 + "unverified: no webkit" + the install command (neither a pass nor a defect)
    ne=$(cd "$pdir/proj" && CLAUDE_PROJECT_DIR="$pdir/proj" ORANGEKIT_STATE_DIR="$pdir/st" ORANGEKIT_UI_PROBE_NO_INSTALL=1 bash "$SELF_ABS" --url "$pfx/sweep-clean.html" --platform ios --viewport mobile 2>&1); wd=$?
    if [ "$wd" -eq 2 ] && <<<"$ne" grep -q 'unverified: no webkit' && <<<"$ne" grep -q 'playwright install webkit'; then ok "no webkit + an explicit --platform ios → exit 2 · \"unverified: no webkit\" + the install command (no false pass)"
    else bad "the no-webkit branch is off (exit $wd)" "$(printf '%s' "$ne" | tail -4)"; fi
    # an ios chosen by auto — falls back to Chromium + the iPhone device description, measures, and leaves an unverified line (not folded into a defect)
    ne=$(cd "$pdir/proj" && CLAUDE_PROJECT_DIR="$pdir/proj" ORANGEKIT_STATE_DIR="$pdir/st" ORANGEKIT_UI_PROBE_NO_INSTALL=1 bash "$SELF_ABS" --url "$pfx/sweep-clean.html" --viewport mobile --json 2>/dev/null); wd=$?
    if [ "$wd" -eq 0 ] && [ "$(printf '%s' "$ne" | jq -r '.platform.engine')" = chromium ] && printf '%s' "$ne" | jq -r '.platform.unverified' | grep -q 'unverified: no iOS WebKit' && printf '%s' "$ne" | jq -r '.platform.userAgent' | grep -q iPhone; then
      ok "no webkit + an ios chosen by auto → measured with Chromium + the iPhone device description, leaving \"unverified\" in platform.unverified (exit 0)"
    else bad "the auto ios fallback is off (exit $wd)" "$(printf '%s' "$ne" | jq -c '.platform' 2>/dev/null)"; fi
    # the fallback run still catches defects as before (the check does not loosen)
    ne=$(cd "$pdir/proj" && CLAUDE_PROJECT_DIR="$pdir/proj" ORANGEKIT_STATE_DIR="$pdir/st" ORANGEKIT_UI_PROBE_NO_INSTALL=1 bash "$SELF_ABS" --url "$pfx/sweep-font.html" --viewport mobile --json 2>/dev/null); wd=$?
    [ "$wd" -eq 1 ] && ok "a defect is exit 1 in the fallback run too (I4)" || bad "the fallback run missed a defect (exit $wd)"
  else skip "no-webkit branch unverified — no playwright path was found in this environment"; fi
  rm -rf "$pdir"
  [ "${ORANGEKIT_FX_WHY:-}" = "1" ] && printf '%s' "$RESULT" | jq -r '.runtime | to_entries[] | "      \(.key): \(.value|map(.text // .url)|join(" | "))"'

  printf "\n────────────────────────────────────────────\n"
  printf "  pass %s · warn %s · fail %s\n\n" "$PASS" "$WARN" "$FAIL"
  [ "$FAIL" -gt 0 ] && return 1
  return 0
}

# ── dispatch ─────────────────────────────────────────────────────────
if [ "$MODE" = "selftest" ]; then
  run_self_test; exit $?
fi

[ -n "$URL" ] || { printf '%s\n' "--url is required (see --help)" >&2; exit 2; }

# Evidence directory — keeps only the last 5 runs. Wherever something appends, put a cap with it.
if [ -z "$OUT" ]; then
  BASE="${ORANGEKIT_STATE_DIR:-$PWD/.claude/.orangekit}/ui-probe"
  OUT="$BASE/$(date -u +%Y%m%dT%H%M%SZ)"
  mkdir -p "$OUT" 2>/dev/null || OUT=""
  if [ -n "$OUT" ] && [ -d "$BASE" ]; then
    ls -1d "$BASE"/*/ 2>/dev/null | sort -r | tail -n +6 | while IFS= read -r old; do rm -rf "$old"; done
  fi
else
  mkdir -p "$OUT" 2>/dev/null || OUT=""
fi

probe_with_provision "$URL" "$OUT"
PROBE_RC=$?
if [ "$PROBE_RC" -ne 0 ] && [ -z "$RESULT" ]; then
  printf "undecidable — the runner produced no result (node %s)\n" "$(node --version 2>/dev/null)" >&2
  exit 2
fi

# H3: a fallback run (auto ios → Chromium) carries "unverified" in the JSON too — the H5 tally looks at this key
if [ -n "$FALLBACK_NOTE" ] && command -v jq >/dev/null 2>&1 && <<<"$RESULT" grep -q '"undecidable":null'; then
  RESULT=$(printf '%s' "$RESULT" | jq -c --arg n "$FALLBACK_NOTE" --arg w "$PLATFORM_EFF" '.platform.unverified = $n | .platform.requested = "ios"') || true
fi

if [ "$JSON_ONLY" -eq 1 ]; then
  printf '%s\n' "$RESULT"
  [ -n "$PROVISION_MSG" ] && printf 'auto-install: %s\n' "$PROVISION_MSG" >&2
  <<<"$RESULT" grep -q '"undecidable":"webkit' && printf 'unverified: no webkit — behaviour in iOS Safari could not be measured (this is not a pass). Install: %s\n' "${WEBKIT_HINT:-npx playwright install webkit}" >&2
  <<<"$RESULT" grep -q '"undecidable":null' || exit 2
  # The exit code must be the same whether or not there is formatting — a script that uses --json
  # and takes a defect as a pass is not a gate.
  command -v jq >/dev/null 2>&1 || exit 0
  DEFECTS=$(num "$(printf '%s' "$RESULT" | jq -r \
    '[.runtime.consoleErrors,.runtime.pageErrors,.runtime.failedRequests,(.assets.brokenImages // []),(.assets.failedFonts // []),(.assets.wrongImages // []),(.interaction.defects // []),[(.interaction.sweep // [])[]|select(.level=="defect")]]|map(length)|add')")
  [ "$DEFECTS" -gt 0 ] && exit 1
  exit 0
fi

report "$RESULT"; REPORT_RC=$?
[ "$REPORT_RC" -eq 2 ] && exit 2

printf "\n────────────────────────────────────────────\n"
printf "  defects %s · warnings %s · confirmed %s\n\n" "$FAIL" "$WARN" "$PASS"
[ "$FAIL" -gt 0 ] && exit 1
exit 0
