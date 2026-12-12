#!/bin/bash
# prd-lint.sh — checks only the machine-judgeable part of a form 2 PRD (what needs model judgement is left to /prd-reviewer)
#
#   prd-lint.sh <PRD file or directory>   check a form 2 PRD (for a modular PRD the whole directory is one PRD)
#   prd-lint.sh [--bundle <design bundle directory>] <PRD>   (sets where L8 looks for conflicts.md — default: dev/docs/design/figma/*/conflicts.md at the project root)
#   prd-lint.sh --seal <file>              print only that file's seal number (the cksum first field of everything except the status line)
#   prd-lint.sh --self-test                prove that fixtures with planted defects fail for the intended reason
#   prd-lint.sh --help
#
# Judgement recognizes Korean and English tokens together (Format: 2 / 양식: 2). A document with no format marker is "not judged" — an old form is not blocked.
#   L1 ledger   Is the handling cell of the input ledger (§7 or shared/input-ledger.md) one of `FR-…`/`NFR-…` · `Excluded: input …` · `Excluded: decision … YYYY-MM-DD`.
#               The shape alone does not pass — the FR/NFR id of a ledger row must exist in the same PRD (first cell of the requirements table · the part of a §3.1 ID before the suffix),
#               `Excluded: input` must be followed by a location marker (a § · page · p. · page with a number, a screen id `12:34`, a quoted quote, a backtick path),
#               and `Excluded: decision` needs a quoted quote + a date, and that quote must exist in a user-utterance row of the ledger (source cell: conversation · user) or a §6 `decision:` line.
#               If no PRD-side id can be read at all (no requirements table), the id-existence judgement is not made (undecidable = pass).
#   L2 data     Does a `data(operator)` element have a 0-items (.empty) row · an after-add (.added) row, and does the PRD have an admin-path (.admin) row
#   L3 owner    Does a closed `[owner]` · `[question]` item have `decision:` + a date (an open item is not a defect, only counted)
#               An open `[question]` item must have `recommend` — until the answer, work proceeds on that recommendation
#   L4 seal     `Status: Reviewed … · Seal <n>` is written but differs from the recomputed value of the file -> "changed after review" (no seal = not judged)
#
#   L5 behavior table (form 2) — the §3.4 behavior table (field dictionary · rule table) and stack pins. The same PRD must have all of the following:
#      L5a a `Display language: <language>` line  L5b a `### 3.4 Behavior table` heading (+ a table or a `none: <reason>` line)
#      L5c the field dictionary (`ID | Data | Input | Blocked at input | Shown immediately | Correction | Disabled reason | Rules | Screens`): ID form · duplicates · required cells
#      L5d the rule table (`ID | Rule | Enforced at | User message | Server response | Basis`): ID duplicates · enforced-at values · basis form (input location marker | Assumption (quality baseline: …) | Decision "quote" date — the quote exists in a ledger utterance row · a §6 decision: line)
#      L5e do the F-/R- references in FR bodies · §3.1 · the field dictionary exist
#      L5f a numeric rule in FR row prose (`2-20 chars` · `up to 15 digits`) with no R- reference is a defect — move it into the rule table
#      L6  a screen of §3.1 with no `.nav` row (screen nature · back · close · edge swipe) is a defect — an API · server row is not a screen
#      L5g the pin of `### Stack pins` (`Target | Pin | Basis`) being latest · * · blank is a defect (it is not a pin)
#
#   L7b missing catalog marking — an F- row whose `Data` · `Input` · F- id contains a word of the Keywords cell of INDEX.md (phone · email · password · otp …) but has neither `Catalog: <id>` nor `No catalog: <reason>`, or whose exception reason is empty, is a defect. No candidate or no INDEX = undecidable = pass
#   L8  design conflicts reflected — the `CF-<4 hex>` of the first cell of the bundle's `conflicts.md` table must be written in the PRD (single file · the whole modular set) in one of: a §6 `[question]`/`[owner]` item line · a `decision:` line · a §3.4 table row (otherwise `conflict not reflected`). No conflicts.md = not judged
#   L7  catalog marking (`Catalog: phone`) — the id pointed at must exist in <plugin>/guides/catalog/INDEX.md, and the `Screens` of a field row with a catalog must also appear outside the field dictionary (§3.1 · FR · ledger …) (so a function cannot be built by attaching it to an element the product does not have)
#
# The last line is a machine-read summary: `PRDLINT defects=<n> owner_open=<n> question_open=<n>` (build-gate.sh reads it — do not change the order of the leading fields).
#
# Exit codes: 0 = no defects (or not judged), 1 = defects exist, 2 = cannot run (argument error · path missing)

set -uo pipefail   # no -e: run every check to the end and print the whole report
export LC_ALL=C    # Korean tokens are matched as byte strings — avoids the per-character interpretation of awk/sed that differs per locale

FAIL=0; WARN=0; PASS=0
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_D=$'\033[2m'; C_0=$'\033[0m'
[ -t 1 ] || { C_R=""; C_G=""; C_Y=""; C_D=""; C_0=""; }

