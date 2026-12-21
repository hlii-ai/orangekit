#!/bin/bash
# skills/ui-ux-design/scripts/usage-test.sh — usage test (per flow)
#
# For each user flow of the PRD (the §3.1 screens · flows · `.nav` rows), **uses the real app from start to end** like a user: happy path + mistake path.
# Even when the part · screen level checks (ui-probe · tests) pass, using it in sequence turns up places where it gets stuck (a dead-end screen · a disabled control with no reason · no way back ·
# a wrong value that cannot be corrected · pressing twice saves twice) — the machine finds them before a person has to by hand.
# Every verdict is made by the script. There is no model in this script — the one screen sheet made per flow (contact.png) is an input the model looks at when evaluating (the exit gate does not enforce it).
# **How far to test is also extracted from the PRD by the script** (`--prd`): for each FR in §3.1 · each input field (F-) in §3.4, it makes you write in `covers` which flow covers it, and what is not covered fails as "not covered" (`excluded` is only a record of a decision — the stop gate does not count it as covered).
# The model fills in only selectors and values — the skeleton is made from the PRD by `--scaffold`.
#
#   usage-test.sh --flows <flows.json> --base <URL> [options]
#   usage-test.sh --scaffold --prd <PRD file|directory>     prints a flow skeleton (JSON) from the PRD — one flow per screen (the "Screen" column of §3.1), a mistake-path slot (wrong · fix) per input field (F-)
#   usage-test.sh --coverage-only --flows <flows.json> --prd <…>   judges only coverage, without a browser (exit 0 · 1)
#   usage-test.sh --recheck [n] --flows <…> --base <URL> [options]   **the script picks at random** n of the flows that passed (default max(5, 10%)), runs them again and leaves an `@recheck` line
#   usage-test.sh --settled --flows <…> [--since <ISO8601>]       prints the flow ids counted as passes (the latest pass with a matching run record) — the judge the stop gate reads. Also prints `@recheck` if a recheck exists
#
#   --flows <JSON>      the flow definition ("Flow file" below). Required
#   --base <URL>        the app address (http(s):// or file://). A flow's `go` is a path relative to this address. Required
#   --platform <ios|android|desktop|auto>  same rules as ui-probe (used on the target platform runtime). Default auto — decided by `ui-probe.sh --print-platform`
#   --out <directory>   screenshots · report. Default <state dir>/usage-test/<time>/ (only the latest 5 runs are kept)
#   --report <file>     where the usage test report (markdown) goes. Default <out>/usage-report.md — to put it at dev/active/<task>/usage-test-report.md as completion evidence, give it here
#   --state <JSON>      Playwright storageState (start in a logged-in state)
#   --ignore <regex>    excluded from console · request failures
#   --allow-status <code[:path-prefix],…>  an intended response declared by the contract (e.g. 401 · 404:/api/) is not counted as a failed request
#   --no-sweep          do not run the ui-probe sweep (I1~I11) for each screen (by default it runs — only for screens whose URL can be opened directly). The number of screens switched off is left in the summary line
#   --prd <path>        the PRD that is the basis of coverage (a file or a directory). Default: <project>/dev/docs/prd if it exists. If there is none, or no §3.1 · §3.4 table, it is undecidable — it says so and skips (not a defect)
#   --ids <id,…>        run only these flows of the flow file (the file stays as it is — no copy is made)
#   --vars <JSON|file>  fills `${KEY}` in a flow's strings at run time ({"KEY":"value"}). The hash is taken from the flow before filling
#   --setup <command>   per flow, first runs `<command> <flow id>` (environment USAGE_PLATFORM) and runs that one flow with its output JSON {"vars":{…},"state":"<storageState>"} —
#                       for when each flow needs a fresh account · a one-time token. A flow whose setup failed is left as an unverified line
#   --timeout <seconds> the wait for one step. Default 8
#   --json              the result JSON instead of a report
#   --self-test
#
# Flow file — `{"flows":[{"id","name","covers":["FR-001","F-phone"],"steps":[…]}],"excluded":[{"id":"FR-004","reason":"…"}]}`.
#   covers = the PRD ids this flow really passes through (the FR of §3.1 — a suffix like `FR-001.nav` is dropped and counted as FR-001 · the F- of §3.4). An id not done goes in the top-level excluded **with a reason** (an entry with no reason is not accepted).
#   An input field (F-, one whose input-form cell is not empty) must have one `wrong` or `fix` step that points at that field with `"field":"F-…"`.
#   forward steps:     {"go":"path"} {"click":"selector | text=phrase"} {"fill":"selector","value":".."} {"type":"selector","value":".."} {"press":"Enter"}
#                      {"select":"selector","value":".."} {"check":"selector"} {"wait":"selector"} {"waitMs":300} {"expect":{"url":..,"text":..,"selector":..,"absent":..,"value":{"target":..,"equals":..}}}
#                      {"upload":"a file input | the control that opens a file chooser when pressed","files":["path relative to the flow file",…]} {"geo":{"latitude":..,"longitude":..}} (move the location)
#   flow environment:  a flow's "env":{"geolocation":{"latitude":..,"longitude":..},"permissions":["camera",…],"devices":"fake","authenticator":true} —
#                      location · permissions · fake camera/microphone · virtual biometric authenticator (WebAuthn). Fake devices and the authenticator are Chromium-only — on another engine only that flow runs in Chromium and it is noted in the summary line
#   non-text inputs (choice cards · slider · stepper · list · date): wrong takes "steps":[the wrong-action steps…] (the control is pressed inside the steps instead of submit) — the judgement is the same (an error text is visible and the screen does not advance · text inside a webview iframe counts too).
#                      fix takes "steps":[the steps that change the choice…] + "expect":{…the changed result} — it passes only if the changed result is visible. Empty steps, or a fix with no expect, is a configuration error (a failure)
#   screen marker:     {"screen":"name","root":true|false,"sweep":false,"deadEndOk":"reason"} — measures the dead-end state at this spot and leaves a screenshot.
#                      root = a top level that need not have a way back (the first screen · a tab root). The first screen is root by default. deadEndOk is the reason for an intended dead-end screen (done · an error terminus) — it is left in the report as a waiver
#   mistake path:      {"mistake":"back|reload|offline|double|wrong|fix|leave|deny|relogin", "field":"F-…"(the input field this mistake path tests), …} — a wrong value (wrong) · fixing a typo (fix) · back (back) · leaving midway and returning (leave) ·
#                      re-login (relogin) · permission denied (deny) · offline (offline) · pressing twice (double). Arguments are in SKILL.md "Usage test". Derived from behavior-contract "interaction quality baseline"
#
# Verdict (one flow): pass = 0 dead-end screens · 0 failed mistake paths · 0 failed steps · 0 console error/exception/failed request · 0 screen-sweep (ui-probe) defects · ≥1 screen.
#       **Actions are done by a person's hands** (press only what is visible, drag to what is off screen with the wheel · a finger, and a covered control cannot be pressed — no shortcuts). Each screen marker is checked for reachability at two heights (mobile 844 → 667 · desktop default → 600):
#       a control that does not move the screen when dragged is the fourth dead-end type `unreachable` — not waived by deadEndOk, and the flow fails through the existing dead-end count cell (the summary line cells are unchanged).
#       fail = any of those. A flow with 0 mistake paths is pass but the mistake-path cell of the summary line is `0/0` (H5 only reports it).
# Automatic judgments (they run without being written in the flow — added to the mistake-path cell of the summary line):
#       judged by the screen — after a human press (click · press · check · select) the server rejected it (4xx · 5xx, including a response let through by --allow-status) but the screen (text · address · alerts) stays the same: `silent-reject` fails.
#       re-entering — at the end of the flow it goes back · reloads · reopens (a new tab of the same session with --base): a blank screen, or something the flow made disappear (expect.absent — except what it said to see again later) showing again, fails.
#       What the plan says comes back (a lock on every app open, …) gets "returns":{"on":["reload"|"back"|"reopen"…],"why":"<the plan's basis: id · sentence>"} in that expect — skipped only on that re-entry, with the basis kept in the report (no why is a configuration error).
#       pressing twice — a human press sent a mutating request (POST · PUT · PATCH · DELETE) but the flow has no `double`: fails (the flow chooses which press to test).
#       real conditions — a flow that uses location · permissions · fake devices · the authenticator but ran on an address that is not a secure connection (not https · localhost) has the result `unverified` (the browser blocks the feature).
#       flow env "video":"<.y4m|.mjpeg>" (relative to the flow file) — the video the camera sees. Tests states a test pattern cannot reach, such as a recording that starts only when a face · a pulse wave is present (Chromium-only).
# Coverage (PRD basis): a required PRD id that is in no flow's covers and not in excluded · an input field with no mistake-path slot is "not covered" — this run is exit 1 and the not-covered cell of the summary line is that count. A skeleton with values still starting with `TODO` is not run.
# Platform: auto (default) runs once per platform the PRD declares (`ui-probe.sh --print-platforms` — "iOS and Android" is both). Desktop is 1280x800, ios · android are a device description + 390x844.
# Undecidable: if node · jq · playwright (or webkit) is missing, or the flow file is missing, or there are 0 flows, exit 2 — "unverified: reason + install command". A summary line is left per flow with the result `unverified` + the reason (neither a pass nor a defect — the stop gate counts only pass lines as covered).
#
# Summary line (read by the stop gate per PRD id) — `<state dir>/usage-test.log`, one line per (flow · platform), `|` 15 cells (10~15 are appended cells — an old reader reads only the first 9):
#     ISO8601(UTC)|flow id|pass or fail|screen count|dead-end count|mistake paths failed/total|runtime error count|platform:engine|unverified memo (- if none)|flow hash|dead-end waiver count|sweep-off screen count|not-covered count|PRD exclusion count|run id
#   flow hash = the first cell of `cksum` of that flow object (`jq -c`) — if you change a flow, only that flow is run again (the passes of other flows stay).
#   run id = `<state dir>/usage-runs/<run id>.json` — the record of a run this script made (flow object · result · screens). **Only a line whose record matches counts as a pass** (`--settled`) —
#   if the checker does not fit, do not fix or rewrite the evidence lines: wrap this script (--ids · --vars · --setup), and if that still fails leave `harness defect: …` in the completion report.
#   The **latest** line for the same flow id · platform is its result. Fix it and run again with the same command and the new line becomes the latest. An `@recheck` line = a recheck (the memo cell holds the run ids that were re-run).
#
# Exit codes: 0 = every flow passes · 1 = defects · 2 = undecidable (tool missing · input error)
set -uo pipefail   # no -e: every check runs to the end and a full report is given

