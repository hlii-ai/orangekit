#!/bin/bash
# skills/orangekit-feedback/scripts/drafts.sh — the queue of bug reports session-brief drafts from orangekit hook errors
#
# session-brief writes one draft per new hook error into <project>/.claude/.orangekit/feedback-drafts/<id>.md and never
# drafts an error again once its file sits in sent/ or dismissed/. Moving a draft is this script's job, not an ad-hoc
# `mkdir`/`mv` by the model: Claude Code guards direct writes under .claude/, so the move stalled on a permission it
# could not get (measured in a real session — the draft stayed queued after "Dismiss").
#
#   drafts.sh list                         one line per queued draft: <id><TAB><title>
#   drafts.sh show <id>                    print one draft
#   drafts.sh mark <id> sent|dismissed     move it out of the queue
#   drafts.sh classify <lessons.md>        one line per `interaction-default` lesson: <kind><TAB><key>
#                                          kind = id (catalog id) | new (`new: name`) | unknown | none (no type line) | nocatalog
#   drafts.sh lessons-draft <lessons.md>   queue one proposal draft per id/new lesson that has no draft, sent or dismissed
#                                          marker yet (session-brief calls this); prints the new titles, nothing when none
#   drafts.sh --self-test
#
# Element type key = a catalog id (guides/catalog/INDEX.md, or $ORANGEKIT_CATALOG_INDEX). A free-text type maps to its id through
# the INDEX item table: the id, the Item cell (with and without its parenthesis) and an optional alias column (header Keywords /
# aliases, separated by , ; · or 、). Compared as bytes under LC_ALL=C, ASCII case-insensitive — never locale-dependent.
# Only the type and the Correction/Lesson lines reach a draft: the Situation line and the title carry project detail and are not copied.
#
# Ids are the numeric names session-brief gives (cksum of the error line) — anything else is refused, so a path
# cannot leave the drafts folder. Exit codes: 0 ok · 1 not found / nothing queued · 2 bad usage

set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CATALOG="${ORANGEKIT_CATALOG_INDEX:-$PLUGIN_ROOT/guides/catalog/INDEX.md}"
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
FD="${ORANGEKIT_STATE_DIR:-$ROOT/.claude/.orangekit}/feedback-drafts"

_id_ok() { case "${1:-}" in ''|*[!0-9]*) printf 'not a draft id: %s (digits only)\n' "${1:-}" >&2; return 1 ;; esac; return 0; }

cmd_list() {
  local f n=0
  for f in "$FD"/*.md; do
    [ -f "$f" ] || continue
    printf '%s\t%s\n' "$(basename "$f" .md)" "$(sed -n '1s/^# //p' "$f")"; n=$((n+1))
  done
  [ "$n" -gt 0 ] || { printf 'no drafted reports in %s\n' "$FD" >&2; return 1; }
  return 0
}

cmd_show() {
  _id_ok "${1:-}" || return 2
  [ -f "$FD/$1.md" ] || { printf 'no queued draft %s\n' "$1" >&2; return 1; }
  cat "$FD/$1.md"
}

cmd_mark() {
  _id_ok "${1:-}" || return 2
  case "${2:-}" in sent|dismissed) ;; *) printf 'mark <id> sent|dismissed\n' >&2; return 2 ;; esac
  [ -f "$FD/$1.md" ] || { printf 'no queued draft %s\n' "$1" >&2; return 1; }
  mkdir -p "$FD/$2" && mv "$FD/$1.md" "$FD/$2/$1.md" || { printf 'could not move %s\n' "$1" >&2; return 1; }
  printf 'draft %s → %s/ (it will not be drafted again)\n' "$1" "$2"
}

# One line per interaction-default entry of lessons.md: <kind>\t<key>\t<evidence (lines joined by \001)>. Every comparison is a
# LC_ALL=C byte comparison — if a Korean alias matched differently per locale, the same record would get a different verdict per environment.
_classify_raw() {
  local lf="$1" cat="$CATALOG"
  [ -f "$cat" ] || cat=/dev/null
  LC_ALL=C awk -v hascat="$([ "$cat" = /dev/null ] && echo 0 || echo 1)" '
    function trim(x) { gsub(/`/, "", x); sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x); return x }
    function put(k, id) { k = tolower(trim(k)); if (k != "" && !(k in map)) map[k] = id }
    function flush(   kind, key, low) {
      if (!on) return
      key = t; low = tolower(key)
      if (key == "") { kind = "none" }
      else if (low ~ /^new:/) { key = trim(substr(key, 5)); if (key == "") kind = "unknown"; else { kind = "new"; key = "new: " key } }
      else if (low in map) { kind = "id"; key = map[low] }
      else if (!hascat) { kind = "nocatalog" }
      else { kind = "unknown" }
      printf "%s\t%s\t%s\n", kind, key, ev
    }
    FNR == NR {
      if ($0 !~ /^\|/) next
      n = split($0, c, "|")
      if (trim(c[2]) == "id") { kw = 0; for (i = 3; i <= n; i++) if (tolower(trim(c[i])) ~ /^(단서|keywords?|aliases|alias)$/) kw = i; intable = 1; next }
      if (!intable || trim(c[2]) !~ /^[a-z0-9-]+$/) next
      id = trim(c[2]); put(id, id); put(c[3], id)
      v = c[3]; sub(/[ \t]*\(.*$/, "", v); put(v, id)
      if (kw) { v = c[kw]; gsub(/·/, ",", v); gsub(/、/, ",", v); gsub(/;/, ",", v); m = split(v, a, ","); for (i = 1; i <= m; i++) put(a[i], id) }
      next
    }
    /^## \[category: / { flush(); on = ($0 ~ /^## \[category: interaction-default\]/); t = ""; ev = ""; next }
    /^## / { flush(); on = 0; next }
    on && /^- (요소 유형|Element type):/ { if (t == "") { v = $0; sub(/^- (요소 유형|Element type):[ \t]*/, "", v); t = trim(v) }; next }
    on && /^- (지적|교훈|Correction|Lesson):/ { ev = ev (ev == "" ? "" : "\001") $0; next }
    END { flush() }
  ' "$cat" "$lf"
}

