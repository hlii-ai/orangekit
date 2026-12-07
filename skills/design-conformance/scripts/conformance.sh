#!/bin/bash
# skills/design-conformance/scripts/conformance.sh — the ledger of implementation <-> provided-design comparison
#
# Reads the screen map table (tasks.md) and the design bundle, reports **what has not been looked at yet**, and leaves a trace of comparisons actually run as evidence lines.
# It does no rendering or compositing — `ui-probe.sh --compare` (the ui-ux-design skill) does that, and this script is a thin layer on top.
# "done · compared YYYY-MM-DD" in the table is text; an evidence line is an execution: the end-of-turn gate · the reviewer · /completion-review look at the evidence lines.
#
#   conformance.sh plan    [--tasks <tasks.md>] [--bundle <directory>]
#       Screen rows not yet compared, with the preview PNG path. Exit 1 if any row remains
#   conformance.sh compare --screen <screen id> --url <URL> [--preview <PNG>] [--viewport mobile] [--ready <selector>] [--insecure-origin-ok]
#                          [--state <storageState JSON>] [--setup <mjs>] [--devices fake]
#       Composes the implementation screenshot and the preview into one image with ui-probe --compare and leaves one evidence line. The same run **really clicks the input fields** —
#       a screen that looks right but cannot be clicked is a defect. For after login · a sheet · a modal, --state/--setup go to that state first and measure there
#   conformance.sh compare --screen <screen id> --shot <implementation screenshot PNG> --acted <control test file> [--preview <PNG>]
#       For screens ui-probe cannot open (a native app · mid-animation). A screenshot only tells how it looks, so the row closes only with **a test file that really presses on that screen**.
#       Without --acted it is left as "looked only" (`look` in field 6) and does not close, and a screenshot already used for another screen is not accepted
#   conformance.sh assets  [--tasks <tasks.md>] [--bundle <directory>] [--src <directory>]…
#       Among the assets (image · image-crop · icons) the documents of screens marked implemented point at, those that are nowhere in the app source,
#       and those where a whole sheet went in where a crop belongs. Exit 1 if any.
#       The tasks.md "## Live functions" table is checked here too — per row: is the API it names called in the source · does the proof file exist · is the example picture unused in the product.
#       With a bundle but no table it is a defect (if nothing applies, one row `| none | - | - | - |`). A `live` picture in the bundle manifest counts as an example picture too
#   conformance.sh status  [--tasks <tasks.md>] [--closing]
#       All rows / with comparison evidence / comparison defects remaining / closed as done with no evidence / unfinished / excluded. Exit 1 if a row is closed with no evidence or has defects remaining.
#       --closing counts unfinished rows as defects too (when closing the work). Also, if there are rows closed as done and no unfinished row, there must be **asset-check evidence**
#       (the latest line of `assets` with exit code 0) — missing or 1 is a defect
#   conformance.sh --self-test      proves that fixtures with planted defects fail for the intended reason
#   conformance.sh -h | --help
#
# Evidence line — `<project>/.claude/.orangekit/conformance.log` (under ORANGEKIT_STATE_DIR if set), one line per comparison, 6 fields separated by `|`:
#     ISO8601(UTC)|screen id|URL|preview path|composite (or screenshot) path|ui-probe exit code
#   A line left with --shot has `shot:<control test file>` in field 3 and `shot` in field 6 (without --acted it is `shot` in field 3 and `look` in field 6 — it does not close). When undecidable (no node · playwright, no composite PNG) **no line is left**.
#   **Evidence carries the result, not the run**: a row counts as compared only when field 6 of the **latest** line for its screen id is `0`, or field 3 is `shot:…` and field 6 is `shot`. If the latest line has
#   any other code (ui-probe reported defects: 1) it is "defects left after comparison" — it does not close (fix, compare again with the same command, and the new line becomes the latest).
#   `assets` also leaves one line in the same file on every run: field 2 is `@assets`, field 6 the exit code (0 · 1; no line when undecidable). It is not counted as a screen.
# Screen id matching rule — the **first token** of the table's first cell (backticks removed, e.g. `376:9168 Home` -> 376:9168) must equal field 2 of an evidence line character for character for that row to count as compared.
# Row status (the same vocabulary as the end-of-turn gate): starts with `excluded|n/a` (or the Korean 제외) = excluded · starts with `done|implemented` (or the Korean 구현 · 완료) = closed · anything else (todo · missing elements · blank) = unfinished.
#
# Needs: bash · awk · grep · cksum. With jq it uses manifest.json, without it it scans the screen documents (screens/**.md).
#           compare --url needs node + playwright (ui-probe's requirement) — without them it is undecidable (exit 2) and no evidence is left.
# Exit codes: 0 = no defect · 1 = defects or rows remain · 2 = undecidable (no table · bundle · tool) · usage error
set -uo pipefail   # no -e: run every check to the end and give the full report

# Copy of doctor.sh's conventions (not a source — the set -Eeuo pipefail · ERR trap of lib/common.sh conflict with "run it to the end").
# The original bad/warn return 1 when $2 is empty, so return 0 is explicit.
FAIL=0; WARN=0; PASS=0
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_D=$'\033[2m'; C_0=$'\033[0m'
[ -t 1 ] || { C_R=""; C_G=""; C_Y=""; C_D=""; C_0=""; }
ok()   { PASS=$((PASS+1)); printf "  ${C_G}✓${C_0} %s\n" "$1"; return 0; }
bad()  { FAIL=$((FAIL+1)); printf "  ${C_R}✗${C_0} %s\n" "$1"; [ -n "${2:-}" ] && printf "      ${C_D}%s${C_0}\n" "$2"; return 0; }
warn() { WARN=$((WARN+1)); printf "  ${C_Y}!${C_0} %s\n" "$1"; [ -n "${2:-}" ] && printf "      ${C_D}%s${C_0}\n" "$2"; return 0; }
skip() { printf "  ${C_D}– %s${C_0}\n" "$1"; [ -n "${2:-}" ] && printf "      ${C_D}%s${C_0}\n" "$2"; return 0; }
sec()  { printf "\n${C_D}── %s ─────────────────────────────${C_0}\n" "$1"; }
num()  { local v; v=$(printf '%s' "${1:-}" | tr -d '[:space:]'); case "$v" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$v";; esac; }
die2() { printf 'undecidable: %s\n' "$1" >&2; [ -n "${2:-}" ] && printf '  %s\n' "$2" >&2; exit 2; }

SELF="$0"
# ui-probe lives in a neighbouring skill of the same plugin. The ${CLAUDE_PLUGIN_ROOT} substitution in a skill body does not reach inside scripts,
# so use the environment variable if set, otherwise find the neighbour from this file's location (skills/design-conformance/scripts).
ui_probe_path() {
  if [ -n "${ORANGEKIT_UI_PROBE:-}" ]; then printf '%s' "$ORANGEKIT_UI_PROBE"; return 0; fi
  if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ -f "$CLAUDE_PLUGIN_ROOT/skills/ui-ux-design/scripts/ui-probe.sh" ]; then
    printf '%s' "$CLAUDE_PLUGIN_ROOT/skills/ui-ux-design/scripts/ui-probe.sh"; return 0; fi
  local d; d=$(cd "$(dirname "$SELF")/../../ui-ux-design/scripts" 2>/dev/null && pwd) || d=""
  printf '%s' "${d:+$d/ui-probe.sh}"; return 0
}
project_root() {
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then printf '%s' "$CLAUDE_PROJECT_DIR"; return 0; fi
  git rev-parse --show-toplevel 2>/dev/null || pwd
}
ROOT=$(project_root)
state_dir() { printf '%s' "${ORANGEKIT_STATE_DIR:-$ROOT/.claude/.orangekit}"; }
LOG="$(state_dir)/conformance.log"

TASKS=""; BUNDLE=""; SRCS=""; SCREEN=""; URL=""; PREVIEW=""; SHOT=""; VIEWPORT="mobile"; READY=""; INSECURE=0; CLOSING=0; STATE=""; SETUP=""; DEVICES=""; ACTED=""