FAIL=0; WARN=0; PASS=0
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_D=$'\033[2m'; C_0=$'\033[0m'
[ -t 1 ] || { C_R=""; C_G=""; C_Y=""; C_D=""; C_0=""; }
ok()   { PASS=$((PASS+1)); printf "  ${C_G}✓${C_0} %s\n" "$1"; return 0; }
detail() { [ -n "${1:-}" ] || return 0; printf '%s\n' "$1" | sed "s/^/      ${C_D}/;s/\$/${C_0}/"; return 0; }
bad()  { FAIL=$((FAIL+1)); printf "  ${C_R}✗${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
warn() { WARN=$((WARN+1)); printf "  ${C_Y}!${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
skip() { printf "  ${C_D}–${C_0} %s\n" "$1"; detail "${2:-}"; return 0; }
sec()  { printf "\n${C_D}── %s ─────────────────────────────${C_0}\n" "$1"; return 0; }
num()  { local v; v=$(printf '%s' "${1:-}" | tr -d '[:space:]'); case "$v" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$v";; esac; }

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Windows counting (Python resolution · CRLF removal) — the canonical source is <plugin>/scripts/lib/win-compat.sh
_okc="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." 2>/dev/null && pwd)/scripts/lib/win-compat.sh"; [ -f "$_okc" ] && . "$_okc"; unset _okc
SELF_ABS="$HERE/$(basename "${BASH_SOURCE[0]}")"
RUNNER="$HERE/usage-test.browser.mjs"
PROBE="$HERE/ui-probe.sh"
STATE_DIR="${ORANGEKIT_STATE_DIR:-${CLAUDE_PROJECT_DIR:-$PWD}/.claude/.orangekit}"
TOOLS_DIR="$STATE_DIR/tools"
LOG="$STATE_DIR/usage-test.log"

FLOWS=""; BASE=""; PLATFORM_OPT=""; OUT=""; REPORT=""; STATE=""; IGNORE=""; ALLOW=""; SWEEP=1; TIMEOUT=8; JSON_ONLY=0; MODE=run; PRD_OPT=""
IDS=""; VARS="{}"; SETUP=""; SINCE=""; RECHECK_N=0; RUN_IDS=""; RUN_SEQ=0
while [ $# -gt 0 ]; do
  case "$1" in
    --flows) FLOWS="${2:-}"; shift 2 || exit 2 ;;
    --base) BASE="${2:-}"; shift 2 || exit 2 ;;
    --platform) PLATFORM_OPT="${2:-}"; shift 2 || exit 2 ;;
    --out) OUT="${2:-}"; shift 2 || exit 2 ;;
    --report) REPORT="${2:-}"; shift 2 || exit 2 ;;
    --state) STATE="${2:-}"; shift 2 || exit 2 ;;
    --ignore) IGNORE="${2:-}"; shift 2 || exit 2 ;;
    --allow-status) ALLOW="${2:-}"; shift 2 || exit 2 ;;
    --no-sweep) SWEEP=0; shift ;;
    --timeout) TIMEOUT=$(num "${2:-8}"); shift 2 || exit 2 ;;
    --json) JSON_ONLY=1; shift ;;
    --prd) PRD_OPT="${2:-}"; shift 2 || exit 2 ;;
    --ids) IDS="${2:-}"; shift 2 || exit 2 ;;
    --vars) VARS="${2:-}"; shift 2 || exit 2; [ -f "$VARS" ] && VARS=$(cat "$VARS") ;;
    --setup) SETUP="${2:-}"; shift 2 || exit 2 ;;
    --since) SINCE="${2:-}"; shift 2 || exit 2 ;;
    --settled) MODE=settled; shift ;;
    --recheck) MODE=recheck; case "${2:-}" in [0-9]*) RECHECK_N=$(num "$2"); shift ;; esac; shift ;;
    --scaffold) MODE=scaffold; shift ;;
    --coverage-only) MODE=coverage; shift ;;
    --self-test) MODE=selftest; shift ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed -E 's/^#[[:space:]]?//'; exit 0 ;;
    *) printf "unknown option: %s (see --help)\n" "$1" >&2; exit 2 ;;
  esac
done

undecidable() {   # $1 reason $2 path (install command etc.) — unverified (neither a pass nor a defect)
  printf 'undecidable — %s\n' "$1" >&2
  # When the flows can be read, leave one `unverified` line per flow — with no line it was not tested, and an unverified line does not cover anything. When they cannot be read (no flows · no jq) there is no line to leave
  if [ "$MODE" = run ] && [ -f "$FLOWS" ] && command -v jq >/dev/null 2>&1; then
    local _id _fh; mkdir -p "$STATE_DIR" 2>/dev/null
    flow_hashes | while IFS=$'\t' read -r _id _fh; do
      { [ -z "$IDS" ] || case ",$IDS," in *",$_id,"*) true ;; *) false ;; esac; } || continue
      unv_line "$_id" "$1" "$_fh"
    done
  fi
  [ -n "${2:-}" ] && printf 'unverified: %s\n' "$2" >&2
  exit 2
}

unv_line() {   # $1 flow id $2 reason $3 flow hash — one unverified line
  printf '%s|%s|unverified|0|0|0/0|0|%s:-|%s|%s|0|0|0|0|-\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "${PLATFORM:-any}" "$(printf '%s' "$2" | tr '|\n' '  ')" "${3:-0}" >> "$LOG" 2>/dev/null
  return 0
}
# Per flow `id<TAB>hash` — the hash is the cksum of the flow object (jq -c). Changing one flow changes only that flow's hash.
# The process count is fixed whatever the number of flows (one file per flow · one cksum) — a jq and a cksum per flow took 16 s for 196 flows and the stop gate was cancelled on its timeout (run11)
flow_hashes() {
  local d; d=$(mktemp -d 2>/dev/null) || return 0
  jq -c '.flows[]? | select(.id != null)' "$FLOWS" 2>/dev/null | awk -v d="$d" '{ f = sprintf("%s/f%07d", d, NR); print > f; close(f) }'
  if [ -f "$d/f0000001" ]; then
    jq -r '.flows[]? | select(.id != null) | .id | tostring' "$FLOWS" 2>/dev/null > "$d/ids"
    (cd "$d" && cksum f*) | awk -v ids="$d/ids" '{ if ((getline id < ids) > 0) print id "\t" $1 }'
  fi
  rm -rf "$d"; return 0
}
# The flow ids counted as passes — the latest line of each (flow · platform) (current flow hash · after --since) is a pass and the record of its run id matches the line. One platform failing drops the flow.
# A pass with no record is not counted and is reported on stderr as `unattested <id> <platform>`. If a recheck (@recheck pass, after --since) exists, `@recheck` is printed too.
# All records are read by one jq (not one jq per line — same reason as above). A broken record file drops only that file
settled() {
  local t; t=$(mktemp -d 2>/dev/null) || return 0
  flow_hashes > "$t/h"
  awk -F'|' -v e="$SINCE" '
    FNR == NR { split($0, a, "\t"); h[a[1]] = a[2]; next }
    e != "" && substr($1, 1, 19) < substr(e, 1, 19) { next }
    $2 == "@recheck" { if ($3 == "pass") rc = 1; next }
    ($2 in h) && $10 == h[$2] { last[$2 "|" $8] = $3 "|" $15 }
    END { for (k in last) print k "|" last[k] "|" h[substr(k, 1, index(k, "|") - 1)]; if (rc) print "@recheck|*|pass|-|-" }' "$t/h" "$LOG" 2>/dev/null > "$t/last"
  # only the run records the latest pass lines point at — `run id<TAB>id<TAB>platform<TAB>hash<TAB>result`
  awk -F'|' '$3 == "pass" && $4 != "" && $4 != "-" { print $4 }' "$t/last" | while IFS= read -r rid; do
    [ -f "$STATE_DIR/usage-runs/$rid.json" ] && printf '%s\n' "$STATE_DIR/usage-runs/$rid.json"; done > "$t/files"
  if [ -s "$t/files" ]; then
    tr '\n' '\0' < "$t/files" | xargs -0 jq -r '[(input_filename | sub(".*/"; "") | sub("\\.json$"; "")), .id, .platform, .hash, .result] | @tsv' > "$t/rec" 2>/dev/null \
      || while IFS= read -r f; do jq -r '[(input_filename | sub(".*/"; "") | sub("\\.json$"; "")), .id, .platform, .hash, .result] | @tsv' "$f" 2>/dev/null; done < "$t/files" > "$t/rec"
  fi
  : >> "$t/rec"
  awk -F'\t' '
    FILENAME == ARGV[1] { r[$1] = $2 "\t" $3 "\t" $4 "\t" $5; next }
    { split($0, a, "|"); id = a[1]; pl = a[2]; res = a[3]; rid = a[4]; h = a[5]
      if (id == "@recheck") { o["@recheck"] = 1; next }
      if (res != "pass") { b[id] = 1; next }
      if ((rid in r) && r[rid] == id "\t" pl "\t" h "\tpass") o[id] = 1
      else { b[id] = 1; print "unattested " id " " pl > "/dev/stderr" } }
    END { for (i in o) if (!(i in b)) print i }' "$t/rec" "$t/last" | sort
  rm -rf "$t"; return 0
}

