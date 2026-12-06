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
#   --insecure-origin-ok  treat an http verification host as a secure origin — for when the product's test environment is http, so
#                       secure-context-only APIs (crypto.subtle, geolocation) are blocked. The runner reproduces the condition, not the product code
#   --compare <PNG>     put the design preview PNG next to the implementation screenshot at the same width and make one compare-<viewport>.png
#                       (based on the first viewport — if the design is mobile, --viewport mobile). There is no pixel-diff verdict: differences in data and font
#                       rendering are the source of false positives, so the composite is **evidence the reviewer looks at with their eyes**. If the file is missing it is only reported as undecidable
#   --json              one unformatted blob of JSON
#   --self-test         self-test with fixtures
#   -h, --help
#
# Verdict: console errors, uncaught exceptions, failed requests, **broken images, and fonts that fail to load** are defects.
#       **A wrongly placed image** is also a defect — it loads fine but is drawn wrong: a squashed image (aspect off from the original by more than 10%) ·
#       a sheet or large original put whole into a small box (<=96px) (downscale 16x or more + piece-shaped). A stretched raster · a large original in a small box (over 4x) ·
#       an excessive cover crop are WARN (SVG is out of scope). The basis for the thresholds is the comment on inPageImageAudit in ui-probe.browser.mjs.
#       An element hidden behind a fixed bar (bottom nav, header) is a WARN — some screens deliberately cover content with an overlay, so it does not become a block.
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
TIMEOUT=15; QUALITY=1; JSON_ONLY=0; MODE="run"; INSECURE_OK=0; COMPARE=""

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
    --insecure-origin-ok) INSECURE_OK=1; shift ;;
    --compare)  COMPARE="${2:-}"; shift 2 || exit 2 ;;
    --json)     JSON_ONLY=1; shift ;;
    --self-test) MODE="selftest"; shift ;;
    -h|--help)  sed -n '2,41p' "$0" | sed -E 's/^#[[:space:]]?//'; exit 0 ;;
    *) printf "unknown option: %s (see --help)\n" "$1" >&2; exit 2 ;;
  esac
done

command -v node >/dev/null 2>&1 || {
  printf "undecidable — node not found. Node.js 18+ is required.\n" >&2; exit 2; }
[ -f "$RUNNER" ] || {
  printf "undecidable — the runner is missing: %s\n" "$RUNNER" >&2; exit 2; }