# Copied from doctor.sh — the original bad/warn return 1 when $2 is empty, so return 0 is explicit
ok()   { PASS=$((PASS+1)); printf "  ${C_G}✓${C_0} %s\n" "$1"; return 0; }
bad()  { FAIL=$((FAIL+1)); printf "  ${C_R}✗${C_0} %s\n" "$1"; [ -n "${2:-}" ] && printf "      ${C_D}%s${C_0}\n" "$2"; return 0; }
warn() { WARN=$((WARN+1)); printf "  ${C_Y}!${C_0} %s\n" "$1"; [ -n "${2:-}" ] && printf "      ${C_D}%s${C_0}\n" "$2"; return 0; }
sec()  { printf "\n${C_D}── %s ─────────────────────────────${C_0}\n" "$1"; }
num() { local v; v=$(printf '%s' "${1:-}" | tr -d '[:space:]'); case "$v" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$v";; esac; }

SELF="${BASH_SOURCE[0]}"
STATUS_RE='(상태|Status)[*]*[[:space:]]*:'
MARK_RE='(양식|[Ff]ormat)[*]*[[:space:]]*:[*]*[[:space:]]*2([^0-9]|$)'

# Seal = the cksum first field of everything except the status line within the first 15 lines. cksum is POSIX, so macOS and Linux give the same value
_seal() {
  awk -v re="$STATUS_RE" 'NR <= 15 && !d && $0 ~ re { d = 1; next } { print }' "$1" 2>/dev/null | cksum | awk '{ print $1 }'
}

_marked() { head -15 "$1" 2>/dev/null | grep -qE "$MARK_RE"; }

# Does this PRD have the form 2 marker — the file itself for a file; for a directory, the marker of prd-overload.md (any one file if there is none)
_prd_marked() {
  local t="$1" ov f
  if [ -f "$t" ]; then _marked "$t"; return; fi
  ov=$(find "$t" -name 'prd-overload.md' -type f 2>/dev/null | sort | head -1)
  if [ -n "$ov" ]; then _marked "$ov"; return; fi
  while IFS= read -r f; do _marked "$f" && return 0; done < <(find "$t" -name '*.md' -type f 2>/dev/null | sort)
  return 1
}

# The id list of the shared-function catalog — the item table (`| `id` |`) of <plugin>/guides/catalog/INDEX.md. No catalog = empty string (undecidable = pass)
_catids() {
  local idx; idx="$(cd "$(dirname "$SELF")/../../.." 2>/dev/null && pwd)/guides/catalog/INDEX.md"
  [ -f "$idx" ] || return 0
  grep -oE '^\| `[a-z0-9-]+` \|' "$idx" | grep -oE '[a-z0-9-]+' | tr '\n' ' '
}

# Catalog cue table (L7b) — prints the 4th column `Keywords` of the INDEX.md item table and the "Global keyword exclusions" line as one line `id~word,word@@id~…@@*~global-exclusions`. The canonical source of cues is INDEX.md alone (no copy of the words is kept here)
_catcues() {
  local idx; idx="$(cd "$(dirname "$SELF")/../../.." 2>/dev/null && pwd)/guides/catalog/INDEX.md"
  [ -f "$idx" ] || return 0
  awk -F'|' '
    function trim(s) { gsub(/`/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    /^\| `[a-z0-9-]+` \|/ && NF >= 6 { id = trim($2); cue = trim($5); if (cue != "" && cue != "-") out = out (out == "" ? "" : "@@") id "~" cue }
    /^Global keyword exclusions:/ { g = $0; sub(/^Global keyword exclusions:[ \t]*/, "", g); sub(/[ \t]+—.*$/, "", g); out = out (out == "" ? "" : "@@") "*~" g }
    END { print out }' "$idx"
}

# L1 · L2 · L3 and the open owner count — read every file in one awk (.admin needs to exist in only one place across the whole PRD)
#   output: `D<TAB>message` (defect) · `O<TAB>n` (open owner item count) · `Q<TAB>n` (open question item count)
_scan() {
  awk -v CATIDS="$(_catids)" -v CUES="$(_catcues)" '
    # L7b cue match — lowercase · ASCII punctuation to one space (non-ASCII bytes untouched). An ASCII cue matches per word, a non-ASCII cue as a substring
    function nz(s) { s = tolower(s); gsub(/·/, " ", s); gsub("\x27", " ", s); gsub(/[][(){}<>_.,:;\/*+=?!@#$%^&|~`"-]/, " ", s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    function kwhit(kw, s) { if (kw ~ /^[a-z0-9 ]+$/) return index(" " s " ", " " kw " ") > 0; return index(s, kw) > 0 }
    # From a field row (data · input · F- id) returns the catalog candidate ids joined by commas (empty string if none)
    function cands(dat, frm, fid,   d, f, ni, r, k, j, kw, e, hit, vt, sg) {
      d = nz(dat); f = nz(frm); ni = fid; sub(/^[Ff]-/, "", ni); ni = nz(ni); r = ""
      for (j = 1; j <= NGV; j++) if (kwhit(GV[j], f)) return ""
      for (k = 1; k <= NCI; k++) { hit = 0; vt = 0
        for (j = 1; j <= CKN[CID[k]]; j++) { kw = CKW[CID[k], j]; sg = substr(kw, 1, 1); e = substr(kw, 2)
          if (sg == "=") { if (d == e || f == e || ni == e) hit = 1 }
          else if (sg == "-") { if (kwhit(e, d) || kwhit(e, f) || kwhit(e, ni)) vt = 1 }
          else if (kwhit(kw, d) || kwhit(kw, f) || kwhit(kw, ni)) hit = 1 }
        if (hit && !vt) r = r (r == "" ? "" : ", ") CID[k] }
      return r
    }
    function strip(s) { gsub(/[`*]/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function defect(m) { printf "D\t%s\n", m }
    # Collect every quoted quote into Q[1..nq]: 「…」 · "…" · \x27…\x27 · “…” · ‘…’ (an ASCII \x27 preceded by a word character is taken as an apostrophe and skipped)
    function getq(s,   i, o, cl, rest, p, e, txt, pv, np) {
      nq = 0
      np = split("「|」|\"|\"|\x27|\x27|“|”|‘|’", PR, "|")
      for (i = 1; i < np; i += 2) {
        o = PR[i]; cl = PR[i + 1]; rest = s; pv = " "
        while ((p = index(rest, o)) > 0) {
          if (p > 1) pv = substr(rest, p - 1, 1)
          rest = substr(rest, p + length(o))
          if (o == "\x27" && pv ~ /[A-Za-z0-9]/) { pv = " "; continue }
          e = index(rest, cl); if (e == 0) break
          txt = substr(rest, 1, e - 1); rest = substr(rest, e + length(cl)); pv = " "
          if (txt ~ /[^ \t]/) Q[++nq] = txt
        }
      }
      return nq
    }
    function norm(s) { s = tolower(s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    # Ledger handling cell -> 0 = wrong shape · 1 = right shape. The content (id existence · location marker · quote existence) is checked in END
    function ledger_shape(s,   t) {
      t = tolower(strip(s))
      if (t ~ /^(fr|nfr)-[a-z0-9-]*[0-9]/) return 1
      if (t ~ /^(제외|excluded)[ \t]*:[ \t]*(입력|input)[ \t]+[^ \t]/) return 1
      if (t ~ /^(제외|excluded)[ \t]*:[ \t]*(결정|decision)[ \t]+.*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) return 1
      return 0
    }
    # Location marker after `Excluded: input`: a section · page with a number, a screen id, a quoted quote, a backtick path
    function has_locator(raw, rest,   t) {
      t = tolower(rest)
      if (t ~ /§[ \t]*[0-9]/ || t ~ /[0-9][ \t]*쪽/ || t ~ /쪽[ \t]*[0-9]/ || t ~ /(^|[^a-z])pp?\.[ \t]*[0-9]/ || t ~ /pages?[ \t]*[0-9]/) return 1
      if (t ~ /(섹션|절|section)[ \t]*[0-9]/ || t ~ /[0-9][ \t]*(절|장)/) return 1
      if (t ~ /(^|[^0-9])[0-9]+:[0-9]+([^0-9]|$)/) return 1
      if (getq(rest) > 0) return 1
      if (raw ~ /`[^`]*[\/.][^`]*`/) return 1
      return 0
    }
    function blank(v) { return (v == "" || v == "-") }
    function trimc(s) { gsub(/`/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    # Collect F-<id> · R-<number> references from the body into REF[] (if the preceding character is a word character it is part of FR-001 · NFR-1, so skip). Returns: the R- reference count
    function scan_refs(text, src,   x, pre, tok, nr2) {
      x = text; nr2 = 0
      while (match(x, /[FR]-[a-z0-9][a-z0-9-]*/)) {
        pre = (RSTART > 1) ? substr(x, RSTART - 1, 1) : " "
        tok = substr(x, RSTART, RLENGTH); x = substr(x, RSTART + RLENGTH)
        if (pre ~ /[A-Za-z0-9_-]/) continue
        sub(/-+$/, "", tok)
        if (substr(tok, 1, 1) == "R") { if (tok !~ /^R-[0-9]+$/) continue; nr2++ }
        nref++; RT[nref] = tok; RFS[nref] = src
      }
      return nr2
    }
    function fld_cell(id, k, name,   v) {
      v = strip(c[k])
      if (blank(v)) { defect("Field dictionary blank cell — " id " `" name "` is empty (if not applicable, `n/a: <reason>`) — " FILENAME); return }
      if (tolower(v) ~ /^(해당 없음|n\/a)/ && tolower(v) !~ /^(해당 없음|n\/a)[ \t]*:[ \t]*[^ \t]/)
        defect("Field dictionary blank cell — " id " `" name "` is an n/a with no reason — " FILENAME)
    }
    function fld_row(   id, v, m, i, parts) {
      id = strip(c[2])
      if (n - 2 < 9) { defect("Field dictionary does not have 9 columns — " FILENAME ": " id); return }
      if (id !~ /^F-[a-z0-9][a-z0-9-]*$/) defect("Field dictionary ID form is not `F-<lowercase letters, digits, ->` — " FILENAME ": " id)
      else if (id in fdef) defect("Field dictionary ID duplicate — " FILENAME ": " id)
      else fdef[id] = 1
      nfld++
      v = strip(c[3]); if (blank(v)) defect("Field dictionary blank cell — " id " `Data` is empty — " FILENAME)
      v = strip(c[4]); if (blank(v)) defect("Field dictionary blank cell — " id " `Input` is empty — " FILENAME)
      fld_cell(id, 5, "Blocked at input"); fld_cell(id, 6, "Shown immediately"); fld_cell(id, 7, "Correction")
      v = strip(c[10]); if (blank(v)) defect("Field dictionary blank cell — " id " `Screens` is empty — " FILENAME)
      v = strip(c[9])
      if (v == "") defect("Field dictionary blank cell — " id " `Rules` is empty (if none, `-`) — " FILENAME)
      else if (v != "-") {
        gsub(/[,;]/, " ", v); m = split(v, parts, /[ \t]+/)
        for (i = 1; i <= m; i++) { if (parts[i] == "") continue
          if (parts[i] !~ /^R-[0-9]+$/) defect("Field dictionary `Rules` cell has a value that is not an R- id — " id ": " parts[i] " — " FILENAME)
          else { nref++; RT[nref] = parts[i]; RFS[nref] = FILENAME ": " id " (Rules cell)" } }
      }
    }
    function rule_row(   id, v, m, i, parts, b, lb, rest, okb) {
      id = strip(c[2])
      if (n - 2 < 6) { defect("Rule table does not have 6 columns — " FILENAME ": " id); return }
      if (id !~ /^R-[0-9]+$/) defect("Rule table ID form is not `R-<number>` — " FILENAME ": " id)
      else if (id in rdef) defect("Rule table ID duplicate — " FILENAME ": " id)
      else rdef[id] = 1
      v = strip(c[3]); if (blank(v)) defect("Rule table blank cell — " id " `Rule` is empty — " FILENAME)
      v = tolower(strip(c[4])); gsub(/[ \t]/, "", v)
      if (blank(v)) defect("Rule table Enforced-at is empty — " id " (choose from input · immediate · submit · server) — " FILENAME)
      else { m = split(v, parts, ",")
        for (i = 1; i <= m; i++) if (parts[i] !~ /^(입력|즉시|제출|서버|input|immediate|submit|server)$/)
          defect("Rule table Enforced-at value is not one of {input, immediate, submit, server} — " id ": " parts[i] " — " FILENAME) }
      b = trimc(c[7]); lb = tolower(b); okb = 0
      if (lb ~ /^가정[ \t]*\(기본 품질 기준[ \t]*:[ \t]*[^ \t)][^)]*\)/ || lb ~ /^assumption[ \t]*\(quality baseline[ \t]*:[ \t]*[^ \t)][^)]*\)/) okb = 1
      else if (lb ~ /^(결정|decision)[ \t]/) {
        rest = b; sub(/^[^ \t]+[ \t]+/, "", rest)
        if (getq(rest) == 0 || lb !~ /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) defect("Rule table basis `decision` has no quoted quote or date (YYYY-MM-DD) — " id ": " b)
        else { nb++; BD[nb] = id; BQ[nb] = nq; for (i = 1; i <= nq; i++) BQ[nb, i] = Q[i] }
        okb = 1
      }
      else if (has_locator(c[7], b)) okb = 1
      if (!okb) defect("Rule table basis form not accepted — " id ": \"" b "\" — it must be one of: an input location marker (§ · page · screen id · quote · backtick path) · `Assumption (quality baseline: <element type>)` · `Decision \"quote\" YYYY-MM-DD`")
    }
    function pin_row(   t, p, lp) {
      t = trimc(c[2]); p = trimc(c[3]); lp = tolower(p)
      if (t == "") defect("Stack pins target cell is empty — " FILENAME)
      if (lp == "" || lp == "-" || lp ~ /^(\*|x|latest|next|newest)$/ || lp ~ /최신/ || lp ~ /latest/ || lp ~ /\*$/ && lp !~ /^[0-9]/)
        defect("Stack pins are not pins (latest · * · blank) — " t " -> \"" p "\" — write the version of the stack input in a shape like ~57 · ^19 · 57.x · 0.86 — " FILENAME)
      else if (lp !~ /^[~^=v]?[0-9]+(\.([0-9]+|x|\*))*$/)
        defect("Stack pins form not accepted — " t " -> \"" p "\" — one of ~57 · ^19 · 57 · 57.x · 0.86 — " FILENAME)
    }
    BEGIN { CATN = split(CATIDS, CA, " "); for (i = 1; i <= CATN; i++) CATOK[CA[i]] = 1
      m0 = split(CUES, CR, "@@")
      for (i = 1; i <= m0; i++) { p0 = index(CR[i], "~"); if (p0 == 0) continue
        id0 = substr(CR[i], 1, p0 - 1); m1 = split(tolower(substr(CR[i], p0 + 1)), KW0, ",")
        if (id0 != "*") CID[++NCI] = id0
        for (j = 1; j <= m1; j++) { kw0 = KW0[j]; gsub(/^[ \t]+|[ \t]+$/, "", kw0); if (kw0 == "" || kw0 == "-") continue
          if (id0 == "*") GV[++NGV] = kw0; else { CKN[id0]++; CKW[id0, CKN[id0]] = kw0 } } } }
    FNR == 1 { inled = (FILENAME ~ /input-ledger\.md$/); intab = 0; t31 = 0; pcol = 0; tt = ""; sec34 = 0 }
    { lc = tolower($0) }
    !(intab && tt == "fld") { outside = outside " " lc }
    # Utterances on §6 `decision:` lines (outside tables) — where the quote of a ledger `Excluded: decision` is checked for existence
    $0 !~ /^[ \t]*\|/ && lc ~ /(결정|decision)[ \t]*:/ { i = match(lc, /(결정|decision)[ \t]*:/); dhay = dhay " | " norm(substr($0, i + RLENGTH)) }
    lc ~ /^#+ / {
      sec34 = 0
      if (lc ~ /3\.4/ && (lc ~ /동작 표/ || lc ~ /behavior table/)) { h34 = 1; sec34 = 1 }
      inled = (FILENAME ~ /input-ledger\.md$/) || (lc ~ /입력 원장|input ledger/); intab = 0; tt = ""; next }
    # ── owner items (L3 · open count) ──
    lc ~ /^[ \t]*- \[ \][ \t]*\[(소유자|owner)\]/ { nopen++ }
    lc ~ /^[ \t]*- \[x\][ \t]*\[(소유자|owner)\]/ {
      if (lc !~ /(결정|decision)[ \t]*:.*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) {
        l = strip($0); if (length(l) > 70) l = substr(l, 1, 70) "…"
        defect("Owner item is closed but has no `decision: <user words> YYYY-MM-DD` — " FILENAME ": " l) } }
    # ── question items (L3 · open count · an open item must have a recommendation) ──
    lc ~ /^[ \t]*- \[ \][ \t]*\[(질문|question)\]/ {
      qopen++
      if (lc !~ /(권고|recommend)/) {
        l = strip($0); if (length(l) > 70) l = substr(l, 1, 70) "…"
        defect("Open question item has no `recommend: <option>(reason)` — until the answer, work proceeds on that recommendation — " FILENAME ": " l) } }
    lc ~ /^[ \t]*- \[x\][ \t]*\[(질문|question)\]/ {
      if (lc !~ /(결정|decision)[ \t]*:.*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) {
        l = strip($0); if (length(l) > 70) l = substr(l, 1, 70) "…"
        defect("Question item is closed but has no `decision: \"<answer>\" YYYY-MM-DD` — " FILENAME ": " l) } }
    # ── L5a · L5b: the display-language line · the `none: <reason>` line of §3.4 ──
    $0 !~ /^[ \t]*\|/ {
      s5 = lc; gsub(/[`*]/, "", s5); sub(/^[ \t]*(- )?/, "", s5)
      if (s5 ~ /(표시 언어|display language)[ \t]*:[ \t]*[^ \t<{]/) lang = 1
      if (sec34 && s5 ~ /^(없음|none)[ \t]*:[ \t]*[^ \t]/) none34 = 1
    }
    # ── tables ──
    $0 !~ /^[ \t]*\|/ { intab = 0; next }
    $0 ~ /^[ \t|:-]+$/ { next }
    {
      n = split($0, c, "|")      # c[1] is before the first |, the cells are c[2] .. c[n-1]
      if (!intab) {              # the first line of a table = the header
        intab = 1; t31 = 0; pcol = 0
        h2 = tolower(strip(c[2])); h5 = tolower(strip(c[5])); h3 = tolower(strip(c[3])); h4 = tolower(strip(c[4])); tt = ""
        if (!inled) {
          if (h2 == "id" && (h3 == "데이터" || h3 == "data") && (h4 ~ /입력 형태/ || h4 ~ /^input/)) tt = "fld"
          else if (h2 == "id" && (h3 == "규칙" || h3 == "rule")) tt = "rule"
          else if ((h2 == "대상" || h2 == "target") && (h3 == "고정" || h3 == "pin")) { tt = "pin"; hpin = 1 }
        }
        if (h2 == "id" && (h5 ~ /정체/ || h5 ~ /kind/ || h5 ~ /nature/ || h5 ~ /^type/)) t31 = 1
        if (inled) { scol = 0; for (i = 2; i < n; i++) { if (tolower(strip(c[i])) ~ /^(처리|handling|disposition|resolution|treatment)/) pcol = i
                                                       if (!scol && tolower(strip(c[i])) ~ /^(출처|source)/) scol = i } }
        next
      }
      if (!inled) {   # L7 catalog marking — the id of `Catalog: <id>[, <id>]` must exist, and the screens a field uses must be somewhere in the PRD
        x = lc; hasopt = 0; orsn = 0; ntag = 0
        # Exception `No catalog: <reason>` — the reason runs to the end of the cell. It has to be cut off so that `catalog: <reason>` is not read as an id
        while (match(x, /(카탈로그[ \t]*없음|no[ \t]+catalog)[ \t]*:[^|]*/)) {
          seg = substr(x, RSTART, RLENGTH); x = substr(x, 1, RSTART - 1) " " substr(x, RSTART + RLENGTH)
          sub(/^[^:]*:/, "", seg); gsub(/[ \t`*]/, "", seg); hasopt = 1
          if (seg != "" && seg != "-" && seg !~ /^<[^>]*>$/) orsn = 1
        }
        gsub(/[ \t]*,[ \t]*/, ",", x)   # remove the spaces around commas first — mawk cannot match a `(…)*` repeated group
        while (match(x, /(카탈로그|catalog)[ \t]*:[ \t]*[a-z0-9-]+(,[a-z0-9-]+)*/)) {
          seg = substr(x, RSTART, RLENGTH); x = substr(x, RSTART + RLENGTH); ntag++
          sub(/^[^:]*:[ \t]*/, "", seg); gsub(/[ \t]/, "", seg); cm = split(seg, CI, ",")
          for (i = 1; i <= cm; i++) if (CATN > 0 && !(CI[i] in CATOK))
            defect("Catalog item does not exist (L7) — `Catalog: " CI[i] "` — only an id in the item table of guides/catalog/INDEX.md can be pointed at — " FILENAME ": " strip(c[2]))
          if (tt == "fld" && n - 2 >= 9) { nfc++; FCID[nfc] = strip(c[2]); FCSCR[nfc] = c[10] }
        }
        # L7b marking missing — there is a candidate id but neither a tag nor an exception / the exception reason is empty. With no candidate or no INDEX cues (undecidable) it is not a defect
        if (tt == "fld" && n - 2 >= 9) {
          if (hasopt && !orsn) defect("No catalog has no reason (L7b) — `No catalog: <reason>` — " FILENAME ": " strip(c[2]))
          else if (ntag == 0 && !hasopt && NCI > 0) { cs = cands(c[3], c[4], strip(c[2]))
            if (cs != "") defect("Catalog marking missing (L7b) — " strip(c[2]) " is a candidate for catalog `" cs "` but has neither `Catalog: <id>` nor `No catalog: <reason>` (cues: the `Keywords` column of guides/catalog/INDEX.md) — the quality floor (block at input · immediate notice · scenario tests) does not apply — " FILENAME) }
        }
      }
      if (inled) {
        pi = (pcol > 0) ? pcol : n - 1; cell = c[pi]
        if (!ledger_shape(cell)) {
          nl++; defect("Ledger row handling cell is not one of `FR-…` · `Excluded: input …` · `Excluded: decision … YYYY-MM-DD` — " FILENAME ": " strip(c[2]) " -> \"" strip(cell) "\"") }
        else {
          nr++; rf[nr] = FILENAME; ru[nr] = strip(c[2]); rc[nr] = strip(cell); rr[nr] = cell
          # User-utterance row — the cells other than the handling cell are the haystack for the quote check (so a row cannot prove itself with its own quote)
          si = (scol > 0) ? scol : 3
          if (tolower(strip(c[si])) ~ /(대화|사용자|user|conversation)/) { for (i = 2; i < n; i++) if (i != pi) uhay = uhay " | " norm(strip(c[i])) }
        }
        next
      }
      if (tt == "fld") { fld_row(); next }
      if (tt == "rule") { rule_row(); next }
      if (tt == "pin") { pin_row(); next }
      { fid = tolower(strip(c[2])); if (fid ~ /^(fr|nfr)-[a-z0-9-]*[0-9]/) { fidfull = fid; sub(/\..*$/, "", fid); ids[fid] = 1; nids++
          # L5e references · L5f numeric rules in prose (FR rows only — the numeric criteria of an NFR belong where they are)
          txt = ""; for (i = 3; i < n; i++) txt = txt " " c[i]
          hasr = scan_refs(txt, FILENAME ": " strip(c[2]))
          if (fidfull ~ /^fr-/) { lt = tolower(txt)
            if ((lt ~ /[0-9]+ *(~|–|-) *[0-9]+ *(자리|자|세|글자|digit|character|chars|year)/ || lt ~ /(최대|최소|max|min)[a-z]* *[0-9]+ *(자리|자|세|글자|digit|character|chars|year)/) && hasr == 0)
              defect("Numeric rule in FR row prose has no R- reference — move it into the rule table and have the FR point at `R-<number>` — " FILENAME ": " strip(c[2])) } } }
      if (t31) {
        id = strip(c[2]); lid = tolower(id)
        key = tolower(strip(c[3])) "/" tolower(strip(c[4]))
        if (lid ~ /\.empty/) hasE[key] = 1
        if (lid ~ /\.added/) hasA[key] = 1
        if (lid ~ /\.admin/) admin = 1
        # L6 the way out (.nav) of every screen — if the screen cell is an API · server · empty it is not a screen
        sname = strip(c[3]); lsn = tolower(sname)
        if (sname != "" && lsn !~ /(^|[^a-z])api([^a-z]|$)|서버|server|^-$|^없음$|^none$/) { scr[lsn] = sname; if (lid ~ /\.nav/) hasNav[lsn] = 1 }
        kind = tolower(strip(c[5])); gsub(/[ \t]+/, "", kind)
        if (kind ~ /^(데이터\(운영자\)|data\(operator\))/) { op[key] = 1; opid[key] = id; nop++ }
      }
    }
    END {
      for (k in op) {
        if (!(k in hasE)) defect("`data(operator)` element " k " (" opid[k] ") has no 0-items (`.empty`) row — nobody knows what the screen shows before the operator adds anything")
        if (!(k in hasA)) defect("`data(operator)` element " k " (" opid[k] ") has no after-add (`.added`) row")
      }
      for (k in scr) if (!(k in hasNav)) defect("Screen \"" scr[k] "\" has no exit-path (`.nav`) row (L6) — write the nature of the screen (tab root · stacked screen · modal · sheet · step flow) and back · close · edge swipe (if the input does not say, the quality baseline (navigation))")
      if (nop > 0 && !admin) defect("There are `data(operator)` rows but no admin-path (`.admin`) row for the operator to add them — nobody fills this data")
      for (r = 1; r <= nr; r++) {
        t = tolower(rc[r]); rest = rc[r]; raw = rr[r]
        if (t ~ /^(fr|nfr)-/) {
          if (nids > 0) {
            x = t; bad_ids = ""
            while (match(x, /(nfr|fr)-[a-z0-9-]*[0-9]/)) { tok = substr(x, RSTART, RLENGTH); x = substr(x, RSTART + RLENGTH); if (!(tok in ids)) bad_ids = bad_ids " " toupper(tok) }
            if (bad_ids != "") defect("Ledger row points at an FR/NFR id that is not in the PRD (nonexistent FR):" bad_ids " — " rf[r] ": " ru[r])
          }
        } else if (t ~ /^(제외|excluded)[ \t]*:[ \t]*(입력|input)/) {
          sub(/^[^:]*:[ \t]*(입력|input)[ \t]*/, "", rest); sub(/^[^:]*:[ \t]*(입력|input)[ \t]*/, "", raw)
          if (!has_locator(raw, rest)) defect("Ledger `Excluded: input` has no location marker after it — write which place of the input (a § · page · p. · page with a number · a screen id · a quoted quote · a backtick path) said to drop it: " rf[r] ": " ru[r] " -> \"" rc[r] "\"")
        } else {
          sub(/^[^:]*:[ \t]*(결정|decision)[ \t]*/, "", rest)
          if (getq(rest) == 0) { defect("Ledger `Excluded: decision` has no quoted quote — copy what the user said in quotes: " rf[r] ": " ru[r] " -> \"" rc[r] "\"") }
          else {
            fnd = 0; for (q = 1; q <= nq; q++) { qq = norm(Q[q]); if (qq != "" && (index(uhay, qq) > 0 || index(dhay, qq) > 0)) fnd = 1 }
            if (!fnd) defect("The quote of ledger `Excluded: decision` is in neither a user-utterance row of the ledger (source: conversation · user) nor a §6 `decision:` line (decision quote not found): " rf[r] ": " ru[r] " -> \"" rc[r] "\"")
          }
        }
      }
      # ── L5a · L5b · L5e · L5d (decision quote exists) ──
      if (!lang) defect("No display-language line — write the display language of this service on one line, `Display language: <language>`")
      if (!h34) defect("No §3.4 behavior-table heading (`### 3.4 Behavior table`) — even with no input, keep a single `none: <reason>` line")
      else if (!none34 && nfld == 0) defect("§3.4 has neither a field dictionary table nor a `none: <reason>` line")
      for (i = 1; i <= nref; i++) {
        if (RT[i] in seenref) continue
        if (substr(RT[i], 1, 1) == "F" ? !(RT[i] in fdef) : !(RT[i] in rdef)) { seenref[RT[i]] = 1
          defect("Points at an F-/R- id that does not exist — " RT[i] " (" RFS[i] ") — the field dictionary · rule table must have a row with that ID") }
      }
      for (i = 1; i <= nb; i++) {
        fnd = 0; for (q = 1; q <= BQ[i]; q++) { qq = norm(BQ[i, q]); if (qq != "" && (index(uhay, qq) > 0 || index(dhay, qq) > 0)) fnd = 1 }
        if (!fnd) defect("The decision quote of a rule table basis is in neither a user-utterance row of the ledger nor a §6 `decision:` line (decision quote not found) — " BD[i])
      }
      for (i = 1; i <= nfc; i++) {
        mt = split(FCSCR[i], FT, ",")
        for (j = 1; j <= mt; j++) { tk = tolower(strip(FT[j])); if (tk == "" || tk ~ /^(-|해당 없음|n\/a)/) continue
          if (index(outside, tk) == 0) defect("The screens of a catalog-tagged field appear nowhere in the PRD (L7) — " FCID[i] " \"" tk "\" — a function cannot be built by attaching a catalog to a screen · element the product does not have · the screen must be in a §3.1 row · an FR") } }
      printf "O\t%d\n", nopen + 0
      printf "Q\t%d\n", qopen + 0
    }' "$@"
}

