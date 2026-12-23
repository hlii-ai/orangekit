#!/bin/bash
# skills/design-conformance/scripts/conformance.sh — the ledger of implementation <-> provided-design comparison
#
# Reads the screen map table (tasks.md) and the design bundle, reports **what has not been looked at yet**, and leaves a trace of comparisons actually run as evidence lines.
# It does no rendering or compositing — `ui-probe.sh --compare` (the ui-ux-design skill) does that, and this script is a thin layer on top.
# "done · compared YYYY-MM-DD" in the table is text; an evidence line is an execution: the stop gate (a compare pass record per screen) · the reviewer · /completion-review look at the evidence lines.
#
#   conformance.sh plan    [--tasks <tasks.md>] [--bundle <directory>]
#       Screen rows not yet compared, with the preview PNG path, plus groups of remaining rows with the same name · route (candidates to compare through one representative). Exit 1 if any row remains
#   conformance.sh compare --screen <screen id> --url <URL> [--preview <PNG>] [--viewport mobile] [--ready <selector>] [--insecure-origin-ok]
#                          [--state <storageState JSON>] [--setup <mjs>] [--devices fake] [--allow-status <code,…>]
#       Composes the implementation screenshot and the preview into one image with ui-probe --compare and leaves one evidence line. The same run **really clicks the input fields** —
#       a screen that looks right but cannot be clicked is a defect. For after login · a sheet · a modal, --state/--setup go to that state first and measure there.
#       --allow-status removes the intended response codes a contract declares (401 · 404 …) from ui-probe's failed requests (requests cancelled by navigation are always removed)
#   conformance.sh compare --screen <screen id> --shot <implementation screenshot PNG> --acted <control test file> [--preview <PNG>]
#       For screens ui-probe cannot open (a native app · mid-animation). A screenshot only tells how it looks, so the row closes only with **a test file that really presses on that screen**.
#       Without --acted it is left as "looked only" (`look` in field 6) and does not close, and a screenshot already used for another screen is not accepted
#   conformance.sh assets  [--tasks <tasks.md>] [--bundle <directory>] [--src <directory>]… [--prd <PRD file or directory>]
#       Among the assets (image · image-crop · icons · the drawn look of a library picture part) the documents of screens marked implemented point at, those that are nowhere in the app source,
#       and those where a whole sheet went in where a crop belongs. Exit 1 if any.
#       The tasks.md "## Live functions" table is checked here too — per row: is the API it names called in the source · does the proof file exist · is the example picture unused in the product.
#       With a bundle but no table it is a defect (if nothing applies, one row `| none | - | - | - |`). A `live` picture in the bundle manifest counts as an example picture too.
#       Form 2 (3 cells `| PRD row (D-nn · task) | Example picture | Proof |`): the first token of the first cell is an ID of PRD §3.2, and what it calls is read from **that PRD row**
#       (--prd, default dev/docs/prd). An ID in the table that is not in the PRD, or an ID of PRD §3.2 that is not in the table, is a defect (unless that row is `excluded: decision … date`) —
#       fixing only tasks.md does not pass. If there is no PRD it is a defect. An exclusion on a PRD row is `excluded: decision "<quote>" YYYY-MM-DD` (a date alone is not enough).
#       Of the PRD only the §3.2 table whose header line is `ID | Task | Screen | Calls …` (the Korean-language equivalents of those headers are read too) is read.
#       A form 2 table is checked on identifiers only, inside backticks (what follows the first `(` is dropped, `<tag attr>` is looked up first as the original text with attributes · if absent as `<tag` — but a replaceable tag like `<input` only as the original text · `</tag>` is ignored). The old 4-cell table is checked literally, character for character.
#       Asset exclusions: in the "## Asset exclusions" table `| Picture | Screen id | Basis |`, if the basis is `PRD <id>` (the id exists as the first cell of a PRD table row) · `decision YYYY-MM-DD "<quote>"` (a quoted quote —
#       **the quote must exist in a user-speech row of the PRD ledger (source conversation · user) or in a §6 `Decision:` line**) · `Scope: <text>` (the text is inside a `- Excluded:` line of the "## Scope" section of tasks.md) ·
#       `mismatch: <A> ↔ <B> → <chosen>`, that picture drops out of "assets nowhere in the source" and is reported as a count. A wrong shape is a defect (the basis).
#       An exclusion is checked only for the screen in the "Screen id" cell, against the **whole** bundle path (not the basename) — if another screen requires that picture, that screen needs its own exclusion row too
#   conformance.sh fields  [--tasks <tasks.md>] [--prd <PRD file or directory>]
#       For every F- of the PRD §3.4 field dictionary: is there a row in the tasks.md "## Field components" table · does the component file exist · does the screen source file that uses it exist ·
#       does that screen source **import the component** (the component file stem appears on an import/from/require line — Swift · Kotlin have no file imports, so an identifier use on a non-comment line — otherwise "reimplemented per screen") · is there no component that no screen uses ("built and not used").
#       `n/a: <reason>` rows are skipped and counted. If the PRD has no §3.4 field dictionary (an old format · `none:`) it is skipped silently.
#       C- rows of the "## Shared components" table get the same check. If PRD §3.1 has a stacked-screen · step-flow `.nav`, a C-back (or C-header) row is required; for a modal · sheet `.nav`, a C-close row.
#       If C-back exists, a file in the app source that has both "a back-action call + a back-looking marker" and does not import that component is reported as a "builds its own back button" defect (a file that only has a call sending to the previous screen after saving is not).
#       Catalog scenarios (items the PRD attaches to a table row as `Catalog: <id>` — the PRD is the source, not tasks.md): for every scenario id (`**<id>.<n>`) of `<plugin>/guides/catalog/<id>.md`,
#       that id string must be in a test file of the project (under `*.test.*` · `*.spec.*` · `__tests__` · `e2e` · `tests`, excluding node_modules · dist · build · .git) — otherwise "scenario test missing".
#       A scenario that will not be built goes in tasks.md as `Excluded: <id>.<n> — <reason>` (with an empty reason it is not an exclusion). Only the existence of the name is checked — whether it passes is up to the project's test run.
#       Not judged if there is no catalog directory (ORANGEKIT_CATALOG_DIR · otherwise the neighbouring `guides/catalog`), no PRD, or no catalog id attached in the PRD
#       `assets` runs the same check together and carries the result in the asset-check evidence (the @assets line) — the closing path (`status --closing`) looks at that evidence
#   conformance.sh status  [--tasks <tasks.md>] [--closing]
#       All rows / with comparison evidence / comparison defects remaining / closed as done with no evidence / unfinished / unverified / excluded. Exit 1 if a row is closed with no evidence or has defects remaining.
#       Unverified (`unverified: simulator required — <test · typecheck path>`) does not block --closing — but at least one existing test file · typecheck config must follow the dash (otherwise it is a defect)
#       The only unverified reason is what cannot bring the screen up (a simulator · a real device) — any other reason ("original asset needed" and the like) counts as unfinished: what the design draws is in the design bundle (run11: 26 customization screens)
#       --closing counts unfinished rows as defects too (when closing the work). Also, if there are rows closed as done and no unfinished row, there must be **asset-check evidence**
#       (the latest line of `assets` with exit code 0) — missing or 1 is a defect
#   conformance.sh settled [--tasks <tasks.md>]
#       The judgement the stop gate asks for — the ids of closed screens (for comparison evidence, the preview file name too), one per line: comparison pass evidence · excluded rows · unverified rows with an evidence path · same screens whose representative was compared.
#       It uses the same functions as status (resolved_rows · ev_scan · unv_has_path) — if the gate counts on its own, one of them becomes false
#   conformance.sh --self-test      proves that fixtures with planted defects fail for the intended reason
#   conformance.sh -h | --help
#
# Evidence line — `<project>/.claude/.orangekit/conformance.log` (under ORANGEKIT_STATE_DIR if set), one line per comparison, 6 fields separated by `|`:
#     ISO8601(UTC)|screen id|URL|preview path|composite (or screenshot) path|ui-probe exit code
#   A line left with --shot has `shot:<control test file>` in field 3 and `shot` in field 6 (without --acted it is `shot` in field 3 and `look` in field 6 — it does not close). When undecidable (no node · playwright, no composite PNG) **no line is left**.
#   **Evidence carries the result, not the run**: a row counts as compared only when field 6 of the **latest** line for its screen id is `0`, or field 3 is `shot:…` and field 6 is `shot`. If the latest line has
#   any other code (ui-probe reported defects: 1) it is "defects left after comparison" — it does not close (fix, compare again with the same command, and the new line becomes the latest).
#   A clean line counts only if the composite PNG · screenshot in field 5 exists (a hand-written line · deleted evidence is "a line with no evidence file").
#   `assets` also leaves one line in the same file on every run: field 2 is `@assets`, field 6 the exit code (0 · 1; no line when undecidable). It is not counted as a screen.
# Screen id matching rule — the **first token** of the table's first cell (backticks removed, e.g. `376:9168 Home` -> 376:9168) must equal field 2 of an evidence line character for character for that row to count as compared.
# Row status (vocabulary): starts with `excluded|n/a` (or the Korean 제외) = excluded · starts with `unverified` (or the Korean 미검증) = unverified (only when the reason is a simulator · real device — a verification path is written instead; any other reason is unfinished) · starts with `done|implemented` (or the Korean 구현 · 완료) = closed · anything else (todo · missing elements · blank) = unfinished.
#   `same screen: <id>` · `same as: <id>` (or the Korean 같은 화면 — or a status that says "same screen" and names another row's id, the old `excluded: same screen as <id>`) = same screen: it closes only when the
#   representative row exists · the representative is not itself a same screen · the route cells are equal · the representative's latest evidence is clean. Otherwise it is unfinished (the reason is appended to the status).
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

TASKS=""; BUNDLE=""; SRCS=""; SCREEN=""; URL=""; PREVIEW=""; SHOT=""; VIEWPORT="mobile"; READY=""; INSECURE=0; CLOSING=0; STATE=""; SETUP=""; DEVICES=""; ACTED=""; ALLOW_STATUS=""; PRD_ARG=""; PRD_PATH=""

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