cmd_classify() {
  [ -f "${1:-}" ] || { printf 'no lessons file: %s\n' "${1:-}" >&2; return 1; }
  _classify_raw "$1" | cut -f1,2
  return 0
}

cmd_lessons_draft() {
  [ -f "${1:-}" ] || return 0
  local kind key ev sig f
  while IFS=$'\t' read -r kind key ev; do
    case "$kind" in id|new) ;; *) continue ;; esac
    sig=$(printf '%s' "interaction-default|$key|$ev" | cksum | cut -d' ' -f1)
    { [ -e "$FD/$sig.md" ] || [ -e "$FD/sent/$sig.md" ] || [ -e "$FD/dismissed/$sig.md" ]; } && continue
    mkdir -p "$FD" 2>/dev/null || return 0
    f="$FD/$sig.md"
    {
      printf '# orangekit default proposal: %s\n\n' "$key"
      printf '**Kind:** default proposal (a draft made at session start from the lessons record)\n\n'
      printf '> Only the element type and the Correction/Lesson lines were copied. The Situation line and the title carry project information and were not copied — before filing, remove any service, screen or project name from the lines below (SKILL Step 2).\n\n'
      printf '### Element type\n%s\n\n### Human correction\n' "$key"
      printf '%s\n' "$ev" | tr '\001' '\n'
      printf '\n### Proposed default\nProposed default:\n\n### Proposed exploration item\nProposed exploration item:\n'
    } > "$f" 2>/dev/null || { rm -f "$f"; continue; }
    printf '%s\n' "$(sed -n '1s/^# //p' "$f")"
  done < <(_classify_raw "$1")
  return 0
}