find_tasks() {   # default: the first dev/active/*/tasks.md (same default as design-sync.sh)
  [ -n "$TASKS" ] && return 0
  TASKS=$(ls "$ROOT"/dev/active/*/tasks.md 2>/dev/null | head -1)
  return 0
}
find_bundle() {  # default: the first dev/docs/design/figma/*/manifest.json. If none, scan shallowly (a project where the received bundle is somewhere else)
  [ -n "$BUNDLE" ] && { BUNDLE=${BUNDLE%/}; return 0; }
  local m
  m=$(ls "$ROOT"/dev/docs/design/figma/*/manifest.json 2>/dev/null | head -1)
  if [ -z "$m" ]; then
    m=$(find "$ROOT" -maxdepth 5 -name manifest.json -not -path '*/node_modules/*' -not -path '*/.git/*' 2>/dev/null \
        | while IFS= read -r f; do [ -d "$(dirname "$f")/screens" ] && [ -d "$(dirname "$f")/assets" ] && { printf '%s\n' "$f"; break; }; done)
  fi
  [ -n "$m" ] && BUNDLE=$(dirname "$m")
  return 0
}
# Read the manifest **once**, in the parent shell — screen_field is called inside $( ) so a variable filled there does not survive,
# and starting jq per row costs seconds with hundreds of screens
MANI=""
load_manifest() {
  MANI=""
  [ -n "$BUNDLE" ] && [ -f "$BUNDLE/manifest.json" ] && command -v jq >/dev/null 2>&1 || return 0
  MANI=$(jq -r '.screens[]? | [.id // "", .file // "", .preview // ""] | @tsv' "$BUNDLE/manifest.json" 2>/dev/null || printf '')
  return 0
}

# Screen map table -> "id<TAB>name<TAB>route<TAB>class<TAB>status". Class: excluded · closed · open
# The section title and status vocabulary are the same as scripts/build-gate.sh 2-f — if the two count differently one of them becomes false.
rows() {
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || return 0
  awk '
    /^## *(화면 대조|Screen map)/ { sm = 1; hdr = 0; next }
    /^## / { sm = 0 }
    sm && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); if (n < 4) next
      first = c[2]; gsub(/^[ \t*`]+|[ \t]+$/, "", first)
      id = first; sub(/[ \t].*$/, "", id); gsub(/[`*]/, "", id)
      name = first; sub(/^[^ \t]+[ \t]*/, "", name); gsub(/`/, "", name)
      route = c[3]; gsub(/^[ \t]+|[ \t]+$/, "", route)
      st = c[n - 1]; gsub(/^[ \t*`]+|[ \t*`]+$/, "", st); low = tolower(st)
      cls = "open"
      if (low ~ /^(제외|excluded|n\/a)/) cls = "excluded"
      else if (low ~ /^(구현|완료|done|implemented)/) cls = "closed"
      if (id == "" || id ~ /^\{/) next          # the template placeholder row
      printf "%s\t%s\t%s\t%s\t%s\n", id, name, route, cls, st
    }' "$TASKS"
}
# What the **latest** evidence line of a screen id says: none (no line · a looked-only line) · clean (field 6 is 0 · a shot with a control test attached) · defect (any other code — ui-probe reported defects).
# The same judgment lives in _ev of scripts/build-gate.sh 2-f — if the two count differently, one of them becomes false
ev_state() {
  [ -f "$LOG" ] || { printf 'none'; return 0; }
  awk -F'|' -v id="$1" '$2 == id { c = $6; u = $3; f = 1 } END { if (!f || c == "look" || (c == "shot" && u !~ /^shot:./)) print "none"; else if (c == "0" || c == "shot") print "clean"; else print "defect" }' "$LOG"
  return 0
}
has_evidence() { [ "$(ev_state "$1")" = clean ]; }
asset_state() {   # the latest line of the asset-check evidence: none · 0 · 1 (anything else)
  [ -f "$LOG" ] || { printf 'none'; return 0; }
  awk -F'|' '$2 == "@assets" { c = $6; f = 1 } END { if (!f) print "none"; else if (c == "0") print "0"; else print "1" }' "$LOG"
  return 0
}
log_assets() {   # $1 exit code — one line **only when the asset check reached a verdict** (none when undecidable)
  local sd; sd=$(state_dir); mkdir -p "$sd" 2>/dev/null || return 0
  printf '%s|@assets|%s|%s|-|%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${BUNDLE:--}" "${TASKS:--}" "$1" >> "$LOG" 2>/dev/null || true
  return 0
}

# screen id -> preview path / screen document path relative to the bundle (empty string if none)
screen_field() {   # $1 id  $2 preview|file
  local id="$1" what="$2" v="" f
  [ -n "$BUNDLE" ] || { printf ''; return 0; }
  if [ -n "$MANI" ]; then
    v=$(awk -F'\t' -v i="$id" -v k="$what" '$1 == i { print (k == "file" ? $2 : $3); exit }' <<< "$MANI")
  fi
  if [ -z "$v" ] && [ -d "$BUNDLE/screens" ]; then
    f=$(grep -rlF -- "Figma id \`$id\`" "$BUNDLE/screens" 2>/dev/null | head -1)
    if [ -n "$f" ]; then
      if [ "$what" = file ]; then v=${f#"$BUNDLE"/}
      else v=$(sed -n 's/^- Preview: *!\[[^]]*\](\([^)]*\)).*/\1/p' "$f" | head -1)
           case "$v" in ../*) v=$(cd "$(dirname "$f")" && cd "$(dirname "$v")" 2>/dev/null && printf '%s/%s' "$(pwd)" "$(basename "$v")"); v=${v#"$BUNDLE"/} ;; esac
      fi
    fi
  fi
  printf '%s' "$v"; return 0
}

need_table() {
  find_tasks
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || die2 "could not find tasks.md" "pass it with --tasks <path> (default dev/active/*/tasks.md)"
  ROWS=$(rows)
  [ -n "$ROWS" ] || die2 "$TASKS has no \"## Screen map\" table" "the table comes from the tasks.md template of /dev-docs-generator — list every bundle screen as a row, then run again"
  return 0
}

# ── plan ─────────────────────────────────────────────────────────────
cmd_plan() {
  need_table; find_bundle; load_manifest
  sec "Comparison plan — $(printf '%s' "$TASKS" | sed "s#^$ROOT/##")"
  [ -n "$BUNDLE" ] && printf "  bundle: %s\n" "$BUNDLE" || warn "could not find a design bundle — cannot give preview paths" "pass it with --bundle <directory>"
  local id name route cls st prev left=0 seen=0 es cmpdef=0
  while IFS=$'\t' read -r id name route cls st; do
    [ -n "$id" ] || continue
    [ "$cls" = excluded ] && continue
    es=$(ev_state "$id")
    if [ "$es" = clean ]; then seen=$((seen+1)); continue; fi
    left=$((left+1))
    [ "$es" = defect ] && { cmpdef=$((cmpdef+1)); printf "  ${C_R}defects left after comparison${C_0} — %s: fix and compare again with the same command\n" "$id"; }
    prev=$(screen_field "$id" preview)
    if [ -n "$prev" ] && [ -f "$BUNDLE/$prev" ]; then printf "  %s  %s  %s  [%s]\n      preview: %s\n" "$id" "$name" "$route" "$st" "$BUNDLE/$prev"
    else printf "  %s  %s  %s  [%s]\n      ${C_Y}no preview${C_0} — the bundle has no screen document or PNG for this id (pass one with --preview)\n" "$id" "$name" "$route" "$st"; fi
  done <<< "$ROWS"
  sec "Summary"
  printf "  with comparison evidence %s · rows remaining %s (of which defects left after comparison %s)\n" "$seen" "$left" "$cmpdef"
  [ "$left" -eq 0 ] && { ok "no row is left to compare"; return 0; }
  bad "${left} screens not yet compared or with defects left" "for each screen: bring the app up → conformance.sh compare --screen <id> --url <URL> → open the composite PNG yourself"
  return 0
}

# ── compare ──────────────────────────────────────────────────────────
cmd_compare() {
  [ -n "$SCREEN" ] || { printf 'usage: conformance.sh compare --screen <screen id> (--url <URL> | --shot <PNG>) [--preview <PNG>]\n' >&2; exit 2; }
  { [ -n "$URL" ] || [ -n "$SHOT" ]; } || { printf 'compare: --url or --shot is required\n' >&2; exit 2; }
  case "$SCREEN" in *'|'*) printf 'compare: a screen id cannot contain |\n' >&2; exit 2 ;; esac
  [ "$SCREEN" = "@assets" ] && { printf 'compare: @assets is the name of the asset-check evidence — it cannot be a screen id\n' >&2; exit 2; }
  find_tasks; find_bundle; load_manifest
  local prev="$PREVIEW" rel
  if [ -z "$prev" ]; then rel=$(screen_field "$SCREEN" preview); [ -n "$rel" ] && prev="$BUNDLE/$rel"; fi
  [ -n "$prev" ] && [ -f "$prev" ] || die2 "could not find the preview PNG of screen $SCREEN${prev:+ ($prev)}" "pass it with --preview <PNG>. A comparison made without a preview is not evidence"
  # Evidence left under an id that is not in the table closes no row — catch the typo here
  if [ -n "$TASKS" ] && [ -f "$TASKS" ] && [ -n "$(rows)" ]; then
    rows | awk -F'\t' -v id="$SCREEN" '$1 == id { f = 1 } END { exit !f }' \
      || warn "the screen map table has no row with id $SCREEN" "an evidence line attaches to a row only if it equals the first token of the table's first cell character for character"
  fi
  local sd; sd=$(state_dir); mkdir -p "$sd" 2>/dev/null || die2 "cannot create the state directory: $sd"
  local stamp; stamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  if [ -n "$SHOT" ]; then
    [ -s "$SHOT" ] || die2 "the screenshot file is missing or empty: $SHOT"
    # One picture does not close several screens — there was a run that pasted a few photos onto 28 screens in 3 seconds (2026-12). If it looks the same, `excluded: same screen as <id>` is the right record
    local sum other; sum=$(cksum < "$SHOT" | tr ' ' '-')
    other=$(awk -F'\t' -v s="$sum" -v id="$SCREEN" '$1 == s && $2 != id { print $2; exit }' "$sd/conformance-shots.tsv" 2>/dev/null)
    if [ -n "$other" ]; then
      bad "this screenshot was already used as evidence for screen $other — no evidence line is left" "make that screen's state and take a new one. If it really is the same screen, write the table row as \`excluded: same screen as $other\`"; return 0
    fi
    sec "Evidence recorded — $SCREEN"
    if [ -z "$ACTED" ]; then
      printf '%s|%s|shot|%s|%s|look\n' "$stamp" "$SCREEN" "$prev" "$SHOT" >> "$LOG"
      bad "looked only — this line does not close the row" "if the browser can open it, give compare --url the --state/--setup (it really clicks the inputs). If it cannot be opened, give --acted <the test file that presses on that screen>"
    else
      [ -f "$ACTED" ] || [ -f "$ROOT/$ACTED" ] || die2 "the --acted file is missing: $ACTED"
      local af="$ACTED"; [ -f "$af" ] || af="$ROOT/$ACTED"
      grep -F -- "$SCREEN" "$af" >/dev/null || { bad "$ACTED does not contain the screen id $SCREEN — no evidence line is left" "it must be a test that handles that screen. Link them by writing the screen id in the test name or a comment"; return 0; }
      { grep -vE '^[[:space:]]*(//|/\*|\*|#)' "$af" || true; } | grep -qE '\.(click|dblclick|tap|press|pressSequentially|longPress|swipe)[A-Za-z]*\(|(^|[^A-Za-z])tapOn[: ]' \
        || { bad "$ACTED has no pressing action — no evidence line is left" "a test that puts a value in directly (fill · state injection) is not proof of control"; return 0; }
      case "$ACTED" in *'|'*) die2 "--acted path cannot contain |" ;; esac
      printf '%s|%s|shot:%s|%s|%s|shot\n' "$stamp" "$SCREEN" "$ACTED" "$prev" "$SHOT" >> "$LOG"
      ok "1 evidence line (screenshot + control test $ACTED · no composite)"
    fi
    printf '%s\t%s\n' "$sum" "$SCREEN" >> "$sd/conformance-shots.tsv"
    printf "  Now **open the two PNGs yourself** and look at them side by side:\n    implementation: %s\n    design: %s\n" "$SHOT" "$prev"
    return 0
  fi
  local probe; probe=$(ui_probe_path)
  [ -n "$probe" ] && [ -f "$probe" ] || die2 "could not find ui-probe.sh" "it must be in the same plugin as the ui-ux-design skill (ORANGEKIT_UI_PROBE can give the path)"
  # Each screen gets its own directory — ui-probe's default location keeps only the last 5 runs, so the PNG an evidence line points at would vanish
  local out="$sd/conformance/$(printf '%s' "$SCREEN" | tr -c 'A-Za-z0-9._-' '-')"
  mkdir -p "$out" 2>/dev/null || die2 "cannot create the evidence directory: $out"
  rm -f "$out"/compare-*.png 2>/dev/null
  local rc=0
  set -- --url "$URL" --viewport "$VIEWPORT" --compare "$prev" --out "$out"
  [ -n "$READY" ] && set -- "$@" --ready "$READY"
  [ "$INSECURE" -eq 1 ] && set -- "$@" --insecure-origin-ok
  [ -n "$STATE" ] && set -- "$@" --state "$STATE"
  [ -n "$SETUP" ] && set -- "$@" --setup "$SETUP"
  [ -n "$DEVICES" ] && set -- "$@" --devices "$DEVICES"
  # Pass the state directory so that ui-probe's self-install tools directory (<state dir>/tools) belongs to this project
  ORANGEKIT_STATE_DIR="$sd" bash "$probe" "$@" || rc=$?
  local cmp; cmp=$(ls "$out"/compare-*.png 2>/dev/null | head -1)
  if [ "$rc" -eq 2 ] || [ -z "$cmp" ] || [ ! -s "$cmp" ]; then
    printf '\nundecidable: no composite PNG was made (ui-probe exit %s) — **no evidence line is left**.\n' "$rc" >&2
    printf '  ui-probe installs the browser by itself — if even the install failed, see the "auto-install" reason above (run again after installing). Check the URL connection too.\n' >&2
    printf '  This row has not been compared — do not write "compared" in the table. **A missing browser is not a reason to skip the comparison**: install it, or if that fails report it as blocked and leave the row open.\n' >&2
    exit 2
  fi
  printf '%s|%s|%s|%s|%s|%s\n' "$stamp" "$SCREEN" "$URL" "$prev" "$cmp" "$rc" >> "$LOG"
  sec "Evidence recorded — $SCREEN"
  ok "1 evidence line → $(printf '%s' "$LOG" | sed "s#^$ROOT/##")"
  printf "  Now **open the composite PNG yourself** (implementation on the left · design on the right): %s\n" "$cmp"
  printf "  Look for: missing elements · wrong, placeholder or whole-sheet images · hidden or cut-off spots · layout order · other assets\n"
  [ "$rc" -eq 1 ] && { bad "ui-probe reported runtime, image or control defects (output above) — this line does not close the row (the latest line is a defect code)" "fix them and compare again with the same command — the new line must become the latest for the row to close"; return 0; }
  return 0
}

# ── assets ───────────────────────────────────────────────────────────
src_dirs() {   # default: the top-level directories where app source commonly lives. The bundle · docs · dependencies are left out
  if [ -n "$SRCS" ]; then printf '%s' "$SRCS"; return 0; fi
  local d out=""
  for d in src app apps packages lib public web client frontend; do [ -d "$ROOT/$d" ] && out="$out$ROOT/$d"$'\n'; done
  printf '%s' "$out"; return 0
}
# The "## Live functions" table -> "place<TAB>example picture<TAB>what it calls<TAB>proof". A ledger of what the device · OS · external functions the design showed as pictures (camera · map · biometrics · share …) really open as in the product.
# What goes in here is a human/model judgment (references/behavior-contract.md of prd-generator); this script only checks that **what is written is really called** — it knows no function names.
live_rows() {
  awk '
    /^## *Live functions/ { on = 1; hdr = 0; print "@table"; next }
    /^## / { on = 0 }
    on && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); if (n < 6) { print "@bad\t" $0; next }
      for (i = 2; i <= 5; i++) gsub(/^[ \t]+|[ \t]+$/, "", c[i])
      if (c[2] ~ /^\{/) next
      printf "%s\t%s\t%s\t%s\n", c[2], (c[3] == "" ? "-" : c[3]), (c[4] == "" ? "-" : c[4]), (c[5] == "" ? "-" : c[5])
    }' "$TASKS"
}
ticks() { grep -oE '`[^`]+`' <<< "$1" | tr -d '`'; }
CODE_INC=(--include='*.ts' --include='*.tsx' --include='*.js' --include='*.jsx' --include='*.mjs' --include='*.vue' --include='*.svelte' --include='*.dart' --include='*.swift' --include='*.kt' --include='*.java' --include='*.css' --include='*.scss' --include='*.html')
CODE_EXC=(--exclude='*.test.*' --exclude='*.spec.*' --exclude='*_test.*' --exclude-dir=__tests__ --exclude-dir=test --exclude-dir=tests --exclude-dir=e2e --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=build --exclude-dir=.next --exclude-dir=.git)
src_grep() {   # $1 fixed string — the files in product code (tests excluded) that contain it
  local d; while IFS= read -r d; do [ -n "$d" ] && [ -d "$d" ] && grep -rlF "${CODE_INC[@]}" "${CODE_EXC[@]}" -- "$1" "$d" 2>/dev/null; done <<< "$dirs"; return 0
}
src_calls() {   # $1 API name — is it on a product code line that is not a comment
  local d; while IFS= read -r d; do [ -n "$d" ] && [ -d "$d" ] || continue
    { grep -rhF "${CODE_INC[@]}" "${CODE_EXC[@]}" -- "$1" "$d" 2>/dev/null | grep -vE '^[[:space:]]*(//|/\*|\*|#|<!--)' || true; } | grep -q . && return 0
  done <<< "$dirs"; return 1
}
LIVE_FILES=""; LIVE_BAD=0
check_live() {   # fills LIVE_FILES (example picture file names) · LIVE_BAD. dirs is the caller's source list
  local rows place mock calls proof api f hit stem g ok_n=0 nrow=0 fromb="" listed=""
  sec "Live functions — does the function open, not a picture"
  rows=$(live_rows)
  [ -n "$MANI" ] && fromb=$(jq -r '.live[]?.file // empty' "$BUNDLE/manifest.json" 2>/dev/null | sed 's#.*/##' | sort -u)
  LIVE_FILES="$fromb"
  if [ -z "$rows" ]; then
    LIVE_BAD=1; bad "tasks.md has no \"## Live functions\" table" "write as rows what the design's camera screen · map · OS window pictures open as in the product. If nothing applies, \`| none | - | - | - |\`"
  fi
  while IFS=$'\t' read -r place mock calls proof; do
    [ -n "$place" ] && [ "$place" != "@table" ] || continue
    [ "$place" = "@bad" ] && { LIVE_BAD=1; bad "a row of the \"Live functions\" table does not have four cells — it could not be read" "$mock"; continue; }
    nrow=$((nrow+1))
    case "$place" in none*|None*|없음*) continue ;; esac
    listed="$listed"$'\n'"$(ticks "$mock" | sed 's#.*/##')"
    case "$calls" in excluded*|[Ee]xcluded*|제외*)
      if grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}' <<< "$calls"; then ok_n=$((ok_n+1)); else LIVE_BAD=1; bad "\"${place}\" — the exclusion has no user decision date" "dropping a device function is the user's decision: \`excluded: <reason> (user decision YYYY-MM-DD)\`. \"the test environment has no device\" is not a reason"; fi; continue ;; esac
    g=0
    [ -n "$(ticks "$calls")" ] || { LIVE_BAD=1; g=1; bad "\"${place}\" — what it really calls is empty" "write the API names the code will call, in backticks"; }
    while IFS= read -r api; do
      [ -n "$api" ] || continue
      src_calls "$api" || { LIVE_BAD=1; g=1; bad "\"${place}\" — no product code calls \`${api}\`" "the table says it is a live function but the source does not call it (check whether a picture · a file picker · a fake window stands in for it)"; }
    done <<< "$(ticks "$calls")"
    f=$(ticks "$proof" | head -1)
    { [ -n "$f" ] && [ -f "$ROOT/$f" ]; } || { LIVE_BAD=1; g=1; bad "\"${place}\" — the proof test file is missing${f:+: $f}" "write a test that really opens that function with a fake device (ui-probe --devices fake · Playwright's fake camera · location · virtual authenticator)"; }
    [ "$g" -eq 0 ] && ok_n=$((ok_n+1))
  done <<< "$rows"
  [ -n "$rows" ] && [ "$nrow" -eq 0 ] && [ "$LIVE_BAD" -eq 0 ] && { LIVE_BAD=1; bad "the \"Live functions\" table has no rows" "if nothing applies, write that you judged it with one row \`| none | - | - | - |\`"; }
  # Every picture the bundle marked as a live area must be in the table — it cannot slip past with one "none" row
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -qxF -- "$f" <<< "$listed" || { LIVE_BAD=1; bad "a picture the bundle marked as a live area is not in the table: $f" "write what is really called in that place and its proof as one row (if it is the same function, list several in the example picture cell)"; }
  done <<< "$fromb"
  LIVE_FILES="$LIVE_FILES"$'\n'"$listed"
  # Is the example picture in product code — looked up by name (with or without the extension). An index file that lists the bundle assets wholesale is not "use"
  LIVE_FILES=$(printf '%s\n' "$LIVE_FILES" | grep -v '^$' | sort -u)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    stem=${f%.*}; hit=""
    while IFS= read -r g; do
      [ -n "$g" ] || continue
      grep -qE "(^|[^A-Za-z0-9_-])$(printf '%s' "$stem" | sed 's/[.[\*^$()+?{|]/\\&/g')([^A-Za-z0-9_-]|\$)" "$g" || continue
      [ "$(ls "$BUNDLE/assets/images" 2>/dev/null | sed 's/\.[A-Za-z0-9]*$//' | grep -v '^$' | grep -coFf - "$g" 2>/dev/null || true)" -ge 40 ] && continue
      hit="$g"; break
    done <<< "$(src_grep "$stem")"
    [ -n "$hit" ] && { LIVE_BAD=1; bad "an example picture is used in the product: $f ← ${hit#"$ROOT"/}" "this picture is an example of how it looks once the function has opened — open the real function in that place"; }
  done <<< "$LIVE_FILES"
  [ "$LIVE_BAD" -eq 0 ] && ok "live functions: ${ok_n} rows — the API named is called, there is proof, and no example picture is used"
  return 0
}
cmd_assets() {
  need_table; find_bundle; load_manifest
  [ -n "$BUNDLE" ] && [ -d "$BUNDLE/screens" ] || die2 "could not find a design bundle" "pass it with --bundle <directory>"
  local dirs; dirs=$(src_dirs)
  [ -n "$dirs" ] || die2 "could not find an app source directory" "pass it with --src <directory> (it can be given several times)"
  check_live
  sec "Asset use — bundle assets that screens marked implemented point at"
  local tmp; tmp=$(mktemp -d 2>/dev/null) || die2 "cannot create a temporary directory"
  local id name route cls st file nscreens=0 nodoc=0
  : > "$tmp/req"      # screen id<TAB>kind (image|crop|icon)<TAB>bundle-relative path<TAB>(for crop) source sheet path
  while IFS=$'\t' read -r id name route cls st; do
    [ -n "$id" ] || continue
    [ "$cls" = excluded ] && continue
    case "$(printf '%s' "$st" | tr 'A-Z' 'a-z')" in todo*|'') continue ;; esac
    file=$(screen_field "$id" file)
    if [ -z "$file" ] || [ ! -f "$BUNDLE/$file" ]; then nodoc=$((nodoc+1)); continue; fi
    nscreens=$((nscreens+1))
    awk -v id="$id" '
      { line = $0
        while (match(line, /image-crop[ \t]+assets\/[A-Za-z0-9_.\/-]+\.(png|jpe?g|webp|gif|svg)/)) {
          p = substr(line, RSTART, RLENGTH); sub(/^image-crop[ \t]+/, "", p)
          rest = substr(line, RSTART + RLENGTH); sheet = ""
          if (match(rest, /(the source sheet|원본 시트)[ \t]+assets\/[A-Za-z0-9_.\/-]+\.(png|jpe?g|webp|gif|svg)/)) { sheet = substr(rest, RSTART, RLENGTH); sub(/^(the source sheet|원본 시트)[ \t]+/, "", sheet) }
          printf "%s\tcrop\t%s\t%s\n", id, p, sheet
          line = ""          # the remaining path on a crop line (the source sheet) is not a required asset
        }
        while (match(line, /(^|[^-A-Za-z])image[ \t]+assets\/[A-Za-z0-9_.\/-]+\.(png|jpe?g|webp|gif|svg)/)) {
          p = substr(line, RSTART, RLENGTH); sub(/^.*image[ \t]+/, "", p); printf "%s\timage\t%s\t\n", id, p
          line = substr(line, RSTART + RLENGTH)
        }
        line = $0
        while (match(line, /assets\/icons\/[A-Za-z0-9_.\/-]+\.svg/)) { printf "%s\ticon\t%s\t\n", id, substr(line, RSTART, RLENGTH); line = substr(line, RSTART + RLENGTH) }
      }' "$BUNDLE/$file" >> "$tmp/req"
  done <<< "$ROWS"
  # An example picture is not a required asset
  if [ -n "$LIVE_FILES" ]; then awk -F'\t' -v L="$LIVE_FILES" 'BEGIN { n = split(L, a, "\n"); for (i = 1; i <= n; i++) x[a[i]] = 1 } { b = $3; sub(/.*\//, "", b); if (!(b in x)) print }' "$tmp/req" > "$tmp/req2" && mv "$tmp/req2" "$tmp/req"; fi
  [ "$nodoc" -gt 0 ] && skip "${nodoc} rows with no screen document found — their assets were not judged" "the table's id must equal the Figma id of the bundle manifest · screen document"
  if [ ! -s "$tmp/req" ]; then
    skip "no asset reference to judge (${nscreens} screens in the implemented state)"; rm -rf "$tmp"; log_assets "$LIVE_BAD"; return 0
  fi
  # Scan the whole source **once** to build the set of "mentioned file names" — rescanning per asset would cost assets x tree size
  cut -f3 "$tmp/req" | sed 's#.*/##' | sort -u > "$tmp/names"
  : > "$tmp/found"
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    grep -rhoFf "$tmp/names" "$d" --include='*.ts' --include='*.tsx' --include='*.js' --include='*.jsx' --include='*.mjs' --include='*.cjs' \
      --include='*.vue' --include='*.svelte' --include='*.css' --include='*.scss' --include='*.html' --include='*.json' --include='*.dart' \
      --include='*.swift' --include='*.kt' --include='*.xml' --include='*.md' --include='*.mdx' \
      --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=build --exclude-dir=.next --exclude-dir=.git 2>/dev/null >> "$tmp/found" || true
  done <<< "$dirs"
  sort -u "$tmp/found" -o "$tmp/found"
  local kind path sheet base missing=0 sheeted=0 total=0 unsure=0 sid ccrop csheet capp f hit
  : > "$tmp/miss"; : > "$tmp/sheet"
  while IFS=$'\t' read -r kind path sheet; do
    [ -n "$path" ] || continue
    total=$((total+1)); base=${path##*/}
    if ! grep -qxF -- "$base" "$tmp/found"; then
      missing=$((missing+1)); printf '%s\t%s\n' "$kind" "$path" >> "$tmp/miss"; continue
    fi
    [ "$kind" = crop ] && [ -n "$sheet" ] && [ "${sheet##*/}" = "$base" ] || continue
    # If the crop and the sheet have the same file name the name cannot tell them apart — look at **whose content** the same-named file in the app has
    [ -f "$BUNDLE/$path" ] && [ -f "$BUNDLE/$sheet" ] || continue
    ccrop=$(cksum < "$BUNDLE/$path"); csheet=$(cksum < "$BUNDLE/$sheet"); hit=""
    while IFS= read -r d; do
      [ -n "$d" ] && [ -d "$d" ] || continue
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        capp=$(cksum < "$f")
        if [ "$capp" = "$ccrop" ]; then hit=crop; break 2; fi
        [ "$capp" = "$csheet" ] && hit=sheet
      done < <(find "$d" -name "$base" -type f -not -path '*/node_modules/*' -not -path '*/dist/*' 2>/dev/null)
    done <<< "$dirs"
    case "$hit" in
      sheet) sheeted=$((sheeted+1)); printf '%s\t%s\n' "$path" "$sheet" >> "$tmp/sheet" ;;
      '')    unsure=$((unsure+1)) ;;
    esac
  done < <(cut -f2-4 "$tmp/req" | sort -u)
  if [ "$missing" -eq 0 ]; then ok "all ${total} assets the screen documents point at are referenced from the source (${nscreens} screens)"
  else
    bad "${missing}/${total} assets are nowhere in the source — the screen was drawn without the design's pictures" "copy them from the bundle into the app (.claude/rules/ui-design.md §0 \"where the assets live\") and use them in that place of the screen document"
    sort -u "$tmp/miss" | head -40 | awk -F'\t' '{ printf "      [%s] %s\n", $1, $2 }'
    [ "$missing" -gt 40 ] && printf "      … and %s more\n" "$((missing - 40))"
  fi
  if [ "$sheeted" -gt 0 ]; then
    bad "${sheeted} assets where the original sheet went in whole in place of a crop" "use the image-crop file of the screen document (assets/images/crops/…) — the sheet is for reference only"
    sort -u "$tmp/sheet" | head -20 | awk -F'\t' '{ printf "      crop %s  <-  the app has sheet %s\n", $1, $2 }'
  fi
  [ "$unsure" -gt 0 ] && skip "${unsure} where crop and sheet share a name but the app's file differs in content from both — undecidable (it may have been converted or optimized)" "check it by eye in the side-by-side image"
  rm -rf "$tmp"
  # Asset-check evidence — the end-of-turn gate looks at it. 1 if there are defects (missing · sheeted)
  if [ "$missing" -gt 0 ] || [ "$sheeted" -gt 0 ] || [ "$LIVE_BAD" -gt 0 ]; then log_assets 1; else log_assets 0; fi
  return 0
}

# ── status ───────────────────────────────────────────────────────────
cmd_status() {
  need_table
  local id name route cls st total=0 ev=0 noev=0 open=0 excl=0 norec=0 cmpdef=0 closed=0 es
  local noev_list="" open_list="" def_list=""
  while IFS=$'\t' read -r id name route cls st; do
    [ -n "$id" ] || continue
    total=$((total+1))
    case "$cls" in
      excluded) excl=$((excl+1)) ;;
      closed)
        closed=$((closed+1)); es=$(ev_state "$id")
        if [ "$es" = clean ]; then
          ev=$((ev+1))
          <<<"$st" grep -qE '(대조|compared|verified)[^|]*[0-9]{4}-[0-9]{2}-[0-9]{2}' || norec=$((norec+1))
        elif [ "$es" = defect ]; then cmpdef=$((cmpdef+1)); [ "$cmpdef" -le 12 ] && def_list="$def_list      $id $name"$'\n'
        else noev=$((noev+1)); [ "$noev" -le 12 ] && noev_list="$noev_list      $id $name"$'\n'; fi ;;
      *) open=$((open+1)); [ "$open" -le 12 ] && open_list="$open_list      $id $name  [$st]"$'\n' ;;
    esac
  done <<< "$ROWS"
  sec "Screen comparison status — $(printf '%s' "$TASKS" | sed "s#^$ROOT/##")"
  printf "  rows %s · with comparison evidence %s · comparison defects left %s · closed as done with no evidence %s · unfinished %s · excluded %s\n" "$total" "$ev" "$cmpdef" "$noev" "$open" "$excl"
  if [ "$noev" -gt 0 ]; then
    bad "${noev} screens closed as \"done\" with no comparison evidence — drawn != the same as the design" "compare with conformance.sh compare and close only after looking at the composite PNG (with no evidence line it counts as not compared)"
    printf '%s' "$noev_list"; [ "$noev" -gt 12 ] && printf "      … and %s more\n" "$((noev - 12))"
  fi
  if [ "$cmpdef" -gt 0 ]; then
    bad "${cmpdef} screens left with defects after comparison — fix and compare again with the same command" "the ui-probe exit code of the latest evidence line is not 0 (a defect report). Fix, run compare again, and the new line must become the latest for it to close"
    printf '%s' "$def_list"; [ "$cmpdef" -gt 12 ] && printf "      … and %s more\n" "$((cmpdef - 12))"
  fi
  if [ "$noev" -eq 0 ] && [ "$cmpdef" -eq 0 ]; then ok "all ${ev} screens closed as done have defect-free latest comparison evidence"; fi
  [ "$norec" -gt 0 ] && warn "${norec} rows have evidence but no comparison date in the table" "write the status as \`done · compared YYYY-MM-DD\` — the end-of-turn gate looks at the table's record too"
  if [ "$open" -gt 0 ]; then
    if [ "$CLOSING" -eq 1 ]; then bad "${open} unfinished screens — the work cannot be closed" "implement and compare them, or write the decision as \`excluded: reason\`"
    else warn "${open} unfinished screens (normal while work is in progress · use --closing when closing)"; fi
    printf '%s' "$open_list"; [ "$open" -gt 12 ] && printf "      … and %s more\n" "$((open - 12))"
  fi
  # Asset-check evidence — needed at the moment every screen closes (rows closed as done and no unfinished row)
  if [ "$CLOSING" -eq 1 ] && [ "$closed" -gt 0 ] && [ "$open" -eq 0 ]; then
    case "$(asset_state)" in
      0) ok "asset-check evidence present (latest line exit code 0)" ;;
      1) bad "the latest asset-check result has defects — fix and run \`conformance.sh assets\` again" "fix the assets missing from the source · the sheet in a crop's place, then check again with the same command (the new line must become the latest)" ;;
      *) bad "no asset-check evidence — run \`conformance.sh assets\`" "every screen is closed but nobody has looked at whether the design assets are used in the source. The check leaves an evidence line on every run" ;;
    esac
  fi
  return 0
}

# ── --self-test ──────────────────────────────────────────────────────
run_self_test() {
  local fx; fx="$(cd "$(dirname "$SELF")/../assets/conformance-fixtures" 2>/dev/null && pwd)" || fx=""
  [ -n "$fx" ] && [ -d "$fx/bundle" ] || { printf 'fixtures missing: assets/conformance-fixtures\n' >&2; exit 2; }
  local t; t=$(mktemp -d) || exit 2
  local out rc
  run() { rc=0; out=$(CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" bash "$SELF" "$@" 2>&1) || rc=$?; return 0; }
  mkdir -p "$t/p/dev/active/x" "$t/p/src" "$t/p/public/img" "$t/p/.claude/.orangekit"
  cp "$fx/tasks.md" "$t/p/dev/active/x/tasks.md"
  local B="$fx/bundle"
  sec "conformance.sh --self-test"

  # 1. plan — leaves out excluded rows and lists rows with no evidence together with the preview path
  run plan --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '1:10' && <<<"$out" grep -q 'assets/screens/1-10.png' && ! <<<"$out" grep -q '1:40 '; then
    ok "plan: lists the remaining rows with preview paths (exit 1) and leaves out excluded rows"
  else bad "plan did not list the remaining rows (exit $rc)" "$(printf '%s' "$out" | tail -4)"; fi

  # 2. status — planted defect: 1:20 has a compared date written but no evidence line → it must fail for that reason
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '2 screens closed as "done" with no comparison evidence' && <<<"$out" grep -q '1:20'; then
    ok "status: a row with only a compared date in the table and no execution evidence counts as a defect (exit 1 · reason matches)"
  else bad "status did not catch a closure with no evidence (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi

  # 3. compare --shot — a looked-only line does not close · a test that does not press is not proof · with a control test attached it closes · one picture cannot close two screens
  local line; printf 'png' > "$t/shot.png"; mkdir -p "$t/p/e2e"
  printf '// 1:20 tapestry pressure (\nawait page.getByLabel("Name").fill("x");\n' > "$t/p/e2e/fill.spec.ts"; printf '// 1:20 · 1:30\nawait page.getByRole("button").click();\n' > "$t/p/e2e/home.spec.ts"; printf 'await page.getByRole("button").click();\n' > "$t/p/e2e/other.spec.ts"
  run compare --screen 1:20 --shot "$t/shot.png" --bundle "$B"; line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log" 2>/dev/null)
  if [ "$rc" -eq 1 ] && [ "$(cut -d'|' -f2,6 <<< "$line")" = "1:20|look" ] && <<<"$out" grep -q 'looked only'; then ok "compare --shot alone: left as \"looked only\" (look) and exit 1"
  else bad "evidence that closes on a screenshot alone was left (exit $rc)" "$line"; fi
  run status
  if <<<"$out" grep -q '2 screens closed as "done" with no comparison evidence'; then ok "status: a looked-only line does not release a row"
  else bad "a look line released a row" "$(printf '%s' "$out" | tail -4)"; fi
  run compare --screen 1:20 --shot "$t/shot.png" --acted e2e/fill.spec.ts --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'has no pressing action' && [ "$(tail -1 "$t/p/.claude/.orangekit/conformance.log")" = "$line" ]; then ok "--acted: a test that only puts in values is not proof of control (no line)"
  else bad "a test that does not press was accepted as control evidence (exit $rc)"; fi
  run compare --screen 1:20 --shot "$t/shot.png" --acted e2e/other.spec.ts --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'does not contain the screen id 1:20'; then ok "--acted: a test that does not handle that screen is not accepted"; else bad "an unrelated test was accepted as control evidence (exit $rc)"; fi
  run compare --screen 1:20 --shot "$t/shot.png" --acted e2e/home.spec.ts --bundle "$B"
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log" 2>/dev/null)
  if [ "$rc" -eq 0 ] && [ "$(cut -d'|' -f3,6 <<< "$line")" = "shot:e2e/home.spec.ts|shot" ] && [ "$(printf '%s' "$line" | awk -F'|' '{print NF}')" = 6 ] && [ "$(printf '%s' "$line" | cut -d'|' -f2)" = "1:20" ]; then
    ok "compare --shot --acted: evidence line has 6 fields · field 2 is the screen id · field 3 is the control test"
  else bad "the evidence line of compare --shot differs from the format (exit $rc)" "$line"; fi
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '1 screens closed as "done" with no comparison evidence' && ! <<<"$out" grep -q '      1:20 '; then
    ok "status: the row that gained evidence is released and only the remaining one (1:30) is a defect"
  else bad "the evidence line did not release that row (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi

  cp "$t/shot.png" "$t/shot-copy.png"; run compare --screen 1:30 --shot "$t/shot-copy.png" --acted e2e/home.spec.ts --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'already used as evidence for screen 1:20' && [ "$(tail -1 "$t/p/.claude/.orangekit/conformance.log")" = "$line" ]; then ok "compare --shot: the same screenshot (even under another name) cannot close another screen"
  else bad "evidence for two screens was left with one picture (exit $rc)" "$(tail -1 "$t/p/.claude/.orangekit/conformance.log")"; fi

  # 4. Evidence of another id does not release a row (1:3 sharing a prefix != 1:30)
  printf '2026-01-01T00:00:00Z|1:3|shot:e2e/home.spec.ts|x|y|shot\n' >> "$t/p/.claude/.orangekit/conformance.log"
  run status
  if <<<"$out" grep -q '1 screens closed as "done" with no comparison evidence'; then ok "status: an id must match character for character (1:3 does not release 1:30)"
  else bad "evidence of an id sharing a prefix released another row" "$(printf '%s' "$out" | tail -4)"; fi

  # 5. compare — if the preview is not found it is undecidable and leaves no evidence
  local before; before=$(wc -l < "$t/p/.claude/.orangekit/conformance.log" | tr -d ' ')
  run compare --screen 9:99 --shot "$t/shot.png" --bundle "$B"
  if [ "$rc" -eq 2 ] && [ "$(wc -l < "$t/p/.claude/.orangekit/conformance.log" | tr -d ' ')" = "$before" ]; then ok "compare: no preview → undecidable (exit 2) · no evidence line"
  else bad "a comparison with no preview left evidence (exit $rc)"; fi

  # 6. compare --url — if ui-probe is undecidable (exit 2) no evidence is left (a fake ui-probe proves only that branch)
  printf '#!/bin/bash\nexit 2\n' > "$t/probe-undecidable.sh"
  rc=0; out=$(CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-undecidable.sh" bash "$SELF" compare --screen 1:30 --url http://127.0.0.1:9/ --bundle "$B" 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && [ "$(wc -l < "$t/p/.claude/.orangekit/conformance.log" | tr -d ' ')" = "$before" ]; then ok "compare --url: ui-probe undecidable → exit 2 · no evidence line"
  else bad "an undecidable comparison left evidence (exit $rc)" "$(printf '%s' "$out" | tail -3)"; fi
  # A fake ui-probe that makes a composite PNG → evidence line with 6 fields · field 6 is the exit code
  cat > "$t/probe-ok.sh" <<'EOS'
#!/bin/bash
out=""; while [ $# -gt 0 ]; do [ "$1" = --out ] && out="$2"; shift; done
printf 'png' > "$out/compare-mobile.png"; exit 0
EOS
  rc=0; out=$(CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-ok.sh" bash "$SELF" compare --screen 1:30 --url http://127.0.0.1:9/ --bundle "$B" 2>&1) || rc=$?
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log")
  if [ "$rc" -eq 0 ] && [ "$(printf '%s' "$line" | cut -d'|' -f2,6)" = "1:30|0" ] && [ -s "$(printf '%s' "$line" | cut -d'|' -f5)" ]; then ok "compare --url: with a composite PNG, an evidence line (field 5 = an existing PNG · field 6 = exit code)"
  else bad "compare --url could not leave evidence (exit $rc)" "$line"; fi

  # 6b. Evidence carries the result — if the latest line is a defect code (ui-probe exit 1) it is not "with comparison evidence". A later code-0 line for the same id releases it
  cat > "$t/probe-defect.sh" <<'EOS'
#!/bin/bash
out=""; while [ $# -gt 0 ]; do [ "$1" = --out ] && out="$2"; shift; done
printf 'png' > "$out/compare-mobile.png"; exit 1
EOS
  rc=0; out=$(CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-defect.sh" bash "$SELF" compare --screen 1:30 --url http://127.0.0.1:9/ --bundle "$B" 2>&1) || rc=$?
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log")
  if [ "$(printf '%s' "$line" | cut -d'|' -f2,6)" = "1:30|1" ]; then ok "compare --url: a ui-probe defect report (exit 1) also leaves a line, with field 6 being 1"
  else bad "the defect-code line was not left (exit $rc)" "$line"; fi
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '1 screens left with defects after comparison' && <<<"$out" grep -q '      1:30 ' && <<<"$out" grep -q 'comparison defects left 1'; then
    ok "status: a latest line with a defect code is counted separately as \"defects left after comparison\" and does not close (exit 1 · reason matches)"
  else bad "a defect-code latest line closed the row (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  run plan --bundle "$B"
  if <<<"$out" grep -q 'defects left after comparison.*1:30'; then ok "plan: a row with defects left comes up again as a comparison target"
  else bad "plan did not bring the defect-code row back" "$(printf '%s' "$out" | tail -6)"; fi
  rc=0; out=$(CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-ok.sh" bash "$SELF" compare --screen 1:30 --url http://127.0.0.1:9/ --bundle "$B" 2>&1) || rc=$?
  run status
  if [ "$rc" -eq 0 ] && ! <<<"$out" grep -q 'screens left with defects after comparison'; then ok "status: it is released when a later code-0 line for the same id becomes the latest (fix and compare again)"
  else bad "it stayed a defect even after comparing again (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi

  # 6c. The login state · setup · fake device options reach ui-probe
  printf '#!/bin/bash\necho "$*" > "%s/args"\nexit 2\n' "$t" > "$t/probe-args.sh"
  CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-args.sh" bash "$SELF" compare --screen 1:30 --url http://x/ --bundle "$B" --state s.json --setup go.mjs --devices fake >/dev/null 2>&1
  if grep -q -- '--state s.json --setup go.mjs --devices fake' "$t/args"; then ok "compare --url: passes --state · --setup · --devices to ui-probe"; else bad "the state · setup · device options were not passed on" "$(cat "$t/args")"; fi

  # 7. assets — two planted defects: (a) hero.png is used nowhere in the source (b) the sheet went in whole where a crop belongs (logo.png)
  printf 'import "./img/logo.png";\n' > "$t/p/src/Home.tsx"
  cp "$B/assets/images/logo.png" "$t/p/public/img/logo.png"          # an app with the sheet copied in
  run assets --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'assets/images/hero.png' && <<<"$out" grep -q '1 assets where the original sheet went in whole in place of a crop'; then
    ok "assets: catches the unused asset and the whole-sheet use, each for its own reason (exit 1)"
  else bad "assets did not catch the planted defects (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  if <<<"$out" grep -q 'assets/images/unbuilt.png'; then bad "it counted the assets of a todo screen as defects" "the assets of a screen not built yet are not required"
  else ok "assets: assets of todo · excluded screens are not required"; fi
  # The fixed app: put the crop in and use hero → passes
  cp "$B/assets/images/crops/logo.png" "$t/p/public/img/logo.png"
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  run assets --bundle "$B"
  if [ "$rc" -eq 0 ]; then ok "assets: the fixed app passes (exit 0)"
  else bad "the fixed app did not pass (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi

  # 7a. Live functions — catches each of: no table · the named API not called · no proof · example picture used · an exclusion with no date, each for its own reason, and passes once fixed
  local T="$t/p/dev/active/x/tasks.md" keep; keep=$(cat "$T"); local lv
  live() { { printf '%s\n' "$keep" | awk '/^## Live functions/ { s = 1; next } /^## / { s = 0 } !s'; [ -n "$1" ] && printf '\n## Live functions\n| Place | Example picture | What it really calls | Proof |\n| --- | --- | --- | --- |\n%s\n' "$1"; } > "$T"; run assets --bundle "$B"; }
  want() { if [ "$rc" -eq 1 ] && <<<"$out" grep -q -- "$1"; then ok "live functions: $2"; else bad "live functions: $2 — missed (exit $rc)" "$(printf '%s' "$out" | head -8)"; fi; }
  live ''; want 'has no "## Live functions" table' "a bundle with no table is a defect"
  lv='| 1:20 capture | `assets/images/viewfinder.png` | `getUserMedia` | `e2e/camera.spec.ts` |'
  live "$lv"; want 'no product code calls' "the source not calling the named API is a defect"
  printf 'it("x", () => navigator.mediaDevices.getUserMedia({}));\n' > "$t/p/src/cam.test.ts"
  printf '// TODO getUserMedia\n' > "$t/p/src/cam.ts"
  live "$lv"; want 'no product code calls' "a mention inside a test or a comment is not a call"
  printf 'navigator.mediaDevices.getUserMedia({ video: true });\n' > "$t/p/src/cam.ts"
  live "$lv"; want 'the proof test file is missing' "a missing proof file is a defect"
  printf 'await page.getByRole("button").click();\n' > "$t/p/e2e/camera.spec.ts"; printf '<Img name="viewfinder" />;\n' > "$t/p/src/Capture.tsx"
  live "$lv"; want 'an example picture is used in the product: viewfinder.png ← src/Capture.tsx' "putting the example picture on the screen is a defect (even by name without the extension)"
  printf '<video ref={v} />; const viewfinderSize = 1;\n' > "$t/p/src/Capture.tsx"
  live "$lv"; if [ "$rc" -eq 0 ]; then ok "live functions: calls it · has proof · does not use the picture passes (a similar identifier is not a false positive)"; else bad "live functions: the fixed app was blocked (exit $rc)" "$(printf '%s' "$out" | head -8)"; fi
  live '| 1:20 biometrics | - | excluded: no device in the environment | - |'; want 'the exclusion has no user decision date' "a function cannot be dropped for environment reasons alone"
  live '| none | - | - | - |'; if [ "$rc" -eq 0 ]; then ok "live functions: one \"none\" row passes"; else bad "live functions: \"none\" was blocked (exit $rc)" "$(printf '%s' "$out" | head -5)"; fi
  # Listing hero.png as an example picture turns it from "an asset missing from the source" into "a picture that must not be used"
  live '| 1:20 map | `hero.png` | `getUserMedia` | `e2e/camera.spec.ts` |'; want 'an example picture is used in the product: hero.png' "an example picture leaves the required assets and its use becomes a defect"
  live '| 1:20 capture | - | `getUserMedia`'; want 'does not have four cells' "a row it could not read is not silently dropped"
  live '| {id} | `{file}` | `{API}` | `{path}` |'; want 'has no rows' "a table with only a placeholder is not a judgment"
  if command -v jq >/dev/null 2>&1; then
    local B0="$B"; cp -R "$B" "$t/blive"; B="$t/blive"; jq '.live = [{"ref":"x","file":"assets/images/viewfinder.png","what":"camera"}]' "$B0/manifest.json" > "$B/manifest.json"
    live '| none | - | - | - |'; want 'not in the table: viewfinder.png' "what the bundle called a live area cannot slip past as \"none\""; B="$B0"
  fi
  printf '%s\n' "$keep" > "$T"; unset -f live want; run assets --bundle "$B"

  # 7b. assets leaves an evidence line on every run — @assets · field 6 is the exit code. It is not counted as a screen
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log")
  if [ "$(printf '%s' "$line" | cut -d'|' -f2,6)" = "@assets|0" ] && [ "$(printf '%s' "$line" | awk -F'|' '{print NF}')" = 6 ]; then ok "assets: a passing run leaves an evidence line (@assets · 6 fields · exit code 0)"
  else bad "assets did not leave an evidence line" "$line"; fi
  cp "$B/assets/images/logo.png" "$t/p/public/img/logo.png"; printf 'import "./img/logo.png";\n' > "$t/p/src/Home.tsx"
  run assets --bundle "$B"
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log")
  if [ "$rc" -eq 1 ] && [ "$(printf '%s' "$line" | cut -d'|' -f2,6)" = "@assets|1" ]; then ok "assets: a defective run leaves a line with field 6 being 1"
  else bad "the evidence line of the defective run went wrong (exit $rc)" "$line"; fi
  run status
  if <<<"$out" grep -q 'rows 4 ' && ! <<<"$out" grep -q '@assets'; then ok "status: an @assets line is not counted as a screen row (rows stay 4)"
  else bad "an @assets line got mixed into the screen rows" "$(printf '%s' "$out" | head -4)"; fi
  # --closing: every screen closed but no asset-check evidence is a defect / a latest of 1 is a defect / 0 passes
  cat > "$t/p/dev/active/x/tasks.md" <<'EOS'
## Screen map
| Screen id · name | Route | Status |
| --- | --- | --- |
| 1:20 Home | / | done · compared 2026-01-02 |
| 1:30 Settings | /settings | done |
EOS
  grep -v '|@assets|' "$t/p/.claude/.orangekit/conformance.log" > "$t/log.tmp"; cp "$t/log.tmp" "$t/p/.claude/.orangekit/conformance.log"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'no asset-check evidence' && <<<"$out" grep -q 'conformance.sh assets'; then ok "status --closing: every screen closed but no asset-check evidence is a defect (exit 1 · reason matches)"
  else bad "did not catch a closure with no asset evidence (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf '2026-01-03T00:00:00Z|@assets|-|-|-|1\n' >> "$t/p/.claude/.orangekit/conformance.log"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'the latest asset-check result has defects'; then ok "status --closing: a latest asset-check line of 1 is a defect"
  else bad "did not catch the asset-check defect (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf '2026-01-04T00:00:00Z|@assets|-|-|-|0\n' >> "$t/p/.claude/.orangekit/conformance.log"
  run status --closing
  if [ "$rc" -eq 0 ]; then ok "status --closing: a latest asset-check line of 0 passes (exit 0)"
  else bad "blocked although the asset check passed (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi

  # 8. No table → undecidable (not a block)
  printf '# tasks\n\n## Slices\n' > "$t/p/dev/active/x/tasks.md"
  run status
  if [ "$rc" -eq 2 ]; then ok "no screen map table → undecidable (exit 2)"
  else bad "judged a tasks.md with no table (exit $rc)"; fi

  rm -rf "$t"
  printf "\n  pass %s · fail %s\n" "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ] && exit 0 || exit 1
}

# ── entry ────────────────────────────────────────────────────────────
CMD="${1:-}"; [ $# -gt 0 ] && shift
case "$CMD" in
  -h|--help|'') sed -n '2,/^set -uo/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'; [ -n "$CMD" ] && exit 0 || exit 2 ;;
  --self-test) run_self_test ;;
  plan|compare|assets|status) ;;
  *) printf 'unknown command: %s (plan · compare · assets · status · --self-test)\n' "$CMD" >&2; exit 2 ;;
esac
while [ $# -gt 0 ]; do
  case "$1" in
    --tasks)    TASKS="${2:-}"; shift 2 || exit 2 ;;
    --bundle)   BUNDLE="${2:-}"; shift 2 || exit 2 ;;
    --src)      SRCS="$SRCS${2:-}"$'\n'; shift 2 || exit 2 ;;
    --screen)   SCREEN="${2:-}"; shift 2 || exit 2 ;;
    --url)      URL="${2:-}"; shift 2 || exit 2 ;;
    --preview)  PREVIEW="${2:-}"; shift 2 || exit 2 ;;
    --shot)     SHOT="${2:-}"; shift 2 || exit 2 ;;
    --viewport) VIEWPORT="${2:-mobile}"; shift 2 || exit 2 ;;
    --ready)    READY="${2:-}"; shift 2 || exit 2 ;;
    --insecure-origin-ok) INSECURE=1; shift ;;
    --state)    STATE="${2:-}"; shift 2 || exit 2 ;;
    --setup)    SETUP="${2:-}"; shift 2 || exit 2 ;;
    --devices)  DEVICES="${2:-}"; shift 2 || exit 2 ;;
    --acted)    ACTED="${2:-}"; shift 2 || exit 2 ;;
    --closing)  CLOSING=1; shift ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
done
ROWS=""
case "$CMD" in
  plan)    cmd_plan ;;
  compare) cmd_compare ;;
  assets)  cmd_assets ;;
  status)  cmd_status ;;
esac
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