# Screen map table -> "id<TAB>name<TAB>route<TAB>class<TAB>status". Class: excluded · unverified · closed · open · alias=<representative id>
# This file is canonical for the section title and status vocabulary (the stop gate does not read the table itself — it asks `settled`).
# Same screen: `same screen: <id>` · `same as: <id>` · `같은 화면: <id>`, or a status that says "same screen" and names another row's id (the old `excluded: same screen as <id>`) —
# it closes only once the representative is compared (resolved_rows). The row pointed at is looked up after every id has been read, so it is printed in END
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
      else if (low ~ /^(미검증|unverified)[ \t]*:?[ \t]*(시뮬레이터|실기기|simulator|emulator|real device|physical device)/) cls = "unverified"
      else if (low ~ /^(구현|완료|done|implemented)/) cls = "closed"
      if (id == "" || id ~ /^\{/) next          # the template placeholder row
      k++; I[k] = id; N[k] = name; R[k] = route; C[k] = cls; S[k] = st; L[k] = low; has[id] = 1
    }
    function tok(t) { gsub(/[`*,;()\[\]]/, "", t); sub(/(와|과)$/, "", t); return t }
    END {
      for (i = 1; i <= k; i++) {
        low = L[i]; tg = ""
        if (low ~ /^(같은 화면|same screen|same as)[ \t]*:/) { t = low; sub(/^[^:]*:[ \t]*/, "", t); sub(/[ \t].*$/, "", t); tg = tok(t); if (tg == "") tg = "?" }
        else if (low ~ /^(제외|excluded|n\/a)/ && low ~ /같은 화면|same screen/) {   # only the old `excluded: same screen as <id>` — explanatory text like "todo · not compared yet … same screen as <id>" does not close it (run11 re-audit: 2 uncompared rows were closed this way)
          m = split(S[i], w, /[ \t]+/)
          for (j = 1; j <= m; j++) { t = tok(w[j]); if (t != "" && t != I[i] && (t in has)) { tg = t; break } }
        }
        # An exclusion that names the id of another row ("earlier draft frame of <id>" · "replaced by <id>") closes only through the comparison of that screen — run11: 104 rows of `excluded: earlier draft frame of <id>` were closed without looking at the representative
        else if (C[i] == "excluded") {
          m = split(S[i], w, /[ \t]+/)
          for (j = 2; j <= m; j++) { t = tok(w[j]); if (t != "" && t != I[i] && (t in has)) { tg = t; break } }
        }
        if (tg != "") C[i] = "alias=" tg
        printf "%s\t%s\t%s\t%s\t%s\n", I[i], N[i], R[i], C[i], S[i]
      }
    }' "$TASKS"
}
# Evidence lines -> "id<TAB>judgement<TAB>preview file name<TAB>path taken at" — one **latest** line per screen id. The path taken at is the path of field 7 (the address ui-probe took the picture at) — an old line without field 7 · a non-browser line gives - (the route is not checked). Judgement: none (a looked-only line) · clean (field 6 is 0 · a shot with a control test attached) ·
# defect (any other code — ui-probe reported defects) · nofile (the result is clean but the composite PNG · screenshot of that line is missing — it is not counted as evidence).
# The stop gate (build-gate 2-r) takes this judgement through `settled` — if the two count differently, one of them becomes false
ev_scan() {
  [ -f "$LOG" ] || return 0
  awk -F'|' -v root="$ROOT" '
    function there(f,  x, r) { if (f == "" || f == "-") return 0
      r = (getline x < f); close(f); if (r >= 0) return 1
      if (f !~ /^\//) { f = root "/" f; r = (getline x < f); close(f); if (r >= 0) return 1 }
      return 0 }
    $2 != "@assets" && $2 != "" { last[$2] = $0 }
    END { for (k in last) { split(last[k], c, "|"); s = "defect"
      if (c[6] == "look" || (c[6] == "shot" && c[3] !~ /^shot:./)) s = "none"
      else if (c[6] == "0" || c[6] == "shot") s = (there(c[5]) ? "clean" : "nofile")
      u = c[7]; lp = "-"   # not the requested URL in field 3 — when --setup tapped its way to another screen, that is not where the picture was taken
      if (u ~ /^https?:\/\//) { sub(/^https?:\/\/[^\/]*/, "", u); sub(/[?#].*$/, "", u); lp = (u == "" ? "/" : u) }
      n = split(c[4], p, "/"); printf "%s\t%s\t%s\t%s\n", k, s, p[n], lp } }' "$LOG"
  return 0
}
# Table rows + evidence judgement + same-screen resolution -> "id<TAB>name<TAB>route<TAB>class<TAB>evidence<TAB>status". plan · status · settled use this one function.
# Class: excluded · unverified · closed · open · same (a same screen closed by its representative's comparison) · wait (the representative is not compared yet) · alias (no representative · a chain · different route).
# A same screen closes only when (a) the representative row exists and is not itself (b) the representative is not a same screen again (c) the route cells are equal character for character (d) the representative's latest evidence is clean
resolved_rows() {
  { ev_scan; printf '@@\n'; rows; } | awk -F'\t' '
    !p && $0 == "@@" { p = 1; next }
    !p { ev[$1] = $2; lp[$1] = $4; next }
    { k++; I[k] = $1; N[k] = $2; R[k] = $3; C[k] = $4; S[k] = $5; at[$1] = k }
    function nz(v) { return v == "" ? "-" : v }
    # is the path the picture was taken at the path of the route cell (any word starting with `/`)? `(group)` segments are not in the address, `[x]` · `:x` segments match any value
    function norm(r) { sub(/[?#].*$/, "", r); gsub(/\/\([^\/]*\)/, "", r); sub(/\/+$/, "", r); return r == "" ? "/" : r }
    function seg_eq(a, b,  x, y, n, m, j) { n = split(a, x, "/"); m = split(b, y, "/"); if (n != m) return 0
      for (j = 1; j <= n; j++) if (x[j] != y[j] && x[j] !~ /^(\[.*\]|:.+)$/) return 0
      return 1 }
    function at_route(r, l,  w, n, j, any) { if (l == "" || l == "-") return 1
      n = split(r, w, /[ \t,·]+/); any = 0
      for (j = 1; j <= n; j++) if (w[j] ~ /^\//) { any = 1; if (seg_eq(norm(w[j]), norm(l))) return 1 }
      return !any }
    END {
      for (i = 1; i <= k; i++) if ((I[i] in ev) && ev[I[i]] == "clean" && !at_route(R[i], lp[I[i]])) { ev[I[i]] = "elsewhere"; away[I[i]] = lp[I[i]] }
      for (i = 1; i <= k; i++) {
        e = (I[i] in ev) ? ev[I[i]] : "none"; c = C[i]; s = S[i]
        if (c ~ /^alias=/) {
          t = substr(c, 7); j = (t in at) ? at[t] : 0
          if (!j || t == I[i]) { c = "alias"; s = s " ⟶ the representative row is not in the table (" t ")" }
          else if (C[j] ~ /^alias=/) { c = "alias"; s = s " ⟶ the representative " t " is a same screen too — chains are not accepted (point at the real representative)" }
          else if (R[j] != R[i]) { c = "alias"; s = s " ⟶ the route differs from the representative (" nz(R[i]) " ≠ " nz(R[j]) ") — if it is a different screen, compare it separately" }
          else if (((t in ev) ? ev[t] : "") != "clean") { c = "wait"; s = s " ⟶ the representative " t " has not been compared yet" }
          else c = "same"
        }
        if (e == "elsewhere") s = s " ⟶ the comparison picture was taken at " away[I[i]] " — compare again at the route of this row (" nz(R[i]) ") (if the screen really lives at another path, correct the route cell to that path)"
        printf "%s\t%s\t%s\t%s\t%s\t%s\n", I[i], nz(N[i]), nz(R[i]), c, e, nz(s)
      }
    }'
  return 0
}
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
  ROWS=$(resolved_rows)
  [ -n "$ROWS" ] || die2 "$TASKS has no \"## Screen map\" table" "the table comes from the tasks.md template of /dev-docs-generator — list every bundle screen as a row, then run again"
  return 0
}

# ── plan ─────────────────────────────────────────────────────────────
cmd_plan() {
  need_table; find_bundle; load_manifest
  sec "Comparison plan — $(printf '%s' "$TASKS" | sed "s#^$ROOT/##")"
  [ -n "$BUNDLE" ] && printf "  bundle: %s\n" "$BUNDLE" || warn "could not find a design bundle — cannot give preview paths" "pass it with --bundle <directory>"
  local id name route cls es st prev left=0 seen=0 cmpdef=0 wait=0 todo=""
  while IFS=$'\t' read -r id name route cls es st; do
    [ -n "$id" ] || continue
    case "$cls" in
      excluded|unverified) continue ;;   # unverified: an environment with no simulator — the comparison is done where there is one (status looks at the verification path written instead)
      same) seen=$((seen+1)); continue ;;
      wait) wait=$((wait+1)); continue ;;   # the representative is in this plan — comparing it closes these too
      alias) left=$((left+1)); printf "  ${C_R}same-screen mark does not close${C_0} — %s: %s\n" "$id" "$st"; continue ;;
    esac
    if [ "$es" = clean ]; then seen=$((seen+1)); continue; fi
    left=$((left+1)); todo="$todo$id"$'\t'"$name"$'\t'"$route"$'\n'
    [ "$es" = defect ] && { cmpdef=$((cmpdef+1)); printf "  ${C_R}defects left after comparison${C_0} — %s: fix and compare again with the same command\n" "$id"; }
    [ "$es" = nofile ] && printf "  ${C_Y}evidence file missing${C_0} — %s: the composite PNG · screenshot the latest line points at is gone (compare again)\n" "$id"
    [ "$es" = elsewhere ] && printf "  ${C_R}taken at another path${C_0} — %s: %s\n" "$id" "${st##*⟶ }"
    prev=$(screen_field "$id" preview)
    if [ -n "$prev" ] && [ -f "$BUNDLE/$prev" ]; then printf "  %s  %s  %s  [%s]\n      preview: %s\n" "$id" "$name" "$route" "$st" "$BUNDLE/$prev"
    else printf "  %s  %s  %s  [%s]\n      ${C_Y}no preview${C_0} — the bundle has no screen document or PNG for this id (pass one with --preview)\n" "$id" "$name" "$route" "$st"; fi
  done <<< "$ROWS"
  # Remaining rows with the same name (ignoring surrounding whitespace · case) and route — may be drafts · platform variants · old versions
  local groups; groups=$(printf '%s' "$todo" | awk -F'\t' '$1 != "" { k = tolower($2) "\t" $3; n[k]++; if (!(k in nm)) nm[k] = $2; rt[k] = $3
      if (n[k] <= 8) ids[k] = ids[k] (n[k] > 1 ? ", " : "") $1; else if (n[k] == 9) ids[k] = ids[k] ", …" }
    END { for (k in n) if (n[k] > 1) { printf "    %s  %s  (%d rows): %s\n", nm[k], rt[k], n[k], ids[k] } }' | sort)
  if [ -n "$groups" ]; then
    sec "Remaining rows with the same name · route"
    printf '%s\n' "$groups" | head -20
    [ "$(printf '%s\n' "$groups" | wc -l | tr -d ' ')" -gt 20 ] && printf "    … and %s more groups\n" "$(( $(printf '%s\n' "$groups" | wc -l | tr -d ' ') - 20 ))"
    printf "  If they look the same, compare one as the representative and write the other rows as \`same screen: <representative id>\` (they close through its evidence · the routes must be equal).\n  If the state differs (empty list · error · open sheet), make each state with --setup and compare them separately\n"
  fi
  sec "Summary"
  printf "  with comparison evidence %s · rows remaining %s (of which defects left after comparison %s) · same screens waiting for their representative %s\n" "$seen" "$left" "$cmpdef" "$wait"
  [ "$left" -eq 0 ] && [ "$wait" -eq 0 ] && { ok "no row is left to compare"; return 0; }
  [ "$left" -eq 0 ] && { bad "${wait} same screens waiting for their representative — the representative has not been compared" "status shows the representative id"; return 0; }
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
    # One picture does not close several screens — there was a run that pasted a few photos onto 28 screens in 3 seconds (2026-12). If it looks the same, `same screen: <id>` is the right record (it closes through the representative's evidence)
    local sum other; sum=$(cksum < "$SHOT" | tr ' ' '-')
    other=$(awk -F'\t' -v s="$sum" -v id="$SCREEN" '$1 == s && $2 != id { print $2; exit }' "$sd/conformance-shots.tsv" 2>/dev/null)
    if [ -n "$other" ]; then
      bad "this screenshot was already used as evidence for screen $other — no evidence line is left" "make that screen's state and take a new one. If it really is the same screen, write the table row as \`same screen: $other\` (the routes must be equal)"; return 0
    fi
    # The evidence line points at a copy kept in the state directory — run11: the screenshots of 8 representative screens were in /tmp, so when the workspace moved the evidence vanished and the 19 same screens closed through those representatives became unfinished with them
    local keep="$sd/conformance-shots/$sum.png"; { mkdir -p "$sd/conformance-shots" && cp "$SHOT" "$keep"; } 2>/dev/null || keep="$SHOT"
    case "$keep" in *'|'*) keep="$SHOT" ;; esac
    sec "Evidence recorded — $SCREEN"
    if [ -z "$ACTED" ]; then
      printf '%s|%s|shot|%s|%s|look\n' "$stamp" "$SCREEN" "$prev" "$keep" >> "$LOG"
      bad "looked only — this line does not close the row" "if the browser can open it, give compare --url the --state/--setup (it really clicks the inputs). If it cannot be opened, give --acted <the test file that presses on that screen>"
    else
      [ -f "$ACTED" ] || [ -f "$ROOT/$ACTED" ] || die2 "the --acted file is missing: $ACTED"
      local af="$ACTED"; [ -f "$af" ] || af="$ROOT/$ACTED"
      grep -F -- "$SCREEN" "$af" >/dev/null || { bad "$ACTED does not contain the screen id $SCREEN — no evidence line is left" "it must be a test that handles that screen. Link them by writing the screen id in the test name or a comment"; return 0; }
      { grep -vE '^[[:space:]]*(//|/\*|\*|#)' "$af" || true; } | grep -qE '\.(click|dblclick|tap|press|pressSequentially|longPress|swipe)[A-Za-z]*\(|(^|[^A-Za-z])tapOn[: ]' \
        || { bad "$ACTED has no pressing action — no evidence line is left" "a test that puts a value in directly (fill · state injection) is not proof of control"; return 0; }
      case "$ACTED" in *'|'*) die2 "--acted path cannot contain |" ;; esac
      printf '%s|%s|shot:%s|%s|%s|shot\n' "$stamp" "$SCREEN" "$ACTED" "$prev" "$keep" >> "$LOG"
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
  # The new run is received in a side directory and moved in only on success — deleting first would let a re-comparison that ends undecidable destroy the composite PNG of the previous latest line
  local new="$out/.run"; rm -rf "$new"; mkdir -p "$new" 2>/dev/null || die2 "cannot create the evidence directory: $out"
  local rc=0
  set -- --url "$URL" --viewport "$VIEWPORT" --compare "$prev" --out "$new"
  [ -n "$READY" ] && set -- "$@" --ready "$READY"
  [ "$INSECURE" -eq 1 ] && set -- "$@" --insecure-origin-ok
  [ -n "$STATE" ] && set -- "$@" --state "$STATE"
  [ -n "$SETUP" ] && set -- "$@" --setup "$SETUP"
  [ -n "$DEVICES" ] && set -- "$@" --devices "$DEVICES"
  [ -n "$ALLOW_STATUS" ] && set -- "$@" --allow-status "$ALLOW_STATUS"
  # Pass the state directory so that ui-probe's self-install tools directory (<state dir>/tools) belongs to this project
  ORANGEKIT_STATE_DIR="$sd" bash "$probe" "$@" || rc=$?
  local cmp; cmp=$(ls "$new"/compare-*.png 2>/dev/null | head -1)
  if [ "$rc" -eq 2 ] || [ -z "$cmp" ] || [ ! -s "$cmp" ]; then
    rm -rf "$new"
    printf '\nundecidable: no composite PNG was made (ui-probe exit %s) — **no evidence line is left**.\n' "$rc" >&2
    printf '  ui-probe installs the browser by itself — if even the install failed, see the "auto-install" reason above (run again after installing). Check the URL connection too.\n' >&2
    printf '  This row has not been compared — do not write "compared" in the table. **A missing browser is not a reason to skip the comparison**: install it, or if that fails report it as blocked and leave the row open.\n' >&2
    exit 2
  fi
  local landed; landed=$(tr -d '\r\n|' < "$new/landed-url.txt" 2>/dev/null); rm -f "$new/landed-url.txt"
  rm -f "$out"/compare-*.png; mv "$new"/* "$out"/ 2>/dev/null; rm -rf "$new"; cmp="$out/$(basename "$cmp")"
  printf '%s|%s|%s|%s|%s|%s|%s\n' "$stamp" "$SCREEN" "$URL" "$prev" "$cmp" "$rc" "${landed:--}" >> "$LOG"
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
    /^## *Live functions/ { on = 1; hdr = 0; fmt = 4; print "@table"; next }
    /^## / { on = 0 }
    on && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; if (split($0, h, "|") <= 5) { fmt = 3; print "@fmt\tnew" } ; next }   # a 3-cell header line is form 2
      n = split($0, c, "|")
      if (n < (fmt == 3 ? 5 : 6)) { print "@bad\t" $0; next }
      for (i = 2; i <= 5; i++) gsub(/^[ \t]+|[ \t]+$/, "", c[i])
      if (c[2] ~ /^\{/) next
      if (fmt == 3) { printf "%s\t%s\t-\t%s\n", c[2], (c[3] == "" ? "-" : c[3]), (c[4] == "" ? "-" : c[4]); next }
      printf "%s\t%s\t%s\t%s\n", c[2], (c[3] == "" ? "-" : c[3]), (c[4] == "" ? "-" : c[4]), (c[5] == "" ? "-" : c[5])
    }' "$TASKS"
}
ticks() { grep -oE '`[^`]+`' <<< "$1" | tr -d '`'; }
# Inside the backticks of a form 2 table only the **identifier** is looked at (#5) — what follows the first `(` is dropped. An angle-bracket token is looked up first as the original text with attributes (`<input type="file"`), and only if absent as `<tag`.
# `</tag>` is ignored. A tag that can stand in for another function, like `<input`, is accepted only as the original text (so a camera row does not pass on a file picker). The old 4-cell table does not use this function (C3)
# Output: "what to look for<TAB>what to look for instead if the original text is absent (empty if none)"
idents() {
  local t o f; while IFS= read -r t; do
    t=$(printf '%s' "$t" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    case "$t" in
      \</*) continue ;;
      \<*)
        o=$(printf '%s' "$t" | sed -E -e 's/[[:space:]]+/ /g' -e 's/[[:space:]]*\/?>.*$//')
        f=$(printf '%s' "$t" | sed -E 's/^(<[^[:space:]>\/]*).*/\1/')
        case "$f" in '<input'|'<button'|'<a'|'<form'|'<label'|'<select'|'<textarea'|'<div'|'<span'|'<img') f="" ;; esac
        [ "$f" = "$o" ] && f=""
        printf '%s\t%s\n' "$o" "$f"; continue ;;
      *) t=${t%%(*}; t=$(printf '%s' "$t" | sed -e 's/[[:space:]]*$//') ;;
    esac
    [ -n "$t" ] && printf '%s\t\n' "$t"
  done <<< "$1"
  return 0
}
# The PRD (form 2) — a --prd file or directory (default dev/docs/prd). If there is none PRD_PATH stays empty
find_prd() {
  local p="${PRD_ARG:-$ROOT/dev/docs/prd}"
  case "$p" in /*) ;; *) [ -e "$p" ] || p="$ROOT/$p" ;; esac
  PRD_PATH=""
  if [ -f "$p" ]; then PRD_PATH="$p"
  elif [ -d "$p" ] && [ -n "$(find "$p" -name '*.md' -type f 2>/dev/null | head -1)" ]; then PRD_PATH="$p"; fi
  return 0
}
prd_cat() { if [ -d "$PRD_PATH" ]; then find "$PRD_PATH" -name '*.md' -type f -exec cat {} + 2>/dev/null; else cat "$PRD_PATH" 2>/dev/null; fi; return 0; }
prd_has_row_id() {   # $1 id — does it exist as the first token of the first cell of a PRD table row (a word in the body does not count)
  prd_cat | awk -v want="$1" '
    /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      split($0, c, "|"); id = c[2]; gsub(/[`*]/, "", id); gsub(/^[ \t]+/, "", id); sub(/[ \t].*$/, "", id); sub(/[.,;:]+$/, "", id)
      if (id == want) f = 1
    }
    END { exit !f }'
}
# The rows of PRD §3.2 -> "ID<TAB>the cell of what it really calls". Only the rows of a table whose **header line** is `ID | Task | Screen | Calls …` are read (C1) —
# a `D-01` in another table such as a decision table is ignored. An ID is a row whose first token of the first cell starts with `D-` (the first one seen wins)
prd_rows() {
  prd_cat | awk '
    function cell(s) { gsub(/[`*]/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return tolower(s) }
    !/^\|/ { intab = 0; next }
    {
      if ($0 ~ /^\|[ :|-]+$/) next
      n = split($0, c, "|")
      if (!intab) {
        intab = 1
        ok = (cell(c[2]) == "id" && cell(c[3]) ~ /^(일|하는 일|task|job|work)/ && cell(c[4]) ~ /^(화면|screen)/ && cell(c[5]) ~ /^(실제로 부르는 것|calls?)/)
        next
      }
      if (!ok || n < 6) next
      id = c[2]; gsub(/[`*]/, "", id); gsub(/^[ \t]+/, "", id); sub(/[ \t].*$/, "", id); sub(/[.,;:]+$/, "", id)
      if (id !~ /^D-[A-Za-z0-9._-]+$/ || (id in seen)) next
      seen[id] = 1; call = c[5]; gsub(/^[ \t]+|[ \t]+$/, "", call)
      printf "%s\t%s\n", id, call
    }'
  return 0
}
# A quotation-marked quote + a date. The quote is wrapped in ASCII · curly · single · corner quotation marks and has a character inside
QUOTE_RE='("[^"]*[^"[:space:]][^"]*"|“.*[^[:space:]].*”|‘.*[^[:space:]].*’|「.*[^[:space:]].*」|'"'"'[^'"'"']*[^'"'"'[:space:]][^'"'"']*'"'"')'
DATE_RE='[0-9]{4}-[0-9]{2}-[0-9]{2}'
# An exclusion on a PRD §3.2 row (form 2): `excluded: decision <quote> YYYY-MM-DD` — a date alone is not enough (C2 d)
excluded_cell() { grep -qE "^(제외|[Ee]xcluded):?[[:space:]]*(결정|[Dd]ecision)[[:space:]]+${QUOTE_RE}[[:space:]]*[,(]?[[:space:]]*${DATE_RE}" <<< "$1"; }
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
LIVE_FILES=""; LIVE_BAD=0; EXCL_FILES=""; EXCL_BAD=0
check_live() {   # fills LIVE_FILES (example picture file names) · LIVE_BAD. dirs is the caller's source list
  local rows place mock calls proof api alt cands f hit stem g ok_n=0 nrow=0 fromb="" listed="" newfmt=0 pid prdrows="" tabids="" pid2 pcall
  sec "Live functions — does the function open, not a picture"
  rows=$(live_rows)
  [ -n "$MANI" ] && fromb=$(jq -r '.live[]?.file // empty' "$BUNDLE/manifest.json" 2>/dev/null | sed 's#.*/##' | sort -u)
  LIVE_FILES="$fromb"
  if [ -z "$rows" ]; then
    LIVE_BAD=1; bad "tasks.md has no \"## Live functions\" table" "write as rows what the design's camera screen · map · OS window pictures open as in the product. If nothing applies, \`| none | - | - | - |\`"
  fi
  if printf '%s\n' "$rows" | grep -q "^@fmt"$'\t'"new"; then
    newfmt=1; find_prd
    if [ -z "$PRD_PATH" ]; then
      LIVE_BAD=1; bad "PRD not found — the form 2 \"Live functions\" table reads what it calls from PRD §3.2" "the table alone promises nothing. Point at it with --prd <PRD file or directory> (default dev/docs/prd)"
    else prdrows=$(prd_rows); fi
  fi
  while IFS=$'\t' read -r place mock calls proof; do
    [ -n "$place" ] && [ "$place" != "@table" ] && [ "$place" != "@fmt" ] || continue
    [ "$place" = "@bad" ] && { LIVE_BAD=1; bad "a row of the \"Live functions\" table does not have $([ "$newfmt" -eq 1 ] && printf 'three' || printf 'four') cells — it could not be read" "$mock"; continue; }
    nrow=$((nrow+1))
    case "$place" in none*|None*|없음*) continue ;; esac
    listed="$listed"$'\n'"$(ticks "$mock" | sed 's#.*/##')"
    if [ "$newfmt" -eq 1 ]; then
      [ -n "$PRD_PATH" ] || continue
      pid=$(printf '%s' "$place" | tr -d '`*' | awk '{ x = $1; sub(/[.,;:]+$/, "", x); print x }')
      if ! awk -F'\t' -v i="$pid" '$1 == i { f = 1 } END { exit !f }' <<< "$prdrows"; then
        LIVE_BAD=1; bad "\"${place}\" — the ID in the table is not in PRD §3.2" "the first token of the first cell must be a \`D-…\` row ID of the PRD. What it calls is set by that row of the PRD, not by the table (fixing only the table does not pass)"; continue
      fi
      tabids="$tabids"$'\n'"$pid"
      calls=$(awk -F'\t' -v i="$pid" '$1 == i { print $2; exit }' <<< "$prdrows")
    fi
    case "$calls" in excluded*|[Ee]xcluded*|제외*)
      if [ "$newfmt" -eq 1 ]; then   # form 2 — an exclusion on a PRD row is a decision with a quote + a date (C2 d). The old 4-cell table keeps the date check below as it was
        if excluded_cell "$calls"; then ok_n=$((ok_n+1)); else LIVE_BAD=1; bad "\"${place}\" — the exclusion on the PRD row is not of the shape \`excluded: decision <quote of user speech> YYYY-MM-DD\`" "dropping a device function is the user's decision — a date alone is not enough, quote the user's words in quotation marks (\`excluded: decision \"…\" YYYY-MM-DD\`). \"the test environment has no device\" is not a reason"; fi; continue
      fi
      if grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}' <<< "$calls"; then ok_n=$((ok_n+1)); else LIVE_BAD=1; bad "\"${place}\" — the exclusion has no user decision date" "dropping a device function is the user's decision: \`excluded: <reason> (user decision YYYY-MM-DD)\`. \"the test environment has no device\" is not a reason"; fi; continue ;; esac
    g=0
    [ -n "$(ticks "$calls")" ] || { LIVE_BAD=1; g=1; bad "\"${place}\" — what it really calls is empty" "write the API names the code will call, in backticks"; }
    if [ "$newfmt" -eq 1 ]; then cands=$(idents "$(ticks "$calls")"); else cands=$(ticks "$calls" | awk '{ print $0 "\t" }'); fi   # the loose identifier check is only for form 2 tables (C3)
    while IFS=$'\t' read -r api alt; do
      [ -n "$api" ] || continue
      src_calls "$api" || { [ -n "$alt" ] && src_calls "$alt"; } || { LIVE_BAD=1; g=1; bad "\"${place}\" — no product code calls \`${api}\`" "the table says it is a live function but the source does not call it (check whether a picture · a file picker · a fake window stands in for it)"; }
    done <<< "$cands"
    f=$(ticks "$proof" | head -1)
    { [ -n "$f" ] && [ -f "$ROOT/$f" ]; } || { LIVE_BAD=1; g=1; bad "\"${place}\" — the proof test file is missing${f:+: $f}" "write a test that really opens that function with a fake device (ui-probe --devices fake · Playwright's fake camera · location · virtual authenticator)"; }
    [ "$g" -eq 0 ] && ok_n=$((ok_n+1))
  done <<< "$rows"
  if [ "$newfmt" -eq 1 ] && [ -n "$PRD_PATH" ]; then
    while IFS=$'\t' read -r pid2 pcall; do
      [ -n "$pid2" ] || continue
      grep -qxF -- "$pid2" <<< "$tabids" && continue
      excluded_cell "$pcall" && continue
      LIVE_BAD=1; bad "PRD §3.2 ${pid2} is not in the \"Live functions\" table" "one table row per PRD row (what it calls is set by the PRD · the proof file is written by the table). To drop it, change that row of the PRD to \`excluded: decision <quote> YYYY-MM-DD\`"
    done <<< "$prdrows"
  fi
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
# The "## Asset exclusions" table -> "picture<TAB>screen id<TAB>basis". Only when the shape of the basis is one of the four is that picture removed from "unused assets" (EXCL_FILES). A wrong shape sets EXCL_BAD
excl_rows() {
  awk '
    /^## *(자산 제외|Asset exclusions)/ { on = 1; hdr = 0; print "@table\t-\t-"; next }
    /^## / { on = 0 }
    on && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); if (n < 5) { print "@bad\t" $0 "\t-"; next }
      for (i = 2; i <= 4; i++) gsub(/^[ \t]+|[ \t]+$/, "", c[i])
      if (c[2] ~ /^\{/ || c[2] ~ /^(없음|none|None|-)$/) next
      printf "%s\t%s\t%s\n", c[2], (c[3] == "" ? "-" : c[3]), (c[4] == "" ? "-" : c[4])
    }' "$TASKS"
}
BASIS_WHY=""
# Does the quote of a decision basis **exist** (#41) — with the same normalization as prd-lint B1 c (lowercase · folded whitespace), look in the user-speech rows of the PRD ledger (source cell conversation · user)
# or in a `Decision:` line outside a table. This closes the way of wrapping words the user never said in quotation marks and using them as a basis.
norm_s() { printf '%s' "$1" | awk '{ s = tolower($0); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); printf "%s", s }'; return 0; }
PRD_HAY=""; PRD_HAY_DONE=0
prd_hay() {   # the normalized haystack (one piece per line) — built once
  if [ "$PRD_HAY_DONE" -eq 0 ]; then
    PRD_HAY_DONE=1; PRD_HAY=""
    [ -n "$PRD_PATH" ] || return 0
    local files; if [ -d "$PRD_PATH" ]; then files=$(find "$PRD_PATH" -name '*.md' -type f 2>/dev/null); else files="$PRD_PATH"; fi
    [ -n "$files" ] || return 0
    PRD_HAY=$(printf '%s\n' "$files" | while IFS= read -r f; do [ -f "$f" ] && printf '%s\0' "$f"; done | xargs -0 awk '
      function strip(s) { gsub(/[`*]/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      function norm(s) { s = tolower(s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
      FNR == 1 { inled = (FILENAME ~ /input-ledger\.md$/); intab = 0; scol = 0; pcol = 0 }
      { lc = tolower($0) }
      $0 !~ /^[ \t]*\|/ && lc ~ /(결정|decision)[ \t]*:/ { i = match(lc, /(결정|decision)[ \t]*:/); print norm(substr($0, i + RLENGTH)) }
      lc ~ /^#+ / { inled = (FILENAME ~ /input-ledger\.md$/) || (lc ~ /입력 원장|input ledger/); intab = 0; next }
      $0 !~ /^[ \t]*\|/ { intab = 0; next }
      $0 ~ /^[ \t|:-]+$/ { next }
      {
        n = split($0, c, "|")
        if (!intab) {
          intab = 1
          if (inled) { scol = 0; pcol = 0; for (i = 2; i < n; i++) { h = tolower(strip(c[i]))
                       if (h ~ /^(처리|handling|disposition|resolution|treatment)/) pcol = i
                       if (!scol && h ~ /^(출처|source)/) scol = i } }
          next
        }
        if (inled) {
          si = (scol > 0) ? scol : 3; pi = (pcol > 0) ? pcol : n - 1
          if (tolower(strip(c[si])) ~ /(대화|사용자|user|conversation)/) { for (i = 2; i < n; i++) if (i != pi) print norm(strip(c[i])) }
        }
      }' 2>/dev/null)
  fi
  return 0
}
# Does an `excluded:` row of the Screen map close — only when the basis is one of the same four shapes as an asset exclusion (reason text alone is unfinished · run11 re-audit).
# An exclusion that names another row's id is turned into "same screen" by rows (the representative's comparison)
excl_ok() {
  valid_basis "$(printf '%s' "$1" | sed -E 's/^[[:space:]]*(제외|[Ee]xcluded|[Nn]\/[Aa])[[:space:]]*:?[[:space:]]*//')"
}
basis_quote() {   # $1 `decision YYYY-MM-DD <quote>` -> the characters inside (the first pair of quotation marks)
  printf '%s' "$1" | sed -E 's/^[^[:space:]]+[[:space:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]+//' | awk '
    { s = $0; np = split("「|」|\"|\"|\x27|\x27|“|”|‘|’", P, "|")
      for (i = 1; i < np; i += 2) { p = index(s, P[i]); if (p == 0) continue; r = substr(s, p + length(P[i])); e = index(r, P[i + 1]); if (e > 1) { printf "%s", substr(r, 1, e - 1); exit } } }'
  return 0
}
# The `- Excluded:` lines (normalized, prefix removed) of the "## Scope" section of tasks.md — the text of a basis `Scope: <text>` must be inside these
scope_hay() {
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || return 0
  awk '
    function norm(s) { s = tolower(s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    /^## *(수정 범위|[Ss]cope)/ { on = 1; next }
    /^## / { on = 0 }
    on && /^[ \t]*[-*][ \t]*(제외|[Ee]xcluded)[ \t]*:/ { l = $0; sub(/^[^:]*:/, "", l); print norm(l) }' "$TASKS"
  return 0
}
valid_basis() {   # $1 the basis cell -> 0 = a valid shape. Otherwise BASIS_WHY
  local b id rest left after q qn; BASIS_WHY=""
  b=$(printf '%s' "$1" | tr -d '`' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  case "$b" in
    PRD\ *|PRD$'\t'*)
      id=$(printf '%s' "$b" | awk '{ x = $2; sub(/[.,;:]+$/, "", x); print x }')
      case "$id" in FR-?*|NFR-?*|D-?*|X-?*) ;; *) BASIS_WHY="an id (FR-… · NFR-… · D-… · X-…) must follow PRD"; return 1 ;; esac
      find_prd
      [ -n "$PRD_PATH" ] || { BASIS_WHY="PRD not found, so whether ${id} exists cannot be checked (--prd)"; return 1; }
      prd_has_row_id "$id" || { BASIS_WHY="${id} is not the first cell (ID) of a PRD table row — a word in the body is not a basis"; return 1; }
      return 0 ;;
    결정\ *|[Dd]ecision\ *)
      grep -qE "^(결정|[Dd]ecision)[[:space:]]+${DATE_RE}[[:space:]]+${QUOTE_RE}" <<< "$b" || {
        BASIS_WHY="not of the shape decision YYYY-MM-DD \"<quote of user speech>\" (the date or the quotation-marked quote is missing)"; return 1; }
      find_prd
      [ -n "$PRD_PATH" ] || { BASIS_WHY="PRD not found, so whether the quote is user speech cannot be checked (--prd)"; return 1; }
      q=$(basis_quote "$b"); qn=$(norm_s "$q"); prd_hay
      if [ -z "$qn" ] || ! printf '%s\n' "$PRD_HAY" | grep -qF -- "$qn"; then
        BASIS_WHY="decision quote not found — \"${q}\" is neither in a user-speech row of the PRD ledger (source: conversation · user) nor in a §6 \`Decision:\` line. Words the user did not say are not a basis"; return 1
      fi
      return 0 ;;
    범위:*|[Ss]cope:*)
      q=$(norm_s "${b#*:}")
      [ -n "$q" ] || { BASIS_WHY="the text after Scope: is empty"; return 1; }
      if ! scope_hay | grep -qF -- "$q"; then
        BASIS_WHY="scope text \"${q}\" is not inside a \`- Excluded:\` line of the \"## Scope\" section of tasks.md — only what is written as left out of scope is a basis"; return 1
      fi
      return 0 ;;
    불일치:*|[Mm]ismatch:*)
      rest=${b#*:}; left=${rest%%↔*}; after=${rest#*→}
      case "$rest" in *↔*→*) ;; *) BASIS_WHY="not of the shape mismatch: <A> ↔ <B> → <chosen>"; return 1 ;; esac
      [ -n "$(printf '%s' "$left" | tr -d '[:space:]')" ] && [ -n "$(printf '%s' "$after" | tr -d '[:space:]')" ] && return 0
      BASIS_WHY="the mismatch record has an empty side or an empty choice"; return 1 ;;
  esac
  BASIS_WHY="none of the four shapes (PRD <id> · decision YYYY-MM-DD <quote> · Scope: <text> · mismatch: A ↔ B → chosen)"; return 1
}
check_exclusions() {
  local rows pic scr basis nvalid=0 p sid
  EXCL_FILES=""; EXCL_BAD=0
  rows=$(excl_rows); [ -n "$rows" ] || return 0
  sec "Asset exclusions — is there a basis"
  while IFS=$'\t' read -r pic scr basis; do
    [ -n "$pic" ] && [ "$pic" != "@table" ] || continue
    [ "$pic" = "@bad" ] && { EXCL_BAD=1; bad "a row of the \"Asset exclusions\" table does not have three cells (picture · screen id · basis) — the basis could not be read" "$scr"; continue; }
    if valid_basis "$basis"; then
      nvalid=$((nvalid+1)); p=$(printf '%s' "$pic" | tr -d '`' | sed -e 's#^\./##' -e 's/[[:space:]]*$//')
      for sid in $(printf '%s' "$scr" | tr -d '`' | tr ',;' '  '); do EXCL_FILES="$EXCL_FILES"$'\n'"${sid}"$'\t'"${p}"; done   # the screen id cell x the whole bundle path (C2 c)
    else EXCL_BAD=1; bad "asset exclusion \"${pic}\" — the basis is not valid: ${BASIS_WHY}" "the basis is one of \`PRD <id>\` (the ID of a PRD table row) · \`decision YYYY-MM-DD \"<quote>\"\` (the quote exists in a user-speech row of the PRD ledger · a §6 \`Decision:\` line) · \`Scope: <text>\` (a \`- Excluded:\` line of the tasks.md scope) · \`mismatch: <A> ↔ <B> → <chosen>\`. Without a basis the picture is still an unused asset"; fi
  done <<< "$rows"
  [ "$EXCL_BAD" -eq 0 ] && [ "$nvalid" -gt 0 ] && skip "asset exclusions table, ${nvalid} rows — the shape of the basis is valid"
  return 0
}
# ── fields — for every field (F-) of PRD §3.4 there is a component, and the screens that use it import that component ──────────────
# If the same field is redrawn per screen, one screen blocks input and another does not. Making the screens import one component closes that road.
prd_fields() {   # the F- ids of the PRD §3.4 field dictionary (header line `ID | Data | Input …`)
  prd_cat | awk '
    function cell(s) { gsub(/[`*]/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    !/^[ \t]*\|/ { intab = 0; next }
    $0 ~ /^[ \t|:-]+$/ { next }
    {
      n = split($0, c, "|")
      if (!intab) { intab = 1; ok = (tolower(cell(c[2])) == "id" && tolower(cell(c[3])) ~ /^(데이터|data)/ && tolower(cell(c[4])) ~ /^(입력 형태|input)/); next }
      if (!ok) next
      id = cell(c[2]); sub(/[ \t].*$/, "", id)
      if (id ~ /^F-[A-Za-z0-9-]+$/ && !(id in seen)) { seen[id] = 1; print id }
    }'
  return 0
}
# The `.nav` rows of PRD §3.1 -> the names of the shared components needed (back · close). Stacked screen · step flow -> back, modal · sheet -> close. A top-level tab needs none
prd_nav_needs() {
  prd_cat | awk '
    function cell(s) { gsub(/[`*]/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    !/^[ \t]*\|/ { intab = 0; next }
    $0 ~ /^[ \t|:-]+$/ { next }
    { n = split($0, c, "|")
      if (!intab) { intab = 1; ok = (tolower(cell(c[2])) == "id" && tolower(cell(c[5])) ~ /(정체|kind|nature|^type)/); next }
      if (!ok || tolower(cell(c[2])) !~ /\.nav/) next
      st = tolower(cell(c[6]))
      if (st ~ /(쌓인|stack|단계|step|flow|하위|sub)/) b = 1
      if (st ~ /(모달|modal|시트|sheet|dialog|대화상자)/) x = 1 }
    END { if (b) print "back"; if (x) print "close" }'
  return 0
}
# Did a screen build its own back button instead of the shared back component — the same file has both a "back-action call" and a "back-looking marker" and does not import the component.
# A file that only has a call sending to the previous screen after saving is not caught (it has no back-looking marker).
reimpl_back_files() {   # $1 the absolute path of the component $2 the component stem -> the files (relative to ROOT) that look reimplemented, one per line
  local dirs d f; dirs=$(src_dirs); [ -n "$dirs" ] || return 0
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    find "$d" -type f \( -name '*.tsx' -o -name '*.jsx' -o -name '*.vue' -o -name '*.svelte' -o -name '*.swift' -o -name '*.kt' -o -name '*.dart' \) \
      -not -path '*/node_modules/*' -not -path '*/dist/*' -not -path '*/build/*' -not -name '*.test.*' -not -name '*.spec.*' -not -path '*/__tests__/*' 2>/dev/null
  done <<< "$dirs" | while IFS= read -r f; do
    [ "$f" = "$1" ] && continue
    grep -qE 'history\.back\(|navigate\(-1\)|router\.back\(|navigation\.goBack\(|navigation\.pop\(|popBackStack\(|Navigator\.pop\(|dismiss\(\)' "$f" 2>/dev/null || continue
    grep -qiE 'aria-label=["'"'"'{][^>]{0,20}(back|뒤로|kembali|이전)|ChevronLeft|ArrowLeft|chevron-left|arrow-left|chevron\.left|ArrowBack|>[[:space:]]*(‹|←|<)[[:space:]]*<|"(Back|뒤로)"' "$f" 2>/dev/null || continue
    imports_stem "$f" "$2" && continue
    printf '%s\n' "${f#"$ROOT"/}"
  done
  return 0
}
# The tasks.md "## Field components" table -> "field<TAB>component<TAB>screen sources (comma-separated)". Header line `Field | Component | Screen sources`
field_rows() {
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || return 0
  awk '
    function cell(s) { gsub(/`/, "", s); gsub(/^[ \t*]+|[ \t*]+$/, "", s); return s }
    /^## *(필드 부품|Field components|공통 부품|Shared components)/ { on = 1; hdr = 0; print "@table\t-\t-"; next }
    /^## / { on = 0 }
    on && /^[ \t]*\|/ {
      if ($0 ~ /^[ \t|:-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); if (n < 5) { print "@bad\t" $0 "\t-"; next }
      f = cell(c[2]); if (f == "" || f ~ /^\{/ || f ~ /^(없음|none|None|-)$/) next
      printf "%s\t%s\t%s\n", f, cell(c[3]), cell(c[4])
    }' "$TASKS"
  return 0
}
resolve_src() {   # $1 a path -> the absolute path of an existing file (relative to the project root -> relative to the tasks.md location). Empty string if none
  local x="${1#./}"
  case "$x" in /*) [ -f "$x" ] && { printf '%s' "$x"; return 0; } ;; *)
    [ -f "$ROOT/$x" ] && { printf '%s' "$ROOT/$x"; return 0; }
    [ -n "$TASKS" ] && [ -f "$(dirname "$TASKS")/$x" ] && { printf '%s' "$(dirname "$TASKS")/$x"; return 0; } ;; esac
  printf ''; return 0
}
imports_stem() {   # $1 a source file $2 the component stem — does the stem appear as a word (identifier boundary) on a line that has import/from/require
  # Swift · Kotlin have no per-file import inside the same module — if the stem is used as an identifier on a non-comment line it counts as imported
  case "$1" in *.swift|*.kt|*.kts) awk -v st="$2" '
    { l = $0; sub(/\/\/.*$/, "", l); if (l ~ /^[ \t]*\*/) next
      s = l
      while ((p = index(s, st)) > 0) {
        b = (p == 1) ? "" : substr(s, p - 1, 1); a = substr(s, p + length(st), 1)
        if (b !~ /[A-Za-z0-9_]/ && a !~ /[A-Za-z0-9_]/) { f = 1; exit }
        s = substr(s, p + 1)
      }
    } END { exit !f }' "$1"; return ;; esac
  awk -v st="$2" '
    { l = $0
      if (l !~ /(^|[^A-Za-z0-9_])(import|from|require|include|use)([^A-Za-z0-9_]|$)/) next
      s = l
      while ((p = index(s, st)) > 0) {
        b = (p == 1) ? "" : substr(s, p - 1, 1); a = substr(s, p + length(st), 1)
        if (b !~ /[A-Za-z0-9_]/ && a !~ /[A-Za-z0-9_]/) { f = 1; exit }
        s = substr(s, p + 1)
      }
    } END { exit !f }' "$1"
}
# ── catalog scenario -> test name ──────────────────────────────────────────────────
catalog_dir() {   # ORANGEKIT_CATALOG_DIR -> CLAUDE_PLUGIN_ROOT/guides/catalog -> the neighbour of this file (skills/design-conformance/scripts ../../../guides/catalog). Empty string if none
  local d
  if [ -n "${ORANGEKIT_CATALOG_DIR:-}" ]; then [ -d "$ORANGEKIT_CATALOG_DIR" ] && printf '%s' "$ORANGEKIT_CATALOG_DIR"; return 0; fi
  if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ -d "$CLAUDE_PLUGIN_ROOT/guides/catalog" ]; then printf '%s' "$CLAUDE_PLUGIN_ROOT/guides/catalog"; return 0; fi
  d=$(cd "$(dirname "$SELF")/../../../guides/catalog" 2>/dev/null && pwd) || d=""
  printf '%s' "$d"; return 0
}
prd_catalog_ids() {   # the ids of `Catalog: a, b` attached to a PRD table row (the reason of the exception `No catalog:` is left out)
  prd_cat | LC_ALL=C awk '
    /^[ \t]*\|/ { x = tolower($0)
      while (match(x, /(카탈로그[ \t]*없음|no[ \t]+catalog)[ \t]*:[^|]*/)) x = substr(x, 1, RSTART - 1) " " substr(x, RSTART + RLENGTH)
      gsub(/[ \t]*,[ \t]*/, ",", x)   # remove the spaces around commas first — mawk cannot match a `(…)*` repeated group
      while (match(x, /(카탈로그|catalog)[ \t]*:[ \t]*[a-z0-9-]+(,[a-z0-9-]+)*/)) {
        seg = substr(x, RSTART, RLENGTH); x = substr(x, RSTART + RLENGTH)
        sub(/^[^:]*:[ \t]*/, "", seg); gsub(/[ \t]/, "", seg); m = split(seg, a, ",")
        for (i = 1; i <= m; i++) print a[i] } }' | sort -u
  return 0
}
test_files() {   # the test files of the project (under ROOT). Dependencies · build output · .git are left out
  find "$ROOT" \( -name node_modules -o -name dist -o -name build -o -name .git \) -prune -o -type f \
    \( -name '*.test.*' -o -name '*.spec.*' -o -path '*/__tests__/*' -o -path '*/e2e/*' -o -path '*/tests/*' \) -print 2>/dev/null
  return 0
}
excluded_scenarios() {   # an `Excluded: a.1, a.2 — reason` line of tasks.md -> the scenario ids that have a reason
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || return 0
  LC_ALL=C awk '
    { l = tolower($0)
      if (!match(l, /(제외|excluded)[ \t]*:/)) next
      r = substr(l, RSTART + RLENGTH)
      if (!match(r, /[ \t]*(—|–|--|[ \t]-[ \t])/)) next
      seg = substr(r, 1, RSTART - 1); why = substr(r, RSTART + RLENGTH)
      if (why !~ /[^ \t]/) next
      while (match(seg, /[a-z][a-z0-9-]*\.[0-9]+/)) { print substr(seg, RSTART, RLENGTH); seg = substr(seg, RSTART + RLENGTH) } }' "$TASKS"
  return 0
}
check_scenarios() {   # 0 if judged · if not (no catalog · PRD · attached id) it prints nothing. A defect is bad
  SCEN_JUDGED=0
  [ -n "$PRD_PATH" ] || return 0
  local cdir ids id sc all="" n=0 miss="" nmiss=0 nex=0 have ex
  cdir=$(catalog_dir); [ -n "$cdir" ] || return 0
  ids=$(prd_catalog_ids); [ -n "$ids" ] || return 0
  while IFS= read -r id; do
    [ -f "$cdir/$id.md" ] || continue
    sc=$(LC_ALL=C grep -oE "\*\*${id}\.[0-9]+" "$cdir/$id.md" 2>/dev/null | sed 's/^\*\*//' | sort -u)
    [ -n "$sc" ] && all="$all$sc"$'\n'
  done <<< "$ids"
  [ -n "$all" ] || return 0
  SCEN_JUDGED=1
  have=$(test_files | while IFS= read -r f; do LC_ALL=C grep -IohE '[a-z][a-z0-9-]*\.[0-9]+' "$f" 2>/dev/null; done | sort -u)
  ex=$(excluded_scenarios | sort -u)
  while IFS= read -r sc; do
    [ -n "$sc" ] || continue
    n=$((n+1))
    if printf '%s\n' "$have" | grep -qxF -- "$sc"; then continue; fi
    if printf '%s\n' "$ex" | grep -qxF -- "$sc"; then nex=$((nex+1)); continue; fi
    nmiss=$((nmiss+1)); [ "$nmiss" -le 30 ] && miss="$miss $sc"
  done <<< "$(printf '%s' "$all" | sort -u)"
  sec "Catalog scenarios — is the scenario id in a test name"
  if [ "$nmiss" -gt 0 ]; then
    FIELDS_BAD=1; bad "scenario tests missing — ${nmiss}:${miss}$([ "$nmiss" -gt 30 ] && printf ' …')" "for every scenario of a catalog item the PRD attached there must be a test whose name starts with that id (\`phone.3 · violation …\`). A scenario that will not be built goes in tasks.md as \`Excluded: <id>.<n> — <reason>\`"
  else ok "catalog scenarios: ${n} — all are in test names$([ "$nex" -gt 0 ] && printf ' (excluded %s — with a reason)' "$nex")"; fi
  return 0
}
FIELDS_BAD=0
check_fields() {   # $1 = standalone says why if there is no PRD · table
  FIELDS_BAD=0
  find_tasks; find_prd
  local ids; ids=""
  local navneed=""
  [ -n "$PRD_PATH" ] && { ids=$(prd_fields); navneed=$(prd_nav_needs); }
  check_scenarios
  if [ -z "$ids" ] && [ -z "$navneed" ] && ! field_rows | grep -q '^C-'; then
    [ "${1:-}" = standalone ] && [ "$SCEN_JUDGED" -eq 0 ] && skip "PRD §3.4 has no field dictionary (F- rows), and PRD §3.1 has no sub-screen \`.nav\` row either — nothing to judge (an old format · \`none:\`)"
    return 0
  fi
  sec "Shared · field components — does every screen import one component for the same function"
  local rows; rows=$(field_rows)
  local tmp; tmp=$(mktemp -d 2>/dev/null) || die2 "cannot create a temporary directory"
  : > "$tmp/have"; : > "$tmp/comps"; : > "$tmp/used"
  local f comp srcs na=0 nbad=0 ntot=0 cp sp sp_abs stem cdir lbl backcp="" backstem=""
  while IFS=$'\t' read -r f comp srcs; do
    [ -n "$f" ] || continue
    if [ "$f" = "@bad" ]; then FIELDS_BAD=1; bad "a row of the \"Field components\" table does not have three cells (field · component · screen source)" "$comp"; continue; fi
    [ "$f" = "@table" ] && continue
    printf '%s\n' "$f" >> "$tmp/have"
    case "$f" in C-*) lbl="shared component" ;; *) lbl="field" ;; esac
    case "$(printf '%s %s' "$comp" "$srcs" | tr 'A-Z' 'a-z')" in
      "해당 없음"*|"n/a"*|*" 해당 없음"*|*" n/a"*) na=$((na+1)); continue ;;
    esac
    ntot=$((ntot+1))
    cp=$(resolve_src "$comp")
    if [ -z "$comp" ] || [ -z "$cp" ]; then FIELDS_BAD=1; bad "${lbl} ${f} has no component file: ${comp:-(blank)}" "make one component file per field and write its path (if no screen uses it, \`n/a: <reason>\`)"; continue; fi
    printf '%s\n' "$cp" >> "$tmp/comps"
    stem=$(basename "$cp"); stem=${stem%.*}
    if [ "$stem" = index ]; then cdir=$(dirname "$cp"); stem=$(basename "$cdir"); fi
    case "$f" in C-back|C-back-*|C-header|C-header-*) [ -z "$backcp" ] && { backcp="$cp"; backstem="$stem"; } ;; esac
    [ -n "$srcs" ] || { FIELDS_BAD=1; bad "${lbl} ${f} has an empty screen source list" "write the paths of the screen sources that import the component"; continue; }
    for sp in $(printf '%s' "$srcs" | tr ',;' '  '); do
      sp_abs=$(resolve_src "$sp")
      if [ -z "$sp_abs" ]; then FIELDS_BAD=1; bad "${lbl} ${f} has no screen source file: ${sp}"; continue; fi
      if imports_stem "$sp_abs" "$stem"; then printf '%s\n' "$cp" >> "$tmp/used"
      else nbad=$((nbad+1)); FIELDS_BAD=1; bad "${lbl} ${f}: screen ${sp} does not import the component ${stem} — reimplemented per screen" "use the component in that screen with \`import … ${stem}\`. If every screen builds it again, the look · behavior differs from screen to screen"; fi
    done
  done <<< "$rows"
  # An F- of the PRD is not in the table
  local miss=0 id
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    grep -qxF -- "$id" "$tmp/have" || { miss=$((miss+1)); FIELDS_BAD=1; [ "$miss" -le 40 ] && bad "PRD §3.4 ${id} is not in the tasks.md \"## Field components\" table" "one component row per field (if it does not apply, \`n/a: <reason>\`)"; }
  done <<< "$ids"
  [ "$miss" -gt 40 ] && printf "      … and %s more\n" "$((miss - 40))"
  # If PRD §3.1 has a sub-screen · modal there must be a shared back · close component row
  if printf '%s\n' "$navneed" | grep -qx back && ! grep -qE '^C-(back|header)' "$tmp/have"; then
    FIELDS_BAD=1; bad "PRD §3.1 has a sub-screen with a back path (\`.nav\` stacked screen · step flow) but the \"## Shared components\" table has no C-back (or C-header) row" "make the back button · header line one component and have every sub-screen import it — if each screen builds its own, the look · behavior goes its own way"; fi
  if printf '%s\n' "$navneed" | grep -qx close && ! grep -qE '^C-(close|modal|sheet|dialog)' "$tmp/have"; then
    FIELDS_BAD=1; bad "PRD §3.1 has a modal · sheet (\`.nav\`) but the \"## Shared components\" table has no C-close (or C-modal · C-sheet) row" "make closing (✕ · tap outside · drag down · Esc) one component and have every modal · sheet import it"; fi
  if [ -n "$backcp" ]; then
    local rf
    while IFS= read -r rf; do
      [ -n "$rf" ] || continue
      FIELDS_BAD=1; bad "screen ${rf} builds its own back button instead of the shared back component (${backstem}) — reimplemented per screen" "delete the back button of that screen and import \`${backstem}\` (a call that sends to the previous screen after saving can stay)"
    done <<< "$(reimpl_back_files "$backcp" "$backstem")"
  fi
  # Components that were built and not used
  local cu
  while IFS= read -r cu; do
    [ -n "$cu" ] || continue
    grep -qxF -- "$cu" "$tmp/used" || { FIELDS_BAD=1; bad "component ${cu#"$ROOT"/} is imported by no screen source — built and not used" "have a screen import this component, or if it will not be used take it out of the table"; }
  done <<< "$(sort -u "$tmp/comps")"
  local ncs; ncs=$(grep -c '^C-' "$tmp/have" || true)
  rm -rf "$tmp"
  if [ "$FIELDS_BAD" -eq 0 ]; then
    ok "field components: $(printf '%s\n' "$ids" | grep -c .) · shared components: ${ncs:-0} — the component files exist and the screens import them$([ "$na" -gt 0 ] && printf ' (n/a %s)' "$na")"
  elif [ "$na" -gt 0 ]; then skip "n/a ${na} — not judged"; fi
  return 0
}
cmd_fields() {
  need_tasks_only
  check_fields standalone
  return 0
}
need_tasks_only() {
  find_tasks
  [ -n "$TASKS" ] && [ -f "$TASKS" ] || die2 "could not find tasks.md" "pass it with --tasks <path> (default dev/active/*/tasks.md)"
  return 0
}
cmd_assets() {
  need_table; find_bundle; load_manifest
  [ -n "$BUNDLE" ] && [ -d "$BUNDLE/screens" ] || die2 "could not find a design bundle" "pass it with --bundle <directory>"
  local dirs; dirs=$(src_dirs)
  [ -n "$dirs" ] || die2 "could not find an app source directory" "pass it with --src <directory> (it can be given several times)"
  check_live; check_exclusions; check_fields
  sec "Asset use — bundle assets that screens marked implemented point at"
  local tmp; tmp=$(mktemp -d 2>/dev/null) || die2 "cannot create a temporary directory"
  local id name route cls st file nscreens=0 nodoc=0
  : > "$tmp/req"      # screen id<TAB>kind (image|crop|icon|look)<TAB>bundle-relative path<TAB>(for crop) source sheet path
  while IFS=$'\t' read -r id name route cls _ st; do
    [ -n "$id" ] || continue
    case "$cls" in excluded|same|wait|alias) continue ;; esac   # a same screen leaves the assets to its representative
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
        line = $0   # the drawn look of a library picture part — its original is not in this file, so the one picture of that place is the asset (a picture cut out does not stand in for it). A reference look (text and shape part) is built in code, so it is not required
        while (match(line, /drawn look\*\* assets\/instances\/[A-Za-z0-9_.\/-]+\.png/)) { p = substr(line, RSTART, RLENGTH); sub(/^.*\*\* /, "", p); printf "%s\tlook\t%s\t\n", id, p; line = substr(line, RSTART + RLENGTH) }
      }' "$BUNDLE/$file" >> "$tmp/req"
  done <<< "$ROWS"
  # An example picture is not a required asset
  if [ -n "$LIVE_FILES" ]; then LIVE_FILES="$LIVE_FILES" awk -F'\t' 'BEGIN { n = split(ENVIRON["LIVE_FILES"], a, "\n"); for (i = 1; i <= n; i++) x[a[i]] = 1 } { b = $3; sub(/.*\//, "", b); if (!(b in x)) print }' "$tmp/req" > "$tmp/req2" && mv "$tmp/req2" "$tmp/req"; fi
  [ "$nodoc" -gt 0 ] && skip "${nodoc} rows with no screen document found — their assets were not judged" "the table's id must equal the Figma id of the bundle manifest · screen document"
  if [ ! -s "$tmp/req" ]; then
    skip "no asset reference to judge (${nscreens} screens in the implemented state)"; rm -rf "$tmp"; log_assets "$((LIVE_BAD + EXCL_BAD + FIELDS_BAD))"; return 0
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
  # An exclusion is checked only for the screen in the "Screen id" cell, against the **whole** bundle path — if even one screen that requires the picture has no exclusion row, it is not an exclusion (it is not checked by basename)
  excl_covers() {   # $1 kind $2 bundle path
    local sc n=0
    while IFS= read -r sc; do
      [ -n "$sc" ] || continue; n=1
      awk -F'\t' -v s="$sc" -v p="$2" '$1 == s { c = $2; if (c == p || (length(c) > length(p) + 1 && substr(c, length(c) - length(p)) == "/" p)) f = 1 } END { exit !f }' <<< "$EXCL_FILES" || return 1
    done <<< "$(awk -F'\t' -v k="$1" -v p="$2" '$2 == k && $3 == p { print $1 }' "$tmp/req" | sort -u)"
    [ "$n" -eq 1 ]
  }
  local excl_n=0 kind path sheet base missing=0 sheeted=0 total=0 unsure=0 sid ccrop csheet capp f hit
  : > "$tmp/miss"; : > "$tmp/sheet"
  while IFS=$'\t' read -r kind path sheet; do
    [ -n "$path" ] || continue
    total=$((total+1)); base=${path##*/}
    if ! grep -qxF -- "$base" "$tmp/found"; then
      if [ -n "$EXCL_FILES" ] && excl_covers "$kind" "$path"; then excl_n=$((excl_n+1)); continue; fi   # an exclusion with a basis — for every screen that requires that picture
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
  if [ "$missing" -eq 0 ]; then
    if [ "$excl_n" -gt 0 ]; then ok "${total} assets the screen documents point at: $((total - excl_n)) are referenced from the source (${nscreens} screens) · excluded ${excl_n} — with a basis"
    else ok "all ${total} assets the screen documents point at are referenced from the source (${nscreens} screens)"; fi
  else
    bad "${missing}/${total} assets are nowhere in the source — the screen was drawn without the design's pictures" "copy them from the bundle into the app (.claude/rules/ui-design.md §0 \"where the assets live\") and use them in that place of the screen document"
    sort -u "$tmp/miss" | head -40 | awk -F'\t' '{ printf "      [%s] %s\n", $1, $2 }'
    [ "$missing" -gt 40 ] && printf "      … and %s more\n" "$((missing - 40))"
    [ "$excl_n" -gt 0 ] && printf "      (excluded %s — with a basis)\n" "$excl_n"
  fi
  if [ "$sheeted" -gt 0 ]; then
    bad "${sheeted} assets where the original sheet went in whole in place of a crop" "use the image-crop file of the screen document (assets/images/crops/…) — the sheet is for reference only"
    sort -u "$tmp/sheet" | head -20 | awk -F'\t' '{ printf "      crop %s  <-  the app has sheet %s\n", $1, $2 }'
  fi
  [ "$unsure" -gt 0 ] && skip "${unsure} where crop and sheet share a name but the app's file differs in content from both — undecidable (it may have been converted or optimized)" "check it by eye in the side-by-side image"
  rm -rf "$tmp"
  # Asset-check evidence — the end-of-turn gate looks at it. 1 if there are defects (missing · sheeted)
  if [ "$missing" -gt 0 ] || [ "$sheeted" -gt 0 ] || [ "$LIVE_BAD" -gt 0 ] || [ "$EXCL_BAD" -gt 0 ] || [ "$FIELDS_BAD" -gt 0 ]; then log_assets 1; else log_assets 0; fi
  return 0
}

# Does the verification an unverified row did instead exist in the repository — true if a token of the status cell is a **test file · test directory · typecheck config** (tsconfig*).
# Accepting any file (package.json · README) would close a screen as unverified that was never verified another way
unv_has_path() {
  local tok td
  while IFS= read -r tok || [ -n "$tok" ]; do
    tok=${tok#./}; tok=${tok%%#*}; tok=$(printf '%s' "$tok" | sed -E 's/:[0-9]+(-[0-9]+)?$//')
    case "$tok" in ''|/*|~*|*://*|..*) continue ;; esac
    case "$tok" in *.test.*|*.spec.*|*_test.*|test_*|*/test_*|*[Tt]ests/*|*[Tt]est/*|*__tests__*|*e2e/*|*tsconfig*.json) ;; *) continue ;; esac
    [ -e "$ROOT/$tok" ] && return 0
    td=$(dirname "$TASKS"); [ -e "$td/$tok" ] && return 0
  done < <(printf '%s' "$1" | sed -E 's/^(미검증|[Uu]nverified)//' | tr -s '`,;()[:space:]' '\n' )
  return 1
}

# ── settled ──────────────────────────────────────────────────────────
cmd_settled() {
  find_tasks
  local rr; rr=$(resolved_rows)
  # Rows not closed even with evidence: a comparison taken at another path · a row the table itself wrote as "unverified" whose reason is not a simulator · real device (the same judgment as status —
  # run11 re-audit: 26 decorative screens taken with a temporary picture were unfinished in status, yet the gate's settled closed them with clean evidence)
  { printf '%s\n' "$rr" | awk -F'\t' '$5 == "elsewhere" || ($4 == "open" && $6 ~ /^(미검증|[Uu]nverified)/) { print $1 }'; printf '@@\n'; ev_scan; } \
    | awk -F'\t' '!p && $0 == "@@" { p = 1; next } !p { away[$1] = 1; next } $2 == "clean" && !($1 in away) { print $1; if ($3 != "") print $3 }'
  local id cls st
  while IFS=$'\t' read -r id _ _ cls _ st; do
    case "$cls" in
      same) printf '%s\n' "$id" ;;
      excluded) excl_ok "$st" && printf '%s\n' "$id" ;;
      unverified) unv_has_path "$st" && printf '%s\n' "$id" ;;
    esac
  done <<< "$rr"
  return 0
}

# ── status ───────────────────────────────────────────────────────────
cmd_status() {
  need_table
  local id name route cls st total=0 ev=0 noev=0 open=0 excl=0 norec=0 cmpdef=0 closed=0 es same=0 nofile=0 away=0 away_list=""
  local noev_list="" open_list="" def_list="" unv=0 unvx=0 unvbad=0 unv_list="" unvbad_list=""; local exbad=0
  while IFS=$'\t' read -r id name route cls es st; do
    [ -n "$id" ] || continue
    total=$((total+1))
    [ "$es" = nofile ] && nofile=$((nofile+1))
    case "$cls" in
      excluded)
        if excl_ok "$st"; then excl=$((excl+1))
        else exbad=$((exbad+1)); open=$((open+1)); [ "$open" -le 12 ] && open_list="$open_list      $id $name  [$st ⟶ exclusion with no basis: $BASIS_WHY]"$'\n'; fi ;;
      same) same=$((same+1)) ;;
      unverified)
        unv=$((unv+1)); unv_list="$unv_list      $id $name  [$st]"$'\n'
        unv_has_path "$st" || { unvbad=$((unvbad+1)); unvbad_list="$unvbad_list      $id $name  [$st]"$'\n'; } ;;
      closed)
        closed=$((closed+1))
        if [ "$es" = clean ]; then
          ev=$((ev+1))
          <<<"$st" grep -qE '(대조|compared|verified)[^|]*[0-9]{4}-[0-9]{2}-[0-9]{2}' || norec=$((norec+1))
        elif [ "$es" = defect ]; then cmpdef=$((cmpdef+1)); [ "$cmpdef" -le 12 ] && def_list="$def_list      $id $name"$'\n'
        elif [ "$es" = elsewhere ]; then away=$((away+1)); [ "$away" -le 12 ] && away_list="$away_list      $id $name  ${st##*⟶ }"$'\n'
        else noev=$((noev+1)); [ "$noev" -le 12 ] && noev_list="$noev_list      $id $name"$'\n'; fi ;;
      *) case "$st" in 미검증*|[Uu]nverified*) unvx=$((unvx+1)) ;; esac
         open=$((open+1)); [ "$open" -le 12 ] && open_list="$open_list      $id $name  [$st]"$'\n' ;;   # open · wait · alias (the same-screen mark does not close — the reason is appended to the status)
    esac
  done <<< "$ROWS"
  sec "Screen comparison status — $(printf '%s' "$TASKS" | sed "s#^$ROOT/##")"
  printf "  rows %s · with comparison evidence %s · comparison defects left %s · closed as done with no evidence %s · unfinished %s · unverified %s · excluded %s · same screen %s\n" "$total" "$ev" "$cmpdef" "$noev" "$open" "$unv" "$excl" "$same"
  [ "$same" -gt 0 ] && ok "${same} same screens — closed through the representative's comparison (the representative's latest evidence · the same route)"
  [ "$nofile" -gt 0 ] && warn "${nofile} evidence lines with no evidence file — the composite PNG · screenshot the latest line points at is missing, so it is not counted" "compare that screen again with the same command"
  if [ "$away" -gt 0 ]; then
    bad "${away} comparisons taken somewhere other than the route — even if the picture matches, that screen is not at the table's route" "compare again at the table's route — if another path really is right, correct the route cell to the real path (and the plan's other tables with it)"
    printf '%s' "$away_list"; [ "$away" -gt 12 ] && printf "      … and %s more\n" "$((away - 12))"
  fi
  if [ "$noev" -gt 0 ]; then
    bad "${noev} screens closed as \"done\" with no comparison evidence — drawn != the same as the design" "compare with conformance.sh compare and close only after looking at the composite PNG (with no evidence line it counts as not compared)"
    printf '%s' "$noev_list"; [ "$noev" -gt 12 ] && printf "      … and %s more\n" "$((noev - 12))"
  fi
  if [ "$cmpdef" -gt 0 ]; then
    bad "${cmpdef} screens left with defects after comparison — fix and compare again with the same command" "the ui-probe exit code of the latest evidence line is not 0 (a defect report). Fix, run compare again, and the new line must become the latest for it to close"
    printf '%s' "$def_list"; [ "$cmpdef" -gt 12 ] && printf "      … and %s more\n" "$((cmpdef - 12))"
  fi
  if [ "$unv" -gt 0 ]; then
    warn "unverified screens ${unv} — compare once a simulator · real device is available (does not block closing)"
    printf '%s' "$unv_list"
  fi
  if [ "$unvbad" -gt 0 ]; then
    bad "unverified rows with no verification path written instead — ${unvbad}" "write the status as \`unverified: <reason> — <test · typecheck path>\`. The path must exist in the repository — a screen whose verification was not done instead is not unverified but unfinished"
    printf '%s' "$unvbad_list"
  fi
  if [ "$noev" -eq 0 ] && [ "$cmpdef" -eq 0 ]; then ok "all ${ev} screens closed as done have defect-free latest comparison evidence"; fi
  [ "$norec" -gt 0 ] && warn "${norec} rows have evidence but no comparison date in the table" "write the status as \`done · compared YYYY-MM-DD\` — the end-of-turn gate looks at the table's record too"
  [ "$exbad" -gt 0 ] && warn "rows written as excluded but with no basis ${exbad} — counted as unfinished" "a screen that is not built is a decision: \`excluded: <basis>\` — the basis is one of \`PRD <id>\` · \`decision YYYY-MM-DD \"<user's words>\"\` · \`scope: <text>\` · \`mismatch: A ↔ B → the chosen one\`. If it is a draft · variant of another screen, write that screen's id (it closes through that screen's comparison)"
  [ "$unvx" -gt 0 ] && warn "rows written as unverified whose reason is not a simulator · real device: ${unvx} — counted as unfinished" "what the design draws is in the design bundle — build the screen with that picture and compare it. What is truly missing from the input is an asset to receive in the PRD ledger, and that screen is reported as left until the asset arrives"
  if [ "$open" -gt 0 ]; then
    if [ "$CLOSING" -eq 1 ]; then bad "${open} unfinished screens — the work cannot be closed" "implement and compare them, or write the decision not to build them as \`excluded: <basis>\` (PRD <id> · decision YYYY-MM-DD \"<user's words>\" · scope: <text> · mismatch: A ↔ B → the chosen one)"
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
    case "$(cut -d'|' -f5 <<< "$line")" in "$t/p/.claude/.orangekit/conformance-shots/"*.png) [ -s "$(cut -d'|' -f5 <<< "$line")" ] && ok "compare --shot: the evidence line points at a copy kept in the state directory (the evidence stays even if the temporary folder disappears)" || bad "the kept copy is empty" "$line" ;;
      *) bad "compare --shot: the evidence line still points at the temporary path it was handed" "$line" ;; esac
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
  CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-args.sh" bash "$SELF" compare --screen 1:30 --url http://x/ --bundle "$B" --state s.json --setup go.mjs --devices fake --allow-status 401,429 >/dev/null 2>&1
  if grep -q -- '--state s.json --setup go.mjs --devices fake' "$t/args"; then ok "compare --url: passes --state · --setup · --devices to ui-probe"; else bad "the state · setup · device options were not passed on" "$(cat "$t/args")"; fi
  if grep -q -- '--allow-status 401,429' "$t/args"; then ok "compare --url: passes --allow-status to ui-probe"; else bad "--allow-status was not passed on" "$(cat "$t/args")"; fi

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
  # 7-look. The drawn look of a library picture part is a required asset too — an app that uses another (cut-out) picture is a defect, one that uses it passes
  local BL="$t/blook"; cp -R "$B" "$BL"; mkdir -p "$BL/assets/instances"; printf 'png' > "$BL/assets/instances/1-24.png"
  printf -- '- @86,405 **[HaniAvatar](../../components/haniavatar.md)** Property 1=Sit hani · **drawn look** assets/instances/1-24.png (library picture part — this place'"'"'s look as one picture, use it as is) `1:24`\n' >> "$BL/screens/final/home.md"
  printf -- '- @0,775 **[Nav bar](../../components/nav-bar.md)** · **reference look** assets/instances/1-25.png (library part — made of text and shapes, so build it in code and compare with this picture) `1:25`\n' >> "$BL/screens/final/home.md"
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg"; import "./img/hani-cut.png";\n' > "$t/p/src/Home.tsx"
  run assets --bundle "$BL"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '\[look\] assets/instances/1-24.png'; then ok "assets: an app that uses another picture instead of the drawn look has that look as an unused asset (exit 1 · reason matches)"
  else bad "assets did not catch an unused drawn look (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg"; import "./img/1-24.png";\n' > "$t/p/src/Home.tsx"
  run assets --bundle "$BL"
  if [ "$rc" -eq 0 ]; then ok "assets: using the drawn look passes (exit 0) — the picture of a reference look (a text and shape part built in code) is not required"; else bad "an app using the drawn look did not pass (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"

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
  # With two or more example pictures the file-name list holds a newline — BSD awk's -v could not take that value, and the filtering silently dropped out
  printf 'import "./img/logo.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  live '| 1:20 capture | `assets/images/viewfinder.png` | `getUserMedia` | `e2e/camera.spec.ts` |