# ── Extract the test scope from the PRD (the basis of coverage) ─────────────────────────────
# PRD file list — --prd (file | directory) · default <project>/dev/docs/prd. Empty output if there is none (undecidable)
prd_list() {
  local p="$PRD_OPT"
  [ -n "$p" ] || { p="${CLAUDE_PROJECT_DIR:-$PWD}/dev/docs/prd"; [ -d "$p" ] || return 0; }
  if [ -d "$p" ]; then find "$p" -name '*.md' -type f 2>/dev/null | grep -v '/input-text/' | sort
  elif [ -f "$p" ]; then printf '%s\n' "$p"; fi
  return 0
}
# TSV: `SCR<TAB>screen<TAB>FR id (suffix dropped)` · `FLD<TAB>F- id<TAB>input or not (1|0)<TAB>screens that use it`. §3.1 · §3.4 are the same numbers in an English document too. Read as bytes (LC_ALL=C)
prd_extract() {   # no stdin — the files of prd_list
  local f
  prd_list | while IFS= read -r f; do
    [ -n "$f" ] || continue
    LC_ALL=C awk -F'|' '
      function strip(x) { gsub(/[`*[:space:]]/, "", x); return x }
      function trim(x) { gsub(/^[[:space:]]+/, "", x); gsub(/[[:space:]]+$/, "", x); return x }
      /^#+[[:space:]]/ { match($0, /^#+/); lv = RLENGTH
        if ($0 ~ /^#+[[:space:]]+\**3\.1([[:space:].*]|$)/) { sec = 1; sl = lv }
        else if ($0 ~ /^#+[[:space:]]+\**3\.4([[:space:].*]|$)/) { sec = 4; sl = lv }
        else if (sec && lv <= sl) sec = 0
        next }
      sec == 1 && /^\|/ { id = strip($2); sc = trim($3)
        if (id !~ /^[A-Za-z]+([-_][A-Za-z0-9]+)+(\.[A-Za-z]+)?$/ || id ~ /^(ID|id)$/) next
        sub(/\.[A-Za-z]+$/, "", id); if (sc == "") sc = "-"
        printf "SCR\t%s\t%s\n", sc, id; next }
      sec == 4 && /^\|/ { id = strip($2)
        if (id !~ /^F-[A-Za-z0-9]+(-[A-Za-z0-9]+)*$/) next
        form = tolower(trim($4)); inp = 1
        if (form == "" || form ~ /^(-|—|없음|해당 없음|해당없음|읽기 ?전용|표시만|표시 전용|none|n\/a|read-?only|display only)/) inp = 0
        printf "FLD\t%s\t%d\t%s\n", id, inp, trim($(NF - 1)) }' "$f" 2>/dev/null
  done
  return 0
}

# Skeleton — one flow per PRD screen (the "Screen" column of §3.1). An input field (F-) is attached to the flow whose name appears in its "Screens" cell, and to the first flow if none matches.
# The places the model fills in are values starting with `TODO` — while any remain, this script does not run.
scaffold() {
  local tsv; tsv=$(mktemp)
  prd_extract > "$tsv"
  if [ ! -s "$tsv" ]; then rm -f "$tsv"; undecidable "no §3.1 screen rows or §3.4 input fields were found in the PRD — a skeleton cannot be made" "give --prd <PRD file|directory> a PRD that has the §3.1 · §3.4 tables"; fi
  jq -nr --rawfile t "$tsv" --arg prd "${PRD_OPT:-dev/docs/prd}" '
    ($t | split("\n") | map(select(length > 0) | split("\t"))) as $r
    | ([$r[] | select(.[0] == "SCR")]) as $scr
    | ([$r[] | select(.[0] == "FLD")]) as $fld
    | (reduce $scr[] as $x ([]; if index($x[1]) then . else . + [$x[1]] end)) as $names
    | (if ($names | length) == 0 then ["fields"] else $names end) as $groups
    | def idsOf($n): [$scr[] | select(.[1] == $n) | .[2]] | reduce .[] as $i ([]; if index($i) then . else . + [$i] end);
      def gidx($s): ([range(0; $groups | length) as $i | select(($s | ascii_downcase) as $a | ($groups[$i] | ascii_downcase) as $b | ($a | length) > 0 and ($b | length) > 0 and (($a | contains($b)) or ($b | contains($a)))) | $i] | first) // 0;
      {prd: $prd, excluded: [],
       flows: [range(0; $groups | length) as $i
         | $groups[$i] as $n
         | ([$fld[] | select(gidx(.[3]) == $i)]) as $fs
         | {id: ((idsOf($n)[0] // ("FLOW-" + ($i + 1 | tostring))) + (if ([range(0; $i) as $j | idsOf($groups[$j])[0]] | index(idsOf($n)[0])) != null then "-" + ($i + 1 | tostring) else "" end)),
            name: $n,
            covers: (idsOf($n) + [$fs[] | .[1]]),
            steps: ([{go: "TODO: the path of this screen"}, {screen: $n, root: ($i == 0)}]
              + [$fs[] | select(.[2] == "1") | .[1] as $f |
                  {mistake: "wrong", field: $f, target: "TODO: input selector", value: "TODO: a wrong value", submit: "TODO: selector of the submit action"},
                  {mistake: "fix", field: $f, target: "TODO: input selector", value: "TODO: a right value"}]
              + [{"_todo": "TODO: put in the happy-path steps through this screen (fill · click · expect …) and delete this line"}])}]}
    | "{\"prd\":\(.prd | tojson),\n\"excluded\":[],\n\"flows\":[\n" + ([.flows[] | "{\"id\":\(.id | tojson),\"name\":\(.name | tojson),\"covers\":\(.covers | tojson),\"steps\":[\n  " + ([.steps[] | tojson] | join(",\n  ")) + "]}"] | join(",\n")) + "]}"'
  local rc=$?; rm -f "$tsv"; return "$rc"
}

# Coverage verdict (no browser). Globals: COV_STATE(skip|ok|fail) · COV_NOTE · COV_UNCOV(not-covered count) · COV_EXC(excluded item count) · COV_LINES(details) · COV_TODO(TODO slot count)
coverage_check() {
  COV_STATE=skip; COV_NOTE=""; COV_UNCOV=0; COV_EXC=0; COV_LINES=""; COV_TODO=0; REPORT_N=0
  local tsv res; tsv=$(mktemp)
  COV_TODO=$(num "$(jq -r '[.. | strings | select(startswith("TODO"))] | length' "$FLOWS" 2>/dev/null)")
  COV_EXC=$(num "$(jq -r '[(.excluded // [])[] | select(((.reason // "") | tostring | gsub("[[:space:]]"; "")) != "")] | length' "$FLOWS" 2>/dev/null)")
  prd_extract > "$tsv"
  if [ ! -s "$tsv" ]; then
    COV_NOTE="no PRD (§3.1 screen rows · §3.4 input fields) was found, so coverage was not judged (undecidable — not a defect). Give a PRD with --prd and it is judged"
    rm -f "$tsv"; return 0
  fi
  res=$(jq -r --rawfile t "$tsv" '
    def norm: tostring | ascii_downcase | gsub("_"; "-") | gsub("\\.[a-z]+$"; "");
    def uniqo: reduce .[] as $x ([]; if any(.[]; .n == $x.n) then . else . + [$x] end);
    ($t | split("\n") | map(select(length > 0) | split("\t"))) as $r
    | ([$r[] | select(.[0] == "SCR") | {o: (.[2] | sub("\\.[A-Za-z]+$"; "")), n: (.[2] | norm)}] | uniqo) as $fr
    | ([$r[] | select(.[0] == "FLD") | {o: .[1], n: (.[1] | norm)}] | uniqo) as $fx
    | ([.flows[]? | (.covers // [])[]? | norm]) as $cov
    | ([(.excluded // [])[]? | select(((.reason // "") | tostring | gsub("[[:space:]]"; "")) != "") | .id | norm]) as $exc
    | ([.flows[]? | .steps[]? | select(.mistake == "wrong" or .mistake == "fix") | .field? // empty | norm]) as $mf
    | ([$r[] | select(.[0] == "FLD" and .[2] == "1") | {o: .[1], n: (.[1] | norm)}] | uniqo) as $inp
    | (($fr + $fx)[] | select(.n as $k | ($cov + $exc) | index($k) | not) | "UNCOV\t" + .o),
      ($inp[] | select(.n as $k | ($mf + $exc) | index($k) | not) | "NOMISTAKE\t" + .o)' "$FLOWS" 2>/dev/null)
  rm -f "$tsv"
  COV_LINES=$(printf '%s\n' "$res" | grep -E '^(UNCOV|NOMISTAKE)' | awk -F'\t' '$1=="UNCOV"{u=u" "$2} $1=="NOMISTAKE"{m=m" "$2} END{ if(u!="") print "not covered — PRD ids in no flow covers and not in excluded:" u; if(m!="") print "not covered — input fields with no mistake path (wrong · fix) pointing at them by field:" m }')
  COV_UNCOV=$(num "$(printf '%s\n' "$res" | grep -cE '^(UNCOV|NOMISTAKE)')")
  if [ "$COV_UNCOV" -gt 0 ]; then COV_STATE=fail; else COV_STATE=ok; fi
  return 0
}
cov_print() {
  sec "PRD coverage"
  case "$COV_STATE" in
    skip) skip "$COV_NOTE" ;;
    ok) ok "every FR · input field of the PRD is covered by a flow (${COV_EXC} excluded — the reasons are the excluded of the flow file)" ;;
    fail) bad "not covered ${COV_UNCOV} — the flows do not pass through everything the PRD says" "$COV_LINES
skeleton: usage-test.sh --scaffold --prd <PRD>. What is really not done goes in the top-level excluded of the flow file as {\"id\":…, \"reason\":…} (${COV_EXC} excluded are left in the summary line)" ;;
  esac
  [ "$COV_TODO" -gt 0 ] && bad "${COV_TODO} TODO slots remain — fill in the selectors · values of the skeleton and delete the _todo line"
  return 0
}

# $1 flows file $2 base $3 out $4 platform $5 engine $6 flow id list (comma · all if empty) $7 values to fill (JSON) $8 storageState → RESULT(JSON)
run_runner() {
  local cfg
  cfg=$(node -e '
    const [flows,base,out,platform,engine,tools,state,ignore,allow,timeout,ids,vars]=process.argv.slice(1);
    const f=JSON.parse(require("fs").readFileSync(flows,"utf8")); const dir=require("path").dirname(require("path").resolve(flows));
    const want=ids.split(",").filter(Boolean), V=JSON.parse(vars||"{}");
    const sub=v=>typeof v==="string"?v.replace(/\$\{([A-Za-z_][A-Za-z0-9_]*)\}/g,(m,k)=>k in V?String(V[k]):m):Array.isArray(v)?v.map(sub):v&&typeof v==="object"?Object.fromEntries(Object.entries(v).map(([k,x])=>[k,sub(x)])):v;
    f.flows=(f.flows||[]).filter(x=>!want.length||want.includes(x.id)).map(sub);
    const allowStatus=allow.split(",").map(s=>s.trim()).filter(Boolean).map(s=>{const i=s.indexOf(":");return {code:Number(i<0?s:s.slice(0,i)),prefix:i<0?null:s.slice(i+1).trim()||null};}).filter(a=>a.code>=100&&a.code<600);
    process.stdout.write(JSON.stringify({flows:f.flows||[],base,out,dir,platform:platform==="desktop"?null:platform,engine,toolsDir:tools,state:state||null,ignore:ignore||null,allowStatus,timeout:Number(timeout)}));
  ' "$1" "$2" "$3" "$4" "$5" "$TOOLS_DIR" "${8:-}" "$IGNORE" "$ALLOW" "$TIMEOUT" "${6:-}" "${7:-}") || return 2
  # The config is passed as a file — with many flows a single argument exceeded Linux's argument length limit (128KiB) and the runner could not start (run10: the flow file had to be split to run)
  local cf rc=0; cf=$(mktemp) || return 2; printf '%s' "$cfg" > "$cf"
  RESULT=$(node "$RUNNER" "@$cf" 2>/dev/null) || rc=$?; rm -f "$cf"; return "$rc"
}

# The ui-probe sweep (I1~I11) per screen — only for screens whose URL can be opened directly. Output: flow<TAB>screen<TAB>defect count (-1 = could not run)<TAB>first defect
sweep_screens() {   # $1 result JSON $2 platform
  local j="$1" plat="$2" fl sc url
  printf '%s' "$j" | jq -r '.flows[] | .id as $f | .screens[] | select(.sweep and .url != null) | [$f, .id, .url] | @tsv' | awk -F'\t' '!s[$3]++' | while IFS=$'\t' read -r fl sc url; do
    case "$url" in ""|about:*|chrome-error:*) continue ;; esac
    local pj prc=0 d extra
    pj=$(bash "$PROBE" --url "$url" --platform "$plat" --viewport "$([ "$plat" = desktop ] && echo desktop || echo mobile)" --quality off --json ${STATE:+--state "$STATE"} ${IGNORE:+--ignore "$IGNORE"} ${ALLOW:+--allow-status "$ALLOW"} 2>/dev/null) || prc=$?
    if [ "$prc" -eq 2 ] || ! <<<"$pj" grep -q '"undecidable":null'; then printf '%s\t%s\t-1\tsweep undecidable (ui-probe exit %s)\n' "$fl" "$sc" "$prc"; continue; fi
    d=$(printf '%s' "$pj" | jq -r '[.runtime.consoleErrors,.runtime.pageErrors,.runtime.failedRequests,(.assets.brokenImages // []),(.assets.failedFonts // []),(.assets.wrongImages // []),(.interaction.defects // []),[(.interaction.sweep // [])[]|select(.level=="defect")]]|map(length)|add')
    extra=$(printf '%s' "$pj" | jq -r '[(.interaction.sweep // [])[]|select(.level=="defect")|"\(.id) \(.name // "")"] + [(.interaction.defects // [])[]|"\(.kind) \(.name)"] | first // ""')
    printf '%s\t%s\t%s\t%s\n' "$fl" "$sc" "$(num "$d")" "$extra"
  done
}

USAGE_FAILED=0; USAGE_UNV=0; COV_STATE=skip; COV_NOTE=""; COV_UNCOV=0; COV_EXC=0; COV_LINES=""; COV_TODO=0
# Verdict + format + summary line. $1 result JSON $2 sweep TSV $3 platform:engine $4 unverified memo
report() {
  local j="$1" sw="$2" plat="$3" unv="$4" n i fid fname screens dead mf mt mo ud rt sf sd res why line md wv so fh hdr
  md="$REPORT"
  mkdir -p "$STATE_DIR" 2>/dev/null
  hdr=$(printf '# Usage test report\n\n- Run: %s\n- Platform: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$plat"; [ -n "$unv" ] && printf -- '- **Unverified**: %s\n' "$unv"; printf '\n| Flow | Result | Screens | Dead ends | Mistake paths (failed/total) | Runtime errors | Sweep defects |\n| --- | --- | --- | --- | --- | --- | --- |\n')
  if [ "$REPORT_N" -eq 0 ]; then printf '%s\n' "$hdr" > "$md" 2>/dev/null || md=/dev/null; else printf '\n%s\n' "$hdr" >> "$md" 2>/dev/null || md=/dev/null; fi
  REPORT_N=$((REPORT_N+1))
  n=$(num "$(printf '%s' "$j" | jq -r '.flows|length')")
  for ((i=0;i<n;i++)); do
    fid=$(printf '%s' "$j" | jq -r ".flows[$i].id"); fname=$(printf '%s' "$j" | jq -r ".flows[$i].name")
    fh=$(awk -F'\t' -v i="$fid" '$1 == i { print $2; exit }' <<<"$FH_MAP")
    screens=$(num "$(printf '%s' "$j" | jq -r ".flows[$i].screens|length")")
    dead=$(num "$(printf '%s' "$j" | jq -r "[.flows[$i].screens[]|select(.dead)]|length")")
    mo=$(num "$(printf '%s' "$j" | jq -r ".flows[$i].mistakes|length")")   # mistake paths the flow wrote — the automatic judgments (.auto: re-entering · silent rejection · a missing press-twice) are only added to the cell
    mt=$(num "$(printf '%s' "$j" | jq -r "(.flows[$i].mistakes + (.flows[$i].auto // []))|length")")
    mf=$(num "$(printf '%s' "$j" | jq -r "[(.flows[$i].mistakes + (.flows[$i].auto // []))[]|select(.ok|not)]|length")")
    ud=$(printf '%s' "$j" | jq -r ".flows[$i].undecidable // empty")
    rt=$(num "$(printf '%s' "$j" | jq -r ".flows[$i].runtime|(.console+.page+.failed)|length")")
    sf=$(printf '%s' "$j" | jq -r ".flows[$i].stepFail // empty")
    sd=$(num "$(awk -F'\t' -v f="$fid" '$1==f && $3>0 {s+=$3} END{print s+0}' <<<"$sw")")
    wv=$(num "$(printf '%s' "$j" | jq -r "[.flows[$i].screens[]|select(.waived)]|length")")   # dead-end waivers (deadEndOk)
    if [ "$SWEEP" -eq 0 ]; then so=$screens; else so=$(num "$(printf '%s' "$j" | jq -r "[.flows[$i].screens[]|select(.sweep|not)]|length")"); fi   # screens with the sweep off
    res=pass; why=""
    [ "$screens" -ge 1 ] || { res=fail; why="there is no screen marker ({\"screen\":…}) at all — where it was tested is not proved"; }
    { [ "$dead" -eq 0 ] && [ "$mf" -eq 0 ] && [ "$rt" -eq 0 ] && [ "$sd" -eq 0 ] && [ -z "$sf" ] && [ "$COV_UNCOV" -eq 0 ]; } || res=fail
    [ "$res" = pass ] && [ -n "$ud" ] && res=unverified   # a pass under conditions different from the real service (not a secure connection) is not a pass — a defect is still a defect
    sec "Flow $fid — $fname"
    printf '  screens %s · dead ends %s · mistake paths failed %s/%s · runtime errors %s · sweep defects %s · dead-end waivers %s · sweep off %s\n' "$screens" "$dead" "$mf" "$mt" "$rt" "$sd" "$wv" "$so"
    [ -n "$why" ] && bad "$why"
    [ -n "$sf" ] && bad "the flow got stuck midway — step $(printf '%s' "$j" | jq -r ".flows[$i].stepFail.step") $(printf '%s' "$j" | jq -r ".flows[$i].stepFail.action")" "$(printf '%s' "$j" | jq -r ".flows[$i].stepFail.why")"
    printf '%s' "$j" | jq -r ".flows[$i].screens[]|select(.dead)|\"\(.id)\t\(.dead.type)\t\(.dead.why)\t\(.url)\"" | while IFS=$'\t' read -r a b c d; do bad "dead-end screen \"${a}\" — $b" "$c  ($d)"; done
    printf '%s' "$j" | jq -r ".flows[$i].screens[]|select(.waived)|\"\(.id)\t\(.waived.type)\t\(.waived.reason)\"" | while IFS=$'\t' read -r a b c; do skip "intended dead-end screen \"${a}\" ($b) — waiver reason: $c"; done
    printf '%s' "$j" | jq -r ".flows[$i].mistakes[]|select(.ok|not)|\"\(.kind)\t\(.screen // \"-\")\t\(.why)\"" | while IFS=$'\t' read -r a b c; do bad "mistake path failed: $a (screen $b)" "$c"; done
    printf '%s' "$j" | jq -r "(.flows[$i].auto // [])[]|select(.ok|not)|\"\(.kind)\t\(.screen // \"-\")\t\(.why)\"" | while IFS=$'\t' read -r a b c; do bad "automatic judgment failed: $a (screen $b)" "$c"; done
    [ -n "$ud" ] && warn "unverified — $ud"
    printf '%s' "$j" | jq -r ".flows[$i].runtime|(.console[]|\"console error: \(.text)\"),(.page[]|\"uncaught exception: \(.text)\"),(.failed[]|\"failed request: \(.status) \(.url)\")" | head -6 | while IFS= read -r l; do bad "$l"; done
    awk -F'\t' -v f="$fid" '$1==f && $3>0 {print $2"\t"$3"\t"$4}' <<<"$sw" | while IFS=$'\t' read -r a b c; do bad "screen \"${a}\" sweep defects ${b}" "$c"; done
    awk -F'\t' -v f="$fid" '$1==f && $3<0 {print $2"\t"$4}' <<<"$sw" | while IFS=$'\t' read -r a c; do warn "screen \"${a}\" sweep not run — $c" "I1~I11 of this screen are unverified"; done
    [ "$mo" -eq 0 ] && warn "there is no mistake path at all (0/0) — only the happy path was tested" "put mistake paths such as a wrong value · back · pressing twice into the flow"
    [ "$res" = pass ] && ok "flow passed"
    local contact; contact=$(printf '%s' "$j" | jq -r ".flows[$i].contact // empty"); [ -n "$contact" ] && printf '  screen sheet (input for the model to evaluate): %s\n' "$contact"
    [ "$COV_UNCOV" -gt 0 ] && bad "not covered ${COV_UNCOV}, so this flow is not counted as a pass (\"PRD coverage\" above)"
    local fnote memo; fnote=$(printf '%s' "$j" | jq -r ".flows[$i].note // empty"); [ -z "$fnote" ] || skip "$fnote"
    [ -z "$ud" ] || fnote="${fnote:+$fnote · }unverified: $ud"
    memo="${unv}${unv:+${fnote:+ · }}${fnote}"; [ -n "$memo" ] || memo=-
    # Run record — the proof of what this script really ran (flow object · result · screens). The stop gate counts only lines whose record matches (--settled)
    local ts rid; ts=$(date -u +%Y-%m-%dT%H:%M:%SZ); RUN_SEQ=$((RUN_SEQ+1)); rid="$(date -u +%Y%m%dT%H%M%SZ)-$$-$RUN_SEQ"
    mkdir -p "$STATE_DIR/usage-runs" 2>/dev/null
    jq -n --arg run "$rid" --arg id "$fid" --arg p "$plat" --arg h "${fh:-0}" --arg r "$res" --arg t "$ts" --arg b "$BASE" --arg su "$SETUP" \
      --argjson flow "$(jq -c --arg id "$fid" 'first(.flows[] | select(.id == $id))' "$FLOWS")" --argjson o "$(printf '%s' "$j" | jq -c --argjson i "$i" '.flows[$i] | {screens: [.screens[]? | {id, url, dead: (.dead != null)}], mistakes: [.mistakes[]? | {kind, ok}], auto: [.auto[]? | {kind, ok}], stepFail, undecidable, contact}')" \
      '{run: $run, id: $id, platform: $p, hash: $h, result: $r, time: $t, base: $b, setup: (if $su == "" then null else $su end), flow: $flow, outcome: $o}' > "$STATE_DIR/usage-runs/$rid.json" 2>/dev/null || rid=-
    RUN_IDS="${RUN_IDS:+$RUN_IDS }$rid"
    line=$(printf '%s|%s|%s|%s|%s|%s/%s|%s|%s|%s|%s|%s|%s|%s|%s|%s' "$ts" "$fid" "$res" "$screens" "$dead" "$mf" "$mt" "$rt" "$plat" "$(printf '%s' "$memo" | tr '|\n' '  ')" "${fh:-0}" "$wv" "$so" "$COV_UNCOV" "$COV_EXC" "$rid")
    printf '%s\n' "$line" >> "$LOG" 2>/dev/null || true
    printf '| %s | %s | %s | %s | %s/%s | %s | %s |\n' "$fid" "$res" "$screens" "$dead" "$mf" "$mt" "$rt" "$sd" >> "$md"
    [ "$res" = fail ] && USAGE_FAILED=$((USAGE_FAILED+1))
    [ "$res" = unverified ] && USAGE_UNV=$((USAGE_UNV+1))
  done
  printf '\nThe summary line is left in %s (input of the stop gate).\n' "$LOG" >> "$md"
  return 0
}

run_self_test() {
  local fx="$HERE/../assets/usage-fixtures"
  printf "\n${C_D}usage-test self-test${C_0}\n"
  sec "Fixtures"
  if [ -f "$fx/flow-ok.json" ] && [ -f "$fx/flow-bad.json" ] && [ -d "$fx/ok" ] && [ -d "$fx/bad" ] && [ -f "$fx/prd/prd.md" ]; then ok "flow-ok.json · flow-bad.json · ok/ · bad/ · prd/"; else bad "usage-fixtures missing" "$fx"; return 1; fi
  command -v jq >/dev/null 2>&1 || { skip "no jq — unverified" "install jq"; return 0; }

  sec "Undecidable paths (exit 2 — not folded into a pass)"
  local t rc ro; t=$(mktemp -d)
  export CLAUDE_PROJECT_DIR="$t/proj"; mkdir -p "$CLAUDE_PROJECT_DIR"   # so this repository's PRD · settings do not mix into the self-test
  rc=0; ro=$(bash "$SELF_ABS" --flows "$t/missing.json" --base file:///x 2>&1) || rc=$?
  [ "$rc" -eq 2 ] && ok "flow file missing → exit 2" || bad "the flow file is missing but exit $rc" "$ro"
  printf '{"flows":[]}' > "$t/empty.json"; rc=0; ro=$(bash "$SELF_ABS" --flows "$t/empty.json" --base file:///x 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && <<<"$ro" grep -q 'there are no flows at all'; then ok "0 flows → exit 2 (nothing was tested, so it is not reported as a pass)"; else bad "an empty flow set passed (exit $rc)" "$ro"; fi
  rc=0; ro=$(ORANGEKIT_STATE_DIR="$t/s0" bash "$SELF_ABS" --flows "$t/empty.json" --base file:///x 2>&1) || rc=$?
  [ ! -s "$t/s0/usage-test.log" ] && ok "an undecidable run with no flows leaves no line (there is no flow id to leave)" || bad "there are no flows but a summary line was left" "$(cat "$t/s0/usage-test.log")"
  # Flows exist but the tool is missing (node is not on PATH) -> one `unverified` line per flow + the reason. It must not fold into a pass
  printf '{"flows":[{"id":"F-x","name":"x","steps":[]}]}' > "$t/one.json"; mkdir -p "$t/nb"
  local _c; for _c in bash jq awk sed grep cksum date tr find sort cat head tail dirname basename rm mkdir ls uname mktemp cut wc; do ln -sf "$(command -v "$_c")" "$t/nb/$_c" 2>/dev/null; done
  rc=0; ro=$(PATH="$t/nb" ORANGEKIT_STATE_DIR="$t/s1" "$t/nb/bash" "$SELF_ABS" --flows "$t/one.json" --base file:///x 2>&1) || rc=$?
  if [ "$rc" -eq 2 ] && [ "$(awk -F'|' '$2=="F-x"{print $3}' "$t/s1/usage-test.log" 2>/dev/null)" = unverified ] && awk -F'|' '$2=="F-x"{print $9}' "$t/s1/usage-test.log" | grep -q 'node'; then ok "tool missing → exit 2 + summary line unverified (reason node) — it does not fold into a pass"; else bad "a missing tool did not leave an unverified line (exit $rc)" "$ro $(cat "$t/s1/usage-test.log" 2>/dev/null)"; fi

  sec "PRD coverage (no browser — a planted omission must be blocked for the intended reason)"
  local cj="$t/cov.json" cr
  cr() { bash "$SELF_ABS" --coverage-only --flows "$1" --prd "$fx/prd" 2>&1; }   # $1 flow file → output (the exit code is $rc)
  rc=0; ro=$(cr "$fx/flow-ok.json") || rc=$?
  [ "$rc" -eq 0 ] && ok "a clean flow (every FR · F- in covers or excluded · wrong/fix for each input field) → exit 0" || bad "a clean flow came out as not covered (exit $rc)" "$ro"
  jq 'del(.flows[0].covers[]|select(.=="FR-003"))' "$fx/flow-ok.json" > "$cj" 2>/dev/null
  rc=0; ro=$(cr "$cj") || rc=$?
  if [ "$rc" -eq 1 ] && <<<"$ro" grep -q 'not covered' && <<<"$ro" grep -q 'FR-003'; then ok "removing FR-003 from covers → exit 1 · \"not covered\" · FR-003 named"; else bad "the missing FR was not blocked (exit $rc)" "$ro"; fi
  jq '.excluded=[{"id":"FR-004","reason":""}]' "$fx/flow-ok.json" > "$cj" 2>/dev/null
  rc=0; ro=$(cr "$cj") || rc=$?
  if [ "$rc" -eq 1 ] && <<<"$ro" grep -q 'FR-004'; then ok "an excluded with no reason is not accepted → FR-004 not covered"; else bad "an exclusion with no reason passed (exit $rc)" "$ro"; fi
  jq '.excluded=[]' "$fx/flow-ok.json" > "$cj" 2>/dev/null
  rc=0; ro=$(cr "$cj") || rc=$?
  if [ "$rc" -eq 1 ] && <<<"$ro" grep -q 'FR-004'; then ok "emptying excluded leaves the PRD's FR-004.admin (the suffix is counted as FR-004) not covered"; else bad "a suffixed id was not counted as FR-004 (exit $rc)" "$ro"; fi
  jq '(.flows[0].steps) |= map(select(.mistake != "wrong" and .mistake != "fix"))' "$fx/flow-ok.json" > "$cj" 2>/dev/null
  rc=0; ro=$(cr "$cj") || rc=$?
  if [ "$rc" -eq 1 ] && <<<"$ro" grep -q 'mistake path' && <<<"$ro" grep -q 'F-code'; then ok "deleting the wrong/fix of input field F-code → exit 1 · \"not covered\" (no mistake-path slot)"; else bad "an input field with no mistake path passed (exit $rc)" "$ro"; fi
  jq '(.flows[0].steps[]|select(.mistake=="wrong")|.field) = "F-other"' "$fx/flow-ok.json" > "$cj" 2>/dev/null
  rc=0; ro=$(cr "$cj") || rc=$?
  [ "$rc" -eq 0 ] && ok "if fix points at the same field it passes even when wrong points at another field (one of wrong or fix is enough)" || bad "one of wrong · fix is there but it was blocked" "$ro"
  printf '# A document with no table\n\nJust text.\n' > "$t/noprd.md"
  rc=0; ro=$(bash "$SELF_ABS" --coverage-only --flows "$fx/flow-ok.json" --prd "$t/noprd.md" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && <<<"$ro" grep -q 'undecidable'; then ok "a PRD with no §3.1 · §3.4 table → skipped as undecidable (exit 0, a notice)"; else bad "a PRD with no table came out as a defect (exit $rc)" "$ro"; fi
  rc=0; ro=$(bash "$SELF_ABS" --coverage-only --flows "$fx/flow-ok.json" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && <<<"$ro" grep -q 'undecidable'; then ok "no PRD (neither --prd nor the default path) → skipped as undecidable"; else bad "no PRD came out as a defect (exit $rc)" "$ro"; fi
  bash "$SELF_ABS" --scaffold --prd "$fx/prd" > "$t/scaf.json" 2>/dev/null; rc=$?
  if [ "$rc" -eq 0 ] && jq -e '(.flows|length)==4 and ([.flows[].covers[]]|sort)==["F-code","F-label","F-name","FR-001","FR-002","FR-003","FR-004"] and ([.flows[].steps[]|select(.mistake=="wrong" or .mistake=="fix")|.field]|sort)==["F-code","F-code","F-name","F-name"]' "$t/scaf.json" >/dev/null 2>&1; then ok "--scaffold: 4 screens → 4 flows · covers is every PRD id · wrong/fix slots only for the input fields (F-code · F-name) (F-label, display only, has none)"; else bad "the skeleton is off from the PRD (rc $rc)" "$(jq -c '[.flows[]|{id,covers}]' "$t/scaf.json" 2>&1 | head -c 300)"; fi
  rc=0; ro=$(cr "$t/scaf.json") || rc=$?
  if [ "$rc" -eq 1 ] && <<<"$ro" grep -q 'TODO'; then ok "an unfilled skeleton (TODO slots) → exit 1 (it does not run)"; else bad "a skeleton with TODO left passed (exit $rc)" "$ro"; fi

  sec "Pass recognition (--settled — without a browser; a planted forgery must drop out for the intended reason)"
  local sd="$t/ss" h0 h1; mkdir -p "$sd/usage-runs"
  h0=$(jq -c '.flows[0]' "$fx/flow-ok.json" | cksum | awk '{ print $1 }'); h1=$(jq -c '.flows[1]' "$fx/flow-ok.json" | cksum | awk '{ print $1 }')
  printf '2026-12-15T00:00:00Z|F-ok|pass|1|0|0/0|0|desktop:chromium|-|%s|0|0|0|0|r0\n2026-12-15T00:00:00Z|F-ok-back|pass|1|0|0/0|0|desktop:chromium|-|%s|0|0|0|0|r1\n' "$h0" "$h1" > "$sd/usage-test.log"
  jq -n --arg h "$h0" '{id: "F-ok", platform: "desktop:chromium", hash: $h, result: "pass"}' > "$sd/usage-runs/r0.json"
  ro=$(ORANGEKIT_STATE_DIR="$sd" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" 2>"$t/ss.err" | paste -sd ' ' -)
  [ "$ro" = F-ok ] && grep -q 'unattested F-ok-back' "$t/ss.err" && ok "a pass line with no run record (a hand-written line) is not counted and is reported as unattested" || bad "a pass with no record was accepted: $ro" "$(cat "$t/ss.err")"
  jq -n --arg h "$h1" '{id: "F-ok-back", platform: "desktop:chromium", hash: $h, result: "fail"}' > "$sd/usage-runs/r1.json"
  [ "$(ORANGEKIT_STATE_DIR="$sd" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" 2>/dev/null | paste -sd ' ' -)" = F-ok ] && ok "the record's result is fail but only the line says pass — not counted" || bad "a line and a record that disagree were accepted"
  jq '.flows[1].name = "changed flow"' "$fx/flow-ok.json" > "$t/edit1.json"
  jq -n --arg h "$h1" '{id: "F-ok-back", platform: "desktop:chromium", hash: $h, result: "pass"}' > "$sd/usage-runs/r1.json"
  [ "$(ORANGEKIT_STATE_DIR="$sd" bash "$SELF_ABS" --settled --flows "$t/edit1.json" 2>/dev/null | paste -sd ' ' -)" = F-ok ] && ok "changing one flow (F-ok-back) drops only that flow, and the pass of the other flow (F-ok) stays" || bad "the per-flow hashes are off"
  [ -z "$(ORANGEKIT_STATE_DIR="$sd" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" --since 2026-12-16T00:00:00Z 2>/dev/null)" ] && ok "only lines that ran after --since count" || bad "a pass before --since was accepted"
  printf '2026-12-16T00:00:00Z|@recheck|pass|0|0|0/0|0|*|r0|0|0|0|0|0|-\n' >> "$sd/usage-test.log"
  [ "$(ORANGEKIT_STATE_DIR="$sd" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" --since 2026-12-16T00:00:00Z 2>/dev/null)" = "@recheck" ] && ok "a recheck (@recheck pass) after --since makes it print @recheck" || bad "@recheck was not printed"

  local port srv; port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])' 2>/dev/null)
  [ -n "$port" ] || { skip "cannot start a static server (python3) — flow execution unverified"; rm -rf "$t"; return 0; }
  (cd "$fx" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) & srv=$!
  local up=0 k; for k in $(seq 1 30); do curl -fs "http://127.0.0.1:$port/flow-ok.json" >/dev/null 2>&1 && { up=1; break; }; sleep 0.2; done
  [ "$up" -eq 1 ] || { skip "the static server did not come up — flow execution unverified"; kill "$srv" 2>/dev/null; rm -rf "$t"; return 0; }
  local base="http://127.0.0.1:$port/" jo
  rc=0; ro=$(ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --flows "$fx/flow-ok.json" --base "$base" --prd "$fx/prd" --platform desktop --allow-status 501:/api/ --no-sweep --json 2>/dev/null) || rc=$?
  if [ "$rc" -eq 2 ]; then
    skip "flow execution proof unverified — playwright is unavailable" "npm i -D playwright && npx playwright install chromium then run again. It is unverified, not a silent pass."
    kill "$srv" 2>/dev/null; rm -rf "$t"; return 0
  fi

  sec "Happy flow (flow-ok: input → detail → done · 5 mistake paths / name → next → back (input kept))"
  if [ "$rc" -eq 0 ]; then ok "happy flow → exit 0"; else bad "the happy flow came out as a defect (exit $rc)" "$(printf '%s' "$ro" | jq -c '.flows[0]|{stepFail,dead:[.screens[]|select(.dead)|.dead],bad:[.mistakes[]|select(.ok|not)],rt:.runtime}' 2>/dev/null)"; fi
  [ "$(printf '%s' "$ro" | jq -r '.flows[0].screens|length')" = 3 ] && ok "passed 3 screens (input · detail · done)" || bad "the screen count is not 3" "$(printf '%s' "$ro" | jq -c '[.flows[0].screens[].id]')"
  [ "$(printf '%s' "$ro" | jq -r '[.flows[0].mistakes[].kind]|join(",")')" = "wrong,fix,double,back,reload" ] && ok "ran 5 mistake paths (a wrong value · fixing · pressing twice · back · reload)" || bad "the list of mistake paths run is off" "$(printf '%s' "$ro" | jq -c '[.flows[0].mistakes[]|{kind,ok,why}]')"
  [ -s "$(printf '%s' "$ro" | jq -r '.flows[0].contact // empty')" ] && ok "one screen sheet (contact.png) was made" || bad "there is no screen sheet"
  [ "$(awk -F'|' '$2=="F-ok"{print $3}' "$t/st/usage-test.log" 2>/dev/null | tail -1)" = pass ] && ok "summary line: F-ok|pass" || bad "the summary line is missing or not pass" "$(cat "$t/st/usage-test.log" 2>/dev/null)"
  [ "$(awk -F'|' '$2=="F-ok"{print NF}' "$t/st/usage-test.log" | tail -1)" = 15 ] && ok "summary line has 15 cells (the first 9 + hash · waivers · sweep off · not covered · exclusions · run id)" || bad "the summary line is not 15 cells" "$(cat "$t/st/usage-test.log" 2>/dev/null)"
  local lh rid; lh=$(awk -F'|' '$2=="F-ok"{print $10"|"$11"|"$12"|"$13"|"$14}' "$t/st/usage-test.log" | tail -1)
  [ "$lh" = "$(jq -c '.flows[0]' "$fx/flow-ok.json" | cksum | awk '{ print $1 }')|0|3|0|1" ] && ok "summary line hash = the cksum of that flow object · waivers 0 · sweep off 3 (--no-sweep: the screen count) · not covered 0 · PRD exclusions 1" || bad "the trailing cells of the summary line are off: $lh"
  rid=$(awk -F'|' '$2=="F-ok"{print $15}' "$t/st/usage-test.log" | tail -1)
  jq -e '.id == "F-ok" and .result == "pass" and .flow.id == "F-ok" and (.outcome.screens | length) == 3' "$t/st/usage-runs/$rid.json" >/dev/null 2>&1 && ok "run record usage-runs/<run id>.json — flow object · result · 3 screens" || bad "the run record is missing or differs from the line" "$rid $(head -c 300 "$t/st/usage-runs/$rid.json" 2>/dev/null)"
  [ "$(ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" 2>/dev/null | paste -sd ' ' -)" = "F-ok F-ok-back" ] && ok "--settled: 2 passes whose records match" || bad "--settled did not count the passes" "$(ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" 2>&1)"

  sec "--ids · --vars · --setup · --recheck (only some flows with no copy · fill at run time · per-flow setup · random recheck)"
  jq '.flows[1].steps[0].go = "${START}"' "$fx/flow-ok.json" > "$fx/.flow-vars.json"   # put next to the fixture so the relative path (ok/…) is based on the same directory
  rc=0; ORANGEKIT_STATE_DIR="$t/sv" bash "$SELF_ABS" --flows "$fx/.flow-vars.json" --ids F-ok-back --vars '{"START":"ok/form.html"}' --base "$base" --prd "$fx/prd" --platform desktop --no-sweep --json >/dev/null 2>&1 || rc=$?
  lh=$(cut -d'|' -f2,3 "$t/sv/usage-test.log" 2>/dev/null | paste -sd ' ' -)
  [ "$rc" -eq 0 ] && [ "$lh" = "F-ok-back|pass" ] && ok "--ids F-ok-back + --vars START → only that flow ran, \${START} was filled, and it passed" || bad "--ids · --vars are off (exit $rc): $lh" "$(cat "$t/sv/usage-test.log" 2>/dev/null)"
  [ "$(awk -F'|' '{print $10}' "$t/sv/usage-test.log" | tail -1)" = "$(jq -c '.flows[1]' "$fx/.flow-vars.json" | cksum | awk '{ print $1 }')" ] && ok "the hash is taken from the flow before filling (\${START} as is)" || bad "the hash changed to the flow after filling"
  printf '%s\n' '#!/bin/sh' '[ "$1" = F-ok-back ] || exit 3' 'printf %s "{\"vars\":{\"START\":\"ok/form.html\"}}"' > "$t/setup.sh"; chmod +x "$t/setup.sh"
  rc=0; ORANGEKIT_STATE_DIR="$t/sp" bash "$SELF_ABS" --flows "$fx/.flow-vars.json" --setup "$t/setup.sh" --base "$base" --prd "$fx/prd" --platform desktop --no-sweep --json >/dev/null 2>&1 || rc=$?
  lh=$(cut -d'|' -f2,3 "$t/sp/usage-test.log" 2>/dev/null | sort | paste -sd ' ' -)
  [ "$lh" = "F-ok-back|pass F-ok|unverified" ] && ok "--setup: the flow the setup gave values to passes · the flow whose setup failed (F-ok) is unverified — it does not fold into a pass" || bad "--setup is off (exit $rc): $lh" "$(cat "$t/sp/usage-test.log" 2>/dev/null)"
  rm -f "$fx/.flow-vars.json"
  local rro; rc=0; rro=$(ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --recheck 1 --flows "$fx/flow-ok.json" --base "$base" --prd "$fx/prd" --platform desktop --allow-status 501:/api/ --no-sweep 2>&1) || rc=$?
  lh=$(awk -F'|' '$2=="@recheck"{print $3"|"$9}' "$t/st/usage-test.log" | tail -1)
  if [ "$rc" -eq 0 ] && [ "${lh%%|*}" = pass ] && [ -f "$t/st/usage-runs/${lh#pass|}.json" ] && ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --settled --flows "$fx/flow-ok.json" 2>/dev/null | grep -qx '@recheck'; then ok "--recheck 1: re-ran the 1 the script picked and left @recheck pass (memo = that run id) · --settled prints @recheck"; else bad "--recheck is off (exit $rc): $lh" "$rro"; fi

  [ "$(printf '%s' "$ro" | jq -r '.flows[0].viewport.width')" = 1280 ] && ok "a desktop product is used on a desktop screen (1280 wide)" || bad "it is desktop but the viewport is not 1280" "$(printf '%s' "$ro" | jq -c '.flows[0].viewport')"
  [ "$(printf '%s' "$ro" | jq -r '[.flows[1].mistakes[]|select(.kind=="back" and .ok)]|length')" = 1 ] && ok "back (preserve:true) — an app whose previous-screen input remains passes (F-ok-back)" || bad "back failed for an app that keeps the input" "$(printf '%s' "$ro" | jq -c '.flows[1].mistakes')"

  sec "iOS runtime + screen sweep (reusing ui-probe I1~I11)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/st2" bash "$SELF_ABS" --flows "$fx/flow-ok.json" --base "$base" --prd "$fx/prd" --platform ios --allow-status 501:/api/ --json 2>/dev/null) || rc=$?
  if [ "$rc" -eq 2 ]; then skip "iOS WebKit flow execution unverified — no webkit" "npx playwright install webkit then run again. It is unverified, not a silent pass."
  else
    if [ "$rc" -eq 0 ] && [ "$(printf '%s' "$jo" | jq -r '.engine')" = webkit ] && [ "$(printf '%s' "$jo" | jq -r '.device')" = "iPhone 15" ]; then ok "--platform ios → the same flow passes on WebKit + iPhone 15 (0 sweep defects per screen)"; else bad "the iOS runtime flow is off (exit $rc)" "$(printf '%s' "$jo" | jq -c '{engine,device,f:.failedFlows}' 2>/dev/null)"; fi
    [ "$(awk -F'|' '$2=="F-ok"{print $8}' "$t/st2/usage-test.log" | tail -1)" = "ios:webkit" ] && ok "the platform cell of the summary line = ios:webkit" || bad "the platform cell of the summary line is off" "$(cat "$t/st2/usage-test.log" 2>/dev/null)"
    [ "$(printf '%s' "$jo" | jq -r '.flows[0].viewport.width')" = 390 ] && ok "a mobile platform is 390 wide" || bad "it is ios but the viewport is not 390"
    rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/st3" bash "$SELF_ABS" --flows "$fx/flow-pick-ok.json" --base "$base" --platform ios --no-sweep --json 2>/dev/null) || rc=$?
    if [ "$rc" -eq 0 ] && printf '%s' "$jo" | jq -r '.flows[0].note // ""' | grep -q 'Chromium' && awk -F'|' '$2=="F-pick"{print $9}' "$t/st3/usage-test.log" | tail -1 | grep -q 'Chromium'; then ok "on iOS a virtual-authenticator · fake-device flow → only that flow runs in Chromium and it is noted in the summary line (it does not pretend to be webkit)"; else bad "the iOS handling of a Chromium-only flow is off (exit $rc)" "$(printf '%s' "$jo" | jq -c '.flows[0]|{note,stepFail}' 2>/dev/null) $(tail -1 "$t/st3/usage-test.log" 2>/dev/null)"; fi
  fi

  sec "Defect flow (flow-bad — must be blocked for the intended reason)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/st" bash "$SELF_ABS" --flows "$fx/flow-bad.json" --base "$base" --platform desktop --allow-status 501:/api/ --no-sweep --json 2>/dev/null) || rc=$?
  [ "$rc" -eq 1 ] && ok "defect flow → exit 1 (blocked)" || bad "the defect flow gave exit $rc" "$(printf '%s' "$jo" | head -c 200)"
  local r1; r1=$(printf '%s' "$jo" | jq -r '[.flows[0].screens[]|select(.dead)|.dead.type]|join(",")')
  [ "$r1" = "only-disabled" ] && ok "reason check: the dead-end screen = only-disabled (the only controls left are disabled with no reason)" || bad "the dead-end reason is off: ${r1:-none}" "the disabled \"Continue\" of trap.html — it must be only-disabled"
  r1=$(printf '%s' "$jo" | jq -r '[.flows[0].mistakes[]|select(.ok|not)|.kind]|join(",")')
  [ "$r1" = "wrong,double" ] && ok "reason check: the failed mistake paths = wrong (no error visible) · double (saved twice)" || bad "the failed mistake paths are off: ${r1:-none}" "$(printf '%s' "$jo" | jq -c '[.flows[0].mistakes[]|{kind,ok,why}]')"
  printf '%s' "$jo" | jq -r '.flows[0].mistakes[]|select(.kind=="wrong")|.why' | grep -q 'no error is visible anywhere' && ok "the reason of wrong \"no error is visible anywhere\"" || bad "the wrong reason is off"
  printf '%s' "$jo" | jq -r '.flows[0].mistakes[]|select(.kind=="double")|.why' | grep -q 'the same request 2 times' && ok "the reason of double \"the same request 2 times\"" || bad "the double reason is off"
  r1=$(printf '%s' "$jo" | jq -r '[.flows[1].screens[]|select(.dead)|.dead.type]|join(",")')
  [ "$r1" = "no-controls" ] && ok "reason check: a screen with only a notice = no-controls (there is nothing to do)" || bad "the reason of the blank sub-screen is off: ${r1:-none}"
  [ "$(awk -F'|' '$2=="F-bad"{print $3}' "$t/st/usage-test.log" | tail -1)" = fail ] && ok "summary line: F-bad|fail" || bad "the F-bad summary line is not fail"
  r1=$(printf '%s' "$jo" | jq -r '[.flows[2].mistakes[]|select(.ok|not)|.kind]|join(",")')
  if [ "$r1" = back ] && printf '%s' "$jo" | jq -r '.flows[2].mistakes[0].why' | grep -q 'the input typed on the previous screen disappeared'; then ok "reason check: back (preserve) — fails if the input (n) of the **previous screen** you came back to is empty (F-bad-back)"; else bad "the loss of previous-screen input was not detected: ${r1:-none}" "$(printf '%s' "$jo" | jq -c '.flows[2].mistakes')"; fi
  r1=$(printf '%s' "$jo" | jq -r '[.flows[3].mistakes[]|select(.ok|not)|.kind]|join(",")')
  if [ "$r1" = wrong ] && printf '%s' "$jo" | jq -r '.flows[3].mistakes[0].why' | grep -q 'no error text is visible (aria-invalid'; then ok "reason check: wrong — fails if there is only aria-invalid · a red border and no error text (F-bad-silent)"; else bad "an error with no text passed: ${r1:-none}" "$(printf '%s' "$jo" | jq -c '.flows[3].mistakes')"; fi

  sec "Judged by the screen · re-entering · real conditions (flow-reenter — blocked for the intended reason, and the fixed app passes)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/sre" bash "$SELF_ABS" --flows "$fx/flow-reenter.json" --base "$base" --platform desktop --allow-status 501:/api/ --no-sweep --json 2>/dev/null) || rc=$?
  r1=$(printf '%s' "$jo" | jq -r '[.flows[]|"\(.id)=" + ([(.auto[]|select(.ok|not)|.kind)]|join("+"))]|join(",")' 2>/dev/null)
  [ "$rc" -eq 1 ] && [ "$r1" = "F-re-ok=,F-re-bad=silent-reject+reenter:reload,F-re-nodouble=double,F-re-insecure=,F-re-video=,F-re-lock=,F-re-lockbad=reenter:reload+reenter:reopen" ] && ok "automatic judgments: an app that says the rejection · an app that keeps the finished state pass · only a silent rejection + a tutorial that comes back on reload · a missing press-twice are blocked" || bad "the automatic judgments are off (exit $rc): $r1" "$(printf '%s' "$jo" | jq -c '[.flows[]|{id,auto,stepFail}]' 2>/dev/null | head -c 600)"
  printf '%s' "$jo" | jq -r '.flows[1].auto[]|select(.kind=="silent-reject")|.why' | grep -q 'the server rejected it (501 POST /api/send) but nothing changed on the screen' && ok "reason match: a rejection let through by --allow-status (501) still needs a screen reaction" || bad "the reason of the silent rejection is off"
  printf '%s' "$jo" | jq -r '.flows[1].auto[]|select(.kind=="reenter:reload")|.why' | grep -q 'shows "Tutorial guide", which the flow made disappear, again' && ok "reason match: what the flow made disappear (expect.absent) shows again after a reload" || bad "the reason of re-entering is off"
  [ "$(printf '%s' "$jo" | jq -r '[.flows[0].auto[].kind]|join(",")')" = "reenter:back,reenter:reload,reenter:reopen" ] && ok "at the end of every flow it goes back · reloads · reopens automatically (back first — so back never sees an app a reload locked again)" || bad "the three re-entering checks did not run" "$(printf '%s' "$jo" | jq -c '.flows[0].auto')"
  [ "$(awk -F'|' '$2=="F-re-ok"{print $3}' "$t/sre/usage-test.log" | tail -1)" = pass ] && ok "requests that fail while the offline mistake path cuts the network on purpose are not counted as defects (F-re-ok passes)" || bad "the offline test counted the requests it cut on purpose as failures" "$(printf '%s' "$jo" | jq -c '.flows[0]|del(.screens)' 2>/dev/null | head -c 500)"
  printf '%s' "$jo" | jq -r '.flows[5].auto[]|select(.kind=="reenter:reload")|.note // ""' | grep -q 'the plan says so: X-06' && ok "reason check: what the plan says comes back (expect.returns + basis) is skipped only on that re-entry and the basis is kept (back is still judged)" || bad "the basis of expect.returns was not kept" "$(printf '%s' "$jo" | jq -c '.flows[5].auto' 2>/dev/null)"
  printf '%s' "$jo" | jq -r '.flows[6].auto[]|select(.ok|not)|.why' | grep -q 'configuration error: .*why (the plan' && ok "reason check: expect.returns with no basis (why) is blocked as a configuration error" || bad "returns with no basis passed" "$(printf '%s' "$jo" | jq -c '.flows[6].auto' 2>/dev/null)"
  lh=$(awk -F'|' '$2=="F-re-insecure"{print $3"|"$9}' "$t/sre/usage-test.log" | tail -1)
  if [ "${lh%%|*}" = unverified ] && <<<"$lh" grep -q 'not a secure connection'; then ok "a flow that uses location on an address that is not a secure connection is unverified, not a pass (reason: secure connection)"; else bad "a pass under non-secure conditions was not folded: $lh"; fi
  rc=0; ORANGEKIT_STATE_DIR="$t/sre2" bash "$SELF_ABS" --flows "$fx/flow-reenter.json" --ids F-re-insecure --base "$base" --platform desktop --no-sweep --json >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] && ok "with only unverified flows, exit 2 (no defect, but not a pass)" || bad "only unverified flows but exit $rc"
  [ "$(awk -F'|' '$2=="F-re-video"{print $3}' "$t/sre/usage-test.log" | tail -1)" = pass ] && ok "env.video — the video the flow gave (a red-screen y4m) becomes the camera input (states reachable only with a face · a pulse wave can be tested)" || bad "the video the flow gave did not reach the camera" "$(printf '%s' "$jo" | jq -c '.flows[4].stepFail' 2>/dev/null)"

  sec "Non-text inputs · environment inputs (choice · webview slider · photo upload · location · virtual authenticator)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/stp" bash "$SELF_ABS" --flows "$fx/flow-pick-ok.json" --base "$base" --platform desktop --no-sweep --json 2>/dev/null) || rc=$?
  r1=$(printf '%s' "$jo" | jq -r '[.flows[0].mistakes[]|"\(.kind):\(.ok)"]|join(",")' 2>/dev/null)
  if [ "$rc" -eq 0 ] && [ "$r1" = "wrong:true,fix:true,wrong:true,fix:true" ]; then ok "wrong/fix (steps) on choice cards · a slider inside a webview (iframe) · photo upload · location (env + geo) · virtual authenticator → pass"; else bad "the normal flow for non-text inputs failed (exit $rc): $r1" "$(printf '%s' "$jo" | jq -c '.flows[0]|{stepFail,m:[.mistakes[]|select(.ok|not)]}' 2>/dev/null)"; fi
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/stp" bash "$SELF_ABS" --flows "$fx/flow-pick-bad.json" --base "$base" --platform desktop --no-sweep --json 2>/dev/null) || rc=$?
  r1=$(printf '%s' "$jo" | jq -r '.flows[0].mistakes|map(.why)|join("\n")' 2>/dev/null)
  if [ "$rc" -eq 1 ] && <<<"$r1" grep -q 'no error is visible anywhere for a wrong action' && <<<"$r1" grep -q 'the result did not change' && [ "$(<<<"$r1" grep -c 'configuration error')" = 2 ]; then ok "reason check: stops silently (wrong) · picking again changes nothing (fix) · empty steps · fix with no expect (configuration error 2)"; else bad "the defects for non-text inputs were not blocked for the intended reason (exit $rc)" "$r1"; fi
  printf '%s' "$jo" | jq -r '.flows[1].stepFail.why // ""' | grep -q 'Uploaded: photo.png' && ok "reason check: a screen that ignores the uploaded photo → step fails (\"Uploaded\" never appears)" || bad "a screen that ignores the uploaded file passed" "$(printf '%s' "$jo" | jq -c '.flows[1]' 2>/dev/null | head -c 300)"
  # The config goes as a file (@path) — the runner starts even when a single argument would exceed 128KiB (Linux argument limit · run10)
  jq -n --arg pad "$(head -c 140000 /dev/zero | tr '\0' 'x')" '{flows:[],base:"about:blank",out:"'"$t"'/big",pad:$pad}' > "$t/big.json"
  ro=$(node "$RUNNER" "@$t/big.json" 2>/dev/null); <<<"$ro" grep -q '"undecidable":null' && ok "a 140KB config is received as a file and the runner starts" || bad "the runner could not read a large config passed as a file" "$(printf '%s' "$ro" | head -c 200)"

  sec "Hands — does a person reach it (a locked screen · a fixed height · a cover are blocked; a draggable screen · an inner scroll shell · full screen · a modal pass)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/sr" bash "$SELF_ABS" --flows "$fx/flow-reach-ok.json" --base "$base" --platform desktop --no-sweep --json 2>/dev/null) || rc=$?
  [ "$rc" -eq 0 ] && ok "a draggable screen · an inner scroll shell · full screen · a modal over a locked body → a person reaches them and it passes (no false positive)" || bad "a reachable screen came out as a defect (exit $rc)" "$(printf '%s' "$jo" | jq -c '.flows[0]|{stepFail,dead:[.screens[]|.dead]}' 2>/dev/null)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/sr" bash "$SELF_ABS" --flows "$fx/flow-reach-ok.json" --base "$base" --platform android --no-sweep --json 2>/dev/null) || rc=$?
  [ "$rc" -eq 0 ] && ok "the same flow on Android (touch · finger drag) → passes" || bad "a reachable screen came out as a defect in a touch context (exit $rc)" "$(printf '%s' "$jo" | jq -c '.flows[0]|{stepFail,dead:[.screens[]|.dead]}' 2>/dev/null)"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/sr" bash "$SELF_ABS" --flows "$fx/flow-reach-bad.json" --base "$base" --platform desktop --no-sweep --json 2>/dev/null) || rc=$?
  [ "$rc" -eq 1 ] && ok "a flow with unreachable screens → exit 1" || bad "unreachable screens gave exit $rc" "$(printf '%s' "$jo" | head -c 200)"
  r1=$(printf '%s' "$jo" | jq -r '.flows[0]|[.screens[0].dead.type, (.screens[0].dead.why|test("Unreachable: 「Continue」.*scroll locked: body overflow hidden")), (.stepFail.why|test("Unreachable.*scroll locked")), (.screens[0].waived == null)]|join(",")')
  [ "$r1" = "unreachable,true,true,true" ] && ok "reason check: scroll locked → dead-end type unreachable · \"Unreachable … scroll locked: body overflow hidden\" · the pressing step is blocked for the same reason · not waived by deadEndOk" || bad "the reason for the locked screen is off: $r1" "$(printf '%s' "$jo" | jq -c '.flows[0]|{stepFail,dead:.screens[0].dead}')"
  r1=$(printf '%s' "$jo" | jq -r '.flows[1]|[.screens[0].dead.type, (.screens[0].dead.why|test("^At screen height 600 it is unreachable \\(visible at 800\\): 「Next」 y [0-9]+ — the height is fixed to the design dimensions$")), (.stepFail == null)]|join(",")')
  [ "$r1" = "unreachable,true,true" ] && ok "reason check: unreachable only at the lower height (600) — passes at the default height (800) · \"the height is fixed to the design dimensions\"" || bad "the reason for the fixed-height screen is off: $r1" "$(printf '%s' "$jo" | jq -c '.flows[1].screens[0].dead')"
  r1=$(printf '%s' "$jo" | jq -r '.flows[2]|[(.stepFail.why|test("Covered: 「Save」 has <div#ov> at its position")), ([.screens[]|select(.dead)]|length)]|join(",")')
  [ "$r1" = "true,0" ] && ok "reason check: a button covered by a transparent overlay → \"Covered: … has <div#ov> at its position\" (Playwright's auto-wait · scrolling does not cover for it)" || bad "the reason for the covered button is off: $r1" "$(printf '%s' "$jo" | jq -c '.flows[2].stepFail')"
  [ "$(awk -F'|' '$2=="F-reach-locked"{print $3"|"$5}' "$t/sr/usage-test.log" | tail -1)" = "fail|1" ] && ok "summary line: F-reach-locked|fail · dead-end count cell 5 = 1 (the flow fails through the existing cell — 14 cells · gate unchanged)" || bad "the summary line is off" "$(grep reach "$t/sr/usage-test.log")"
  rc=0; jo=$(ORANGEKIT_STATE_DIR="$t/sr" bash "$SELF_ABS" --flows "$fx/flow-reach-bad.json" --base "$base" --platform android --no-sweep --json 2>/dev/null) || rc=$?
  r1=$(printf '%s' "$jo" | jq -r '.flows[1].screens[0].dead.why' | grep -c '^At screen height 667 it is unreachable (visible at 844)')
  [ "$rc" -eq 1 ] && [ "$r1" = 1 ] && ok "mobile (Android) is lowered to 667 — a fixed height that is visible at 844 and unreachable only at 667 is caught" || bad "the mobile two-height verdict is off (exit $rc)" "$(printf '%s' "$jo" | jq -c '.flows[1].screens[0].dead')"
  # the real drag (wheel · finger) and the decision rule (for mobile WebKit) must give the same verdict on every scroll fixture — if the rule is wrong, the WebKit verdict is false
  local eq hl; eq=$(HANDS="$HERE/usage-test.browser.mjs" BASE="$base" TOOLS="$TOOLS_DIR" node --input-type=module -e '
    import { createRequire } from "node:module"; import { pathToFileURL } from "node:url";
    let pw = null; for (const r of [process.cwd(), process.env.TOOLS]) { try { const m = await import(pathToFileURL(createRequire(r + "/x.cjs").resolve("playwright")).href); pw = m.chromium ? m : m.default; break; } catch {} }
    if (!pw) { console.log("NOPW"); process.exit(0); }
    const H = await import(pathToFileURL(process.env.HANDS).href); const b = await pw.chromium.launch({ headless: true });
    const { defaultBrowserType, viewport, screen, ...px } = pw.devices["Pixel 7"];
    const cases = [["ok/long.html", "#go", true], ["ok/shell.html", "#go", true], ["ok/fullscreen.html", "#shot", true], ["ok/modal.html", "#ok", true], ["bad/locked.html", "#go", false], ["bad/fixed874.html", "#next", false], ["bad/pannone.html", "#go", false, true]];
    let n = 0, bad = [];
    for (const mobile of [true, false]) for (const [f, sel, want, mo] of cases) {
      if (mo && !mobile) continue;
      const ctx = await b.newContext(mobile ? { ...px, viewport: { width: 390, height: 667 } } : { viewport: { width: 1280, height: 600 } }); const got = [];
      for (const rule of [false, true]) { const pg = await ctx.newPage(); await pg.goto(process.env.BASE + f); got.push((await H.reach(pg, pg.locator(sel).first(), { rule, timeout: 4000 })).ok); await pg.close(); }
      n++; if (got[0] !== got[1] || got[0] !== want) bad.push((mobile ? "mobile " : "desktop ") + f + " drag=" + got[0] + " rule=" + got[1] + " expected=" + want);
      await ctx.close();
    }
    await b.close(); console.log(bad.length ? "BAD " + bad.join(" ; ") : "OK " + n);' 2>&1)
  case "$eq" in OK*) ok "gesture = rule: on ${eq#OK } scroll fixtures (mobile touch · desktop wheel × draggable screen · shell · full screen · modal · locked · fixed height · touch-action none) a real drag and the decision rule give the same verdict" ;; NOPW*) skip "gesture = rule proof unverified — playwright cannot be resolved" ;; *) bad "the gesture and the decision rule have diverged" "$eq" ;; esac
  hl=$(cat "$HERE/usage-test.browser.mjs" "$HERE/ui-probe.browser.mjs" | awk '/^\/\/ ═══ hands start/{h=1;next} /^\/\/ ═══ hands end/{h=0;next} !h' | grep -cE '\.fill\(|\.click\(|\.check\(|scrollIntoViewIfNeeded|window\.scrollTo')
  [ "$hl" -eq 0 ] && ok "0 direct actions outside the hands — .fill( · .click( · .check( · scrollIntoViewIfNeeded · window.scrollTo are not outside the \"hands\" block (both runners)" || bad "direct actions outside the hands: ${hl}" "$(cat "$HERE/usage-test.browser.mjs" "$HERE/ui-probe.browser.mjs" | awk '/^\/\/ ═══ hands start/{h=1;next} /^\/\/ ═══ hands end/{h=0;next} !h' | grep -nE '\.fill\(|\.click\(|\.check\(|scrollIntoViewIfNeeded|window\.scrollTo' | head -5)"

  sec "Waivers · sweep-off show in the summary line"
  printf '{"flows":[{"id":"F-w","name":"An intended dead-end screen","steps":[{"go":"bad/trap.html"},{"screen":"Terminus","root":false,"sweep":false,"deadEndOk":"an intended terminus screen (fixture)"}]}]}' > "$t/w.json"
  rc=0; ORANGEKIT_STATE_DIR="$t/stw" bash "$SELF_ABS" --flows "$t/w.json" --base "$base" --platform desktop --json >/dev/null 2>&1 || rc=$?
  lh=$(awk -F'|' '$2=="F-w"{print $3"|"$11"|"$12"|"$13}' "$t/stw/usage-test.log" | tail -1)
  [ "$rc" -eq 0 ] && [ "$lh" = "pass|1|1|0" ] && ok "1 deadEndOk · 1 sweep:false are left in the summary line (visible even when it passes)" || bad "the waiver · sweep-off counts are off (exit $rc): $lh" "$(cat "$t/stw/usage-test.log" 2>/dev/null)"

  sec "Multiple platforms (the PRD declares iOS and Android → both run)"
  mkdir -p "$t/mp/dev/docs/prd"; printf '# PRD\nTarget platform: iOS and Android\n' > "$t/mp/dev/docs/prd/p.md"
  rc=0; ( cd "$t/mp" && CLAUDE_PROJECT_DIR="$t/mp" ORANGEKIT_STATE_DIR="$t/stm" bash "$SELF_ABS" --flows "$fx/flow-ok.json" --base "$base" --allow-status 501:/api/ --no-sweep --json >/dev/null 2>&1 ) || rc=$?
  lh=$(awk -F'|' '$2=="F-ok"{split($8,a,":"); print a[1]}' "$t/stm/usage-test.log" 2>/dev/null | sort | tr '\n' ' ')
  [ "$rc" -le 1 ] && [ "$lh" = "android ios " ] && ok "auto + \"iOS and Android\" → the lines of F-ok are left for both platforms, android · ios" || bad "it did not run for each declared platform (exit $rc): \"${lh}\"" "$(cat "$t/stm/usage-test.log" 2>/dev/null)"
  rc=0; ( cd "$t/mp" && CLAUDE_PROJECT_DIR="$t/mp" ORANGEKIT_STATE_DIR="$t/stm2" bash "$SELF_ABS" --flows "$fx/flow-ok.json" --base "$base" --platform android --allow-status 501:/api/ --no-sweep --json >/dev/null 2>&1 ) || rc=$?
  [ "$(awk -F'|' '$2=="F-ok"{print $9}' "$t/stm2/usage-test.log" | tail -1 | grep -c 'unverified.*ios')" = 1 ] && ok "if the explicit platform is narrower than the declaration, the ios that was not run is left as an unverified memo" || bad "the platform that was not run is not in the memo" "$(cat "$t/stm2/usage-test.log" 2>/dev/null)"

  sec "Classifier unit (no browser)"
  local cr; cr=$(node --input-type=module -e '
    import { classifyDeadEnd as c } from "'"$HERE"'/usage-test.browser.mjs";
    const st=(e,d,r,b,n)=>({controls:{enabled:e,disabled:d,disabledWithReason:r},back:b?["Back"]:[],nav:!!n});
    const o=[c(st(0,0,0,0,0),{root:true})?.type,c(st(0,2,0,0,0),{root:true})?.type,c(st(0,2,2,0,0),{root:true})?.type??"ok",c(st(3,0,0,0,0),{root:false})?.type,c(st(3,0,0,1,0),{root:false})?.type??"ok",c(st(3,0,0,0,1),{root:false})?.type??"ok",c(st(3,0,0,0,0),{root:true})?.type??"ok"];
    console.log(o.join(","));' 2>&1)
  [ "$cr" = "no-controls,only-disabled,ok,no-way-back,ok,ok,ok" ] && ok "dead-end classification: 0 controls · only disabled with no reason · disabled with a reason passes · no way back · back/nav/root pass" || bad "the classifier is off: $cr"

  kill "$srv" 2>/dev/null; wait "$srv" 2>/dev/null; rm -rf "$t"
  printf "\n────────────────────────────────────────────\n  passed %s · warnings %s · failed %s\n\n" "$PASS" "$WARN" "$FAIL"
  [ "$FAIL" -gt 0 ] && return 1
  return 0
}

if [ "$MODE" = selftest ]; then run_self_test; exit $?; fi

command -v jq >/dev/null 2>&1 || undecidable "jq is missing" "install jq"
if [ "$MODE" = scaffold ]; then scaffold; exit $?; fi
[ -n "$FLOWS" ] || { printf '%s\n' "--flows is required (see --help)" >&2; exit 2; }
[ -f "$FLOWS" ] || undecidable "the flow file is missing: $FLOWS" "make a skeleton from the PRD: usage-test.sh --scaffold --prd <PRD> > dev/active/<task>/usage-flows.json (SKILL.md \"Usage test\")"
jq -e '.flows|type=="array"' "$FLOWS" >/dev/null 2>&1 || undecidable "the flow file format is wrong (a .flows array is needed): $FLOWS"
[ "$(num "$(jq -r '.flows|length' "$FLOWS")")" -ge 1 ] || undecidable "there are no flows at all — nothing was tested, so it is not reported as a pass" "make a flow for each screen of PRD §3.1 (--scaffold)"

FH_MAP=$(flow_hashes)
sel_ids() { if [ -n "$IDS" ]; then tr ',' '\n' <<<"$IDS" | grep -v '^$'; else cut -f1 <<<"$FH_MAP"; fi; }
if [ "$MODE" = settled ]; then settled; exit 0; fi
_unk=$(sel_ids | grep -vxFf <(cut -f1 <<<"$FH_MAP") | tr '\n' ' '); _unk=${_unk% }; [ -z "$_unk" ] || { printf 'ids not in the flow file: %s\n' "$_unk" >&2; exit 2; }
jq -e 'type == "object"' <<<"$VARS" >/dev/null 2>&1 || { printf '%s\n' "--vars must be a JSON object (or a file of one)" >&2; exit 2; }
if [ "$MODE" = recheck ]; then
  # Recheck — picked **by the script** at random from the flows counted as passes (there is no person who picks). If it fails on the re-run, the new line becomes the latest and the flow drops out of the passes
  _st=$(settled 2>/dev/null | grep -vx '@recheck'); _sn=$(grep -c . <<<"$_st")
  [ "$_sn" -gt 0 ] || { printf 'there are no passing flows to run again — run the flows and make them pass first\n' >&2; exit 2; }
  [ "$RECHECK_N" -gt 0 ] || { RECHECK_N=$(( (_sn + 9) / 10 )); [ "$RECHECK_N" -ge 5 ] || RECHECK_N=5; }
  IDS=$(awk 'BEGIN { srand() } { print rand() "\t" $0 }' <<<"$_st" | sort | cut -f2 | head -n "$RECHECK_N" | paste -sd ',' -)
  printf 'recheck: %s of %s passes — %s\n' "$(tr ',' '\n' <<<"$IDS" | grep -c .)" "$_sn" "$IDS"
fi

coverage_check
if [ "$MODE" = coverage ]; then
  cov_print; [ "$COV_UNCOV" -gt 0 ] || [ "$COV_TODO" -gt 0 ] && exit 1
  exit 0
fi
[ -n "$BASE" ] || { printf '%s\n' "--base is required (see --help)" >&2; exit 2; }
command -v node >/dev/null 2>&1 || undecidable "node is missing" "install Node.js 18+"
[ -f "$RUNNER" ] || undecidable "the runner is missing: $RUNNER"
# An unfilled skeleton is not run — a step whose selector is "TODO…" can only end in failure and leaves no summary line, so the stop gate does not count those ids as covered
if [ "$COV_TODO" -gt 0 ]; then cov_print; printf '\nFill in the TODO slots of the skeleton and run again.\n'; exit 1; fi

# Platforms to test — the one if explicit, with auto every one the PRD declares ("iOS and Android" is both · desktop too if desktop is declared)
PL_ARGS=(); [ -n "$PLATFORM_OPT" ] && PL_ARGS=(--platform "$PLATFORM_OPT")
PLATFORMS=$(bash "$PROBE" --print-platforms ${PL_ARGS[@]+"${PL_ARGS[@]}"} 2>/dev/null) || PLATFORMS=""
for PLATFORM in $PLATFORMS; do case "$PLATFORM" in ios|android|desktop) ;; *) undecidable "the platform cannot be decided (--platform ios|android|desktop|auto)" ;; esac; done
[ -n "$PLATFORMS" ] || undecidable "the platform cannot be decided (--platform ios|android|desktop|auto)"
# If the explicit platform is narrower than the PRD declaration, what was not run is left in the memo (there is no line for a platform that was not run)
DECLARED=$(bash "$PROBE" --print-platforms 2>/dev/null) || DECLARED=""
UNRUN=""; for _d in $DECLARED; do case " $PLATFORMS " in *" $_d "*) ;; *) UNRUN="${UNRUN:+$UNRUN }$_d" ;; esac; done
UNRUN_MEMO=""; [ -n "$UNRUN" ] && UNRUN_MEMO="unverified: the platform(s) the PRD declares, ${UNRUN}, were not tested in this run"

if [ -z "$OUT" ]; then
  OUT="$STATE_DIR/usage-test/$(date -u +%Y%m%dT%H%M%SZ)"; mkdir -p "$OUT" 2>/dev/null
  ls -1d "$STATE_DIR"/usage-test/*/ 2>/dev/null | sort -r | tail -n +6 | while IFS= read -r old; do rm -rf "$old"; done
else mkdir -p "$OUT" 2>/dev/null; fi
[ -n "$REPORT" ] || REPORT="$OUT/usage-report.md"
mkdir -p "$(dirname "$REPORT")" 2>/dev/null
[ "$JSON_ONLY" -eq 1 ] || cov_print

run_once() {   # $1 flow id list $2 values to fill $3 storageState — one run of the runner (ENGINE · PLATFORM come from the caller). Undecidable is exit 2
  local rrc=0
  run_runner "$FLOWS" "$BASE" "$OUT/$PLATFORM" "$PLATFORM" "$ENGINE" "$1" "$2" "$3" || rrc=$?
  [ -n "$RESULT" ] || undecidable "the runner produced no result (node $(node --version 2>/dev/null))"
  if [ "$rrc" -eq 2 ] || ! <<<"$RESULT" grep -q '"undecidable":null'; then
    undecidable "$(printf '%s' "$RESULT" | jq -r '.undecidable // "reason unknown"')" "$(printf '%s' "$RESULT" | jq -r '.hint // empty')"
  fi
  return 0
}
run_platform() {   # $1 platform — one test of one platform. Undecidable is exit 2
  local PLATFORM="$1" ENGINE=chromium UNV="$UNRUN_MEMO" prc=0 pj SW=""
  [ "$PLATFORM" = ios ] && ENGINE=webkit
  # Browser preparation — ui-probe does the self-install too (one about:blank). If webkit is missing in the end, an explicit ios is unverified (exit 2), and auto falls back to Chromium + the iPhone device description and leaves a memo
  pj=$(ORANGEKIT_STATE_DIR="$STATE_DIR" bash "$PROBE" --url about:blank --viewport mobile --interaction off --quality off --platform "$PLATFORM" --json 2>/dev/null) || prc=$?
  if [ "$prc" -eq 2 ]; then
    if <<<"$pj" grep -q '"undecidable":"webkit'; then
      [ "$PLATFORM_OPT" = ios ] && undecidable "no webkit — the usage test in iOS Safari could not be done" "no webkit — npx playwright install webkit (on Linux add --with-deps)"
      ENGINE=chromium; UNV="${UNV:+$UNV · }unverified: no iOS WebKit — tested with Chromium + the iPhone device description (iOS Safari's own behaviour is not judged). Install: npx playwright install webkit"
    else undecidable "the browser cannot be used: $(printf '%s' "$pj" | jq -r '.undecidable // "reason unknown"' 2>/dev/null)" "npm i -D playwright && npx playwright install chromium"; fi
  fi
  RESULT=""
  if [ -z "$SETUP" ]; then run_once "$IDS" "$VARS" "$STATE"
  else   # per flow: setup → run only that flow (a fresh account · a one-time token). The results are gathered into one bundle and given in the same report
    local acc="[]" fid so
    while IFS= read -r fid; do
      so=$(USAGE_PLATFORM="$PLATFORM" sh -c "$SETUP"' "$1"' sh "$fid" 2>/dev/null) && jq -e 'type == "object"' <<<"$so" >/dev/null 2>&1 \
        || { unv_line "$fid" "setup (--setup) failed — the flow was not run" "$(awk -F'\t' -v i="$fid" '$1 == i { print $2; exit }' <<<"$FH_MAP")"; printf '  %ssetup failed: %s — unverified%s\n' "$C_Y" "$fid" "$C_0"; continue; }
      RESULT=""; run_once "$fid" "$(jq -c --argjson b "$VARS" '$b + (.vars // {})' <<<"$so")" "$(jq -r --arg s "$STATE" '.state // $s' <<<"$so")"
      acc=$(printf '%s' "$RESULT" | jq -c --argjson a "$acc" '$a + .flows')
    done < <(sel_ids)
    RESULT=$(jq -nc --argjson f "$acc" '{flows: $f, undecidable: null}')
  fi
  [ "$SWEEP" -eq 1 ] && SW=$(sweep_screens "$RESULT" "$PLATFORM")
  if [ "$JSON_ONLY" -eq 1 ]; then
    report "$RESULT" "$SW" "$PLATFORM:$ENGINE" "$UNV" >/dev/null
    printf '%s' "$RESULT" | jq -c --arg u "$UNV" --argjson f "$USAGE_FAILED" --argjson c "$COV_UNCOV" --argjson v "$USAGE_UNV" '. + {unverified: $u, failedFlows: $f, uncovered: $c, unverifiedFlows: $v}'
    return 0
  fi
  printf '\nUsage test — platform %s(%s)%s\n' "$PLATFORM" "$ENGINE" "$([ -n "$UNV" ] && printf ' · %s' "$UNV")"
  report "$RESULT" "$SW" "$PLATFORM:$ENGINE" "$UNV"
  return 0
}
NFLOWS=$(jq -r '.flows|length' "$FLOWS")
for PLATFORM in $PLATFORMS; do run_platform "$PLATFORM"; done
if [ "$MODE" = recheck ]; then
  _rr=pass; [ "$USAGE_FAILED" -eq 0 ] && [ "$COV_UNCOV" -eq 0 ] && [ "$USAGE_UNV" -eq 0 ] || _rr=fail
  printf '%s|@recheck|%s|0|0|0/0|0|*|%s|%s|0|0|%s|%s|-\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$_rr" "${RUN_IDS:--}" "$(cksum < "$FLOWS" | awk '{ print $1 }')" "$COV_UNCOV" "$COV_EXC" >> "$LOG" 2>/dev/null || true
fi
[ "$JSON_ONLY" -eq 1 ] || printf "\n────────────────────────────────────────────\n  flows %s · platforms %s · failed %s · not covered %s · report %s\n\n" "$NFLOWS" "$PLATFORMS" "$USAGE_FAILED" "$COV_UNCOV" "$REPORT"
{ [ "$USAGE_FAILED" -gt 0 ] || [ "$COV_UNCOV" -gt 0 ]; } && exit 1
[ "$USAGE_UNV" -gt 0 ] && exit 2   # a flow that ran under conditions different from the real service — no defect, but not a pass either
exit 0