self_test() {
  local t rc out pass=0 fail=0
  t=$(mktemp -d 2>/dev/null) || { echo 'no temp directory' >&2; return 2; }
  chk() { if [ "$1" = 0 ]; then pass=$((pass+1)); printf '  ✓ %s\n' "$2"; else fail=$((fail+1)); printf '  ✗ %s\n' "$2"; fi; }
  run() { ORANGEKIT_STATE_DIR="$t/state dir" bash "$0" "$@" 2>&1; }
  out=$(run list); rc=$?; chk "$([ "$rc" = 1 ] && echo 0 || echo 1)" "empty queue → exit 1"
  mkdir -p "$t/state dir/feedback-drafts"
  printf '# orangekit hook error: build-gate (exit 1)\n\nbody\n' > "$t/state dir/feedback-drafts/123.md"
  out=$(run list); rc=$?; chk "$([ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^123	orangekit hook error' && echo 0 || echo 1)" "list shows id and title"
  out=$(run show 123); chk "$(printf '%s' "$out" | grep -q '^body' && echo 0 || echo 1)" "show prints the draft"
  out=$(run show ../../etc/passwd); rc=$?; chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "a path instead of an id is refused (exit 2)"
  out=$(run mark 123 archived); rc=$?; chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "an unknown state is refused (exit 2)"
  out=$(run mark 123 dismissed); rc=$?
  chk "$([ "$rc" = 0 ] && [ -f "$t/state dir/feedback-drafts/dismissed/123.md" ] && [ ! -f "$t/state dir/feedback-drafts/123.md" ] && echo 0 || echo 1)" "mark dismissed moves it out of the queue"
  out=$(run mark 123 sent); rc=$?; chk "$([ "$rc" = 1 ] && echo 0 || echo 1)" "a draft no longer queued → exit 1"
  # lessons -> drafts: classification (alias · new: · typo) · once only · the Situation line not copied · locale independent
  local cat="$t/INDEX.md" ls="$t/lessons.md" loc o2
  printf '| id | Item | Keywords | Recipe section |\n| --- | --- | --- | --- |\n| `phone` | Phone number (country select) | 휴대폰, Mobile · 연락처 | x |\n| `email` | Email | | x |\n' > "$cat"
  {
    printf '## [category: interaction-default] Title SECRETTITLE\n- Date: 2026-01-01\n- Situation: SECRETSVC sign-up screen\n- Element type: 휴대폰\n- Correction: paste failed\n- Lesson: clean it up on receipt\n\n'
    printf '## [category: interaction-default]\n- Element type: MOBILE\n- Correction: country is decoration\n\n'
    printf '## [category: interaction-default]\n- Element type: `new: amount input`\n- Correction: no commas\n\n'
    printf '## [category: interaction-default]\n- Element type: phone-number-typo\n- Correction: x\n\n'
    printf '## [category: interaction-default]\n- Correction: no line\n\n'
    printf '## [category: validation]\n- Element type: email\n\n'
  } > "$ls"
  for loc in C C.UTF-8 $(locale -a 2>/dev/null | grep -i -m1 'utf-\?8' | grep -vix 'C.UTF-8'); do   # a UTF-8 locale this machine has (with none, only C and C.UTF-8)
    o2=$(LC_ALL=$loc ORANGEKIT_CATALOG_INDEX="$cat" bash "$0" classify "$ls" 2>&1 | tr '\n\t' ';,')
    chk "$([ "$o2" = 'id,phone;id,phone;new,new: amount input;unknown,phone-number-typo;none,;' ] && echo 0 || echo 1)" "classify under LC_ALL=$loc: alias→id · new: · typo→unknown · no line→none (got $o2)"
  done
  out=$(ORANGEKIT_CATALOG_INDEX="$cat" run lessons-draft "$ls"); n=$(ls "$t/state dir/feedback-drafts"/*.md 2>/dev/null | wc -l | tr -d ' ')
  chk "$([ "$n" = 3 ] && echo 0 || echo 1)" "drafts only for id/new lessons, none for unknown or no type line (got $n)"
  chk "$(grep -q 'SECRET' "$t/state dir/feedback-drafts"/*.md && echo 1 || echo 0)" "the Situation line and the title are not copied into a draft"
  chk "$(grep -q '^Proposed default:$' "$t/state dir/feedback-drafts"/*.md && grep -q '^Proposed exploration item:$' "$t/state dir/feedback-drafts"/*.md && grep -q 'paste failed' "$t/state dir/feedback-drafts"/*.md && echo 0 || echo 1)" "draft carries the Correction/Lesson lines and the empty proposal slots"
  ORANGEKIT_CATALOG_INDEX="$cat" run lessons-draft "$ls" > "$t/again.txt"
  chk "$([ ! -s "$t/again.txt" ] && [ "$(ls "$t/state dir/feedback-drafts"/*.md | wc -l | tr -d ' ')" = 3 ] && echo 0 || echo 1)" "a second run drafts nothing and prints nothing"
  for f in "$t/state dir/feedback-drafts"/*.md; do run mark "$(basename "$f" .md)" sent >/dev/null; done
  ORANGEKIT_CATALOG_INDEX="$cat" run lessons-draft "$ls" > "$t/again.txt"
  chk "$([ ! -s "$t/again.txt" ] && ! ls "$t/state dir/feedback-drafts"/*.md >/dev/null 2>&1 && echo 0 || echo 1)" "sent drafts are not drafted again"
  rm -rf "$t"
  printf '\n  pass %s · fail %s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
}

case "${1:-}" in
  list)        cmd_list ;;
  show)        cmd_show "${2:-}" ;;
  mark)        cmd_mark "${2:-}" "${3:-}" ;;
  classify)    cmd_classify "${2:-}" ;;
  lessons-draft) cmd_lessons_draft "${2:-}" ;;
  --self-test) self_test ;;
  -h|--help)   awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0" ;;
  *)           awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0" >&2; exit 2 ;;
esac