| 1:20 map | `assets/images/hero.png` | `getUserMedia` | `e2e/camera.spec.ts` |'
  if [ "$rc" -eq 0 ]; then ok "live functions: with two or more example pictures, both leave the required assets"; else bad "live functions: two example pictures did not leave the required assets (exit $rc)" "$(printf '%s' "$out" | head -8)"; fi
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  # Listing hero.png as an example picture turns it from "an asset missing from the source" into "a picture that must not be used"
  live '| 1:20 map | `hero.png` | `getUserMedia` | `e2e/camera.spec.ts` |'; want 'an example picture is used in the product: hero.png' "an example picture leaves the required assets and its use becomes a defect"
  live '| 1:20 capture | - | `getUserMedia`'; want 'does not have four cells' "a row it could not read is not silently dropped"
  live '| {id} | `{file}` | `{API}` | `{path}` |'; want 'has no rows' "a table with only a placeholder is not a judgment"
  if command -v jq >/dev/null 2>&1; then
    local B0="$B"; cp -R "$B" "$t/blive"; B="$t/blive"; jq '.live = [{"ref":"x","file":"assets/images/viewfinder.png","what":"camera"}]' "$B0/manifest.json" > "$B/manifest.json"
    live '| none | - | - | - |'; want 'not in the table: viewfinder.png' "what the bundle called a live area cannot slip past as \"none\""; B="$B0"
  fi
  # 7c. Form 2 "Live functions" (the D- rows of the PRD set what it calls) · "Asset exclusions" · identifier check — fixing only the table does not pass
  local PRDD="$t/p/dev/docs/prd" SCR RH2 AH
  SCR=$(printf '%s\n' "$keep" | awk '/^## Live functions/ { exit } { print }')
  RH2='| PRD row (D-nn · task) | Example picture | Proof |'; AH='| Picture (bundle path) | Screen id | Basis |'
  # tk <rows of the Live functions table (3 cells)> [<rows of the Asset exclusions table>] [en for the other headings] [Scope section body]
  tk() {
    if [ "${3:-}" = en ]; then
      { printf '%s\n' "$SCR"; printf '\n## Live functions\n| PRD row | Example picture | Proof |\n| --- | --- | --- |\n%s\n' "$1"; [ -n "${2:-}" ] && printf '\n## Asset exclusions\n| Picture | Screen | Basis |\n| --- | --- | --- |\n%s\n' "$2"; } > "$T"
    else
      { printf '%s\n' "$SCR"; printf '\n## Live functions\n%s\n| --- | --- | --- |\n%s\n' "$RH2" "$1"; [ -n "${2:-}" ] && printf '\n## Asset exclusions\n%s\n| --- | --- | --- |\n%s\n' "$AH" "$2"; } > "$T"
    fi
    [ -n "${4:-}" ] && printf '\n## Scope — required\n%s\n' "$4" >> "$T"
    run assets --bundle "$B"
  }
  wantn() { if [ "$rc" -eq 1 ] && <<<"$out" grep -q -- "$1"; then ok "form 2: $2"; else bad "form 2: $2 — missed (exit $rc)" "$(printf '%s' "$out" | head -10)"; fi; }
  passn() { if [ "$rc" -eq 0 ] && { [ -z "${1:-}" ] || <<<"$out" grep -q -- "$1"; }; then ok "form 2: $2"; else bad "form 2: $2 — blocked (exit $rc)" "$(printf '%s' "$out" | head -10)"; fi; }
  printf 'navigator.mediaDevices.getUserMedia({ video: true });\n' > "$t/p/src/cam.ts"; printf '<video ref={v} />; const viewfinderSize = 1;\n' > "$t/p/src/Capture.tsx"
  printf 'await page.getByRole("button").click();\n' > "$t/p/e2e/camera.spec.ts"
  local N1='| D-01 capture | `assets/images/viewfinder.png` | `e2e/camera.spec.ts` |'
  # (g) With no PRD it is a defect — the table promises nothing by itself
  rm -rf "$PRDD"; tk "$N1"; wantn 'PRD not found' "a table in the new form with no PRD is a defect"
  mkdir -p "$PRDD"
  cat > "$PRDD/prd.md" <<'EOS2'