# L4 — read the status line of every file and recompute the seal. Output: `D<TAB>message`
_seals() {
  local f st want have
  for f in "$@"; do
    st=$(head -15 "$f" 2>/dev/null | grep -E "$STATUS_RE" | head -1)
    [ -n "$st" ] || continue
    printf '%s' "$st" | grep -qiE "${STATUS_RE}[*[:space:]]*(검토됨|reviewed)" || continue
    want=$(printf '%s' "$st" | grep -oE '(지문|[Ss]eal)[[:space:]]*:?[[:space:]]*[0-9]+' | head -1 | grep -oE '[0-9]+$')
    [ -n "$want" ] || continue          # no seal -> not judged
    have=$(_seal "$f")
    [ "$want" = "$have" ] || printf 'D\tSeal does not match — the body changed after it was marked reviewed (changed after review = same as Draft): %s (written %s · now %s)\n' "$f" "$want" "$have"
  done
}

# L8 — are the CF- ids of the bundle's conflicts.md carried in the PRD. Output: `D<TAB>message`. With no conflicts.md it prints nothing (not judged)
_bundle_files() {   # $1 = the target PRD path. If BUNDLE is set, that directory; otherwise dev/docs/design/figma/*/ under the project root (the nearest ancestor with dev/ or .git, excluding `/`)
  local t="$1" d root=""
  if [ -n "${BUNDLE:-}" ]; then find "$BUNDLE" -name conflicts.md -type f 2>/dev/null | sort; return 0; fi
  if [ -d "$t" ]; then d=$(cd "$t" 2>/dev/null && pwd); else d=$(cd "$(dirname "$t")" 2>/dev/null && pwd); fi
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    if [ -d "$d/dev" ] || [ -e "$d/.git" ]; then root="$d"; break; fi
    d=$(dirname "$d")
  done
  [ -n "$root" ] || return 0
  find "$root/dev/docs/design/figma" -maxdepth 2 -name conflicts.md -type f 2>/dev/null | sort
  return 0
}
_conflicts() {
  local t="$1"; shift
  local cf ids
  cf=$(_bundle_files "$t"); [ -n "$cf" ] || return 0
  ids=$(printf '%s\n' "$cf" | while IFS= read -r f; do
    awk -F'|' '
      /^[ \t]*\|/ { v = $2; gsub(/[`* \t]/, "", v); v = tolower(v)
        if (match(v, /^cf-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]/) && (RLENGTH == length(v) || substr(v, RLENGTH + 1, 1) !~ /[0-9a-z]/)) print substr(v, 1, 7) }' "$f"
  done | sort -u | tr '\n' ' ')
  [ -n "$ids" ] || return 0
  awk -v IDS="$ids" '
    BEGIN { N = split(IDS, ID, " ") }
    FNR == 1 { s34 = 0 }
    { lc = tolower($0) }
    lc ~ /^#+ / { s34 = (lc ~ /3\.4/ && (lc ~ /동작 표/ || lc ~ /behavior table/)); next }
    {
      ok = 0
      if (lc ~ /^[ \t]*- \[[ x]\][ \t]*\[(질문|question|소유자|owner)\]/) ok = 1
      else if (lc ~ /(결정|decision)[ \t]*:/) ok = 1
      else if (s34 && lc ~ /^[ \t]*\|/) ok = 1
      if (!ok) next
      for (i = 1; i <= N; i++) { p = index(lc, ID[i]); if (p > 0 && substr(lc, p + 7, 1) !~ /[0-9a-z]/) SEEN[ID[i]] = 1 }
    }
    END { m = ""; for (i = 1; i <= N; i++) if (!(ID[i] in SEEN)) m = m " " toupper(substr(ID[i], 1, 2)) substr(ID[i], 3)
      if (m != "") printf "D\tConflict not reflected (L8) — the conflict ids of conflicts.md in the design bundle are not in the PRD:%s — write the id in one of: a §6 `[question]`/`[owner]` item · a `decision:` line · a §3.4 table row (leave the conflict as a state of the document)\n", m }' "$@"
}

lint() {
  local t="$1" files nd=0 no=0 nq=0 line out
  local fl=()
  if [ ! -e "$t" ]; then printf 'No such path: %s\n' "$t" >&2; return 2; fi
  if [ -d "$t" ]; then files=$(find "$t" -name '*.md' -type f 2>/dev/null | sort); else files="$t"; fi
  [ -n "$files" ] || { printf 'No such path: %s (no md files)\n' "$t" >&2; return 2; }
  while IFS= read -r line; do [ -n "$line" ] && fl+=("$line"); done <<<"$files"
  printf "\n${C_D}prd-lint${C_0}  %s\n" "$t"
  if ! _prd_marked "$t"; then
    sec "Format"
    ok "No format marker (Format: 2) — not judged"
    no=$(num "$(awk 'tolower($0) ~ /^[ \t]*- \[ \][ \t]*\[(소유자|owner)\]/ { n++ } END { print n + 0 }' "${fl[@]}" 2>/dev/null)")
    nq=$(num "$(awk 'tolower($0) ~ /^[ \t]*- \[ \][ \t]*\[(질문|question)\]/ { n++ } END { print n + 0 }' "${fl[@]}" 2>/dev/null)")
    printf 'PRDLINT defects=0 owner_open=%s question_open=%s\n' "$no" "$nq"
    return 0
  fi
  out=$(_scan "${fl[@]}"; _seals "${fl[@]}"; _conflicts "$t" "${fl[@]}")
  sec "L1–L4"
  while IFS= read -r line; do
    case "$line" in
      D"	"*) nd=$((nd+1)); bad "${line#D	}" ;;
      O"	"*) no=$(num "${line#O	}") ;;
      Q"	"*) nq=$(num "${line#Q	}") ;;
    esac
  done <<<"$out"
  [ "$nd" -eq 0 ] && ok "No format defects"
  [ "$no" -gt 0 ] && warn "${no} open owner item(s) — not a reason to block (the function is built). List them in the summary · closing record"
  [ "$nq" -gt 0 ] && warn "${nq} open question item(s) — not a reason to block (proceed on the recommendation). Ask a person in the next conversation session"
  printf 'PRDLINT defects=%s owner_open=%s question_open=%s\n' "$nd" "$no" "$nq"
  [ "$nd" -eq 0 ]
}

# ════════════════════════════════════════════════════════════════════
# --self-test : does a fixture with a planted defect fail **for the intended reason**, does it pass once fixed, and is an old form left unjudged
# ════════════════════════════════════════════════════════════════════
_fx_ko() {   # 통과해야 하는 양식 2 PRD (한국어)
  cat <<'EOF'
# PRD: 공지

- 작성일: 2026-12-10 · 상태: Draft · 모드: 단일 · 양식: 2

## 3. 기능 요구사항

| ID | 요구사항 | 우선순위 | 수용 기준 |
| --- | --- | --- | --- |
| FR-001 | 공지 보기 | Must | 보인다 |
| FR-743 | 설정 | Could | 설정을 바꾼다 |

### 3.1 화면 동작

| ID | 화면 | 요소 | 정체 | 상태 | 보이는 것 · 일어나는 일 | 출처 |
| --- | --- | --- | --- | --- | --- | --- |
| FR-001 | 홈 | 새로고침 | 조작 | - | 다시 불러온다 | 통상 |
| FR-002.empty | 홈 | 공지 목록 | 데이터(운영자) | 0개 | 비어 있다는 안내 | 통상 |
| FR-002.added | 홈 | 공지 목록 | 데이터(운영자) | 운영자가 넣은 뒤 | 목록에 나타난다 | 통상 |
| FR-003.admin | 관리 | 공지 등록 | 조작 | - | 운영자가 넣고 내린다 | 통상 |
| FR-001.nav | 홈 | 나가는 길 | 조작 | 탭 최상위 | 뒤로 없음 · 시스템 뒤로는 앱 종료 확인 | 가정: 기본 품질 기준(이동) |
| FR-003.nav | 관리 | 나가는 길 | 조작 | 쌓인 화면 | 뒤로 버튼 · 가장자리 밀기 · 저장 안 한 입력 확인 | 가정: 기본 품질 기준(이동) |

### 3.4 동작 표

표시 언어: 한국어

| ID | 데이터 | 입력 형태 | 입력에서 막음 | 즉시 알림 | 고치는 길 | 비활성 이유 | 규칙 | 쓰는 화면 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F-phone | 전화번호 | 숫자 키패드 · 카탈로그 없음: 예시 픽스처 | 숫자만 · 15자리까지 | 형식이 틀리면 입력칸 아래에 | 입력을 남기고 그 칸만 고친다 | 번호가 비어 있으면 안내 | R-01, R-02 | 12:34, /login |
| F-note | 메모 | 한 줄 | 해당 없음: 자유 입력 | 해당 없음: 검사할 형식이 없다 | 해당 없음: 오류가 없다 | - | - | /home |

| ID | 규칙 | 막는 자리 | 사용자 문구 | 서버 응답 | 근거 |
| --- | --- | --- | --- | --- | --- |
| R-01 | 숫자만 | 입력, 즉시 | 숫자만 넣어 주세요 | 400 | 가정(기본 품질 기준: 전화번호) |
| R-02 | 최대 15자리 | 입력, 서버 | 번호가 너무 길어요 | 422 | 기획서 3쪽 |
| R-03 | 지도 제외 | 제출 | 지원하지 않아요 | 409 | 결정 「뺀다」 2026-12-09 |

### 스택 고정

| 대상 | 고정 | 근거 |
| --- | --- | --- |
| expo | ~57 | 스택 문서 2쪽 |
| react-native | 0.86 | 스택 문서 2쪽 |

## 6. 열린 항목

- [ ] 일반 항목
- [ ] [소유자] 설정 화면을 뺀다
- [x] [소유자] 지도를 뺀다 → 결정: 「지도는 뺀다」 2026-12-09
- [ ] [질문] 알림 주기가 기획서 3쪽과 번들이 다르다 — 선택지: 매일 · 매주 — 권고: 매일(기획서가 본문) — 답 전에는: 매일로 진행(가정)
- [x] [질문] 로그인 방식이 둘이다 — 선택지: 이메일 · 소셜 — 권고: 소셜(입력) → 결정: 「소셜」 2026-12-09

## 7. 입력 원장

| 입력 단위 | 출처 | 처리 |
| --- | --- | --- |
| 공지 | 기획서 | FR-001 |
| 설정 | 기획서 | FR-743 · 소유자 항목 #3 |
| 옛 화면 | 번들 | 제외: 입력 번들 §4.2 의 폐기 섹션에 있다 |
| 「지도는 뺀다」 | 대화 | 제외: 결정 「뺀다」 2026-12-09 |
EOF
}
_fx_en() {   # a form 2 PRD that must pass (English)
  cat <<'EOF'
# PRD: Notices

- Created: 2026-12-10 · Status: Draft · Mode: single · Format: 2

## 3.1 Screen behavior

| ID | Screen | Element | Kind | State | What happens | Source |
| --- | --- | --- | --- | --- | --- | --- |
| FR-002.empty | Home | Notice list | data(operator) | 0 items | Shows an empty hint | usual |
| FR-002.added | Home | Notice list | data(operator) | after add | Shows the notice | usual |
| FR-003.admin | Admin | Add notice | control | - | Operator adds and removes | usual |
| FR-001 | Home | Refresh | control | - | Reloads | usual |
| FR-001.nav | Home | Exit path | control | tab root | no back | Assumption: quality baseline (navigation) |
| FR-003.nav | Admin | Exit path | control | stacked | back button · edge swipe | Assumption: quality baseline (navigation) |

### 3.4 Behavior table

Display language: English

| ID | Data | Input | Blocked at input | Shown immediately | Correction | Disabled reason | Rules | Screens |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F-phone | Phone number | Numeric keypad · No catalog: example fixture | Digits only, up to 15 | Under the field when malformed | Keep the input, fix that field | Shown when empty | R-01, R-02 | 12:34, /login |

| ID | Rule | Enforced at | User message | Server response | Basis |
| --- | --- | --- | --- | --- | --- |
| R-01 | Digits only | input, immediate | Digits only please | 400 | Assumption (quality baseline: phone number) |
| R-02 | Up to 15 digits | input, server | Number too long | 422 | the plan p. 3 |
| R-03 | Map excluded | submit | Not supported | 409 | Decision "drop the map" 2026-12-09 |

### Stack pins

| Target | Pin | Basis |
| --- | --- | --- |
| expo | ~57 | stack doc p. 2 |

## 6. Open items

- [ ] [owner] Drop the settings screen
- [x] [owner] Drop the map → decision: "drop the map" 2026-12-09
- [ ] [question] Reminder cadence differs — options: daily · weekly — recommend: daily (plan is canonical) — until answered: proceed with daily (assumption)
- [x] [question] Two login methods — options: email · social — recommend: social → decision: "social" 2026-12-09

## 7. Input ledger

| Input | Source | Handling |
| --- | --- | --- |
| Notice | plan | FR-001 |
| Old screen | bundle | Excluded: input the bundle p. 4 marks it as retired |
| "drop it" | conversation | Excluded: decision "drop it" 2026-12-09 |
EOF
}

run_self_test() {
  local tmp; tmp=$(mktemp -d 2>/dev/null) || { bad "could not create a temp directory"; return; }
  trap 'rm -rf "$tmp"' RETURN
  local out code
  # expect <label> <expectation: pass|fail> <text that must be in the output if fail> <target>
  expect() {
    local label="$1" want="$2" needle="$3" target="$4"
    code=0; out=$("$SELF" "$target" 2>&1) || code=$?
    if [ "$want" = pass ]; then
      if [ "$code" -eq 0 ] && grep -q '^PRDLINT defects=0 ' <<<"$out"; then ok "$label -> pass"
      else bad "$label -> should pass but exit $code" "$(printf '%s' "$out" | grep -E '✗|PRDLINT' | head -3 | tr '\n' ' ')"; fi
    else
      if [ "$code" -ne 1 ]; then bad "$label -> should block but exit $code (missed)" "$needle"
      elif grep -qF -- "$needle" <<<"$out"; then ok "$label -> defect (reason matches: $needle)"
      else bad "$label -> blocked but for a different reason" "expected: '$needle' · actual: $(printf '%s' "$out" | grep '✗' | head -2 | tr '\n' ' ')"; fi
    fi
  }
  sec "prd-lint self-test (Korean document)"
  local K="$tmp/ko.md" f
  _fx_ko > "$K";                                                                   expect "Valid PRD (fixed state)" pass "" "$K"
  grep -q '^PRDLINT defects=0 owner_open=1 question_open=1$' <<<"$("$SELF" "$K" 2>&1)" && ok "one open owner item and one open question item are counted, not defects" || bad "the open owner item count is wrong" "it must be owner_open=1 question_open=1"
  f="$tmp/l1a.md"; _fx_ko | sed 's/| 기획서 | FR-001 |/| 기획서 |  |/' > "$f";                    expect "L1 handling cell is blank" fail "Ledger" "$f"
  f="$tmp/l1b.md"; _fx_ko | sed 's/제외: 입력 번들 §4.2 의 폐기 섹션에 있다/제외: 범위가 커서/' > "$f";    expect "L1 exclusion reason with no quote" fail "Ledger" "$f"
  f="$tmp/l1c.md"; _fx_ko | sed 's/제외: 결정 「뺀다」 2026-12-09/제외: 결정 「뺀다」/' > "$f";      expect "L1 decision exclusion with no date" fail "Ledger" "$f"
  f="$tmp/l2a.md"; _fx_ko | grep -v 'FR-002.empty' > "$f";                                    expect "L2 no 0-items row" fail "0-items" "$f"
  f="$tmp/l2b.md"; _fx_ko | grep -v 'FR-002.added' > "$f";                                    expect "L2 no after-add row" fail "after-add" "$f"
  f="$tmp/l2c.md"; _fx_ko | grep -v 'FR-003.admin' > "$f";                                    expect "L2 no admin-path row" fail "admin-path" "$f"
  f="$tmp/l3a.md"; _fx_ko | sed 's/ → 결정: 「지도는 뺀다」 2026-12-09//' > "$f";                 expect "L3 closed owner item with no decision" fail "Owner item" "$f"
  f="$tmp/l3b.md"; _fx_ko | sed 's/2026-12-09$/(날짜 없음)/;/소유자\] 지도/s/2026-12-09/어제/' > "$f"; expect "L3 decision present but no date" fail "Owner item" "$f"
  f="$tmp/q1.md"; _fx_ko | sed 's/ → 결정: 「소셜」 2026-12-09//' > "$f";                       expect "L3 closed question item with no decision" fail "Question item is closed" "$f"
  f="$tmp/q2.md"; _fx_ko | sed 's/ — 권고: 매일(기획서가 본문)//' > "$f";                          expect "L3 open question item with no recommendation" fail "recommend" "$f"
  f="$tmp/q3.md"; _fx_ko | sed 's/→ 결정: 「소셜」 2026-12-09/→ 결정: 「소셜」 어제/' > "$f";      expect "L3 closed question item whose decision has no date" fail "Question item is closed" "$f"
  # B1 — quotes that used to pass on shape alone (run9: something the input did not say was dropped as an "Excluded: input")
  local IN='제외: 입력 번들 §4.2 의 폐기 섹션에 있다'
  f="$tmp/b1a.md"; _fx_ko | sed "s/$IN/제외: 입력 런타임에는 모델이 없다/" > "$f";                       expect "B1 input exclusion with no location marker" fail "location marker" "$f"
  f="$tmp/b1b.md"; _fx_ko | sed "s/$IN/제외: 입력 입력 런타임에는 모델이 없다/" > "$f";                   expect "B1 only the word 'input' prefixed" fail "location marker" "$f"
  f="$tmp/b1c.md"; _fx_ko | sed "s/$IN/제외: 입력 2026-12-10 런타임에는 모델이 없다/" > "$f";             expect "B1 only a date prefixed" fail "location marker" "$f"
  f="$tmp/b1p1.md"; _fx_ko | sed "s/$IN/제외: 입력 기획서 7쪽 폐기 목록/" > "$f";                         expect "B1 input exclusion · page-number citation" pass "" "$f"
  f="$tmp/b1p2.md"; _fx_ko | sed "s/$IN/제외: 입력 화면 13:2410 이 폐기 표시/" > "$f";                     expect "B1 input exclusion · screen id" pass "" "$f"
  f="$tmp/b1p3.md"; _fx_ko | sed "s/$IN/제외: 입력 \`screens\/old.md\` 가 폐기 표시/" > "$f";            expect "B1 input exclusion · backtick path" pass "" "$f"
  f="$tmp/b1p4.md"; _fx_ko | sed "s/$IN/제외: 입력 기획서의 「이번 출시 제외」/" > "$f";                    expect "B1 input exclusion · quoted quote" pass "" "$f"
  f="$tmp/b1e.md"; _fx_ko | sed 's/제외: 결정 「뺀다」 2026-12-09/제외: 결정 「없던 말」 2026-12-09/' > "$f"; expect "B1 decision quote is in neither an utterance row nor §6" fail "decision quote" "$f"
  f="$tmp/b1f.md"; _fx_ko | sed 's/제외: 결정 「뺀다」 2026-12-09/제외: 결정 뺀다고 했다 2026-12-09/' > "$f"; expect "B1 decision with no quoted quote" fail "quoted quote" "$f"
  f="$tmp/b1g.md"; _fx_ko | sed 's/| 「지도는 뺀다」 | 대화 |/| 「지도는 뺀다」 | 기획서 |/;s/ → 결정: 「지도는 뺀다」 2026-12-09/ → 결정: 「다른 말」 2026-12-09/' > "$f"; expect "B1 not an utterance row and not in §6 either" fail "decision quote" "$f"
  f="$tmp/b1h.md"; _fx_ko | sed 's/| FR-001 |$/| FR-001 |/;s/| 공지 | 기획서 | FR-001 |/| 공지 | 기획서 | FR-001, FR-884 |/' > "$f"; expect "B1 ledger FR id is not in the PRD" fail "nonexistent FR" "$f"
  f="$tmp/b1i.md"; _fx_ko | sed 's/| 공지 | 기획서 | FR-001 |/| 공지 | 기획서 | FR-002 |/' > "$f";             expect "B1 ledger id exists as the part before a §3.1 suffix" pass "" "$f"
  # B2 — inputs that used to be skipped silently
  f="$tmp/b2a.md"; _fx_ko | sed 's/데이터(운영자)/데이터 (운영자)/' | grep -v 'FR-002.empty' > "$f";   expect "B2 whitespace variant in the kind cell · no 0-items row" fail "0-items" "$f"
  f="$tmp/b2b.md"; _fx_ko | sed 's/데이터(운영자)/데이터 (운영자)/' > "$f";                                expect "B2 whitespace variant in the kind cell · valid" pass "" "$f"
  f="$tmp/b2c.md"; _fx_ko | sed 's/| 정체 |/| Type |/' | grep -v 'FR-002.added' > "$f";                  expect "B2 §3.1 header Type · no after-add row" fail "after-add" "$f"
  f="$tmp/b2d.md"; _fx_ko | sed 's/상태: Draft/상태: 검토됨 2026-12-10 · 지문: 1/' > "$f";                expect 'B2 `Seal: number` (colon) mismatch' fail "Seal does not match" "$f"
  # L4 — reviewed + seal
  f="$tmp/l4.md"; _fx_ko | sed 's/상태: Draft/상태: 검토됨 2026-12-10 · 지문 0/' > "$f"
  local sl; sl=$("$SELF" --seal "$f")
  case "$sl" in ''|*[!0-9]*) bad "--seal did not print a number: '$sl'" ;; *) ok "--seal -> number $sl" ;; esac
  sed "s/지문 0/지문 $sl/" "$f" > "$f.2" && mv "$f.2" "$f";                                  expect "L4 reviewed with a matching seal" pass "" "$f"
  sed "s/지문 $sl/지문: $sl/" "$f" > "$f.2";                                                  expect 'B2 `Seal: number` (colon) match' pass "" "$f.2"
  [ "$("$SELF" --seal "$f")" = "$sl" ] && ok "--seal leaves out the status line (the same value even if the status line changes)" || bad "--seal included the status line" "if the status line were used, the seal would change itself"
  printf '\n- 검토 뒤에 덧붙인 줄\n' >> "$f";                                              expect "L4 body changed after review" fail "Seal does not match" "$f"
  f="$tmp/l4n.md"; _fx_ko | sed 's/상태: Draft/상태: 검토됨 2026-12-10/' > "$f";                expect "L4 no seal -> not judged" pass "" "$f"
  f="$tmp/old.md"; { printf '# PRD\n\n- 작성일: 2026-12-10 · 상태: Draft\n\n## 7. 입력 원장\n\n| 입력 | 출처 | 처리 |\n| --- | --- | --- |\n| a | b |  |\n\n- [x] [소유자] 결정 없음\n'; } > "$f"
  expect "Old form (no marker) is not judged even with defects" pass "" "$f"
  grep -q 'not judged' <<<"$("$SELF" "$f" 2>&1)" && ok "old form -> says \"not judged\"" || bad "an old-form PRD has no \"not judged\" notice" ""

  # L5 — §3.4 behavior table · stack pins (does it block for the intended reason)
  # L7 — catalog marking
  f="$tmp/l7a.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처 |/ · 카탈로그: phone |/;s#| 공지 보기 | Must | 보인다 |#| 공지 보기 | Must | 12:34 와 /login 에서 보인다 |#' > "$f"; expect "L7 existing catalog id + screens exist in the PRD" pass "" "$f"
  f="$tmp/l7b.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처 |/ · 카탈로그: nope |/;s#| 공지 보기 | Must | 보인다 |#| 공지 보기 | Must | 12:34 와 /login 에서 보인다 |#' > "$f"; expect "L7 nonexistent catalog id" fail "Catalog item does not exist (L7) — \`Catalog: nope\`" "$f"
  f="$tmp/l7d.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처 |/ · 카탈로그 : phone ,email,  code-input |/;s#| 공지 보기 | Must | 보인다 |#| 공지 보기 | Must | 12:34 와 /login 에서 보인다 |#' > "$f"; expect "L7 all three ids mixed with spaces around the commas exist" pass "" "$f"
  f="$tmp/l7e.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처 |/ · 카탈로그 : phone ,email,  nope3 |/;s#| 공지 보기 | Must | 보인다 |#| 공지 보기 | Must | 12:34 와 /login 에서 보인다 |#' > "$f"; expect "L7 a missing third id is read to the end and caught (no cut-off under mawk)" fail "Catalog item does not exist (L7) — \`Catalog: nope3\`" "$f"
  f="$tmp/l7c.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처 |/ · 카탈로그: phone |/' > "$f"; expect "L7 screens appear nowhere in the PRD (element the product does not have)" fail "appear nowhere in the PRD (L7)" "$f"
  # L7b — catalog marking missing (the cues are read from the `Keywords` cell of INDEX.md)
  f="$tmp/l7b1.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처//' > "$f";                        expect "L7b phone field with neither tag nor exception" fail "Catalog marking missing (L7b) — F-phone is a candidate for catalog \`phone\`" "$f"
  f="$tmp/l7b2.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처/ · 카탈로그: phone/;s#| 공지 보기 | Must | 보인다 |#| 공지 보기 | Must | 12:34 와 /login 에서 보인다 |#' > "$f"; expect "L7b passes with a tag" pass "" "$f"
  f="$tmp/l7b3.md"; _fx_ko > "$f";                                                                 expect "L7b exception with a reason passes" pass "" "$f"
  f="$tmp/l7b4.md"; _fx_ko | sed 's/카탈로그 없음: 예시 픽스처/카탈로그 없음:/' > "$f";             expect "L7b empty exception reason is a defect" fail "No catalog has no reason (L7b)" "$f"
  f="$tmp/l7b5.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-note | 키(cm) |/' > "$f";               expect "L7b unrelated field (height cm) is not a candidate" pass "" "$f"
  f="$tmp/l7b6.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-note | 파일 이름 |/' > "$f";            expect "L7b 'file name' is not a name candidate" pass "" "$f"
  f="$tmp/l7b7.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-note | 이름 |/' > "$f";                 expect "L7b a lone 'name' cell is a name candidate" fail "Catalog marking missing (L7b) — F-note is a candidate for catalog \`name\`" "$f"
  f="$tmp/l7b8.md"; _fx_ko | sed 's/^| F-note | 메모 | 한 줄 |/| F-note | 이메일 수신 동의 | 토글 |/' > "$f"; expect "L7b a toggle is not text input, so no candidate" pass "" "$f"
  f="$tmp/l7b9.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-note | 이메일 주소 |/' > "$f";         expect "L7b email address -> email candidate (address excluded)" fail "candidate for catalog \`email\`" "$f"
  f="$tmp/l7b10.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-user-otp | 확인용 값 |/;s/| 한 줄 |/| 6칸 입력 |/' > "$f"; expect "L7b a word of the F- id (otp) is a cue too" fail "candidate for catalog \`code-input\`" "$f"
  f="$tmp/l7b11.md"; _fx_ko | sed 's/^| F-note | 메모 |/| F-hotel | 호텔 이름 |/' > "$f";             expect "L7b word level — hotel is not tel" pass "" "$f"
  f="$tmp/l7b12.md"; _fx_en | sed 's/ · No catalog: example fixture//' > "$f";                    expect "L7b English · neither tag nor exception" fail "Catalog marking missing (L7b) — F-phone" "$f"
  f="$tmp/l7b13.md"; _fx_en > "$f";                                                               expect "L7b English · No catalog: <reason> passes" pass "" "$f"
  f="$tmp/l7b14.md"; _fx_en | sed 's/No catalog: example fixture/No catalog:/' > "$f";            expect "L7b English · empty exception reason is a defect" fail "No catalog has no reason (L7b)" "$f"
  local NC="$tmp/nocat"; mkdir -p "$NC/skills/prd-reviewer/scripts"; cp "$SELF" "$NC/skills/prd-reviewer/scripts/prd-lint.sh"
  f="$tmp/l7b15.md"; _fx_ko | sed 's/ · 카탈로그 없음: 예시 픽스처//' > "$f"
  code=0; out=$(bash "$NC/skills/prd-reviewer/scripts/prd-lint.sh" "$f" 2>&1) || code=$?
  if [ "$code" -eq 0 ] && grep -q '^PRDLINT defects=0 ' <<<"$out"; then ok "L7b with no catalog (undecidable) is not a defect"; else bad "L7b blocked with no catalog, exit $code" "undecidable must pass"; fi
  f="$tmp/l7d.md"; _fx_ko | sed 's/| 뒤로 없음 · 시스템 뒤로는 앱 종료 확인 | 가정: 기본 품질 기준(이동) |/| 뒤로 없음 · 시스템 뒤로는 앱 종료 확인 | 가정: 기본 품질 기준(이동) · 카탈로그: tabbar |/' > "$f"; expect "L7 the catalog id of a §3.1 row is judged too (exists -> pass)" pass "" "$f"
  f="$tmp/l7e.md"; _fx_ko | sed 's/| 뒤로 없음 · 시스템 뒤로는 앱 종료 확인 | 가정: 기본 품질 기준(이동) |/| 뒤로 없음 · 시스템 뒤로는 앱 종료 확인 | 가정: 기본 품질 기준(이동) · 카탈로그: tabbarr |/' > "$f"; expect "L7 nonexistent catalog id on a §3.1 row" fail "Catalog: tabbarr" "$f"
  f="$tmp/l5a.md"; _fx_ko | grep -v '^표시 언어' > "$f";                                              expect "L5a no display-language line" fail "No display-language line" "$f"
  f="$tmp/l5a2.md"; _fx_ko | sed 's/^표시 언어: 한국어/표시 언어: <언어>/' > "$f";                       expect "L5a display language is a placeholder" fail "No display-language line" "$f"
  f="$tmp/l5b.md"; _fx_ko | sed '/^### 3.4 동작 표/,/^## 6\./{/^## 6\./!d;}' > "$f";                   expect "L5b no §3.4 heading" fail "3.4 behavior-table heading" "$f"
  f="$tmp/l5b2.md"; _fx_ko | grep -v '^|.*F-\(phone\|note\)' | sed 's/^| ID | 데이터 .*$//' > "$f";     expect "L5b §3.4 has neither a table nor a none line (no field rows)" fail "neither a field dictionary table" "$f"
  f="$tmp/l5b3.md"; _fx_ko | sed '/^| ID | 데이터 /,/^| R-03/d' | sed 's/^표시 언어: 한국어/표시 언어: 한국어\n\n없음: 사용자 입력이 없다/' > "$f"; expect "L5b passes with a none line" pass "" "$f"
  f="$tmp/l5c1.md"; _fx_ko | sed 's/| 숫자만 · 15자리까지 |/|  |/' > "$f";                          expect "L5c Blocked-at-input cell is blank" fail "Field dictionary blank cell — F-phone \`Blocked at input\`" "$f"
  f="$tmp/l5c2.md"; _fx_ko | sed 's/| 형식이 틀리면 입력칸 아래에 |/| - |/' > "$f";                  expect "L5c Shown-immediately is -" fail "Field dictionary blank cell — F-phone \`Shown immediately\`" "$f"
  f="$tmp/l5c3.md"; _fx_ko | sed 's/| 입력을 남기고 그 칸만 고친다 |/| 해당 없음 |/' > "$f";         expect "L5c n/a with no reason" fail "n/a with no reason" "$f"
  f="$tmp/l5c4.md"; _fx_ko | sed 's#| R-01, R-02 | 12:34, /login |#| R-01, R-02 |  |#' > "$f";          expect "L5c Screens is blank" fail "\`Screens\` is empty" "$f"
  f="$tmp/l5c5.md"; _fx_ko | sed 's/^| F-note |/| F-phone |/' > "$f";                                expect "L5c field ID duplicate" fail "Field dictionary ID duplicate" "$f"
  f="$tmp/l5c6.md"; _fx_ko | sed 's/^| F-note |/| Note |/' > "$f";                                    expect "L5c field ID form" fail "Field dictionary ID form" "$f"
  f="$tmp/l5d1.md"; _fx_ko | sed 's/^| R-02 |/| R-01 |/' > "$f";                                      expect "L5d rule ID duplicate" fail "Rule table ID duplicate" "$f"
  f="$tmp/l5d2.md"; _fx_ko | sed 's/| 입력, 서버 |/| 화면, 서버 |/' > "$f";                              expect "L5d enforced-at value outside the set" fail "Rule table Enforced-at value" "$f"
  f="$tmp/l5d3.md"; _fx_ko | sed 's/| 기획서 3쪽 |/| 통상 그렇다 |/' > "$f";                               expect "L5d basis is not a location marker" fail "Rule table basis form" "$f"
  f="$tmp/l5d4.md"; _fx_ko | sed 's/| 결정 「뺀다」 2026-12-09 |/| 결정 「없던 말」 2026-12-09 |/' > "$f"; expect "L5d quote of a decision basis is not in the ledger" fail "decision quote not found" "$f"
  f="$tmp/l5d5.md"; _fx_ko | sed 's/| 결정 「뺀다」 2026-12-09 |/| 결정 「뺀다」 |/' > "$f";           expect "L5d decision basis with no date" fail "quoted quote or date" "$f"
  f="$tmp/l5d6.md"; _fx_ko | sed 's/가정(기본 품질 기준: 전화번호)/가정: 통상/' > "$f";                 expect "L5d assumption basis is not of the quality-baseline form" fail "Rule table basis form" "$f"
  f="$tmp/l5e1.md"; _fx_ko | sed 's/| R-01, R-02 |/| R-01, R-09 |/' > "$f";                          expect "L5e Rules cell of a field points at a nonexistent R-" fail "F-/R- id that does not exist" "$f"
  f="$tmp/l5e2.md"; _fx_ko | sed 's/| 설정을 바꾼다 |/| 설정을 바꾼다 (F-nothing) |/' > "$f";          expect "L5e FR body points at a nonexistent F-" fail "F-/R- id that does not exist" "$f"
  f="$tmp/l5e3.md"; _fx_ko | sed 's/| 설정을 바꾼다 |/| 번호는 R-02 를 따른다 (F-phone) |/' > "$f";        expect "L5e FR body points at existing F- · R-" pass "" "$f"
  f="$tmp/l5f1.md"; _fx_ko | sed 's/| 설정을 바꾼다 |/| 이름은 2~20자로 받는다 |/' > "$f";              expect "L5f numeric rule in FR prose with no R- reference" fail "has no R- reference" "$f"
  f="$tmp/l5f2.md"; _fx_ko | sed 's/| 설정을 바꾼다 |/| 번호는 최대 15자리 |/' > "$f";                 expect "L5f 'up to N digits' prose" fail "has no R- reference" "$f"
  f="$tmp/l5f3.md"; _fx_ko | sed 's/| 설정을 바꾼다 |/| 이름은 2~20자 (R-02) |/' > "$f";               expect "L5f a numeric rule with an R- reference passes" pass "" "$f"
  f="$tmp/l6a.md"; _fx_ko | grep -v '^| FR-003.nav ' > "$f";                                                expect "L6 screen with no exit-path (.nav) row" fail "Screen \"관리\" has no exit-path (\`.nav\`) row" "$f"
  f="$tmp/l6b.md"; _fx_ko | sed 's/^| FR-003.admin | 관리 |/| FR-003.admin | 관리 API |/' | grep -v '^| FR-003.nav ' > "$f"; expect "L6 an API row is not a screen" pass "" "$f"
  f="$tmp/l6c.md"; _fx_en | grep -v '^| FR-001.nav ' > "$f";                                                expect "L6 English · no .nav on Home" fail "Screen \"Home\" has no exit-path" "$f"
  f="$tmp/l5g1.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo | 최신 |/' > "$f";                          expect "L5g stack pin is the Korean word for latest" fail "Stack pins are not pins" "$f"
  f="$tmp/l5g2.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo | latest |/' > "$f";                       expect "L5g stack pin is latest" fail "Stack pins are not pins" "$f"
  f="$tmp/l5g3.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo | * |/' > "$f";                           expect "L5g stack pin is *" fail "Stack pins are not pins" "$f"
  f="$tmp/l5g4.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo |  |/' > "$f";                           expect "L5g stack pin is blank" fail "Stack pins are not pins" "$f"
  f="$tmp/l5g5.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo | 아무거나 |/' > "$f";                    expect "L5g stack pin has a wrong shape" fail "Stack pins form not accepted" "$f"
  f="$tmp/l5g6.md"; _fx_ko | sed 's/^| expo | ~57 |/| expo | 57.x |/;s/^| react-native | 0.86 |/| react-native | ^19 |/' > "$f"; expect "L5g pin shapes 57.x · ^19 pass" pass "" "$f"
  f="$tmp/l5old.md"; { printf '# PRD\n\n- 작성일: 2026-12-10 · 상태: Draft\n\n| ID | 요구사항 | 우선순위 | 수용 기준 |\n| --- | --- | --- | --- |\n| FR-001 | 이름 | Must | 2~20자 |\n'; } > "$f"
  expect "L5 old form (no marker) is not judged without §3.4 · display language either" pass "" "$f"

  sec "prd-lint self-test (English document)"
  local E="$tmp/en.md"
  _fx_en > "$E";                                                                              expect "Valid PRD (English, fixed state)" pass "" "$E"
  f="$tmp/e1.md"; _fx_en | sed 's/Excluded: input the bundle p. 4 marks it as retired/Excluded: too big/' > "$f"; expect "L1 English · exclusion with no quote" fail "Ledger" "$f"
  f="$tmp/e2.md"; _fx_en | grep -v 'FR-002.empty' > "$f";                                     expect "L2 English · no 0-items row" fail "0-items" "$f"
  f="$tmp/e3.md"; _fx_en | sed 's/ → decision: "drop the map" 2026-12-09//' > "$f";            expect "L3 English · no decision" fail "Owner item" "$f"
  f="$tmp/e3q.md"; _fx_en | sed 's/ → decision: "social" 2026-12-09//' > "$f";               expect "L3 English · closed question with no decision" fail "Question item is closed" "$f"
  f="$tmp/e3r.md"; _fx_en | sed 's/ — recommend: daily (plan is canonical)//' > "$f";          expect "L3 English · open question with no recommendation" fail "recommend" "$f"
  grep -q '^PRDLINT defects=0 owner_open=1 question_open=1$' <<<"$("$SELF" "$E" 2>&1)" && ok "English · one open question item is counted" || bad "the English open question item count is wrong" "it must be question_open=1"
  f="$tmp/e4.md"; _fx_en | sed 's/Status: Draft/Status: Reviewed 2026-12-10 · Seal 1/' > "$f"; expect "L4 English · seal mismatch" fail "Seal does not match" "$f"

  local EIN='Excluded: input the bundle p. 4 marks it as retired'
  f="$tmp/e5.md"; _fx_en | sed "s/$EIN/Excluded: input the runtime has no model/" > "$f";            expect "B1 English · no location marker" fail "location marker" "$f"
  f="$tmp/e6.md"; _fx_en | sed "s/$EIN/Excluded: input input the runtime has no model/" > "$f";      expect "B1 English · only the word 'input'" fail "location marker" "$f"
  f="$tmp/e7.md"; _fx_en | sed "s/$EIN/Excluded: input 2026-12-10 the runtime has no model/" > "$f"; expect "B1 English · only a date" fail "location marker" "$f"
  f="$tmp/e8.md"; _fx_en | sed "s/$EIN/Excluded: input see page 12 of the plan/" > "$f";            expect "B1 English · page number" pass "" "$f"
  f="$tmp/e9.md"; _fx_en | sed "s/$EIN/Excluded: input screen 13:2410 is marked retired/" > "$f";   expect "B1 English · screen id" pass "" "$f"
  f="$tmp/e10.md"; _fx_en | sed 's/Excluded: decision "drop it" 2026-12-09/Excluded: decision "never said" 2026-12-09/' > "$f"; expect "B1 English · decision quote not found" fail "decision quote" "$f"
  f="$tmp/e11.md"; _fx_en | sed 's/| conversation |/| plan |/' > "$f";                              expect "B1 English · not an utterance row" fail "decision quote" "$f"
  f="$tmp/e12.md"; _fx_en | sed 's/| Notice | plan | FR-001 |/| Notice | plan | FR-884 |/' > "$f";   expect "B1 English · ledger id is not in the PRD" fail "nonexistent FR" "$f"
  f="$tmp/e13.md"; _fx_en | sed 's/data(operator)/data (operator)/' | grep -v 'FR-002.empty' > "$f"; expect "B2 English · whitespace variant · no 0-items row" fail "0-items" "$f"
  f="$tmp/e14.md"; _fx_en | sed 's/| Kind |/| Type |/' | grep -v 'FR-002.added' > "$f";             expect "B2 English · Type header · no after-add row" fail "after-add" "$f"
  f="$tmp/e7a.md"; _fx_en | sed 's/| Digits only, up to 15 |/| Digits only, up to 15 · Catalog: nope |/' > "$f"; expect "L7 English · nonexistent catalog id" fail "Catalog item does not exist (L7)" "$f"
  f="$tmp/e5a.md"; _fx_en | grep -v '^Display language' > "$f";                                  expect "L5a English · no display-language line" fail "No display-language line" "$f"
  f="$tmp/e5b.md"; _fx_en | sed '/^### 3.4 Behavior table/,/^## 6\./{/^## 6\./!d;}' > "$f";       expect "L5b English · no §3.4 heading" fail "3.4 behavior-table heading" "$f"
  f="$tmp/e5c.md"; _fx_en | sed 's/| Digits only, up to 15 |/|  |/' > "$f";                       expect "L5c English · blocked-at-input cell is blank" fail "Field dictionary blank cell — F-phone \`Blocked at input\`" "$f"
  f="$tmp/e5c2.md"; _fx_en | sed 's/| Keep the input, fix that field |/| n\/a |/' > "$f";        expect "L5c English · n/a with no reason" fail "n/a with no reason" "$f"
  f="$tmp/e5d.md"; _fx_en | sed 's/| input, server |/| screen, server |/' > "$f";                  expect "L5d English · enforced-at value" fail "Rule table Enforced-at value" "$f"
  f="$tmp/e5d2.md"; _fx_en | sed 's/Assumption (quality baseline: phone number)/Assumption: usual/' > "$f"; expect "L5d English · basis form" fail "Rule table basis form" "$f"
  f="$tmp/e5d3.md"; _fx_en | sed 's/Decision "drop the map"/Decision "never said"/' > "$f";      expect "L5d English · decision quote not found" fail "decision quote not found" "$f"
  f="$tmp/e5e.md"; _fx_en | sed 's/| R-01, R-02 |/| R-01, R-07 |/' > "$f";                       expect "L5e English · nonexistent R-" fail "F-/R- id that does not exist" "$f"
  f="$tmp/e5g.md"; _fx_en | sed 's/^| expo | ~57 |/| expo | latest |/' > "$f";                    expect "L5g English · latest" fail "Stack pins are not pins" "$f"
  f="$tmp/e15.md"; _fx_en | sed 's/Status: Draft/Status: Reviewed 2026-12-10 · Seal: 1/' > "$f";     expect "B2 English · Seal: number (colon) mismatch" fail "Seal does not match" "$f"

  sec "prd-lint self-test (modular directory)"
  local D="$tmp/mod"; mkdir -p "$D/shared" "$D/phase-1"
  printf '# overload\n\n- 작성일: 2026-12-10 · 상태: Draft · 모드: 모듈형 · 양식: 2\n\n### 3.4 동작 표\n\n표시 언어: 한국어\n\n없음: 사용자 입력이 없는 서비스\n' > "$D/prd-overload.md"
  # The operator-data rows are in a phase file and .admin in another file — one anywhere in the whole PRD is enough
  { echo '# 1단계'; echo; echo '| ID | 화면 | 요소 | 정체 | 상태 | 보이는 것 | 출처 |'; echo '| --- | --- | --- | --- | --- | --- | --- |'
    echo '| FR-101.empty | 홈 | 배너 | 데이터(운영자) | 0개 | 안내 | 통상 |'; echo '| FR-101.added | 홈 | 배너 | 데이터(운영자) | 추가 뒤 | 배너 | 통상 |'; echo '| FR-101.nav | 홈 | 나가는 길 | 조작 | 탭 최상위 | 뒤로 없음 | 가정: 기본 품질 기준(이동) |'; } > "$D/phase-1/a.md"
  { echo '# 관리'; echo; echo '| ID | 화면 | 요소 | 정체 | 상태 | 보이는 것 | 출처 |'; echo '| --- | --- | --- | --- | --- | --- | --- |'
    echo '| FR-201.admin | 관리 | 배너 등록 | 조작 | - | 등록 | 통상 |'; echo '| FR-201.nav | 관리 | 나가는 길 | 조작 | 쌓인 화면 | 뒤로 버튼 · 가장자리 밀기 | 가정: 기본 품질 기준(이동) |'; } > "$D/phase-1/b.md"
  printf '# 원장\n\n- 상태: Draft\n\n| 입력 단위 | 출처 | 처리 |\n| --- | --- | --- |\n| 배너 | 기획서 | FR-101 |\n' > "$D/shared/input-ledger.md"
  expect "Modular valid (.admin is in another file)" pass "" "$D"
  printf '| 광고 | 기획서 | 제외: 필요 없음 |\n' >> "$D/shared/input-ledger.md";                expect "Modular · exclusion reason in shared/input-ledger.md" fail "Ledger" "$D"
  local O="$tmp/modold"; cp -R "$D" "$O"; printf '# overload\n\n- 작성일: 2026-12-10 · 상태: Draft · 모드: 모듈형\n' > "$O/prd-overload.md"
  expect "Modular old form (no marker in prd-overload.md) is not judged across the whole directory" pass "" "$O"

  sec "prd-lint self-test (L8 design conflicts)"
  local P="$tmp/proj" B6
  mkdir -p "$P/dev/docs/prd" "$P/dev/docs/design/figma/main"
  printf '# 상충\n\n| id | 상충 | 권고 |\n| --- | --- | --- |\n| CF-a1b2 | 입력 구조가 화면마다 다르다 | 기능 많은 쪽 |\n| `CF-09fe` | 언어가 섞였다 | 한 줄로 |\n' > "$P/dev/docs/design/figma/main/conflicts.md"
  _fx_ko > "$P/dev/docs/prd/x.md"
  expect "L8 two conflict ids are not in the PRD" fail "Conflict not reflected (L8) — the conflict ids of conflicts.md in the design bundle are not in the PRD: CF-09fe CF-a1b2" "$P/dev/docs/prd/x.md"
  _fx_ko | awk '{print} /^## 6\. 열린 항목/ { print ""; print "- [ ] [질문] 입력 구조가 화면마다 다르다 (CF-a1b2) — 선택지: 둘 — 권고: 기능 많은 쪽 — 답 전에는: 그쪽으로 진행"; print "- 언어가 섞여 한 줄로 정했다(CF-09fe) 결정: 「한 줄」 2026-12-10" }' > "$P/dev/docs/prd/y.md"
  expect "L8 an id on a §6 question item · decision line passes (project root auto-discovered)" pass "" "$P/dev/docs/prd/y.md"
  _fx_ko | awk '{print} /^## 6\. 열린 항목/ { print ""; print "- 참고: 상충 CF-a1b2 와 CF-09fe 가 있다(산문일 뿐)" }' > "$P/dev/docs/prd/z.md"
  expect "L8 an id on a prose line is not a reflection" fail "Conflict not reflected (L8)" "$P/dev/docs/prd/z.md"
  _fx_ko | sed 's/^| F-note | 메모 |/| F-note | 메모 CF-a1b2 CF-09fe |/' > "$P/dev/docs/prd/w.md"
  expect "L8 an id on a §3.4 table row passes" pass "" "$P/dev/docs/prd/w.md"
  _fx_ko | sed 's/^| FR-001 | 공지 보기 |/| FR-001 | 공지 보기 CF-a1b2 CF-09fe |/' > "$P/dev/docs/prd/v.md"
  expect "L8 a table row outside §3.4 (requirements table) is not a reflection" fail "Conflict not reflected (L8)" "$P/dev/docs/prd/v.md"
  rm -f "$P/dev/docs/prd/"[yzwv].md
  mv "$P/dev/docs/design/figma/main/conflicts.md" "$P/dev/docs/design/figma/main/conflicts.off"
  expect "L8 no conflicts.md -> not judged" pass "" "$P/dev/docs/prd/x.md"
  mv "$P/dev/docs/design/figma/main/conflicts.off" "$P/dev/docs/design/figma/main/conflicts.md"
  B6="$tmp/loose.md"; _fx_ko > "$B6"
  code=0; out=$("$SELF" --bundle "$P/dev/docs/design/figma" "$B6" 2>&1) || code=$?
  if [ "$code" -eq 1 ] && grep -qF 'Conflict not reflected (L8)' <<<"$out"; then ok "L8 pointing at the location with --bundle also judges a PRD outside the root -> defect"; else bad "L8 --bundle does not work, exit $code" "$(printf '%s' "$out" | grep -E '✗|PRDLINT' | head -2 | tr '\n' ' ')"; fi
  code=0; out=$("$SELF" "$B6" --bundle "$P/dev/docs/design/figma" 2>&1) || code=$?
  if [ "$code" -eq 1 ] && grep -qF 'Conflict not reflected (L8)' <<<"$out"; then ok "L8 --bundle can also come after the PRD"; else bad "L8 --bundle after the PRD does not work, exit $code"; fi
  local MD="$tmp/modp"; cp -R "$D" "$MD"; mkdir -p "$MD/dev"
  printf '\n- [ ] [소유자] 입력 구조 상충 CF-a1b2 를 정한다\n- 언어 혼재 CF-09fe 결정: 「한 줄」 2026-12-10\n' > "$MD/phase-1/c.md"
  code=0; out=$("$SELF" --bundle "$P/dev/docs/design/figma" "$MD" 2>&1) || code=$?
  if grep -qF 'Conflict not reflected (L8)' <<<"$out"; then bad "L8 modular · did not find an id that is in another file" "$(printf '%s' "$out" | grep '✗' | head -2 | tr '\n' ' ')"; else ok "L8 a modular PRD finds the id across the whole directory"; fi

  sec "Path · arguments"
  code=0; "$SELF" "$tmp/no-such-path" >/dev/null 2>&1 || code=$?
  [ "$code" -eq 2 ] && ok "a missing path -> exit 2" || bad "a missing path got exit $code" "cannot-run is 2"
  code=0; "$SELF" >/dev/null 2>&1 || code=$?
  [ "$code" -eq 2 ] && ok "no argument -> exit 2" || bad "no argument got exit $code" "a usage error is 2"

  printf "\n${C_D}────────────────────────────────────────────${C_0}\n"
  printf "  passed %s · ${C_R}failed %s${C_0}\n\n" "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ]
}

BUNDLE=""
if [ "${1:-}" = "--bundle" ]; then
  [ -n "${2:-}" ] || { printf '%s\n' '--bundle needs a directory after it' >&2; exit 2; }
  BUNDLE="$2"; shift 2
elif [ "${2:-}" = "--bundle" ] && [ "${1#-}" = "$1" ]; then
  [ -n "${3:-}" ] || { printf '%s\n' '--bundle needs a directory after it' >&2; exit 2; }
  BUNDLE="$3"; set -- "$1"
fi
case "${1:-}" in
  -h|--help)
    awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
  --self-test) run_self_test; exit $? ;;
  --seal)
    [ -f "${2:-}" ] || { printf 'No such file: %s\n' "${2:-}" >&2; exit 2; }
    _seal "$2"; exit 0 ;;
  '') printf 'usage: prd-lint.sh <PRD file or directory> (see --help)\n' >&2; exit 2 ;;
  -*) printf 'unknown option: %s (see --help)\n' "$1" >&2; exit 2 ;;
esac
lint "$1"
exit $?