# ── one probe ─────────────────────────────────────────────────────────
# stdout is JSON, stderr is the human message. Exit code 2 = undecidable.
probe() {   # $1 url  $2 outdir("" means no screenshots)  → JSON into RESULT, returns 0/2
  local url="$1" outdir="$2" cfg
  cfg=$(node -e '
    const [url,ready,vps,out,ignore,recon,timeout,quality,insecure,compare,toolsDir] = process.argv.slice(1);
    process.stdout.write(JSON.stringify({
      url, ready: ready || null, viewports: vps.split(",").map(s=>s.trim()).filter(Boolean),
      out: out || null, ignore: ignore || null, recon: recon === "1",
      timeout: Number(timeout), quality: quality === "1", insecureOriginOk: insecure === "1", compare: compare || null, toolsDir: toolsDir || null,
    }));
  ' "$url" "$READY" "$VIEWPORTS" "$outdir" "$IGNORE" "$RECON" "$TIMEOUT" "$QUALITY" "$INSECURE_OK" "$COMPARE" "$TOOLS_DIR")
  RESULT=$(node "$RUNNER" "$cfg" 2>/dev/null)
  return $?
}

# ── browser self-install ───────────────────────────────────────────────
# Returns 0 = the install was attempted and finished (worth probing again) · 1 = not done or failed (reason in PROVISION_MSG)
_prov_fail() {   # $1 reason — leave a marker and put the reason in PROVISION_MSG
  PROVISION_MSG="$1"
  mkdir -p "$TOOLS_DIR" 2>/dev/null && printf '%s\n' "$1" > "$TOOLS_DIR/install-failed" 2>/dev/null || true
  return 1
}
provision() {
  if [ "${ORANGEKIT_UI_PROBE_NO_INSTALL:-}" = "1" ]; then
    PROVISION_MSG="auto-install is off (ORANGEKIT_UI_PROBE_NO_INSTALL=1) — install it yourself: npm i -D playwright && npx playwright install chromium"; return 1
  fi
  local mark="$TOOLS_DIR/install-failed"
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
  "$pw" install chromium >>"$log" 2>&1 \
    || { _prov_fail "playwright install chromium failed: $(tail -3 "$log" 2>/dev/null | tr '\n' ' ')"; return 1; }
  rm -f "$mark" 2>/dev/null || true
  return 0
}
# If the result is "no playwright · no chromium", install once and probe again — other undecidable causes (connection failure etc.) are not solved by installing
probe_with_provision() {   # same arguments as probe → RESULT · returns 0/2
  local rc=0
  probe "$@" || rc=$?
  if printf '%s' "$RESULT" | grep -qE '"undecidable":"(playwright|chromium)'; then
    if provision; then probe "$@" || rc=$?
    else return 2   # the reason (PROVISION_MSG) is printed by report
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
    return 2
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
    if [ "$rm" -eq 0 ]; then ok "prefers-reduced-motion — no animation running under reduced motion"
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
  [ -f "$fx/images-bad.html" ] && ok "images-bad.html" || bad "images-bad.html missing" "$fx"
  [ "$FAIL" -gt 0 ] && return 1

  sec "undecidable path (missing dependency → exit 2)"
  # Point cwd at an empty directory with no node_modules so playwright resolution fails.
  local empty rc; empty=$(mktemp -d)
  # These checks download nothing — they run with the self-install switched off by ORANGEKIT_UI_PROBE_NO_INSTALL=1 (hermetic)
  rc=0; (cd "$empty" && ORANGEKIT_UI_PROBE_NO_INSTALL=1 node "$RUNNER" '{"url":"about:blank","viewports":["desktop"],"timeout":5}' >/dev/null 2>&1) || rc=$?
  if [ "$rc" -eq 2 ]; then ok "playwright missing → exit 2 (undecidable, not a block)"
  else bad "playwright is missing yet exit ${rc}" "folding undecidable into a defect makes a false positive"; fi

  sec "browser self-install (proving only the branches, downloading nothing)"
  local ro
  # (a) opt-out: it does not install, gives exit 2 + the reason, and no node_modules appears in the tools directory
  rc=0; ro=$(cd "$empty" && ORANGEKIT_STATE_DIR="$empty/state" ORANGEKIT_UI_PROBE_NO_INSTALL=1 bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$ro" | grep -q 'auto-install is off' && [ ! -d "$empty/state/tools/node_modules" ]; then
    ok "ORANGEKIT_UI_PROBE_NO_INSTALL=1 → no install, exit 2 · reason 'auto-install is off'"
  else bad "the opt-out path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  # (b) resolution order: when cwd has none, the tools directory's playwright is **found and used** (the launch-failure reason of a fake package is the proof)
  mkdir -p "$empty/state/tools/node_modules/playwright"
  printf '{"name":"playwright","version":"0.0.0","main":"index.js"}\n' > "$empty/state/tools/node_modules/playwright/package.json"
  printf 'module.exports = { chromium: { launch: async () => { throw new Error("stub-launch-marker"); } } };\n' > "$empty/state/tools/node_modules/playwright/index.js"
  rc=0; ro=$(cd "$empty" && node "$RUNNER" "{\"url\":\"about:blank\",\"viewports\":[\"desktop\"],\"timeout\":5,\"toolsDir\":\"$empty/state/tools\"}" 2>/dev/null) || rc=$?
  # (Node 24 rarely dies with 139 during shutdown after process.exit(2) — the output is already out by then, so judge by the output and allow only 2 · 139 as the code)
  if { [ "$rc" -eq 2 ] || [ "$rc" -eq 139 ]; } && printf '%s' "$ro" | grep -q 'tools:playwright: stub-launch-marker'; then
    ok "resolution order cwd → tools: it finds the tools directory's playwright and tries to launch it"
  else bad "the tools directory is not in the resolution order (exit ${rc})" "$(printf '%s' "$ro" | head -c 300)"; fi
  rm -rf "${empty:?}/state"
  # (c) failure marker: a marker within 60 minutes is not retried and its reason is given (npm is not called)
  mkdir -p "$empty/state/tools"; printf 'fake install failure reason\n' > "$empty/state/tools/install-failed"
  rc=0; ro=$(cd "$empty" && ORANGEKIT_STATE_DIR="$empty/state" bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$ro" | grep -q 'fake install failure reason' && [ ! -d "$empty/state/tools/node_modules" ]; then
    ok "recent failure marker → no retry, exit 2 · the earlier reason is given as it is"
  else bad "the failure-marker path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  # (d) the path that really attempts the install — with a fake npm that fails: it tries, gives the install command's last line as the reason, leaves the marker, and exits 2 (neither a silent pass nor a defect)
  rm -rf "${empty:?}/state"; mkdir -p "$empty/bin"
  printf '#!/bin/bash\necho "fake-npm-boom" >&2\nexit 1\n' > "$empty/bin/npm"; chmod +x "$empty/bin/npm"
  rc=0; ro=$(cd "$empty" && PATH="$empty/bin:$PATH" ORANGEKIT_STATE_DIR="$empty/state" bash "$SELF_ABS" --url about:blank --viewport desktop 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$ro" | grep -q 'fake-npm-boom' && [ -s "$empty/state/tools/install-failed" ]; then
    ok "a failed install attempt → exit 2 · the install command's last line is the reason · the failure marker is left"
  else bad "the install-failure path went wrong (exit ${rc})" "$(printf '%s' "$ro" | tail -3)"; fi
  rm -rf "${empty:?}"

  # From here on playwright must actually be present.
  # The verdict is on **whether it is null** — a successful result also always carries the
  # "undecidable":null key, so grepping the key name alone always matches and skips the whole check.
  QUALITY=0; VIEWPORTS="desktop"; RECON=0; TIMEOUT=5
  probe "about:blank" "" || true
  if ! printf '%s' "$RESULT" | grep -q '"undecidable":null'; then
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
  local ce; ce=$(printf '%s' "$RESULT" | jq -r '[.runtime.consoleErrors,.runtime.pageErrors,.runtime.failedRequests,(.assets.brokenImages // []),(.assets.failedFonts // []),(.assets.wrongImages // []),(.assets.imageWarnings // []),(.layout.occluded // [])]|map(length)|add')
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
  local crc=0; bash "$0" --url "file://$fx/images-clean.html" --viewport desktop --quality off --compare "$cdir/missing-file.png" --out "$cdir" >/dev/null 2>&1 || crc=$?
  [ "$crc" -eq 0 ] && ok "design preview missing → reported undecidable, not a defect (exit 0)" || bad "a missing preview gave exit ${crc}" "folding undecidable into a block is wrong"
  rm -rf "$cdir"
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

if [ "$JSON_ONLY" -eq 1 ]; then
  printf '%s\n' "$RESULT"
  [ -n "$PROVISION_MSG" ] && printf 'auto-install: %s\n' "$PROVISION_MSG" >&2
  printf '%s' "$RESULT" | grep -q '"undecidable":null' || exit 2
  # The exit code must be the same whether or not there is formatting — a script that uses --json
  # and takes a defect as a pass is not a gate.
  command -v jq >/dev/null 2>&1 || exit 0
  DEFECTS=$(num "$(printf '%s' "$RESULT" | jq -r \
    '[.runtime.consoleErrors,.runtime.pageErrors,.runtime.failedRequests,(.assets.brokenImages // []),(.assets.failedFonts // []),(.assets.wrongImages // [])]|map(length)|add')")
  [ "$DEFECTS" -gt 0 ] && exit 1
  exit 0
fi

report "$RESULT"; REPORT_RC=$?
[ "$REPORT_RC" -eq 2 ] && exit 2

printf "\n────────────────────────────────────────────\n"
printf "  defects %s · warnings %s · confirmed %s\n\n" "$FAIL" "$WARN" "$PASS"
[ "$FAIL" -gt 0 ] && exit 1
exit 0