# PRD
Decision: the hero is not used · drop the hero
- FR-100 The hero banner is only a word in the body, not a table row
| ID | Requirement | Priority | Acceptance |
| --- | --- | --- | --- |
| FR-100 | The hero banner is replaced by an image the operator uploads | Must | The admin uploads it |
## Decision log
| ID | Decision | Date | Calls | Note |
| --- | --- | --- | --- | --- |
| D-01 | Share method | 2026-12-01 | `navigator.share` | this table is not §3.2 |
## 3.2 Device · platform features
| ID | Task | Screen | Calls | If refused · unsupported | How to verify without a device |
| --- | --- | --- | --- | --- | --- |
| D-01 | Capture | 1:20 | `getUserMedia({ audio: true })` · `<video>` | notice | fake camera |
EOS2
  # (a) With the table · PRD · code · proof matching it passes. The source has only `getUserMedia({ video: true })` and `<video ref`, so it matches on identifiers alone (f)
  tk "$N1"; passn 'live functions: 1 rows' "it passes when the PRD row · code · proof match (only identifiers are checked: \`getUserMedia({ audio: true })\` → getUserMedia · \`<video>\` → <video)"
  # The existing checks stay: proof file · example picture
  tk '| D-01 capture | - | `e2e/none.spec.ts` |'; wantn 'the proof test file is missing' "a missing proof file is a defect (the path is checked exactly)"
  printf '<Img name="viewfinder" />;\n' > "$t/p/src/Capture.tsx"; tk "$N1"; wantn 'an example picture is used in the product: viewfinder.png' "an example picture used in the product is a defect"
  printf '<video ref={v} />; const viewfinderSize = 1;\n' > "$t/p/src/Capture.tsx"
  # If the source does not call the API the PRD set, it is a defect whatever the table says
  sed 's/getUserMedia({ audio: true })/navigator.share/' "$PRDD/prd.md" > "$PRDD/prd2.md"; mv "$PRDD/prd2.md" "$PRDD/prd.md"
  tk "$N1"; wantn 'no product code calls `navigator.share`' "what it calls is set by the PRD row — a defect if the source does not call it"
  sed 's/navigator.share/getUserMedia({ audio: true })/' "$PRDD/prd.md" > "$PRDD/prd2.md"; mv "$PRDD/prd2.md" "$PRDD/prd.md"
  # (b) Removing or rewriting it in the table alone is a defect if the PRD still has that row
  tk '| none | - | - |'; wantn 'PRD §3.2 D-01 is not in the "Live functions" table' "a defect if the PRD has D-01 and the table is changed to \"none\""
  tk '| capture (replaced by a file picker) | - | `e2e/camera.spec.ts` |'; wantn 'the ID in the table is not in PRD §3.2' "a rewritten row has an ID that is not in the PRD — a defect"; wantn 'PRD §3.2 D-01 is not in the "Live functions" table' "D-01 missing from the table because of the rewritten row is counted too"
  tk "$N1"$'\n''| D-02 map | - | `e2e/camera.spec.ts` |'; wantn 'the ID in the table is not in PRD §3.2' "putting a D-02 the PRD does not have in the table is a defect"
  # (c) If the PRD row is an exclusion by a dated decision it passes even if not in the table — an exclusion with no quote is not an exclusion
  printf '| D-02 | Map | 1:30 | excluded: decision "map is dropped this time" 2026-12-01 | - | - |\n' >> "$PRDD/prd.md"
  tk "$N1"; passn 'live functions: 1 rows' "if the PRD row is \`excluded: decision … YYYY-MM-DD\` it passes even if not in the table"
  sed -i.bak 's/ 2026-12-01 | - | - |/ | - | - |/' "$PRDD/prd.md"; rm -f "$PRDD/prd.md.bak"
  tk "$N1"; wantn 'PRD §3.2 D-02 is not in the "Live functions" table' "an exclusion with no date is not an exclusion"
  # (e) The old 4-cell table stays as it was even with a PRD — the PRD is not read
  { printf '%s\n' "$SCR"; printf '\n## Live functions\n| Place | Example picture | What it really calls | Proof |\n| --- | --- | --- | --- |\n| 1:20 capture | - | `getUserMedia` | `e2e/camera.spec.ts` |\n'; } > "$T"; run assets --bundle "$B"
  passn 'live functions: 1 rows' "the old 4-cell table passes as it was, regardless of the D- rows of the PRD"
  { printf '%s\n' "$SCR"; printf '\n## Live functions\n| Place | Example picture | What it really calls | Proof |\n| --- | --- | --- | --- |\n| 1:20 capture | - | `navigator.share` | `e2e/camera.spec.ts` |\n'; } > "$T"; run assets --bundle "$B"
  wantn 'no product code calls `navigator.share`' "a defect of the old 4-cell table is caught for the same reason as before"
  # (f) The old 4-cell table is not an identifier check but literal as before (C3) — the source has only `getUserMedia({ video: true })` and `<video ref`
  { printf '%s\n' "$SCR"; printf '\n## Live functions\n| Place | Example picture | What it really calls | Proof |\n| --- | --- | --- | --- |\n| 1:20 capture | - | `getUserMedia({ audio: true })` `<video>` | `e2e/camera.spec.ts` |\n'; } > "$T"; run assets --bundle "$B"
  wantn 'no product code calls `getUserMedia({ audio: true })`' "the old table does no identifier check — it looks for it literally even if the parentheses differ (as before)"; wantn 'no product code calls `<video>`' "the old table does not shorten \`<video>\` to \`<video\` to look for it"
  { printf '%s\n' "$SCR"; printf '\n## Live functions\n| Place | Example picture | What it really calls | Proof |\n| --- | --- | --- | --- |\n| 1:20 capture | - | `getUserMedia` | `e2e/camera.spec.ts` |\n'; } > "$T"; run assets --bundle "$B"
  passn 'live functions: 1 rows' "an API that appears literally in the old table passes"
  # (a-en) the other headings · the capitalized exclusion token
  sed -i.bak 's/^| D-02 | Map | 1:30 | .*$/| D-02 | Map | 1:30 | Excluded: decision "no map this time" 2026-12-01 | - | - |/' "$PRDD/prd.md"; rm -f "$PRDD/prd.md.bak"
  tk "$N1" '' en; passn 'live functions: 1 rows' "the other table headings (Live functions) and \`Excluded: decision … YYYY-MM-DD\`"

  # (d) Asset exclusions — make one unused asset (hero.png) and look at each shape of the basis
  printf 'import "./img/logo.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"; cp "$B/assets/images/crops/logo.png" "$t/p/public/img/logo.png"
  tk "$N1"; wantn 'assets/images/hero.png' "with no exclusions table the unused asset is a defect (baseline)"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD FR-100 |'; passn 'excluded 1 — with a basis' "basis \`PRD <id>\` (the id exists in the PRD) drops it from the unused assets and is reported as a count"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "The hero is not used" |'; passn 'excluded 1 — with a basis' "basis \`decision YYYY-MM-DD <quote>\`"
  tk "$N1" '| assets/images/hero.png | 1:20 | mismatch: spec ↔ figma → spec |'; passn 'excluded 1 — with a basis' "basis \`mismatch: A ↔ B → chosen\`"
  tk "$N1" '| assets/images/hero.png | 1:20 | Decision 2026-12-01 "drop the hero" |' en; passn 'excluded 1 — with a basis' "the capitalized \`Decision YYYY-MM-DD …\`"
  tk "$N1" '| assets/images/hero.png | 1:20 | Mismatch: spec ↔ figma → spec |' en; passn 'excluded 1 — with a basis' "the capitalized \`Mismatch: … ↔ … → …\`"
  tk "$N1" '| assets/images/hero.png | 1:20 | just not used |'; wantn 'the basis is not valid' "a basis of the wrong shape is a defect (the wording says basis)"; wantn 'assets/images/hero.png' "with a wrong basis the picture is still an unused asset"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 |'; wantn 'the basis is not valid' "a decision with no quote is a defect"
  tk "$N1" '| assets/images/hero.png | 1:20 | mismatch: spec → spec |'; wantn 'the basis is not valid' "a mismatch with no ↔ is a defect"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD FR-999 |'; wantn 'FR-999 is not the first cell' "a defect if \`PRD FR-999\` is not in the PRD"; wantn 'basis' "that wording contains basis"
  # An asset that is already used may be listed in the exclusions table without defect (the row is ignored)
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD FR-100 |'; passn '' "listing an asset the source uses in the exclusions table is not a defect (ignored)"

  # (h) C1 — §3.2 reads only a table whose header line is `ID | Task | Screen | Calls …` (the D-01 of the decision table was already ignored in (a) above)
  mkprd() { { printf '# PRD\nDecision: the hero is not used · drop the hero\n| ID | Requirement | Priority | Acceptance |\n| --- | --- | --- | --- |\n| FR-100 | Hero | Must | x |\n\n%s\n| --- | --- | --- | --- | --- | --- |\n%s\n' "$1" "$2"; } > "$PRDD/prd.md"; rm -f "$PRDD"/prd2.md; }
  printf 'navigator.mediaDevices.getUserMedia({ video: true });\n' > "$t/p/src/cam.ts"; printf '<video ref={v} />;\n' > "$t/p/src/Capture.tsx"
  mkprd '| ID | Task | Screen | Calls | If refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | note | fake camera |'
  tk "$N1" '' en; passn 'live functions: 1 rows' "C1: a header line like ID | Task | Screen | Calls is read as §3.2"
  mkprd '| ID | Task | Screen | Note | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |'
  tk "$N1"; wantn 'the ID in the table is not in PRD §3.2' "C1: the D-01 of a table whose header line is not the §3.2 shape is not read"
  # (i) C3 — angle-bracket tokens: the original text with attributes first · if absent <tag · a replaceable tag like <input only as the original text · </tag> is ignored
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` `<video autoPlay>` `</video>` | notice | fake camera |'
  tk "$N1"; passn 'live functions: 1 rows' "C3: \`<video autoPlay>\` is looked up as \`<video\` even without the original text, and \`</video>\` is ignored"
  printf '<input type="file" accept="image/*" />;\n' > "$t/p/src/Pick.tsx"
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `<input type="file" capture="environment">` | notice | fake camera |'
  tk "$N1"; wantn 'no product code calls `<input type="file" capture="environment"`' "C3: a camera row (<input capture>) does not pass on a file picker <input type=file> (a replaceable tag only as the original text)"
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Pick | 1:20 | `<input type="file">` | notice | fake |'
  tk "$N1"; passn 'live functions: 1 rows' "C3: it passes if the original text with attributes (<input type=file) is in the source"
  rm -f "$t/p/src/Pick.tsx"
  # (j) C2 — the basis of an asset exclusion: the quote · a PRD table row · screen id · the whole bundle path · the shape of an exclusion on a PRD row
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |'
  printf 'import "./img/logo.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 the hero is not used |'; wantn 'the basis is not valid' "C2 a: a decision quote with no quotation marks is a defect"; wantn 'quotation-marked quote is missing' "C2 a: the reason is the missing quotation-marked quote"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "" |'; wantn 'the basis is not valid' "C2 a: empty quotation marks are not a quote"
  tk "$N1" "| assets/images/hero.png | 1:20 | decision 2026-12-01 'The hero is not used' |"; passn 'excluded 1 — with a basis' "C2 a: a single-quoted quote"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 “The hero is not used” |'; passn 'excluded 1 — with a basis' "C2 a: a curly-quoted quote"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 「The hero is not used」 |'; passn 'excluded 1 — with a basis' "C2 a: a quote in corner quotation marks"
  tk "$N1" '| assets/images/hero.png | 1:20 | Decision 2026-12-01 drop the hero |' en; wantn 'the basis is not valid' "C2 a (capitalized): a decision with no quotation marks is a defect"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD D-01 |'; passn 'excluded 1 — with a basis' "C2 b: an id in the first cell of a PRD table row (D-01) is a basis"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD FR-777 |'; wantn 'the basis is not valid' "C2 b: an id that is not in a table row is a defect"
  printf '\n- FR-777 is only a word in a body list\n' >> "$PRDD/prd.md"
  tk "$N1" '| assets/images/hero.png | 1:20 | PRD FR-777 |'; wantn 'is not the first cell' "C2 b: a word somewhere in the body (a list item) is not a PRD row"; wantn 'basis' "C2 b: that wording contains basis"
  tk "$N1" '| assets/images/hero.png | 1:30 | PRD FR-100 |'; wantn 'assets/images/hero.png' "C2 c: an exclusion in the cell of another screen (1:30) does not take it out of what 1:20 requires"
  tk "$N1" '| assets/other/hero.png | 1:20 | PRD FR-100 |'; wantn 'assets/images/hero.png' "C2 c: the same basename with a different bundle path is not an exclusion"
  tk "$N1" '| dev/docs/design/figma/assets/images/hero.png | 1:20 | PRD FR-100 |'; passn 'excluded 1 — with a basis' "C2 c: an exclusion if the whole path matches even with a parent path in front of the bundle path"
  tk "$N1" '| assets/images/hero.png | 1:20, 1:30 | PRD FR-100 |'; passn 'excluded 1 — with a basis' "C2 c: several ids in the screen id cell"
  # d An exclusion on a PRD §3.2 row is a decision with a quote + a date (without an unused asset — the app uses hero.png too)
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |
| D-03 | Vibrate | 1:30 | excluded: vibration is not used 2026-12-01 | - | - |'
  tk "$N1"; wantn 'PRD §3.2 D-03 is not in the "Live functions" table' "C2 d: an exclusion on a PRD row with only a date and no quote is not an exclusion (a defect if not in the table)"
  tk "$N1"$'\n''| D-03 vibrate | - | - |'; wantn 'is not of the shape `excluded: decision <quote of user speech> YYYY-MM-DD`' "C2 d: putting it in the table is a defect for the same reason"
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |
| D-03 | Vibrate | 1:30 | excluded: decision "vibration is dropped this time" 2026-12-01 | - | - |'
  tk "$N1"; passn 'live functions: 1 rows' "C2 d: \`excluded: decision \"<quote>\" date\` passes even if not in the table"
  mkprd '| ID | Task | Screen | Calls | If refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | note | fake |
| D-03 | Vibrate | 1:30 | Excluded: decision "no haptics this time" 2026-12-01 | - | - |'
  tk "$N1" '' en; passn 'live functions: 1 rows' "C2 d (capitalized): \`Excluded: decision \"…\" YYYY-MM-DD\`"
  mkprd '| ID | Task | Screen | Calls | If refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | note | fake |
| D-03 | Vibrate | 1:30 | Excluded: decision no haptics 2026-12-01 | - | - |'
  tk "$N1" '' en; wantn 'PRD §3.2 D-03 is not in the "Live functions" table' "C2 d (capitalized): an Excluded: decision with no quotation marks is not an exclusion"
  # (k) #41 — the quote of a decision must exist in the user speech of the PRD (a user-speech row of the ledger · a §6 `Decision:` line). Words the user did not say are not a basis
  mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |'
  printf 'import "./img/logo.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  printf '\n## Input ledger\n| ID | Input | Source | Handling |\n| --- | --- | --- | --- |\n| I-1 | The mascot image is not used this time | conversation | excluded: decision "The mascot image is not used this time" 2026-12-02 |\n| I-2 | The logo gets a transparent background | spec p.3 | FR-100 |\n' >> "$PRDD/prd.md"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "The mascot image is not used this time" |'; passn 'excluded 1 — with a basis' "#41: a basis if the quote is in a user-speech row of the ledger (source conversation)"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "The mascot   image is not used this time" |'; passn 'excluded 1 — with a basis' "#41: whitespace-folding normalization (the same as prd-lint)"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "The logo gets a transparent background" |'; wantn 'decision quote not found' "#41: a defect if the quote is only in a row that is not user speech (source spec) — the reason is a quote that is not found"
  tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "a statement that does not exist" |'; wantn 'decision quote not found' "#41: a quote that is nowhere is a defect — the reason is a quote that is not found"; wantn 'assets/images/hero.png' "#41: with a wrong basis the picture is still an unused asset"
  tk "$N1" '| assets/images/hero.png | 1:20 | Decision 2026-12-01 "DROP THE HERO" |' en; passn 'excluded 1 — with a basis' "#41: case folding, and the speech of a §6 \`Decision:\` line is in the haystack too"
  rm -rf "$PRDD"; tk "$N1" '| assets/images/hero.png | 1:20 | decision 2026-12-01 "The hero is not used" |'; wantn 'PRD not found, so' "#41: with no PRD the existence of the quote cannot be checked — a defect"
  mkdir -p "$PRDD"; mkprd '| ID | Task | Screen | Calls | Refused | Verify |' '| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake camera |'
  # (l) #41 — the fourth basis `Scope: <text>` must be inside a `- Excluded:` line of the tasks.md scope section
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: hero banner |' '' '- Included: login screen
- Excluded: hero banner · marketing screen'; passn 'excluded 1 — with a basis' "#41: a basis if \`Scope: <text>\` is inside a \`- Excluded:\` line of the scope"
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: payment screen |' '' '- Included: login screen
- Excluded: hero banner · marketing screen'; wantn 'scope text "payment screen"' "#41: a text not in the Excluded line is a defect — the reason is a scope mismatch"
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: login screen |' '' '- Included: login screen
- Excluded: hero banner'; wantn 'scope text "login screen"' "#41: a text in the \`- Included:\` line is not a basis for exclusion"
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: hero banner |'; wantn 'scope text "hero banner"' "#41: a defect if tasks.md has no scope section"
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: Hero Banner |' '' '- Excluded: hero banner and marketing'; sed -i.bak 's/^## Scope — required/## Scope/' "$T"; rm -f "$T.bak"; run assets --bundle "$B"
  passn 'excluded 1 — with a basis' "#41: \`Scope: <text>\` · the \`## Scope\` heading · the \`- Excluded:\` line (case folding)"
  tk "$N1" '| assets/images/hero.png | 1:20 | Scope: |' '' '- Excluded: hero banner'; wantn 'the text after Scope: is empty' "#41: an empty text is a defect"
  # (m) fields — for every F- of PRD §3.4 there is a component, and the screen sources import the component (#fields)
  local FT="$t/ft"; mkdir -p "$FT" "$t/p/src/components" "$t/p/src/screens"
  local FH='| ID | Data | Input form | Blocked at input | Immediate notice | Way to fix | Disabled reason | Rule | Screens |' FS='| --- | --- | --- | --- | --- | --- | --- | --- | --- |'
  { printf '# PRD\n### 3.4 Behavior table\nDisplay language: English\n%s\n%s\n' "$FH" "$FS"
    printf '| F-phone | Phone number | digits | digits only | immediate | retype | - | - | 1:20, 1:30 |\n| F-email | Email | text | spaces | immediate | retype | - | - | 1:20 |\n| F-audit | Audit record | - | n/a: server | n/a: server | n/a: server | - | - | - |\n'; } > "$FT/prd.md"
  printf 'export const PhoneField = () => null;\n' > "$t/p/src/components/PhoneField.tsx"; printf 'export const EmailField = () => null;\n' > "$t/p/src/components/EmailField.tsx"
  printf 'export const Orphan = () => null;\n' > "$t/p/src/components/Orphan.tsx"
  printf 'import { PhoneField } from "../components/PhoneField";\nimport {\n  EmailField,\n} from "../components/EmailField";\n' > "$t/p/src/screens/Login.tsx"
  printf 'import { PhoneField } from "../components/PhoneField";\n' > "$t/p/src/screens/Signup.tsx"
  printf '// drawn directly with the same rules as PhoneField\nconst PhoneInput = () => <input type="tel" />;\n' > "$t/p/src/screens/Reimpl.tsx"
  printf 'struct LoginView: View {\n  var body: some View { PhoneField(value: $phone) }\n}\n' > "$t/p/src/screens/LoginView.swift"
  printf '// looks like PhoneField but drawn directly\nstruct SignupView: View { var body: some View { TextField("", text: $p) } }\n' > "$t/p/src/screens/SignupView.swift"
  printf 'struct PhoneField: View { var body: some View { EmptyView() } }\n' > "$t/p/src/components/PhoneField.swift"
  ftasks() {   # ftasks <table rows> [en for the other headings]
    if [ "${2:-}" = en ]; then printf '## Field components\n| Field | Component | Screen sources |\n| --- | --- | --- |\n%s\n' "$1" > "$FT/tasks.md"
    else printf '## Field components\n| Field | Component file | Screen sources that use it |\n| --- | --- | --- |\n%s\n' "$1" > "$FT/tasks.md"; fi
    run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  }
  local FOK='| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx`, `src/screens/Signup.tsx` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server only | n/a: no screen |'
  ftasks "$FOK"; if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'field components: 3' && <<<"$out" grep -q 'n/a 1)'; then ok "fields: it passes if the component exists and the screens import it (a multi-line import too · an n/a row is counted)"
  else bad "fields: a correct table was blocked (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  # (m2) Catalog scenarios — the scenario id of an item the PRD attached is in a test name (if not, "scenario tests missing" · an exclusion needs a reason)
  cp "$FT/prd.md" "$FT/prd.keep"; mkdir -p "$t/cat" "$t/p/tests"
  printf '<!-- orangekit-catalog: phone v1 -->\n# phone\n\n## Acceptance scenarios\n- **phone.1 · normal** a → b\n- **phone.3 · violation** c → d\n' > "$t/cat/phone.md"
  sed 's/| F-phone | Phone number | digits |/| F-phone | Phone number | digits · Catalog: phone |/' "$FT/prd.keep" > "$FT/prd.md"
  export ORANGEKIT_CATALOG_DIR="$t/cat"
  ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'scenario tests missing — 2: phone.1 phone.3'; then ok "scenarios: a defect if the PRD attached a catalog and no test name has the scenario id (exit 1 · reason matches)"
  else bad "scenarios: it did not catch scenarios with no test (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf 'it("phone.1 · normal", () => {});\nit("phone.30 · another scenario", () => {});\n' > "$t/p/tests/phone.test.ts"
  ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'scenario tests missing — 1: phone.3$' && ! <<<"$out" grep -q 'phone.1'; then ok "scenarios: an id that exists passes and only the missing id is counted (phone.30 is not phone.3)"
  else bad "scenarios: the id boundary · partial satisfaction was judged wrong (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  mkdir -p "$t/p/node_modules/x"; printf 'it("phone.3 · violation", () => {});\n' > "$t/p/node_modules/x/a.test.ts"; printf 'phone.3 is only in a document\n' > "$t/p/src/notes.txt"
  ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'scenario tests missing — 1: phone.3$'; then ok "scenarios: ids in node_modules · in a file that is not a test are not counted"
  else bad "scenarios: it counted an id in node_modules/a document as a test (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf 'it("phone.3 · violation", () => {});\n' >> "$t/p/tests/phone.test.ts"
  ftasks "$FOK"; if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'catalog scenarios: 2 — all are in test names'; then ok "scenarios: it passes if all scenario ids are in test names"
  else bad "scenarios: blocked although all tests exist (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf 'it("phone.1 · normal", () => {});\n' > "$t/p/tests/phone.test.ts"
  ftasks "$FOK"; printf '\nExcluded: phone.3 — this service has no text input path\n' >> "$FT/tasks.md"; run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'excluded 1 — with a reason'; then ok "scenarios: \`Excluded: <id>.<n> — <reason>\` in tasks.md passes (reported as a count)"
  else bad "scenarios: an exclusion with a reason was blocked (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  ftasks "$FOK"; printf '\nExcluded: phone.3 —\n' >> "$FT/tasks.md"; run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'scenario tests missing — 1: phone.3$'; then ok "scenarios: an exclusion with an empty reason is not an exclusion (exit 1 · reason matches)"
  else bad "scenarios: an exclusion with no reason was let through (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  sed 's/| F-phone | Phone number | digits |/| F-phone | Phone number | digits · No catalog: phone number only |/' "$FT/prd.keep" > "$FT/prd.md"; rm -f "$t/p/tests/phone.test.ts"
  ftasks "$FOK"; if [ "$rc" -eq 0 ] && ! <<<"$out" grep -q 'scenario'; then ok "scenarios: with no attached catalog id (the reason of the exception \`No catalog:\` is not an id) nothing is judged"
  else bad "scenarios: it read an exception reason as an id (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  sed 's/| F-phone | Phone number | digits |/| F-phone | Phone number | digits · Catalog: phone |/' "$FT/prd.keep" > "$FT/prd.md"; export ORANGEKIT_CATALOG_DIR="$t/no-such-catalog"
  ftasks "$FOK"; if [ "$rc" -eq 0 ] && ! <<<"$out" grep -q 'scenario'; then ok "scenarios: with no catalog directory (undecidable) it does not block"
  else bad "scenarios: it blocked although there is no catalog (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  export ORANGEKIT_CATALOG_DIR="$t/cat"; ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'scenario tests missing — 2'; then ok "scenarios: the capitalized \`Catalog: <id>\` is the same"
  else bad "scenarios: it could not read the capitalized tag (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf '# email\n\n## Acceptance scenarios\n- **email.1 · normal** a → b\n' > "$t/cat/email.md"; printf '# code-input\n\n## Acceptance scenarios\n- **code-input.1 · normal** a → b\n' > "$t/cat/code-input.md"
  sed 's/| F-phone | Phone number | digits |/| F-phone | Phone number | digits · Catalog : phone ,email,  code-input |/' "$FT/prd.keep" > "$FT/prd.md"
  ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'phone.1 phone.3' && <<<"$out" grep -q 'email.1' && <<<"$out" grep -q 'code-input.1'; then ok "scenarios: it reads all three ids mixed with spaces around the commas (no cut-off under mawk either)"
  else bad "scenarios: it did not read a multi-id tag to the end (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  sed 's/| F-phone | Phone number | digits |/| F-phone | Phone number | digits · Catalog: email |/' "$FT/prd.keep" > "$FT/prd.md"
  ftasks "$FOK"; if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'email.1' && ! <<<"$out" grep -q 'phone.1'; then ok "scenarios: a single-id tag is read too"
  else bad "scenarios: it could not read a single-id tag (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  unset ORANGEKIT_CATALOG_DIR; mv "$FT/prd.keep" "$FT/prd.md"; rm -rf "$t/p/tests" "$t/p/node_modules" "$t/p/src/notes.txt"
  ftasks '| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx`, `src/screens/Reimpl.tsx` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server only | n/a |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'screen src/screens/Reimpl.tsx does not import the component PhoneField — reimplemented per screen' && ! <<<"$out" grep -q 'built and not used'; then ok "fields: a defect if a screen redraws it with no import (exit 1 · reason matches — a name in a comment is not an import · a component another screen uses is not \"unused\")"
  else bad "fields: it did not catch a per-screen reimplementation (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  ftasks '| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx`, `src/screens/Signup.tsx` |
| F-email | `src/components/Orphan.tsx` | `src/screens/Reimpl.tsx` |
| F-audit | n/a: server | - |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'component src/components/Orphan.tsx is imported by no screen source — built and not used'; then ok "fields: a component no screen imports is a defect (exit 1 · reason matches)"
  else bad "fields: it did not catch a component built and not used (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  ftasks '| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server | - |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'PRD §3.4 F-email is not in the tasks.md "## Field components" table'; then ok "fields: a defect if an F- of the PRD is not in the table (exit 1 · reason matches)"
  else bad "fields: it did not catch an F- missing from the table (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  ftasks '| F-phone | `src/components/Nope.tsx` | `src/screens/Login.tsx` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server | - |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'field F-phone has no component file: src/components/Nope.tsx'; then ok "fields: a defect if the component file does not exist (exit 1 · reason matches)"
  else bad "fields: it did not catch a missing component file (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  ftasks '| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx`, `src/screens/Ghost.tsx` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server | - |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'field F-phone has no screen source file: src/screens/Ghost.tsx'; then ok "fields: a defect if the screen source file that uses it does not exist (exit 1 · reason matches)"
  else bad "fields: it did not catch a missing screen source (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  ftasks '| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx`, `src/screens/Signup.tsx` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server only | n/a: no screen |' en
  if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'n/a 1)'; then ok "fields: the other table headings (Field components) · an \`n/a: <reason>\` row work the same"
  else bad "fields: the table with other headings was blocked (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  ftasks '| F-phone | `src/components/PhoneField.swift` | `src/screens/LoginView.swift` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server only | n/a |'
  if [ "$rc" -eq 0 ]; then ok "fields: a Swift screen is in the same module, so using the component with no import counts as importing it"
  else bad "fields: it misjudged a Swift screen's use of a component as reimplementation (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  ftasks '| F-phone | `src/components/PhoneField.swift` | `src/screens/LoginView.swift`, `src/screens/SignupView.swift` |
| F-email | `src/components/EmailField.tsx` | `src/screens/Login.tsx` |
| F-audit | n/a: server only | n/a |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'screen src/screens/SignupView.swift does not import the component PhoneField — reimplemented per screen'; then ok "fields: a Swift screen that redraws it with no component is a defect too (a name in a comment is not a use · reason matches)"
  else bad "fields: it did not catch a Swift screen's reimplementation (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  # Shared components (C-) — if PRD §3.1 has a sub-screen .nav there must be a C-back row, and a screen that builds its own back button is a defect
  local NH='| ID | Screen | Element | Kind | State | What shows · what happens | Source |' NS='| --- | --- | --- | --- | --- | --- | --- |'
  cp "$FT/prd.md" "$FT/prd-fields.md"
  { printf '# PRD\n### 3.1 Screen behavior\n%s\n%s\n' "$NH" "$NS"
    printf '| FR-001.nav | Home | Way out | Action | tab top level | no back | assumption: default quality standard (navigation) |\n| FR-002.nav | Detail | Way out | Action | stacked screen | back button · edge swipe | assumption: default quality standard (navigation) |\n'
    printf '### 3.4 Behavior table\nnone: there is no user input\n'; } > "$FT/prd.md"
  printf 'export const BackHeader = () => <button aria-label="Back" onClick={() => history.back()}>‹</button>;\n' > "$t/p/src/components/BackHeader.tsx"
  printf 'import { BackHeader } from "../components/BackHeader";\nexport const Detail = () => <BackHeader />;\n' > "$t/p/src/screens/Detail.tsx"
  printf 'export const Saved = () => { const go = () => navigate(-1); return <button onClick={go}>Save</button>; };\n' > "$t/p/src/screens/Saved.tsx"
  ftasks '| F-x | n/a: none | n/a |'
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'sub-screen with a back path (`.nav` stacked screen · step flow) but the "## Shared components" table has no C-back'; then ok "shared components: a defect if there is a sub-screen and no C-back row (reason matches)"
  else bad "shared components: it did not catch a missing C-back (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf '## Shared components\n| Component | Component file | Screen sources |\n| --- | --- | --- |\n| C-back | `src/components/BackHeader.tsx` | `src/screens/Detail.tsx` |\n' > "$FT/tasks.md"; run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'shared components: 1'; then ok "shared components: it passes if a sub-screen imports C-back (a screen that only does navigate(-1) after saving is not a reimplementation)"
  else bad "shared components: a correct C-back table was blocked (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf 'export const Other = () => <button aria-label="Back" onClick={() => navigate(-1)}><ChevronLeft /></button>;\n' > "$t/p/src/screens/Other.tsx"
  run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'screen src/screens/Other.tsx builds its own back button instead of the shared back component (BackHeader)'; then ok "shared components: a defect if a screen builds its own back button (reason matches)"
  else bad "shared components: it did not catch a reimplemented back button (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  rm -f "$t/p/src/screens/Other.tsx"
  sed -i.bak 's/| FR-002.nav | Detail | Way out | Action | stacked screen |/| FR-002.nav | Detail | Way out | Action | sheet |/' "$FT/prd.md"; rm -f "$FT/prd.md.bak"
  printf '## Shared components\n| Component | Component file | Screen sources |\n| --- | --- | --- |\n| C-x | n/a: none | n/a |\n' > "$FT/tasks.md"; run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'modal · sheet (`.nav`) but the "## Shared components" table has no C-close'; then ok "shared components: a defect if there is a modal · sheet and no C-close row (reason matches)"
  else bad "shared components: it did not catch a missing C-close (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  rm -f "$t/p/src/components/BackHeader.tsx" "$t/p/src/screens/Detail.tsx" "$t/p/src/screens/Saved.tsx"; mv "$FT/prd-fields.md" "$FT/prd.md"
  printf '# PRD\n### 3.4 Behavior table\nnone: there is no user input\n' > "$FT/prd.md"; printf '# tasks\n' > "$FT/tasks.md"; run fields --tasks "$FT/tasks.md" --prd "$FT/prd.md"
  if [ "$rc" -eq 0 ] && ! <<<"$out" grep -q '✗'; then ok "fields: it skips a PRD with no field dictionary (an old format · \`none:\`) (exit 0)"
  else bad "fields: it blocked a PRD with no field dictionary (exit $rc)" "$(printf '%s' "$out" | tail -4)"; fi
  # It also runs together on the assets path, and a defect makes the asset-check evidence 1
  { printf '# PRD\n### 3.4 Behavior table\nDisplay language: English\n%s\n%s\n| F-phone | Phone number | digits | digits only | immediate | retype | - | - | 1:20 |\n' "$FH" "$FS"; } > "$PRDD/prd.md"
  printf '\n| ID | Task | Screen | Calls | Refused | Verify |\n| --- | --- | --- | --- | --- | --- |\n| D-01 | Capture | 1:20 | `getUserMedia` | notice | fake |\n' >> "$PRDD/prd.md"
  printf 'import "./img/logo.png"; import "./img/hero.png"; import "./icons/bell.svg";\n' > "$t/p/src/Home.tsx"
  tk "$N1"; wantn 'PRD §3.4 F-phone is not in the tasks.md "## Field components" table' "fields: assets runs the same check together (a defect if there is no table)"
  line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log"); if [ "$(printf '%s' "$line" | cut -d'|' -f2,6)" = "@assets|1" ]; then ok "fields: a defect makes the asset-check evidence (@assets) 1, so the closing path is blocked"; else bad "a fields defect was not carried into the asset-check evidence" "$line"; fi
  tk "$N1"; printf '\n## Field components\n| Field | Component | Screen sources |\n| --- | --- | --- |\n| F-phone | `src/components/PhoneField.tsx` | `src/screens/Login.tsx` |\n' >> "$T"; run assets --bundle "$B"
  passn 'field components: 1' "fields: with a correct table assets passes and reports it in one line"
  unset -f ftasks
  unset -f mkprd
  unset -f tk wantn passn; rm -rf "$PRDD"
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

  # 7z. Unverified rows — one with an existing verification path does not block --closing and is counted separately · with no path it is a defect for that reason · the same in the other wording
  mkdir -p "$t/p/src"; printf 'test\n' > "$t/p/src/a.test.ts"
  local uh='## Screen map\n| Screen id · name | Route | Status |\n| --- | --- | --- |\n| 1:20 Home | / | done · compared 2026-01-02 |\n'
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — `src/a.test.ts` |\n' > "$t/p/dev/active/x/tasks.md"
  run status --closing
  if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'unverified 1 ' && <<<"$out" grep -q 'unverified screens 1'; then ok "status --closing: an unverified row with an existing verification path is not blocked and is counted separately (exit 0)"
  else bad "an unverified row blocked --closing or was not counted (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf "$uh"'| 1:39 Hani | /h | unverified: original asset needed — `src/a.test.ts` |\n' > "$t/p/dev/active/x/tasks.md"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '1 unfinished screens' && <<<"$out" grep -q 'is not a simulator · real device: 1'; then ok "status --closing: an original-asset reason is unfinished, not unverified — what the design draws is in the bundle (exit 1 · reason matches)"
  else bad "an original-asset reason was taken as unverified (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  run settled
  if ! <<<"$out" grep -qx '1:39'; then ok "settled: an original-asset row is not a closed screen"
  else bad "settled gave an original-asset row as closed" "$out"; fi
  # Even with clean comparison evidence — a row the table itself wrote as "unverified: original asset needed" is not closed by settled either (the same judgment as status · run11 re-audit: only the gate closed 26 rows)
  printf png > "$t/p/c39.png"; printf '2026-01-03T00:00:00Z|1:39|http://x/h|%s|%s|0\n' "$B/assets/screens/1-10.png" "$t/p/c39.png" >> "$t/p/.claude/.orangekit/conformance.log"
  run settled
  if ! <<<"$out" grep -qx '1:39'; then ok "settled: a row the table wrote as unverified (not simulator · real device) is not closed even with clean evidence (the same as status)"
  else bad "settled closed a row that wrote itself as unverified with evidence" "$out"; fi
  # Explanatory text like "todo · not compared yet … same screen as <id>" is not a same screen — only when the status starts with excluded · same screen
  printf "$uh"'| 1:20 A | /a | done · compared 2026-01-02 |\n| 1:21 B | /a | todo - not compared yet, compared as same screen as 1:20 |\n' > "$t/p/dev/active/x/tasks.md"
  run settled
  if ! <<<"$out" grep -qx '1:21'; then ok "settled: even if a todo row's explanation has \"same screen · another id\" it is not closed as a same screen"
  else bad "a todo row was treated as a same screen by its explanatory text" "$out"; fi
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — src/none.test.ts |\n' > "$t/p/dev/active/x/tasks.md"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'unverified rows with no verification path'; then ok "status: an unverified row with no existing path is a defect (exit 1 · reason matches)"
  else bad "it did not catch an unverified row with no path (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required |\n' > "$t/p/dev/active/x/tasks.md"
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'unverified rows with no verification path'; then ok "status: an unverified row that writes no path at all is a defect too"
  else bad "it did not catch an unverified row with no path (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — src/a.test.ts, tsc --noEmit |\n' > "$t/p/dev/active/x/tasks.md"
  run status --closing
  if [ "$rc" -eq 0 ] && <<<"$out" grep -q 'unverified 1 '; then ok "status --closing: a list of several paths and commands is the same (exit 0)"
  else bad "it did not accept an unverified row with several paths (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — src/none.test.ts |\n' > "$t/p/dev/active/x/tasks.md"
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'unverified rows with no verification path'; then ok "status: an unverified row of that wording with no existing path is a defect too"
  else bad "it did not catch an unverified row with no path in that wording (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  printf '{}\n' > "$t/p/package.json"
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — `package.json` |\n' > "$t/p/dev/active/x/tasks.md"
  run status
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'unverified rows with no verification path'; then ok "status: an existing file that is not a test · typecheck (package.json) is no evidence (exit 1 · reason matches)"
  else bad "it took any file as evidence (exit $rc)" "$(printf '%s' "$out" | tail -5)"; fi
  # settled — the judgement the gate takes: only unverified rows with evidence · excluded · evidence rows; unverified rows with no evidence and open rows are left out
  printf "$uh"'| 1:30 Native | /n | unverified: simulator required — `src/a.test.ts` |\n| 1:31 Bad | /b | unverified: simulator required — `package.json` |\n| 1:32 Gone | /g | excluded: mismatch: spec ↔ figma → spec |\n| 1:33 Todo | /t | todo |\n| 1:34 Old | /o | excluded: dropped from the plan |\n| 1:35 Draft | /t | excluded: earlier draft frame of 1:33 |\n' > "$t/p/dev/active/x/tasks.md"
  run settled
  if [ "$rc" -eq 0 ] && <<<"$out" grep -qx '1:30' && <<<"$out" grep -qx '1:32' && ! <<<"$out" grep -qxE '1:3[1345]'; then ok "settled: unverified rows with evidence · excluded rows with a basis count as closed; unverified rows with no evidence · exclusions with no basis · drafts of an uncompared screen · open rows are left out"
  else bad "settled judges differently from status (exit $rc)" "$(printf '%s' "$out" | tail -6)"; fi
  # An exclusion with no basis is unfinished — blocked for the intended reason (run11 re-audit: screens closed by reason text alone · draft frames closed without looking at the representative)
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'exclusion with no basis' && <<<"$out" grep -q '1:34 Old' && <<<"$out" grep -q '1:35 Draft.*the representative 1:33 has not been compared yet'; then ok "status: an exclusion with no basis · a draft exclusion pointing at an uncompared screen is unfinished (exit 1 · reason matches)"
  else bad "an exclusion with no basis was closed (exit $rc)" "$(printf '%s' "$out" | grep -E '1:3[45]|basis' | head -5)"; fi

  # 7y. Same screen — closes only through the representative's latest evidence · the same route (chains · a missing representative · a different route · an uncompared representative stay open). The old `excluded: same screen as <id>` is the same
  local L="$t/p/.claude/.orangekit/conformance.log"; printf 'png' > "$t/c51.png"; printf 'png' > "$t/c53.png"
  printf "$uh"'| 5:1 Card | /c | done · compared 2026-01-02 |\n| 5:2 Card | /c | same screen: 5:1 |\n| 5:3 List | /l | todo |\n| 5:4 List | /l | same screen: `5:3` |\n| 5:5 Card | /other | same screen: 5:1 |\n| 5:6 Card | /c | same screen: 5:2 |\n| 5:7 List | /l | excluded: same screen as 5:3 |\n| 5:8 Card | /c | excluded: same screen as 5:1 |\n| 5:9 Gone | /g | same screen: 9:9 |\n| 5:10 list | /l | todo |\n' > "$t/p/dev/active/x/tasks.md"
  printf '2026-01-05T00:00:00Z|5:1|http://x/|%s|%s|0\n' "$B/assets/screens/1-10.png" "$t/c51.png" >> "$L"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '2 same screens — closed through' && <<<"$out" grep -q '5:4 List.*the representative 5:3 has not been compared yet' && <<<"$out" grep -q '5:7 List.*the representative 5:3 has not been compared yet' \
     && <<<"$out" grep -q '5:5 Card.*the route differs from the representative' && <<<"$out" grep -q '5:6 Card.*chains are not accepted' && <<<"$out" grep -q '5:9 Gone.*the representative row is not in the table'; then
    ok "status --closing: closes only same screens whose representative was compared, and blocks an uncompared representative · a different route · a chain · a missing representative with the reason (the old excluded form included · exit 1)"
  else bad "the same-screen judgement is wrong (exit $rc)" "$(printf '%s' "$out" | tail -14)"; fi
  run settled
  if <<<"$out" grep -qx '5:2' && <<<"$out" grep -qx '5:8' && ! <<<"$out" grep -qxE '5:(4|5|6|7|9)'; then ok "settled: gives only the closed same screens — the old \`excluded: same screen as <id>\` drops out too without the representative's evidence"
  else bad "settled gave a same screen that is not closed" "$(printf '%s' "$out" | tr '\n' ' ')"; fi
  run plan --bundle "$B"
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q 'same screens waiting for their representative 2' && ! <<<"$out" grep -q '^  5:4 ' && <<<"$out" grep -q 'same-screen mark does not close.*5:5' && <<<"$out" grep -q 'List  /l  (2 rows): 5:3, 5:10'; then
    ok "plan: only counts same screens waiting for their representative, and groups remaining rows with the same name · route to recommend comparing one representative"
  else bad "the plan output for same screens · groups is wrong (exit $rc)" "$(printf '%s' "$out" | tail -14)"; fi
  printf '2026-01-05T00:00:01Z|5:3|http://x/|%s|%s|0\n' "$B/assets/screens/1-10.png" "$t/c53.png" >> "$L"
  run settled
  if <<<"$out" grep -qx '5:4' && <<<"$out" grep -qx '5:7'; then ok "settled: comparing the representative closes the waiting same screens with it"; else bad "same screens did not close after the representative was compared" "$(printf '%s' "$out" | tr '\n' ' ')"; fi
  rm -f "$t/c51.png"; run status
  if <<<"$out" grep -q '1 evidence lines with no evidence file'; then run settled
    if ! <<<"$out" grep -qxE '5:(1|2|8)' && <<<"$out" grep -qx '5:3'; then ok "when the composite PNG of an evidence line is missing, neither that screen nor the same screens that use it as representative close"
    else bad "a line with no evidence file closed a screen" "$(printf '%s' "$out" | tr '\n' ' ')"; fi
  else bad "a line with no evidence file was not counted" "$(printf '%s' "$out" | tail -8)"; fi

  # 7z. Where the picture was taken — when the landing address ui-probe left (field 7) differs from the row's route, the row does not close even if the picture matches (run11: the tutorial was compared on a separately drawn screen instead of the home route).
  #     `(group)` segments are not in the address and `[x]` segments match any value · the query is ignored · a same screen whose representative was taken elsewhere waits · an old line with no landing address is not checked
  cat > "$t/probe-landed.sh" <<'EOS'
#!/bin/bash
out=""; while [ $# -gt 0 ]; do [ "$1" = --out ] && out="$2"; shift; done
printf 'png' > "$out/compare-mobile.png"; printf '%s' "$LANDED" > "$out/landed-url.txt"; exit 0
EOS
  printf "$uh"'| 6:1 Home | /(tabs)/home (FR-1) | done · compared 2026-01-02 |\n| 6:2 Item | /items/[id] | done · compared 2026-01-02 |\n| 6:3 Tip | /(tabs)/home (FR-1) | same screen: 6:1 |\n| 6:4 Old | /old | done · compared 2026-01-02 |\n' > "$t/p/dev/active/x/tasks.md"
  landed() { rc=0; out=$(LANDED="$2" CLAUDE_PROJECT_DIR="$t/p" ORANGEKIT_STATE_DIR="$t/p/.claude/.orangekit" ORANGEKIT_UI_PROBE="$t/probe-landed.sh" bash "$SELF" compare --screen "$1" --url http://x/ --bundle "$B" --preview "$B/assets/screens/1-10.png" 2>&1) || rc=$?; }
  landed 6:1 'http://x/onboarding/tutorial'; line=$(tail -1 "$t/p/.claude/.orangekit/conformance.log")
  if [ "$(printf '%s' "$line" | cut -d'|' -f7)" = 'http://x/onboarding/tutorial' ] && [ ! -e "$t/p/.claude/.orangekit/conformance/6-1/landed-url.txt" ]; then ok "compare: writes the landing address ui-probe left into field 7 (not kept in the evidence directory)"
  else bad "compare did not write the landing address" "$line"; fi
  landed 6:2 'http://x/items/42?tab=a'
  printf '2026-01-05T00:00:02Z|6:4|http://x/elsewhere|%s|%s|0\n' "$B/assets/screens/1-10.png" "$t/p/.claude/.orangekit/conformance/6-2/compare-mobile.png" >> "$L"
  run status --closing
  if [ "$rc" -eq 1 ] && <<<"$out" grep -q '1 comparisons taken somewhere other than the route' && <<<"$out" grep -q '6:1 Home.*taken at /onboarding/tutorial' && <<<"$out" grep -q '6:3 Tip.*representative 6:1 has not been compared yet'; then
    ok "status --closing: a comparison taken somewhere other than the route does not close (reason: where it was taken · the row's route) and a same screen pointing at it waits too (exit 1)"
  else bad "a comparison taken elsewhere closed the row (exit $rc)" "$(printf '%s' "$out" | tail -10)"; fi
  run settled
  if ! <<<"$out" grep -qxE '6:(1|3)' && <<<"$out" grep -qx '6:2' && <<<"$out" grep -qx '6:4'; then ok "settled: the same judgement — group segments · [x] segments · the query match, an old line with no landing address is given without the check"
  else bad "settled's route judgement differs from status" "$(printf '%s' "$out" | tr '\n' ' ')"; fi
  landed 6:1 'http://x/home/'; run settled
  if <<<"$out" grep -qx '6:1' && <<<"$out" grep -qx '6:3'; then ok "settled: taking it again at the row's route closes it, and its same screen closes with it"
  else bad "taken again at the route but it did not close" "$(printf '%s' "$out" | tr '\n' ' ')"; fi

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
  plan|compare|assets|fields|status|settled) ;;
  *) printf 'unknown command: %s (plan · compare · assets · fields · status · settled · --self-test)\n' "$CMD" >&2; exit 2 ;;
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
    --allow-status) ALLOW_STATUS="${2:-}"; shift 2 || exit 2 ;;
    --prd)      PRD_ARG="${2:-}"; shift 2 || exit 2 ;;
    --closing)  CLOSING=1; shift ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
done
ROWS=""
case "$CMD" in
  plan)    cmd_plan ;;
  compare) cmd_compare ;;
  assets)  cmd_assets ;;
  fields)  cmd_fields ;;
  status)  cmd_status ;;
  settled) cmd_settled ;;
esac
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
