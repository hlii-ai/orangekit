#!/bin/bash
# scripts/build-gate.sh — Stop
#
# Blocks an attempt to finish while what this session made is not in a finished state — source up to verification, a plan up to closing, a PRD up to review.
#
# There were two reasons v2's stop-guard never blocked even once:
#   1. It got the output format wrong — Stop **sends the model back** with `{"decision":"block","reason":...}` (official hooks docs §Stop,
#      docs/platform-contract.md). v2 believed the field was "unsupported" and used continue/systemMessage — which ends the session or
#      is visible only to the user.
#   2. `tail -200 transcript | grep -qE "(build|test)"` — the word "test" appearing
#      anywhere in the conversation was enough to pass.
#
# v3 (1) emits decision:block + reason, which **sends the model back** (up to 3.50.0 it was continue:false — that ended the session) and
#     (2) parses the transcript JSONL and looks only at actual Bash tool calls.
#
# How a block continues **inside a chain** (3.52.0 · calm-weather rehearsal 2026-12-06): after a send-back, every stop is judged again, but
#   (a) the verify and plan gates are independent — even when verification is stale (the last edit is after the last verification) the plan gate is **evaluated too**
#   (b) a stop emits only one JSON object. If the verify reason is the same as the block just before it and would drop to a notice, but the plan reason can still
#      block, the plan block is emitted (so the side that is blocked is never released, instead of verify → plan → verify …)
#   (c) `closure-seen` (the state already announced) silences the plan gate only at **the first stop of a new prompt** (not stop_hook_active).
#      Inside a chain, only `_block`'s rule (a notice when the same reason repeats in a row or after its 3rd time · a cap per kind) judges

# Read directly from fd 0 — reopening it by the `/dev/stdin` path cannot read a socket stdin on Linux (security-check.sh line 17 comment is the source of truth)
INPUT=$(cat 2>/dev/null) || INPUT=''; ORANGEKIT_BLIND=0; [ -n "$INPUT" ] || { INPUT='{}'; ORANGEKIT_BLIND=1; }
# shellcheck source=lib/common.sh
_OK_PY_LAZY=1   # never runs Python: skip win-compat's Windows python probes on every call
source "${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/scripts/lib/common.sh"
# One jq for all three fields (and the heartbeat's timestamp) — read first, it has no side effect
orangekit_fields "$INPUT" STOP_ACTIVE '.stop_hook_active' TRANSCRIPT '.transcript_path' SESSION_ID '.session_id' \
  BG_WORK '([.background_tasks[]? | select(.type == "subagent" or .type == "workflow" or .type == "teammate" or .type == "cloud session")] | length)'
orangekit_begin "build-gate" "$INPUT"
[ "$ORANGEKIT_BLIND" = 1 ] && orangekit_heartbeat 3 "hook input unreadable — this call judged nothing (the blocking device did not work)"

cd "$ORANGEKIT_ROOT" 2>/dev/null || exit 0
orangekit_edge "build" "build-gate"   # automatic at Stop — records the traversal fact regardless of the verdict

# If the subagents · workflows we handed work to are still running, this stop is not an "end" but a "wait" — judge nothing.
# The orchestrator (routing P4) launches slices and stops many times while it waits for notifications (measured 2026-12: 23 times in one session). Sending it
# back each time with "verification did not run" would have the main session touching the same files as the subagents. Judge at the stop after all the delegated work has returned.
# (`background_tasks` = only work in progress · official docs hooks §Stop input. Shell tasks such as a dev server left running are not counted.)
[ "$(orangekit_num "${BG_WORK:-0}")" -gt 0 ] && exit 0

# Infinite-loop prevention is done **where the block is emitted** (`_block`) — bailing out here on `stop_hook_active` alone would allow one block per prompt
# (per whole session when headless): after one "verification did not run" send-back, the plan · screen comparison verdicts would never run again.
# A block is a send-back (`decision:block`), so the model works and stops again. We judge again then, but ⓐ if the reason text is **identical** to the
# immediately preceding block (nothing changed) it is lowered to a notice, and ⓑ the **same reason** is issued at most 3 times per chain. The reason text carries
# what is left and the times, so it changes as work moves on — counted per kind, a plan with 370 screens left was released after three blocks, and one false positive spent the whole share of its kind (a long build run, 2026-12).
# Each kind still stops somewhere: plan 30 (the remaining count shrinks, so the reason changes) · verify 6 (its reason changes with the time, so a false positive could repeat for long). The platform also cuts off at 8 consecutive stops without a tool call.
_kind_cap() { if [ "$1" = plan ]; then printf 30; else printf 6; fi; }
# "The block just before" — verify is compared **with verify**. Judged by the last line of the log, a plan block wedged in between released the demotion of a verify reason,
# and with the state unchanged it alternated verify → plan → verify → plan … up to the cap (3.55.3 review: every session that could not run verification). Plan is the last line as is —
# when a stale verify block is in between, blocking the same plan reason again is the intent of ⓑ.
_last_of() { if [ "$1" = verify ]; then { grep '^verify ' "$2" 2>/dev/null || true; } | tail -1; else tail -1 "$2" 2>/dev/null || true; fi; }
_would_degrade() {   # $1 kind  $2 reason — would `_block` lower this reason to a notice? (no side effects). Not so at the first stop of a new chain
  local kind="$1" reason="$2" sid log last n same key
  [ "$STOP_ACTIVE" = "true" ] || return 1
  sid=${SESSION_ID//[^A-Za-z0-9._-]/}; log="$(orangekit_state_dir)/stop-blocks.${sid:-nosession}"
  key="$kind $(printf '%s' "$reason" | cksum | awk '{ print $1 }')"
  last=$(_last_of "$kind" "$log")
  n=$(orangekit_num "$(grep -c "^$kind " "$log" 2>/dev/null || true)"); same=$(orangekit_num "$(grep -cxF "$key" "$log" 2>/dev/null || true)")
  [ "$last" = "$key" ] || [ "$same" -ge 3 ] || [ "$n" -ge "$(_kind_cap "$kind")" ]
}
_block() {   # $1 kind (verify · plan)  $2 reason
  local kind="$1" reason="$2" sid log last n same key
  sid=${SESSION_ID//[^A-Za-z0-9._-]/}; log="$(orangekit_state_dir)/stop-blocks.${sid:-nosession}"
  key="$kind $(printf '%s' "$reason" | cksum | awk '{ print $1 }')"
  # The repeat record is only consulted at a stop **that follows a send-back** (`stop_hook_active`) — the first stop of a new prompt is a new chain, so the record is cleared.
  # (without telling chains apart, the gate goes silent when the next prompt ends in the same state)
  [ "$STOP_ACTIVE" = "true" ] || rm -f "$log" 2>/dev/null || true
  last=$(_last_of "$kind" "$log")
  n=$(orangekit_num "$(grep -c "^$kind " "$log" 2>/dev/null || true)"); same=$(orangekit_num "$(grep -cxF "$key" "$log" 2>/dev/null || true)")
  if [ "$last" = "$key" ] || [ "$same" -ge 3 ] || [ "$n" -ge "$(_kind_cap "$kind")" ]; then
    orangekit_emit_notice "Stop" "$(printf '%s\n\n(Already sent back for the same reason — not blocking any more. What remains is as above)' "$reason")"
    return 0
  fi
  { mkdir -p "$(orangekit_state_dir)" && printf '%s\n' "$key" >> "$log"; } 2>/dev/null || true
  orangekit_emit_block "Stop" "$reason"
}
FR_BLOCK=""; PLAN_KEY=""; _SP_UNDEC=""; _UG_ZERO=""; _UG_NOTE=""
_emit_plan() {   # emit the plan block and leave the state announced this time in closure-seen (so the first stop of a new prompt stays silent in the same state)
  orangekit_edge "build-gate" "build"
  [ -z "$PLAN_KEY" ] || { mkdir -p "$(orangekit_state_dir)" && printf '%s' "$PLAN_KEY" > "$(orangekit_state_dir)/closure-seen"; } 2>/dev/null || true
  _block plan "$FR_BLOCK"
}

# ── 1. Were any source files changed in this session? ─────────────────
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

# A snapshot line is `path<TAB>mtime<TAB>size` (common.sh · orangekit_worktree_snapshot).
# Comparing names alone drops **a source file that was already uncommitted at session start**
# out of the difference no matter how much it changed — the gate went silent on the most common path of all, resuming work.
BASELINE=$(orangekit_session_base session-baseline.txt "$SESSION_ID"); [ -f "$BASELINE" ] || BASELINE="$(orangekit_state_dir)/session-baseline.txt"   # the session file → the old name when absent
_BASEHEAD=$(orangekit_session_base session-base-head "$SESSION_ID"); [ -f "$_BASEHEAD" ] || _BASEHEAD="$(orangekit_state_dir)/session-base-head"
CURRENT=$(orangekit_worktree_snapshot)

# **Committed** changes of this session are "changed" too. The snapshot difference sees only uncommitted changes, but a flow that commits per slice has a clean tree at the end —
# measured 2026-12: in a session where 27 subagents wrote hundreds of sources and committed 3 times, this gate did exit 0 here and never reached the
# verification · plan · screen-comparison verdicts below (2 to 2-f). The baseline is the HEAD SessionStart left (`session-base-head`).
# With no baseline (before the first commit · an old session) or HEAD unchanged, git is not called any further — a session that did no work costs 0.
# Other people's commits brought in by pull · rebase get mixed in here, but 1-b filters again by "files this session's transcript touched".
COMMITTED=""
_bh=$(cat "$_BASEHEAD" 2>/dev/null || true)
if [ -n "$_bh" ]; then
  _hd=$(git rev-parse --verify -q HEAD 2>/dev/null || true)
  if [ -n "$_hd" ] && [ "$_hd" != "$_bh" ] && git cat-file -e "$_bh^{commit}" 2>/dev/null; then
    COMMITTED=$(git -c core.quotePath=false diff --name-only "$_bh" "$_hd" 2>/dev/null || true)
  fi
fi

# "A run is left in hookrun" and "the verdict was reached" are different — the heartbeat only says the hook started (2026-12-06: the gate was left as a run at every Stop
# but fell out as "no changed source" through three whole sessions and never judged once). The reason a verdict was skipped and the fact it was reached are left by the same heartbeat convention (field 5).
_gate_note() { orangekit_heartbeat 0 "$1"; }
if [ -z "$CURRENT" ]; then
  CHANGED=""   # a clean tree: both branches below would give "" (the one empty line they see is dropped by the `$( )`)
elif [ -f "$BASELINE" ]; then
  # The difference is taken on snapshot **lines**, then only the paths are extracted: newly dirtied files and
  # files that were already dirty but changed again this time both remain.
  CHANGED=$(comm -13 <(sort "$BASELINE") <(printf '%s\n' "$CURRENT" | sort) 2>/dev/null \
            | orangekit_snapshot_paths | sort -u)
else
  CHANGED=$(printf '%s\n' "$CURRENT" | orangekit_snapshot_paths | sort -u)
fi

[ -z "$COMMITTED" ] || CHANGED=$(printf '%s\n%s\n' "$CHANGED" "$COMMITTED" | grep -v '^$' | sort -u)

# Source extensions only (config, docs and markdown excluded)
# dart is the Flutter app axis — leave it out and a session that only edited .dart passes with no verification
[ -z "$CHANGED" ] && { _gate_note "not judged: no changed files"; exit 0; }   # = SRC_CHANGED empty below, without its three greps
SRC_CHANGED=$(grep <<<"$CHANGED" -E '\.(ts|tsx|js|jsx|mjs|cjs|py|go|rs|java|kt|swift|dart|rb|php|vue|svelte)$' \
  | grep -vE '\.(config|test|spec)\.' | grep -vE '(^|/)dev/docs/|^\s*$' || true)   # design / doc helper scripts under dev/docs are not product source

# PRD documents are judged too. While only source counted, a design-only session was outside the gate altogether — a PRD review raised
# serious findings, none was applied, and this gate let it through as "no changed source" (2026-12).
# `input-text/` is a text copy of the original input — it is not a PRD, so it is left out of PRD judgement (status · open items · lint · FR definitions)
PRD_CHANGED=$(grep <<<"$CHANGED" -E '(^|/)docs/prd/.*\.md$' | grep -vE '(^|/)input-text/' || true)
WORK_CHANGED=$(printf '%s\n%s\n' "$SRC_CHANGED" "$PRD_CHANGED" | grep -v '^$' || true)

[ -z "$WORK_CHANGED" ] && { _gate_note "not judged: no changed source or PRD files"; exit 0; }

# ── 1-b. Keep only what **this session** changed ──────────────────────
# The snapshot difference is "what changed in the working tree", not "what this session changed". When other sessions
# work in the same checkout their edits land in the difference, and the gate **blocked this session over files it never
# touched** (consumer report 2026-10-28 · three sessions in parallel). Keep only files this session left a trace on in the
# transcript — ⓐ the path of an Edit · Write · MultiEdit · NotebookEdit ⓑ a file a Bash command **writes**.
# ⓑ used to be "the file's name appears in the command", so a read (`cat b/index.tsx` · `git diff` · `grep --include=index.tsx`)
# or a same-named file in another directory counted, and the gate blocked over another session's edit (consumer report B10).
# Now each segment's write targets are taken — redirections · tee · cp/mv/install/ln destination · rm/touch/truncate · sed -i ·
# git checkout/restore/mv/rm — and resolved against the call's cwd (the transcript records it per entry) plus any `cd` before
# them. Read-only commands count for nothing. **Conservative where it cannot tell**: a command it does not know (a codemod, a
# formatter, `python - <<EOF`) or a target it cannot resolve (`$VAR`, a glob) falls back to the old name match, and with no
# cwd a relative target matches as a path suffix — an unclear case counts as this session's, so a real edit is never missed.
# Known limit: a generator that changes files without naming them in the command is not counted.
# A transcript that cannot be read is undecidable — do not block (the three-state rule below).
if ! { [ -n "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] && command -v jq >/dev/null 2>&1; }; then
  _gate_note "not judged: transcript unreadable or jq missing"
  orangekit_emit_notice "Stop" "Unverified: source / PRD files changed, but the transcript could not tell whether this session changed them (the transcript is unreadable or jq is missing) — the verification and plan gates were not evaluated. Not blocking — check it yourself." 2>/dev/null || true
  exit 0
fi

# The three transcript passes below (files touched · verification commands · render traces) read **one** shared index
# (common.sh orangekit_transcript_index): it carries each pass's own jq program verbatim and is cached per session, so only
# the appended tail is parsed — three full jq passes cost ~3 s per turn on a 230 MB transcript (consumer report E3).
# Every pass reads line by line with `fromjson?`: one line jq cannot parse (a lone surrogate `\ud83d`, a truncated last line)
# stopped jq there, so every call after it was invisible — tests run later read as "not run" and blocked (consumer report N2).
# No index file could be written at all (no writable state dir and no temp dir): read as "transcript cannot be read" — do not block
orangekit_transcript_index "$TRANSCRIPT" "$SESSION_ID" || exit 0

# ── 1-c. A subagent's edits are this session's edits too ─────────────
# The main transcript holds none of the Edit·Write·Bash a subagent ran. So a session where the main agent worked as an orchestrator
# (a subagent per slice) read as "this session touched 0 files" however many sources changed, and this gate never fired once —
# in the OT26 evaluation (2026-11) all 3 OK runs had 0 blocks, and in two of them the main transcript had 0 source edits. Subagent transcripts
# are left at `<transcript directory>/<session_id>/subagents/agent-*.jsonl` in the same format (timestamp · cwd · tool_use)
# (docs/platform-contract.md §6 · measured 2026-12-03). Build the same index per file (the cache is split by agent id) and join them into one file.
# If a subagent file cannot be read, carry on with the main index alone — an undecidable case is not folded into a block.
_OK_MERGED=""
_merge_subagents() {
  local sub="$(dirname "$TRANSCRIPT")/${SESSION_ID}/subagents" f sid n=0
  [ -n "$SESSION_ID" ] && [ -d "$sub" ] || return 0
  for f in "$sub"/agent-*.jsonl; do
    [ -r "$f" ] || continue
    [ -n "$_OK_MERGED" ] || { _OK_MERGED=$(mktemp 2>/dev/null) || return 0; cat "$ORANGEKIT_TI" > "$_OK_MERGED"; _orangekit_ti_publish; }
    sid="${SESSION_ID}.$(basename "$f" .jsonl)"; sid=${sid//[^A-Za-z0-9._-]/}
    orangekit_transcript_index "$f" "$sid" || continue
    n=$((n + 1)); printf 'F\t%s\n' "$f" >> "$_OK_MERGED"; cat "$ORANGEKIT_TI" >> "$_OK_MERGED"; _orangekit_ti_publish
  done
  [ -n "$_OK_MERGED" ] && { ORANGEKIT_TI="$_OK_MERGED"; trap 'rm -f "$_OK_MERGED" 2>/dev/null; _orangekit_ti_publish' EXIT; }
  return 0
}
_merge_subagents
_session_touched() {   # the T lines of the index = the old pass: "E<TAB>file" · "B<TAB>cwd<TAB>command (newlines as \037)"
  ORANGEKIT_SRC_LIST="${1:-$WORK_CHANGED}" ORANGEKIT_ROOTS="$ORANGEKIT_ROOT
$(cd "$ORANGEKIT_ROOT" 2>/dev/null && pwd -P)" awk '
    substr($0, 1, 2) != "T\t" { next }
    { $0 = substr($0, 3) }
    # A bounded mention — look at the characters on both sides so `a.ts` does not match inside `data.tsx`
    function mention(s, p,    i, k, pre, post) {
      k = 0
      while ((i = index(substr(s, k + 1), p)) > 0) {
        k += i
        pre = (k > 1) ? substr(s, k - 1, 1) : ""
        post = substr(s, k + length(p), 1)
        if (pre !~ /[A-Za-z0-9_.-]/ && post !~ /[A-Za-z0-9_.-]/) return 1
      }
      return 0
    }
    # A mention of the bare file name only — when a directory is attached (`a/index.tsx`) it counts only if that path continues into
    # the path of this file. The fallback for commands and targets the write analysis below cannot judge.
    function endswith(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    function mention_base(s, base, full,    i, k, st, e, tok) {
      k = 0
      while ((i = index(substr(s, k + 1), base)) > 0) {
        k += i; e = k + length(base) - 1
        if (substr(s, e + 1, 1) ~ /[A-Za-z0-9_.-]/) continue
        st = k
        while (st > 1 && substr(s, st - 1, 1) ~ /[A-Za-z0-9_.\/~-]/) st--
        tok = substr(s, st, e - st + 1)
        if (tok == base) return 1                       # bare file name — loose, as before
        if (substr(s, k - 1, 1) != "/") continue        # part of another name (`data.tsx`)
        while (tok ~ /^(\.\.?\/)/) sub(/^\.\.?\//, "", tok)
        if (tok == full || endswith(full, "/" tok) || endswith(tok, "/" full)) return 1
      }
      return 0
    }
    # ── Bash: the files a command WRITES ──
    # Words, quote-aware. An operator is "\001op" (; | & ( ) && ||), a redirection "\002op" (> >> &> 2> < << <<<).
    function flush() { if (has || tok != "") T[++nt] = tok; tok = ""; has = 0 }
    function tokenize(s,   i, n, c, q, d) {
      nt = 0; tok = ""; has = 0; q = ""; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\037") { if (q != "") tok = tok " "; else { flush(); T[++nt] = "\001;" }; continue }   # a newline (jq sent it as \037) ends a command
        if (q != "") {
          if (c == q) q = ""
          else if (q == "\"" && c == "\\" && i < n) { i++; tok = tok substr(s, i, 1) }
          else tok = tok c
          continue
        }
        if (c == "\"" || c == "\047") { q = c; has = 1; continue }
        if (c == "\\" && i < n) { i++; tok = tok substr(s, i, 1); has = 1; continue }
        if (c == " " || c == "\t") { flush(); continue }
        if (c == ">" || c == "<" || (c == "&" && substr(s, i + 1, 1) == ">")) {
          if (tok ~ /^[0-9]+$/) tok = ""             # the fd number of 2> is not a word
          flush(); d = c
          while (length(d) < 3 && substr(s, i + 1, 1) ~ /[<>&|]/) { i++; d = d substr(s, i, 1) }
          T[++nt] = "\002" d; continue
        }
        if (c == ";" || c == "|" || c == "&" || c == "(" || c == ")") {
          flush(); d = c
          if ((c == "|" || c == "&") && substr(s, i + 1, 1) == c) { i++; d = d c }
          T[++nt] = "\001" d; continue
        }
        tok = tok c; has = 1
      }
      flush()
    }
    function norm(p,   n, a, o, k, i, r) {
      if (p ~ /^[A-Za-z]:[\\\/]/) gsub(/\\/, "/", p)
      n = split(p, a, "/"); k = 0
      for (i = 1; i <= n; i++) {
        if (a[i] == "" || a[i] == ".") continue
        if (a[i] == "..") { if (k > 0) k--; continue }
        o[++k] = a[i]
      }
      r = ""; for (i = 1; i <= k; i++) r = r "/" o[i]
      if (k > 0 && o[1] ~ /^[A-Za-z]:$/) r = substr(r, 2)
      return r == "" ? "/" : r
    }
    # "?" unresolvable · "@rel" relative with no known cwd · otherwise an absolute normalized path
    function resolve(base, t) {
      if (t == "" || t ~ /[$`*?{]|\[/ || t ~ /^~/) return "?"
      if (t ~ /^\// || t ~ /^[A-Za-z]:[\\\/]/) return norm(t)
      if (base == "") { t = norm("/" t); return "@" substr(t, 2) }
      return norm(base "/" t)
    }
    function touches(r, wi,   k, rel) {
      if (substr(r, 1, 1) == "@") { r = substr(r, 2)
        return r == "" || r == wi || endswith(wi, "/" r) || index(wi, r "/") == 1 || index(wi, "/" r "/") > 0 }
      for (k = 1; k <= nr; k++) if (ROOTS[k] != "" && (r == ROOTS[k] || index(r, ROOTS[k] "/") == 1)) {
        rel = (r == ROOTS[k]) ? "" : substr(r, length(ROOTS[k]) + 2)
        return rel == "" || rel == wi || index(wi, rel "/") == 1          # the file, or a directory holding it
      }
      return endswith(r, "/" wi)                                          # outside both spellings of the root (an alias) — suffix
    }
    function count_mentions(s,   i) { for (i = 1; i <= n; i++) if (!hit[i] && (mention(s, w[i]) || mention_base(s, b[i], w[i]))) hit[i] = 1 }
    function count_target(t,   r, i) {
      r = resolve(cwd, t)
      if (r == "?") { unresolved = 1; return }
      for (i = 1; i <= n; i++) if (!hit[i] && touches(r, w[i])) hit[i] = 1
    }
    # One segment — tokens a..e. Words, redirect targets, then the command decides which words it writes.
    function judge(a, e,   i, d, nw, W, k, c, j, sc, inpl, nf, F, last, sub_, txt) {
      nw = 0; txt = ""; unresolved = 0
      for (i = a; i <= e; i++) {
        if (substr(T[i], 1, 1) == "\003") { txt = txt " " substr(T[i], 2); continue }   # heredoc body: text only
        txt = txt " " T[i]
        if (substr(T[i], 1, 1) == "\002") {
          d = substr(T[i], 2)
          if (i < e && d ~ />/ && d !~ /&$/) count_target(T[i + 1])      # > >> &> >| — the next word is written
          if (i < e) { i++; txt = txt " " T[i] }                            # < << <<< and >&2 — the next word is not
          continue
        }
        W[++nw] = T[i]
      }
      k = 1
      while (k <= nw && (W[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || W[k] ~ /^(sudo|env|time|nice|nohup|command|builtin|exec)$/)) k++
      c = (k <= nw) ? W[k] : ""; sub(/.*\//, "", c)
      if (c == "cd" || c == "pushd") {
        if (k < nw && W[k + 1] != "-") { j = resolve(cwd, W[k + 1]); cwd = (j == "?" || substr(j, 1, 1) == "@") ? "" : j } else cwd = ""
      } else if (c ~ /^(rm|rmdir|touch|truncate|unlink|tee|mv|shred)$/) {
        for (j = k + 1; j <= nw; j++) if (W[j] !~ /^-/) count_target(W[j])
      } else if (c ~ /^(cp|install|ln|rsync)$/) {
        last = ""; for (j = k + 1; j <= nw; j++) if (W[j] !~ /^-/) last = W[j]
        if (last != "") count_target(last)
      } else if (c == "sed" || c == "gsed") {
        inpl = 0; sc = 0; nf = 0
        for (j = k + 1; j <= nw; j++) {
          if (W[j] ~ /^-[A-Za-z]*i/ || W[j] ~ /^--in-place/) { inpl = 1; if (W[j] == "-i" && j < nw && W[j + 1] == "") j++; continue }
          if (W[j] ~ /^(-e|-f|--expression|--file)$/) { sc = 1; j++; continue }
          if (W[j] ~ /^-/) continue
          F[++nf] = W[j]
        }
        if (inpl) for (j = (sc ? 1 : 2); j <= nf; j++) count_target(F[j])
      } else if (c == "git") {
        j = k + 1; while (j <= nw && W[j] ~ /^-/) { if (W[j] == "-C") { unresolved = 1; break } j++ }
        sub_ = (j <= nw) ? W[j] : ""
        if (sub_ ~ /^(checkout|restore|mv|rm)$/) { for (j = j + 1; j <= nw; j++) if (W[j] !~ /^-/) count_target(W[j]) }
        else if (sub_ !~ /^(diff|log|show|status|blame|grep|ls-files|ls-tree|rev-parse|describe|shortlog|reflog|branch|remote|fetch|tag|add|commit|config|cat-file|show-ref|merge-base|worktree|push)$/) unresolved = 1
      } else if (c == "find") {
        for (j = k + 1; j <= nw; j++) if (W[j] ~ /^-(delete|exec|execdir|ok|okdir|fprint.*|fls)$/) unresolved = 1
      } else if (c == "awk" || c == "gawk") {
        for (j = k + 1; j <= nw; j++) if (W[j] ~ />/ || W[j] ~ /^-i/) unresolved = 1
      } else if (c !~ /^(cat|less|more|head|tail|grep|egrep|fgrep|rg|ag|ls|wc|diff|cmp|file|stat|echo|printf|jq|yq|bat|tree|pwd|which|type|test|\[|true|false|sort|uniq|cut|tr|basename|dirname|realpath|readlink|nl|od|hexdump|xxd|strings|column|fold|printenv|date|sleep|mkdir|du|df|ps|kill|pgrep|lsof|open|code|man)$/ && c != "") unresolved = 1
      if (unresolved) count_mentions(txt)                                 # cannot tell what it writes — the old name match
    }
    BEGIN { n = split(ENVIRON["ORANGEKIT_SRC_LIST"], w, "\n")
            for (i = 1; i <= n; i++) { b[i] = w[i]; sub(/.*\//, "", b[i]) }
            nr = split(ENVIRON["ORANGEKIT_ROOTS"], ROOTS, "\n"); for (i = 1; i <= nr; i++) if (ROOTS[i] != "") ROOTS[i] = norm(ROOTS[i]) }
    # A Windows file_path (C:\…\src\a.ts) never ended in "/src/a.ts" — an Edit-only session was never blocked there (N3)
    /^E\t/ { p = substr($0, 3); if (p ~ /^[A-Za-z]:\\/) gsub(/\\/, "/", p)
             for (i = 1; i <= n; i++)
               if (!hit[i] && (p == w[i] || substr(p, length(p) - length(w[i])) == "/" w[i])) hit[i] = 1
             next }
    /^B\t/ { line = substr($0, 3); i = index(line, "\t")
             cwd = substr(line, 1, i - 1); cwd = (cwd == "") ? "" : norm(cwd)
             tokenize(substr(line, i + 1))
             # A heredoc body is data, not commands: keep it as text (the fallback still sees a path written by `python - <<EOF`)
             hd = ""; for (i = 1; i <= nt; i++) {
               if (hd != "") { if (T[i] == hd) hd = ""; T[i] = "\003" T[i]; continue }
               if (T[i] ~ /^\002<<-?$/ && i < nt) { hd = T[i + 1]; sub(/^-/, "", hd); i++ }   # <<-EOF tokenizes as << -EOF
             }
             s0 = 1
             for (i = 1; i <= nt + 1; i++) if (i > nt || substr(T[i], 1, 1) == "\001") { if (i > s0) judge(s0, i - 1); s0 = i + 1 }
             next }
    END { for (i = 1; i <= n; i++) if (hit[i]) print w[i] }' "$ORANGEKIT_TI"
}
WORK_CHANGED=$(_session_touched)
[ -z "$WORK_CHANGED" ] && { _gate_note "not judged: no source or PRD touched by this session"; exit 0; }
_gate_note "judgement reached: this session changed source or PRD files"
PRD_CHANGED=$(grep <<<"$WORK_CHANGED" -E '(^|/)docs/prd/.*\.md$' | grep -vE '(^|/)input-text/' || true)
SRC_CHANGED=$(grep <<<"$WORK_CHANGED" -vE '(^|/)docs/prd/.*\.md$' || true)

# ── 1-d. Is the PRD this session wrote ready to implement ─────────────
# The document carries the state: `Status:` at the top of the template and the `[ ]` in §6 "Open items". `/prd-reviewer` closes them and changes it to `Reviewed`.
# A document with neither a status line nor open items (glossary · ledger · another form) is not judged, and neither is a PRD this session did not touch.
# Open `[owner]` · `[question]` items (a question proceeds on the recommendation and is asked in the next conversational session) are subtracted from the count **only in form-2 documents** (an old PRD counts as before) — a modular one follows the form marker of prd-overload.md.
_PRD_MARK_RE='(양식|[Ff]ormat)[*]*[[:space:]]*:[*]*[[:space:]]*2([^0-9]|$)'
_prd_fmt2() {   # $1 = PRD file path → 0 when it has the form-2 marker
  local f="$1" pre rest d
  grep -qE "$_PRD_MARK_RE" "$f" 2>/dev/null && return 0
  pre="${f%docs/prd/*}docs/prd/"; rest="${f##*docs/prd/}"
  case "$rest" in */*) d="$pre${rest%%/*}"; [ -f "$d/prd-overload.md" ] && grep -qE "$_PRD_MARK_RE" "$d/prd-overload.md" 2>/dev/null && return 0 ;; esac
  return 1
}
PRD_OPEN=$(while IFS= read -r f; do
  _f2=0; [ -f "$f" ] && _prd_fmt2 "$f" && _f2=1
  [ -f "$f" ] && awk -v f="$f" -v f2="$_f2" '
    !st && NR <= 15 && match($0, /(상태|Status)[*]*[[:space:]]*:[*]*[[:space:]]*/) { st = 1; v = tolower(substr($0, RSTART + RLENGTH)); draft = (v ~ /^draft/) }
    /^#+ / { sec = ($0 ~ /(열린 (항목|질문)|Open (items|questions))/) }
    sec && /^[[:space:]]*- \[ \]/ { if (!f2 || tolower($0) !~ /^[[:space:]]*- \[ \][[:space:]]*\[(소유자|owner|질문|question)\]/) n++ }   # an open owner or question item is not a reason to block (for that feature the maker picks the default)
    END { if (draft || n) printf "  - %s — %s · open items: %d\n", f, (draft ? "Draft" : (st ? "Reviewed" : "no status")), n }' "$f"
done <<<"$PRD_CHANGED" 2>/dev/null || true)
# Form defects — run prd-lint once per **root** of the PRD this session touched (a single file for a single PRD, the docs/prd/<name>/ directory for a modular one) and add up the defect counts.
# A PRD with no form marker (Format: 2) is not judged by lint, which prints defects=0. When the script is missing or its last line cannot be read it is undecidable — no block.
_prd_root() {   # path → root: the file itself when it sits directly under docs/prd/, the directory when one level deeper — but without prd-overload.md in that directory (not modular) it is per file
  local p="$1" pre rest d; pre="${p%docs/prd/*}docs/prd/"; rest="${p##*docs/prd/}"   # docs/prd/ in the path is the last occurrence
  case "$rest" in
    */*) d="$pre${rest%%/*}"; if [ -f "$d/prd-overload.md" ]; then printf '%s' "$d"; else printf '%s' "$p"; fi ;;
    *) printf '%s' "$p" ;;
  esac
}
PRD_LINT_N=0
_lint="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/skills/prd-reviewer/scripts/prd-lint.sh"
if [ -n "$PRD_CHANGED" ] && [ -f "$_lint" ]; then
  _lint_lines=$(while IFS= read -r _r; do
      [ -n "$_r" ] && _prd_root "$_r" && printf '\n'
    done <<<"$PRD_CHANGED" | sort -u | while IFS= read -r _r; do
      [ -n "$_r" ] || continue
      _lo=$(bash "$_lint" "$_r" 2>/dev/null | tail -1 || true)
      if [[ "$_lo" == "PRDLINT defects="* ]]; then
        _ld=${_lo#PRDLINT defects=}; _ld=$(orangekit_num "${_ld%% *}")
        [ "$_ld" -le 0 ] || printf '  - %s — %d format defect(s)\n' "$_r" "$_ld"
      fi
    done || true)
  if [ -n "$_lint_lines" ]; then
    PRD_LINT_N=$(orangekit_num "$(grep <<<"$_lint_lines" -c . || true)")
    PRD_OPEN="${PRD_OPEN:+$PRD_OPEN
}$_lint_lines"
  fi
fi
PRD_BLOCK=""; PRD_KEY=$(printf 'prd|%s' "$PRD_OPEN" | cksum | awk '{ print $1 }')
# A state already announced stays silent at the first stop of a new prompt (same rule as closure-seen in the plan gate)
[ "$STOP_ACTIVE" = "true" ] || [ "$(cat "$(orangekit_state_dir)/closure-seen" 2>/dev/null || true)" != "$PRD_KEY" ] || PRD_OPEN=""
[ -z "$PRD_OPEN" ] || PRD_BLOCK=$(printf 'The PRD this session wrote **has not finished review** — if it ends here, the next work implements this draft.\n\n%s\n\nUse `/prd-reviewer` to fix the text and close the open items, then change the status to `Reviewed YYYY-MM-DD`.%s If findings you already received exist only in the conversation, put them into the document now. **No subagent is running — do not wait for more results.** If you need an answer from the user, report what you are asking and stop (stopping again in the same state is not blocked).' "$PRD_OPEN" "$([ "$PRD_LINT_N" -gt 0 ] && printf ' The list of form defects comes from `bash %s <PRD path>` (ledger · zero/add/admin path rows · owner decisions · fingerprint).' "$_lint")")
if [ -z "$SRC_CHANGED" ]; then
  [ -n "$PRD_BLOCK" ] || exit 0
  FR_BLOCK="$PRD_BLOCK"; PLAN_KEY="$PRD_KEY"; _emit_plan
  exit 0
fi

SRC_COUNT=$(orangekit_num "$(grep <<<"$SRC_CHANGED" -c . || printf '0')")
[ "$SRC_COUNT" -eq 0 ] && exit 0

# ── 2. Did the build/tests actually run? ──────────────────────────────
# Extracts only the command of Bash tool calls from the transcript JSONL and judges on that.
#
# **The verdict has three states. "Undecidable" must not be folded into "did not run".**
# jq is not in a default macOS install. Folding it would block every session that did run the build,
# and then the user turns the hook off and its blocking power becomes 0 (the principle security-check.sh wrote down).
# Same discipline as guide-freshness.sh --offline: an undecided verdict is reported explicitly, never asserted.
UNDECIDABLE=""
if ! command -v jq >/dev/null 2>&1; then
  UNDECIDABLE="jq not installed"
elif [ -z "$TRANSCRIPT" ] || [ ! -r "$TRANSCRIPT" ]; then
  UNDECIDABLE="transcript cannot be read"
fi

if [ -n "$UNDECIDABLE" ]; then
  orangekit_emit_notice "Stop" "$(printf '%s source files changed, but whether the build/tests ran **cannot be determined** (%s).\n\nNot blocking — check it yourself. Installing jq makes this gate work again.' \
    "$SRC_COUNT" "$UNDECIDABLE")" 2>/dev/null || true
  exit 0
fi

# Recognition works on **the first token of a segment** — the same discipline as security-check's exemptions.
# The old one-line regex was wrong in both directions (evaluation v9 · E-60): it counted `echo npm run build` and `grep 'pnpm build'`
# as runs (v2 stop-guard's failure had survived, merely narrowed), while it failed to recognize the very
# `pytest` (bare command) the fastapi preset prescribes, plus `python -m pytest` · `tsc --noEmit` · `jest`, and so **blocked a session
# that had run its own prescription.** A false-positive block makes the user turn the hook off, and a hook that is off blocks nothing.
#
# Three categories: ① the verifier is itself the command (pytest · jest · tsc · make …) ② verification vocabulary follows
# a runner (npm run build · python -m pytest · npx tsc · uv run pytest …) ③ a subcommand of a language tool
# (cargo test · go vet …). A segment carrying install vocabulary (install, add) is excluded from ② —
# `python -m pip install pytest` is not verification. Known limit: if a line of a heredoc **body** in a file
# starts with a verifier name it is counted as a run — the inherent boundary of judging from command text alone.
#
# The commands are the V lines of the transcript index — what the old `jq … | awk` pass fed this awk. awk now reads the file
# itself, so no writer can die of SIGPIPE when it exits early (that 141 under pipefail once read "ran" as "did not run" and
# blocked almost every turn of a long session — consumer report 2026-10-23~28).
# Both recognition functions report "did it run" together with **the time it last ran** (the index's Z lines) — 2-d below compares it with the last edit time.
# An entry without a Z line (an old cache) leaves the time empty, and when it is empty no order judgment is made (undecidable = no block).
# "Last" is the **latest time**, not the last line in the file: the index appends subagents after the main session, so picking by line order
# hides the verification main just ran behind an older one of a subagent that finished earlier (every re-verification was blocked with the same stale time).
_verification_ran() {   # awk exits 0 even when it finds nothing — an exit 1 inside a command substitution would fire the ERR trap and be logged in hookrun.log as an error
  local r; r=$(_verification_scan)
  [ -n "$r" ] || return 1
  VERIFY_TS=${r#*$'\t'}; return 0
}
_verification_scan() {
  awk '
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
    substr($0, 1, 2) != "V\t" { next }
    { $0 = substr($0, 3) }
    function head(s) {
      sub(/^[ \t]+/, "", s)
      while (match(s, /^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+/)) s = substr(s, RLENGTH + 1)
      while (match(s, /^(time|env|nice|sudo|command)[ \t]+/)) s = substr(s, RLENGTH + 1)
      if (match(s, /^timeout[ \t]+[0-9]+[a-z]?[ \t]+/)) s = substr(s, RLENGTH + 1)
      if (match(s, /^(bash|sh|zsh)[ \t]+-c[ \t]+["\047]?/)) s = substr(s, RLENGTH + 1)
      return s
    }
    { n = split($0, seg, /;|&&|\|\|/)
      for (i = 1; i <= n; i++) {
        s = head(seg[i]); split(s, w, /[ \t]+/); t = w[1]; sub(/.*\//, "", t)
        if (t ~ /^(pytest|jest|vitest|mocha|tsc|vue-tsc|ruff|mypy|pyright|eslint|biome|tox|nox|gradlew|gradle|mvnw|mvn|make|xcodebuild)$/) { found = 1; if (ts > last) last = ts; next }
        if (s ~ /(^|[ \t])(install|add|i)([ \t]|$)/) continue
        if (t ~ /^(pnpm|npm|yarn|bun|npx|bunx|uv|poetry|pipx|python|python3|py|deno)$/ \
            && s ~ /[ \t][a-z:_-]*(build|test|typecheck|check|lint|pytest|unittest|jest|vitest|mocha|tsc|ruff|mypy|clippy)[a-z:_-]*([ \t"\047]|$)/) { found = 1; if (ts > last) last = ts; next }
        if (t ~ /^(cargo|go|dotnet|swift)$/ && s ~ /^[a-z0-9.\/-]+[ \t]+(build|test|check|clippy|vet)([ \t]|$)/) { found = 1; if (ts > last) last = ts; next }
        # App axis — flutter·dart count only when the subcommand is a verification (flutter pub get·flutter run are not)
        if (t ~ /^(flutter|dart)$/ && s ~ /^[a-z0-9.\/-]+[ \t]+(analyze|test|build)([ \t]|$)/) { found = 1; if (ts > last) last = ts; next }
      } }
    END { if (found) print "1\t" last }' "$ORANGEKIT_TI"
}
BUILD_RAN=0; VERIFY_TS=""
_verification_ran && BUILD_RAN=1

# ── 2-v. config `commands.verify` — the end is not "the build passed" but "migration → build → boot → readiness signal" ──
# OT26 evaluation (2026-11): in all 5 tools, in all 3 runs, install·migrate·build were not run at the end of stages 4·5 and stages 4·6 ended
# with health failing. This gate knew only build/test and let those sessions pass. When a project fixes a single verify line,
# ⓐ the guidance becomes that line and ⓑ a session that **actually ran** that command is recognised as verified.
# Recognition happens only when the command string of a Bash call (an actual tool call) **contains** verify — but if that call's first token
# is echo·printf·grep·cat it is a mention, not an execution (the failure of the v2 stop-guard: `echo npm run build` counted as grounds for passing).
# Runs of whitespace are folded to one before comparing.
CFG="${ORANGEKIT_CONFIG_PATH:-$ORANGEKIT_ROOT/orangekit.config.json}"
BUILD_CMD=""; TEST_CMD=""; VERIFY_CMD=""
if [ -f "$CFG" ] && command -v jq >/dev/null 2>&1; then
  BUILD_CMD=$(jq -r '.techStack.commands.build // empty' "$CFG" 2>/dev/null || printf '')
  TEST_CMD=$(jq -r '.techStack.commands.test // empty' "$CFG" 2>/dev/null || printf '')
  VERIFY_CMD=$(jq -r '.techStack.commands.verify // empty' "$CFG" 2>/dev/null || printf '')
fi
_verify_cmd_ran() {   # is there a V line that actually ran ${VERIFY_CMD}? — if so, VERIFY_TS gets the last run time
  # If verify is `a && b && c`, each piece (split on `&&` · `;`) is looked at — whether run on one line or split up, **every piece must have run**
  # (blocking a session that ran a long build separately would be a false positive). The time is the **earliest** of the per-piece last runs — if even one piece
  # is before the last edit, 2-d sees stale verification. If even one piece has no time (an old cache) the time is left empty (undecidable = no order judgement).
  local r
  [ -n "$VERIFY_CMD" ] || return 1
  r=$(ORANGEKIT_VERIFY_CMD="$VERIFY_CMD" awk '
    function squash(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    # if a piece is `cd <path>`, it is the same when the end of the path actually moved to matches (cd with an absolute path is the same directory)
    function has_cd(s, d,   k, tok, w2) {
      while ((k = index(s, "cd ")) > 0) { s = substr(s, k + 3); split(s, w2, " "); tok = w2[1]; gsub(/[()"\047;&|]/, "", tok)
        if (tok == d || (length(tok) > length(d) && substr(tok, length(tok) - length(d)) == "/" d)) return 1 }
      return 0 }
    BEGIN { want = squash(ENVIRON["ORANGEKIT_VERIFY_CMD"]); if (want == "") exit 1
      m = split(want, raw, /&&|;/); k = 0
      for (i = 1; i <= m; i++) { q = squash(raw[i]); if (q != "") part[++k] = q }
      if (k == 0) exit 1 }
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
    substr($0, 1, 2) != "V\t" { next }
    { s = substr($0, 3); gsub(/\037/, " ", s); s = squash(s)
      t = s; sub(/^([A-Za-z_][A-Za-z0-9_]*=[^ ]* )*/, "", t); sub(/^(time|env|nice|sudo|command) /, "", t)
      split(t, w, " "); c = w[1]; sub(/.*\//, "", c)
      if (c ~ /^(echo|printf|grep|cat)$/) next      # mentioning the string is not running it
      # right **after** the piece (before the next `;` · background `&` — `&&` chains · redirections `2>&1` · `&>` · a closing `)` are skipped: `a && b || true` also masks the failure of a) a line that masks failure with `|| true` · `; true` is not evidence —
      # an earlier cleanup (`pkill x || true; npm test`) or a later other command (`npm test; kill %1 || true`) does not mask that piece
      for (i = 1; i <= k; i++) if (((p = index(s, part[i])) > 0 && substr(s, p + length(part[i])) !~ /^([^;&]|&&|>&[0-9]|&>)*(\|\||;) ?(true|:)( |;|\)|$)/) || (part[i] ~ /^cd / && has_cd(s, substr(part[i], 4)))) {
        if (ts != "" && ts > last[i]) last[i] = ts
        seen[i] = 1 } }
    END { for (i = 1; i <= k; i++) if (!seen[i]) exit 0
      low = ""; none = 0
      for (i = 1; i <= k; i++) { if (last[i] == "") { none = 1; break }
        if (low == "" || last[i] < low) low = last[i] }
      print "1\t" (none ? "" : low) }' "$ORANGEKIT_TI")
  [ -n "$r" ] || return 1
  r=${r#*$'\t'}
  if [ -z "$VERIFY_TS" ] || [[ "$r" > "$VERIFY_TS" ]]; then VERIFY_TS="$r"; fi
  return 0
}
if [ -n "$VERIFY_CMD" ]; then
  # For a project that set verify, the completion evidence is **that one line** (schema: "this instead of build/test"). A session that ran only unit tests cannot close —
  # run9: the unit tests passed but the app died at startup · an SDK major mismatch. The app preset's verify carries the native build check (#44).
  # The verification time must also be verify's, so that 2-d's "after the last edit" judgement sees the same line. A project that did not set verify is unchanged.
  BUILD_RAN=0; VERIFY_TS=""; _verify_cmd_ran && BUILD_RAN=1
elif [ "$BUILD_RAN" -eq 0 ]; then _verify_cmd_ran && BUILD_RAN=1; else _verify_cmd_ran || true; fi

# ── 2-d. Did verification run **after the last edit**? ─────────────────
# "Once, somewhere in the session" is not grounds for passing — a file edited after the tests ran has never been verified. In the OT26 evaluation (2026-11),
# in the run where the main agent coded directly the last source edit came **after** the last verification, and the defect-fix phase (stages 4~6) was like that in all 3 runs.
# The time is the index's Z line (ISO UTC for main and subagents alike). An edit = the source path of an Edit·Write, or a Bash write segment
# (`sed -i` · `>`/`>>` · `tee` · `cp`/`mv` destination) that points at a changed file of this session. An edit and a verification inside the same assistant entry
# (the same time) count as the verification being later. If an entry without a time is mixed in (an old cache) no order judgment is made — undecidable.
_last_edit_ts() {   # $1 target file list (newline-separated) — if absent, every source this session changed
  ORANGEKIT_SRC_LIST="${1:-$SRC_CHANGED}" awk '
    function endswith(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    function is_src(p,   i) { if (p ~ /^[A-Za-z]:\\/) gsub(/\\/, "/", p)
      for (i = 1; i <= n; i++) if (p == w[i] || endswith(p, "/" w[i])) return 1
      return 0 }
    function mentions(s,   i, k, pre, post, p) {
      for (i = 1; i <= n; i++) { p = b[i]; k = index(s, p)
        while (k > 0) { pre = (k > 1) ? substr(s, k - 1, 1) : ""; post = substr(s, k + length(p), 1)
          if (pre !~ /[A-Za-z0-9_.-]/ && post !~ /[A-Za-z0-9_.-]/) return 1
          k2 = index(substr(s, k + 1), p); k = (k2 > 0) ? k + k2 : 0 } }
      return 0 }
    # a redirection is a write only when its **target** is a changed file — `2>/dev/null` · `=>` · `> /tmp/x` · `2>&1` are not edits
    function redir_hits(s,   t) {
      while (match(s, /[^<>=]>>?[ \t]*[^ \t&|;<>]+/)) { t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH); sub(/^[^>]*>>?[ \t]*/, "", t); if (mentions(t)) return 1 }
      return 0 }
    BEGIN { n = split(ENVIRON["ORANGEKIT_SRC_LIST"], w, "\n"); for (i = 1; i <= n; i++) { b[i] = w[i]; sub(/.*\//, "", b[i]) } }
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
    substr($0, 1, 2) != "T\t" { next }
    { l = substr($0, 3) }
    l ~ /^E\t/ { if (is_src(substr(l, 3))) { if (ts == "") miss = 1; else if (ts > last) last = ts } ; next }
    l ~ /^B\t/ { c = l; sub(/^B\t[^\t]*\t/, "", c); gsub(/\037/, " ", c)
      if ((c ~ /(^|[ \t;&|(])(sed|gsed)[ \t]+-[A-Za-z]*i|(^|[ \t;&|(])tee[ \t]|(^|[ \t;&|(])(cp|mv|install)[ \t]/ && mentions(c)) || redir_hits(c)) {
        if (ts == "") miss = 1; else if (ts > last) last = ts } }
    END { if (miss) print "?"; else print last }' "$ORANGEKIT_TI"
}
EDIT_TS=""
if [ "$BUILD_RAN" -eq 1 ]; then
  EDIT_TS=$(_last_edit_ts)
  if [ -n "$EDIT_TS" ] && [ "$EDIT_TS" != "?" ] && [ -n "$VERIFY_TS" ] && [[ "$EDIT_TS" > "$VERIFY_TS" ]]; then
    BUILD_RAN=0; STALE_VERIFY="$VERIFY_TS"
  fi
fi

# ── 2-e. Is every FR of the PRD in tasks.md? — the phase-closure gate ───
# The 3 runs of the same PRD (OT26 2026-11) ended with 7·59·8 FRs defined in the PRD written nowhere in tasks.md, and those FRs stayed
# unimplemented. "0 blank cells" alone does not catch it — the problem is an FR with no row at all. Checked only for work whose dev/active/*/tasks.md has an FR
# mapping table. The PRD scope is the prd path that plan.md·tasks.md point at, else every file under dev/docs/prd·docs/prd. Only **definition rows**
# (the first cell of `| FR-nnn |` · a `## FR-nnn` heading) count as ids — a group like `FR-201~284` in an overview is not a definition. On the tasks.md side it counts as decided
# wherever it is written (a mapping row · `Excluded: FR-nnn — reason` · an abbreviation like `FR-101·102·104~110`). With no PRD or no mapping table nothing is judged.
# Missing-table verdict — run4 (2026-12) had no FR mapping table in tasks.md, so the FR check never turned on (21 of 97 PRD FRs unmentioned), and one
# deliverable built from the same bundle finished with screen elements missing because it had no "Screen map". A structure where the check runs only if the table exists is a hole: skip the table and you pass.
# Is there a design bundle (or MASTER.md)? — **the same way as conformance.sh find_bundle** (if the two differ, one of them becomes a lie):
# the standard place (dev/docs/design) first, otherwise a shallow sweep (depth 5) for manifest.json, and one with screens/ and assets/ beside it counts as a bundle.
# A project whose supplied bundle sat somewhere else read as "no bundle" and the screen-map table check was switched off (review E · 2026-12).
_has_design_bundle() {
  { find "$ORANGEKIT_ROOT/dev/docs/design" -maxdepth 3 -type f \( -name manifest.json -o -name MASTER.md \) 2>/dev/null || true; } | grep -q . && return 0
  local f
  while IFS= read -r f; do
    [ -d "$(dirname "$f")/screens" ] && [ -d "$(dirname "$f")/assets" ] && return 0
  done < <({ find "$ORANGEKIT_ROOT" -maxdepth 5 \( -name node_modules -o -name .git -o -path "$ORANGEKIT_ROOT/.claude/.orangekit" \) -prune -o -name manifest.json -type f -print 2>/dev/null || true; } | head -50)
  return 1
}
_missing_tables() {   # stdout: "FR" · "SCREEN" lines — tables that should exist but do not
  local tf
  tf=$({ ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; } | head -1); [ -n "$tf" ] || return 0
  # Give ls several globs and one empty one makes ls fail, so the condition goes false — use find to ask "is there at least one"
  if { find "$ORANGEKIT_ROOT/dev/docs/prd" "$ORANGEKIT_ROOT/docs/prd" -name '*.md' -type f 2>/dev/null || true; } | grep -q .; then
    grep -qE '^\| *\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || printf 'FR\n'
  fi
  if _has_design_bundle; then
    grep -qE '^## *(Screen map|화면 대조)' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || printf 'SCREEN\n'
  fi
  return 0
}
# An FR id is either `FR-101` or carries module prefixes (`FR-AUTH-001`) — a large modular PRD restarts the numbering per module. While prefixes were not read, a 506-row
# mapping table was blocked as "no table"; dropping the prefix and comparing numbers alone would make FR-AUTH-001 and FR-PAY-001 the same id.
# takes one file per line and runs `"$@" <file>` — `xargs -I{}` on BSD fails silently (no stderr) when the substituted result exceeds 255 bytes, and the gate read empty input and passed
_each() { local _f; while IFS= read -r _f; do [ -f "$_f" ] || continue; "$@" "$_f" || true; done; return 0; }
_FR_ID_AWK='function fr_num(x) { sub(/^.*[^0-9]/, "", x); return x + 0 }
    function fr_mod(x) { sub(/^FR[-_ ]?/, "", x); if (x !~ /^[A-Z]/) return ""; sub(/[0-9]+$/, "", x); gsub(/_/, "-", x); return x }'
_fr_unmapped() {   # stdout: one unresolved FR id per line, last line "BLANK <number of rows with a blank cell>"
  local tfiles pfiles="" ref p
  tfiles=$(grep -lE '^\| *\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true)
  [ -n "$tfiles" ] || return 0
  ref=$({ grep -hoE '[A-Za-z0-9_./-]*(^|/)prd/[A-Za-z0-9_./-]*' "$ORANGEKIT_ROOT"/dev/active/*/plan.md "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; } | sed 's#^\./##' | sort -u)
  for p in $ref; do
    [ -d "$ORANGEKIT_ROOT/$p" ] && pfiles="$pfiles"$'\n'"$(find "$ORANGEKIT_ROOT/$p" -name '*.md' 2>/dev/null)"
    [ -f "$ORANGEKIT_ROOT/$p" ] && pfiles="$pfiles"$'\n'"$ORANGEKIT_ROOT/$p"
  done
  pfiles=$(grep <<<"$pfiles" -v '^$' | grep -vE '(^|/)input-text/' || true)
  [ -n "$pfiles" ] || pfiles=$(find "$ORANGEKIT_ROOT/dev/docs/prd" "$ORANGEKIT_ROOT/docs/prd" -name '*.md' 2>/dev/null | grep -vE '(^|/)input-text/' || true)
  [ -n "$pfiles" ] || return 0
  local defined mentioned
  defined=$(printf '%s\n' "$pfiles" | _each awk '
    '"$_FR_ID_AWK"'
    match($0, /^\|[[:space:]]*\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+\**[[:space:]]*\|/) || match($0, /^#+[[:space:]]+\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/) {
      s = substr($0, RSTART, RLENGTH); match(s, /FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/); s = substr(s, RSTART, RLENGTH); print "FR-" fr_mod(s) fr_num(s) }' 2>/dev/null | sort -u)
  [ -n "$defined" ] || return 0
  mentioned=$(grep <<<"$tfiles"$'\n'"$(ls "$ORANGEKIT_ROOT"/dev/archive/*/tasks.md 2>/dev/null || true)" -v '^$' | _each awk '
    '"$_FR_ID_AWK"'
    # read one id, then its abbreviations (`·002` · `, 003` · `~010`) piece by piece — folded into one regex, mawk (the Debian default) fails to match
    { s = $0
      while (match(s, /FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/)) {
        tok = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH); mod = fr_mod(tok); a = fr_num(tok); print "FR-" mod a
        while (match(s, /^[[:space:]]*(·|,|~)[[:space:]]*[0-9]+/) || match(s, /^[[:space:]]*~[[:space:]]*FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/)) {
          tok = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1); bb = fr_num(tok)
          if (index(tok, "~") && bb >= a && bb - a <= 500) for (j = a + 1; j <= bb; j++) print "FR-" mod j
          else print "FR-" mod bb
          a = bb
        } } }' 2>/dev/null | sort -u)
  comm -23 <(printf '%s\n' "$defined") <(printf '%s\n' "$mentioned")
  printf 'BLANK %s\n' "$(printf '%s\n' "$tfiles" | _each awk -F'|' '
    /^\|[[:space:]]*\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/ { sub(/^\|/, ""); sub(/\|[[:space:]]*$/, ""); n = split($0, c, "|")
      for (i = 2; i <= n; i++) { v = c[i]; gsub(/[[:space:]]/, "", v); if (v == "") { blank++; break } } }
    END { print blank + 0 }' 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
}
# PRD file list — the prd paths plan.md · tasks.md point at, else all of dev/docs/prd · docs/prd (the same reading as _fr_unmapped)
_prd_files() {
  local pf="" ref p
  ref=$({ grep -hoE '[A-Za-z0-9_./-]*(^|/)prd/[A-Za-z0-9_./-]*' "$ORANGEKIT_ROOT"/dev/active/*/plan.md "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; } | sed 's#^\./##' | sort -u)
  for p in $ref; do
    [ -d "$ORANGEKIT_ROOT/$p" ] && pf="$pf"$'\n'"$(find "$ORANGEKIT_ROOT/$p" -name '*.md' 2>/dev/null)"
    [ -f "$ORANGEKIT_ROOT/$p" ] && pf="$pf"$'\n'"$ORANGEKIT_ROOT/$p"
  done
  pf=$(grep <<<"$pf" -v '^$' | grep -vE '(^|/)input-text/' || true)
  [ -n "$pf" ] || pf=$(find "$ORANGEKIT_ROOT/dev/docs/prd" "$ORANGEKIT_ROOT/docs/prd" -name '*.md' 2>/dev/null | grep -vE '(^|/)input-text/' || true)
  printf '%s\n' "$pf" | grep -v '^$' || true
  return 0
}
# 3.55.0 (contract C3) — the F-/R- ids that the PRD section 3.4 tables (field dictionary · rule table) define must also have one row each in tasks.md, like FRs.
# A definition = the first cell of a table row inside the section 3.4 (`F-<lowercase letters, digits, ->` · `R-<digits>`). Form 1 (no section 3.4) has 0 definitions, so it is not judged.
# stdout: one unresolved id per line, last line "BLANK <number of rows with a blank cell>"
_fx_unmapped() {
  local tfiles pfiles defined mentioned
  tfiles=$(ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true); [ -n "$tfiles" ] || return 0
  pfiles=$(_prd_files); [ -n "$pfiles" ] || return 0
  defined=$(printf '%s\n' "$pfiles" | _each awk '
    /^#+[[:space:]]/ { match($0, /^#+/); lv = RLENGTH
      if ($0 ~ /^#+[[:space:]]+\**3\.4([[:space:]]|$)/) { in34 = 1; l34 = lv } else if (in34 && lv <= l34) in34 = 0
      next }
    in34 && /^\|/ { c = $0; sub(/^\|[[:space:]]*[*`]*/, "", c); sub(/[*`[:space:]]*\|.*$/, "", c)
      if (c ~ /^F-[a-z0-9]+(-[a-z0-9]+)*$/ || c ~ /^R-[0-9]+$/) print c }' 2>/dev/null | sort -u)
  [ -n "$defined" ] || return 0
  mentioned=$(grep <<<"$tfiles"$'\n'"$(ls "$ORANGEKIT_ROOT"/dev/archive/*/tasks.md 2>/dev/null || true)" -v '^$' | _each cat 2>/dev/null \
    | grep -oE '(^|[^A-Za-z0-9-])(F-[a-z0-9]+(-[a-z0-9]+)*|R-[0-9]+)' | sed -E 's/^[^FR]//' | sort -u || true)
  comm -23 <(printf '%s\n' "$defined") <(printf '%s\n' "$mentioned")
  printf 'BLANK %s\n' "$(printf '%s\n' "$tfiles" | _each awk -F'|' '
    /^\|[[:space:]]*[*`]*(F-[a-z0-9]+(-[a-z0-9]+)*|R-[0-9]+)[*`]*[[:space:]]*\|/ { sub(/^\|/, ""); sub(/\|[[:space:]]*$/, ""); n = split($0, c, "|")
      for (i = 2; i <= n; i++) { v = c[i]; gsub(/[[:space:]]/, "", v); if (v == "") { blank++; break } } }
    END { print blank + 0 }' 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
}
# 3.55.0 (E2) — an acceptance-criteria **item** inside an FR (the `1) 2) 3)` numbered items in the "Acceptance criteria" cell of a PRD FR row) must also have, in tasks.md, the test that proves it.
# Item id = `FR-<n>/<k>`. Only FRs with two or more numbered items are covered (`1)` is present and at least one other number). An old form with no section 3.4 in the PRD is not judged.
# A decision = (a) a tasks.md table row whose first cell has `FR-n/k` · `FR-n/k,m` · `FR-n/k·m` (grouped writing) and whose other cells are all filled, or (b) one `Excluded: FR-n/k — reason` line.
# A wildcard (`FR-n/*`) is not counted as a number but as a decision (evading the proof). stdout: one unresolved item id per line
_fi_unmapped() {
  local tfiles pfiles pf defined="" mentioned
  tfiles=$(ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true); [ -n "$tfiles" ] || return 0
  pfiles=$(_prd_files); [ -n "$pfiles" ] || return 0
  while IFS= read -r pf; do
    [ -n "$pf" ] || continue
    grep -qE '^#+[[:space:]]+\**3\.4([[:space:]]|$)' "$pf" 2>/dev/null || continue
    defined="$defined"$'\n'"$(awk '
      '"$_FR_ID_AWK"'
      !/^\|/ { tbl = 0; next }
      /^\|[[:space:]:|-]+$/ { next }
      { n = split($0, c, "|")
        if (!tbl) { tbl = 1; acc = 0; for (i = 2; i < n; i++) if (c[i] ~ /(수용 기준|Acceptance)/) acc = i; next }
        if (!acc || acc >= n) next
        id = c[2]; gsub(/[`*[:space:]]/, "", id)
        if (id !~ /^FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+$/) next
        s = c[acc]; delete seen; cnt = 0
        while (match(s, /(^|[^0-9A-Za-z.\/-])[0-9]+\)/)) {   # a number after `-` is a rule id (`R-412)`) — not an item number (run10: many false positives among 58)
          t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH); gsub(/[^0-9]/, "", t); t = t + 0
          if (!(t in seen)) { seen[t] = 1; cnt++ } }
        if (cnt >= 2 && (1 in seen)) for (k in seen) print "FR-" fr_mod(id) fr_num(id) "/" k }' "$pf" 2>/dev/null)"
  done <<<"$pfiles"
  defined=$({ grep <<<"$defined" -v '^$' || true; } | sort -u)
  [ -n "$defined" ] || return 0
  mentioned=$(grep <<<"$tfiles"$'\n'"$(ls "$ORANGEKIT_ROOT"/dev/archive/*/tasks.md 2>/dev/null || true)" -v '^$' | _each awk '
    '"$_FR_ID_AWK"'
    # read every `FR-n/k(,m)*` token out of one string — including numbers chained after the number with `,` or `·` (mawk cannot match it as a single regex)
    function emit(s,   tok, mod, a, r) {
      while (match(s, /FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+\/[0-9]+/)) {
        tok = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        split(tok, p, "/"); mod = fr_mod(p[1]); a = fr_num(p[1]); print "FR-" mod a "/" (p[2] + 0)
        while (match(s, /^[[:space:]]*(,|·)[[:space:]]*[0-9]+/)) {
          r = substr(s, RSTART, RLENGTH); s = substr(s, RLENGTH + 1); gsub(/[^0-9]/, "", r); print "FR-" mod a "/" (r + 0) } } }
    /^\|/ { n = split($0, c, "|"); ok = 1
      for (i = 3; i < n; i++) { v = c[i]; gsub(/[[:space:]]/, "", v); if (v == "") ok = 0 }
      if (n < 4) ok = 0
      if (ok) { f = c[2]; gsub(/[`*]/, "", f); emit(f) } }
    { i = index(tolower($0), "excluded:"); if (i == 0) i = index($0, "제외:"); if (i > 0) emit(substr($0, i)) }' 2>/dev/null | sort -u)
  comm -23 <(printf '%s\n' "$defined") <(printf '%s\n' "$mentioned")
  return 0
}
# 3.55.0 (contract C5 · #42) — compare the targets of the PRD "Stack pins" table with the declarations in the repository's package.json. A different major version (major.minor for 0.x) is a violation.
# A workspace:/file:/link:/git/range spec is undecidable (report only). When no package.json declares it, it is MISS — blocked only while the plan is closing (below).
# MISS is emitted only when the target looks like an npm package name and is not a runtime · DB · another ecosystem's name (requirements · pyproject · go.mod ...) — the rest are undecidable (notice).
# stdout: "VIOL\t<text>" · "UNDEC\t<target>" · "MISS\t<target>\t<pin>"
_sp_not_npm() {   # $1 lowercase target -> 0 = a runtime · DB, or present in another ecosystem's manifest (not a package.json comparison target)
  case "$1" in node|node.js|nodejs|npm|pnpm|yarn|bun|deno|python|java|go|golang|ruby|php|dotenv-cli|postgres|postgresql|mysql|mariadb|sqlite|redis|mongodb|docker|kubernetes) return 0 ;; esac
  local _m
  while IFS= read -r _m; do [ -n "$_m" ] && grep -qiwF -- "$1" "$_m" 2>/dev/null && return 0; done \
    < <(find "$ORANGEKIT_ROOT" \( -name node_modules -o -name .git -o -name .venv -o -name venv \) -prune -o \( -name 'requirements*.txt' -o -name pyproject.toml -o -name go.mod -o -name Cargo.toml -o -name Gemfile -o -name pom.xml -o -name 'build.gradle*' -o -name composer.json \) -type f -print 2>/dev/null || true)
  return 1
}
_stack_pin_check() {
  command -v jq >/dev/null 2>&1 || return 0
  local pfiles pins pkgs t pin f spec pk sk
  pfiles=$(_prd_files); [ -n "$pfiles" ] || return 0
  pins=$(printf '%s\n' "$pfiles" | _each awk '
    /^#+[[:space:]]/ { match($0, /^#+/); lv = RLENGTH
      if ($0 ~ /^#+[[:space:]]+(스택 고정|Stack pins)/) { ins = 1; ls = lv } else if (ins && lv <= ls) ins = 0
      next }
    ins && /^\|/ { n = split($0, c, "|"); t = c[2]; p = c[3]; gsub(/[`*]/, "", t); gsub(/^[[:space:]]+|[[:space:]]+$/, "", t); gsub(/[`*[:space:]]/, "", p)
      if (t == "" || t ~ /^-+$/ || t ~ /^(대상|Target)$/ || p == "") next
      print t "\t" p }' 2>/dev/null | sort -u)
  [ -n "$pins" ] || return 0
  pkgs=$({ find "$ORANGEKIT_ROOT" \( -name node_modules -o -name dist -o -name build -o -name .git -o -name .next -o -name out -o -name coverage -o -path "$ORANGEKIT_ROOT/.claude" \) -prune -o -name package.json -type f -print 2>/dev/null || true; } | head -100)
  # "major", or "0.minor" for 0.x — an empty string when the digits cannot be read
  _vkey() { local v="$1"; v=$(printf '%s' "$v" | sed -E 's/^[~^<>=v[:space:]]+//'); case "$v" in [0-9]*) ;; *) return 0 ;; esac
    local a="${v%%.*}" r="${v#*.}" b=""; [ "$r" != "$v" ] && b="${r%%.*}"; a="${a//[^0-9]/}"; b="${b//[^0-9]/}"
    if [ "$a" = "0" ] && [ -n "$b" ]; then printf '0.%s' "$b"; else printf '%s' "$a"; fi; }
  while IFS=$'\t' read -r t pin; do
    [ -n "$t" ] || continue
    pk=$(_vkey "$pin"); [ -n "$pk" ] || continue
    local found=0 undec=0 tl; tl=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      spec=$(jq -r --arg t "$tl" '[.dependencies, .devDependencies, .peerDependencies, .optionalDependencies] | map(select(type == "object") | .[$t] | select(type == "string")) | .[]' "$f" 2>/dev/null || true)
      [ -n "$spec" ] || continue
      while IFS= read -r s; do
        found=1
        case "$s" in workspace:*|file:*|link:*|git*|http*|github:*|npm:*|*/*|*"||"*|*" - "*|latest|'*'|'') undec=1; continue ;; esac
        sk=$(_vkey "$s"); [ -n "$sk" ] || { undec=1; continue; }
        [ "$sk" = "$pk" ] || printf 'VIOL\tStack pin violation: %s pinned %s <-> %s %s\n' "$t" "$pin" "${f#"$ORANGEKIT_ROOT"/}" "$s"
      done <<<"$spec"
    done <<<"$pkgs"
    if [ "$found" -eq 0 ]; then
      if [ -n "$pkgs" ] && [[ "$tl" =~ ^(@[a-z0-9._-]+/)?[a-z0-9._-]+$ ]] && ! _sp_not_npm "$tl"; then printf 'MISS\t%s\t%s\n' "$t" "$pin"; else printf 'UNDEC\t%s\n' "$t"; fi
    elif [ "$undec" -eq 1 ]; then printf 'UNDEC\t%s\n' "$t"; fi
  done <<<"$pins"
  return 0
}
# Collect the screen sources (tsx · jsx · vue · svelte · css · scss — tests and config excluded) **edited after the evidence time ($1, `...T..:..:..` in seconds)** — used by both 2-g (comparison evidence) and 2-h (usage-test evidence).
# The last edit time is looked at per file (run9 2026-12-10: naming the first 3 of all changed files made a file older than the evidence be mistaken for "edited after").
# Only a .tsx · .jsx with no screen surface at all (JSX · styles · copy) — hooks, constants, logic — is dropped mechanically. The results are globals: _stale (one "file  (edit time)" per line) · _skipped · _last · _scr_n (number of candidate files)
_screen_stale_since() {
  local _scr _sf _se
  _stale=""; _skipped=0; _last=""; _scr_n=0
  _scr=$(grep <<<"$CHANGED" -E '\.(tsx|jsx|vue|svelte|css|scss)$' | grep -vE '\.(config|test|spec)\.' | grep -v '^$' || true)
  [ -n "$_scr" ] || return 0
  while IFS= read -r _sf; do
    [ -n "$_sf" ] || continue
    _se=$(_last_edit_ts "$_sf" 2>/dev/null || true)
    [ -n "$_se" ] && [ "$_se" != "?" ] && [[ "${_se%%.*}" > "$1" ]] || continue
    case "$_sf" in
      *.tsx|*.jsx)
        if ! grep -qE '</[A-Za-z]|/>|className=|style=|<[A-Z][A-Za-z.]*[[:space:]>]|<[a-z][a-z0-9]*[[:space:]>]' "$ORANGEKIT_ROOT/$_sf" 2>/dev/null && [ -f "$ORANGEKIT_ROOT/$_sf" ]; then _skipped=$((_skipped + 1)); continue; fi ;;
    esac
    _stale="${_stale}${_sf}  (edited ${_se})"$'\n'; [[ "$_se" > "$_last" ]] && _last="$_se"
  done <<<"$_scr"
  _scr_n=$(orangekit_num "$(grep <<<"$_stale" -c . || true)")
  return 0
}

# ── H5 "complete product" — usage-test evidence (2-h) ──
# Order principle: behavior proof -> usage test -> picture comparison. The inputs are usage-test.log in the state directory (14 cells · for each (flow, platform) the latest line is the current result) and
# dev/active/<work>/usage-flows.json (the flow ids). The canonical format is the header comment of usage-test.sh in ui-ux-design.
# Judged: work where this session changed UI source or the PRD section 3.1 has screens (a project with dev/active). Undecidable (no jq · no flow definition · unknown edit time) passes.
# The evidence is **bound to the current flow file · the declared platforms**: the line's hash (the 10th cell) must equal the cksum of the current flow file to be accepted (this closes the way of editing the flow or swapping in an easier one and presenting the old line),
# and if the PRD declared ios · android, a line is needed for each of those platforms (a desktop line is not accepted). Not covered (a flow that does not cover the PRD ids) · a latest line that is fail block.
# Exemptions (dead-end screen exemption · screen exploration off · PRD exclusion) do not block but **show the count** — when the count is large it is the place to read the reasons.
_prd_has_screens() {   # does the PRD section 3.1 table have a data row (the first cell shaped like an ID)?
  local pf; pf=$(_prd_files); [ -n "$pf" ] || return 1
  local y; y=$(printf '%s\n' "$pf" | _each awk '
    /^#+[[:space:]]+3\.1([[:space:].]|$)/ { s = 1; next }
    /^#+[[:space:]]/ { s = 0 }
    s && /^\|/ { n = split($0, c, "|"); t = c[2]; gsub(/[`*[:space:]]/, "", t); if (t ~ /^[A-Za-z]+[-_][A-Za-z0-9._-]*$/ && t !~ /^(ID|id)$/) { print "Y"; exit } }' 2>/dev/null || true)
  [ -n "$y" ]
}
_decl_platforms() {   # every platform the PRD declared (ios · android · desktop) — the same rule as ui-probe.sh (canonical). When it cannot be read, desktop (= does not distinguish platforms)
  local root pr out="" t
  root="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"; pr="$root/skills/ui-ux-design/scripts/ui-probe.sh"
  [ -f "$pr" ] && out=$(CLAUDE_PROJECT_DIR="$ORANGEKIT_ROOT" bash "$pr" --print-platforms 2>/dev/null || true)
  for t in $out; do case "$t" in ios|android|desktop) printf '%s ' "$t" ;; esac; done
  [ -n "$out" ] || printf 'desktop'
  return 0
}
# No stdout · globals: _UG_WEB (blocking items) · _UG_ZERO (flow ids for the 0/0 notice) · _UG_NOTE (the exemption-count line — attached to the notice · block text)
_usage_gate() {
  _UG_WEB=""; _UG_ZERO=""; _UG_NOTE=""; _UG_UNV=""
  command -v jq >/dev/null 2>&1 || return 0
  [ -n "$({ find "$ORANGEKIT_ROOT/dev/active" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true; } | head -1)" ] || return 0
  local ui_changed=0 sd ulog f h ids id tsv="" plats pl lat lbl ts res dead mist rt memo hs wv so unc ex min_ts="" w_n=0 s_n=0 e_n=0 any
  sd=$(orangekit_state_dir); ulog="$sd/usage-test.log"
  grep <<<"$SRC_CHANGED" -qE '\.(tsx|jsx|vue|svelte)$' && ui_changed=1   # SRC_CHANGED = the source this session touched (1-b) — not judged just because the working tree is dirty
  if [ "$ui_changed" -eq 0 ] && ! _prd_has_screens; then return 0; fi
  for f in "$ORANGEKIT_ROOT"/dev/active/*/usage-flows.json; do
    [ -f "$f" ] || continue
    h=$(cksum < "$f" 2>/dev/null | awk '{ print $1 }')
    ids=$(jq -r '.flows[]?.id // empty' "$f" 2>/dev/null || true)
    while IFS= read -r id; do [ -n "$id" ] && tsv="$tsv$id"$'\t'"$h"$'\n'; done <<<"$ids"
  done
  tsv=$(printf '%s' "$tsv" | awk -F'\t' '!s[$1]++')
  # ── B1 not tested — there is no flow definition at all (though the PRD has screens) · it is in the flow definition but there is no line
  if [ -z "$tsv" ]; then
    _prd_has_screens && _UG_WEB="  - no usage-flows.json: the PRD section 3.1 has screens but there is no \`dev/active/<work>/usage-flows.json\`, so no usage test was ever defined (not tested — \`usage-test.sh --scaffold --prd <PRD>\` builds a skeleton from the PRD)"$'\n'
    return 0
  fi
  plats=$(_decl_platforms)
  case " $plats " in *" ios "*|*" android "*) ;; *) plats="any" ;; esac   # with no mobile declaration, platforms are not distinguished
  while IFS=$'\t' read -r id h; do
    [ -n "$id" ] || continue
    for pl in $plats; do
      lbl="$id"; [ "$pl" = any ] || lbl="${id}(${pl})"
      # the latest line of (flow, platform) **with the same hash as the current flow file** (on equal times, the later line). If none: NONE · WRONGPLAT <platforms that exist> · STALE
      lat=$(awk -F'|' -v k="$id" -v p="$pl" -v h="$h" '
        NF >= 9 && $2 == k { anyid = 1; split($8, a, ":")
          # an unverified (undecidable) line does not cover a real test line (fail included) of the same hash — a fail must not clear because the tool went away
          if ($3 == "unverified") { anyp = 1; if ($10 == h && $1 >= tu) { tu = $1; u = $0 } }
          else if (p == "any" || a[1] == p) { anyp = 1; if ($10 == h && $1 >= t) { t = $1; l = $0 } } else other = other " " a[1] }
        END { if (l != "") print l; else if (u != "") print u; else if (anyp) print "STALE"; else if (anyid) print "WRONGPLAT" other; else print "NONE" }' "$ulog" 2>/dev/null || true)
      [ -n "$lat" ] || lat=NONE
      case "$lat" in
        NONE) _UG_WEB="${_UG_WEB}  - ${lbl}: no usage-test line (not tested)"$'\n'; continue ;;
        WRONGPLAT*) _UG_WEB="${_UG_WEB}  - ${id}: no usage-test line for the platform ${pl} the PRD declared (the lines that exist are for${lat#WRONGPLAT} — it must be tested on the runtime of the declared platform)"$'\n'; continue ;;
        STALE) _UG_WEB="${_UG_WEB}  - ${lbl}: not run again after the flow file changed (the line's hash differs from the current flow file — stale evidence)"$'\n'; continue ;;
      esac
      IFS='|' read -r ts _ res _ dead mist rt _ memo hs wv so unc ex <<<"$lat"
      # a line that could not be tested for lack of a tool (usage-test.sh undecidable) — not blocked, but **made visible**. It is not counted as a pass (nor in min_ts · the exemption tally)
      if [ "$res" = unverified ]; then _UG_UNV="${_UG_UNV}${lbl}(${memo}) "; continue; fi
      if [ -z "$min_ts" ] || [[ "$ts" < "$min_ts" ]]; then min_ts="$ts"; fi
      w_n=$((w_n + $(orangekit_num "${wv:-0}"))); s_n=$((s_n + $(orangekit_num "${so:-0}"))); e_n=$((e_n + $(orangekit_num "${ex:-0}")))
      # ── B2 the latest line is fail · not covered
      if [ "$res" = fail ]; then
        _UG_WEB="${_UG_WEB}  - ${lbl}: the latest line (${ts}) is fail — dead-end screens $(orangekit_num "$dead") · mistake-path failures ${mist} · runtime errors $(orangekit_num "$rt")"$'\n'
      elif [ "$res" = pass ] && [ "$mist" = "0/0" ]; then
        _UG_ZERO="${_UG_ZERO}${lbl} "   # B7 — notice only
      fi
      if [ "$(orangekit_num "${unc:-0}")" -gt 0 ]; then
        _UG_WEB="${_UG_WEB}  - ${lbl}: ${unc} not covered — some FRs · input fields of the PRD are not covered by the flow (\`usage-test.sh --coverage-only --flows <flow file> --prd <PRD>\` prints the list)"$'\n'
      fi
    done
  done <<<"$tsv"
  # ── B3 stale evidence — a screen source was edited after the oldest latest line
  if [ -n "$min_ts" ] && [ "$ui_changed" -eq 1 ]; then
    _screen_stale_since "${min_ts%Z}"
    if [ -n "$_stale" ]; then
      _UG_WEB="${_UG_WEB}  - stale evidence: ${_scr_n} screen source(s) edited after the oldest latest line (${min_ts}) (last edit ${_last}) — $(printf '%s' "$_stale" | head -3 | sed 's/  (edited[^)]*)//' | tr '\n' ' ')"$'\n'
    fi
  fi
  any=$((w_n + s_n + e_n))
  [ "$any" -eq 0 ] || _UG_NOTE="Exemption status (per latest lines) — ${w_n} dead-end screen exemption(s) · ${s_n} screen(s) with exploration off · ${e_n} PRD exclusion(s). Not blocked, but this is the place to read whether the reasons (deadEndOk · excluded in the flow file) hold."
  return 0
}
# The plan gates (2-e to 2-h) are evaluated **regardless of whether verification ran** (when the stop is inside a chain) — at the moment a repeated verify block drops to a notice the plan gate must still be able to block.
# The order of emission is unchanged: when verification did not run the verify block comes first, and a plan reason goes out only where the verify reason would be demoted (at the bottom).
# Before, they were evaluated only "when verification ran or was stale", so a project that cannot run verification (the declared platform directory is missing) was released after one verify block
# without plan · review · usage-test · screen-comparison ever being evaluated (run10 R10-08: ended with slices 25/27 still open).
# But at the first stop of a new chain with verification not run, a plan reason cannot go out anyway (the verify block comes first) — then the evaluation cost (screen files x calls) is not paid.
PLAN_EVAL=0; { [ "$BUILD_RAN" -eq 1 ] || [ -n "${STALE_VERIFY:-}" ] || [ "$STOP_ACTIVE" = "true" ]; } && PLAN_EVAL=1
if [ "$PLAN_EVAL" -eq 1 ]; then
  _mt=$(_missing_tables 2>/dev/null || true)
  if grep -q '^FR$' <<<"$_mt"; then
    FR_BLOCK='A PRD exists but `dev/active/*/tasks.md` has **no FR mapping table** — without the table nobody counts the missing requirements. Fill in a `| FR | Slice | Endpoint / screen | Test |` table with every FR of the PRD (what you will not do gets `Excluded: FR-nnn — reason`) and finish again.'
  elif grep -q '^SCREEN$' <<<"$_mt"; then
    FR_BLOCK='A design bundle (or MASTER.md) exists but `dev/active/*/tasks.md` has **no "## Screen map" table** — without the table nobody counts the missing screens and elements. Write every bundle screen as a `| Screen id · name | Route · component | Status |` row (screens you will not build get `excluded: reason`) and finish again.'
  fi
  _fr=$(_fr_unmapped 2>/dev/null || true)
  _fr_ids=$(grep <<<"$_fr" -E '^FR-' || true)
  _fr_blank=$(orangekit_num "$(awk <<<"$_fr" '/^BLANK /{ print $2 }')")
  _fr_n=$(orangekit_num "$(grep <<<"$_fr_ids" -c . || true)")
  if [ -z "$FR_BLOCK" ] && { [ "$_fr_n" -gt 0 ] || [ "$_fr_blank" -gt 0 ]; }; then
    FR_BLOCK=$(printf '**%s of the FRs the PRD defines appear nowhere in tasks.md**, and **%s FR mapping rows have a blank cell.**\n\n%s%s\n\nAdd a mapping row or record the decision as `Excluded: FR-nnn — reason`. An exclusion is a decision; a blank cell is undecided.' \
      "$_fr_n" "$_fr_blank" "$(printf '%s\n' "$_fr_ids" | head -12 | tr '\n' ' ')" "$([ "$_fr_n" -gt 12 ] && printf '… and %s more' "$((_fr_n - 12))")")
  fi
  # 3.55.0 — the same judgement for the F-/R- definitions of section 3.4 (written as a separate reason from the FR one)
  _fx=$(_fx_unmapped 2>/dev/null || true)
  _fx_ids=$(grep <<<"$_fx" -E '^[FR]-' || true)
  _fx_blank=$(orangekit_num "$(awk <<<"$_fx" '/^BLANK /{ print $2 }')")
  _fx_n=$(orangekit_num "$(grep <<<"$_fx_ids" -c . || true)")
  if [ -z "$FR_BLOCK" ] && { [ "$_fx_n" -gt 0 ] || [ "$_fx_blank" -gt 0 ]; }; then
    FR_BLOCK=$(printf '**%s of the field · rule ids (F-/R-) that PRD section 3.4 (the behavior tables) defines appear nowhere in tasks.md**, and **%s F-/R- mapping rows have a blank cell.**\n\n%s%s\n\nAdd one row per id to the `| FR | Slice | Endpoint / screen | Test |` table (the Test cell = the test that proves that rule · field from the user'"'"'s point of view — input -> visible result). For what you will not do, record the decision as `Excluded: F-xxx — reason`. An exclusion is a decision; a blank cell is undecided.' \
      "$_fx_n" "$_fx_blank" "$(printf '%s\n' "$_fx_ids" | head -12 | tr '\n' ' ')" "$([ "$_fx_n" -gt 12 ] && printf '… and %s more' "$((_fx_n - 12))")")
  fi
  # 3.55.0 (E2) — each acceptance-criteria item inside an FR (`FR-n/k`) also needs its own decision (a separate message)
  _fi=$(_fi_unmapped 2>/dev/null || true)
  _fi_n=$(orangekit_num "$(grep <<<"$_fi" -c . || true)")
  if [ -z "$FR_BLOCK" ] && [ "$_fi_n" -gt 0 ]; then
    FR_BLOCK=$(printf '**%s acceptance-criteria items of the PRD FRs are not decided anywhere in tasks.md** — even with an FR row, if only some of the `1) 2) 3)` items are proved, nobody counts the rest.\n\n%s%s\n\nWith `| FR-n/k | Slice | Endpoint / screen | Test |` rows, write for each item the test that proves it (the grouped notation `FR-119/1,2,3` is accepted only when the test is filled in on that one row, and a wildcard such as `FR-119/*` is not accepted). For what you will not do, record the decision as `Excluded: FR-n/k — reason`.' \
      "$_fi_n" "$(printf '%s\n' "$_fi" | head -12 | tr '\n' ' ')" "$([ "$_fi_n" -gt 12 ] && printf '… and %s more' "$((_fi_n - 12))")")
  fi
  # 3.55.0 — stack pin violation (#42): a package.json declares a major version different from the pin. A target with no declaration or one that cannot be read is undecidable, so it is not blocked
  if [ -z "$FR_BLOCK" ]; then
    _sp=$(_stack_pin_check 2>/dev/null || true)
    _sp_v=$(awk <<<"$_sp" -F'\t' '$1 == "VIOL" { print "  - " $2 }')
    # A pin target declared nowhere while the plan is closing (zero unchecked in tasks.md) was left out, not "not built yet" — that target is blocked as a violation
    # (run10 R10-10: the run finished having left out expo · react-native · drizzle-orm that the PRD pinned — raising a version was blocked but dropping it entirely only produced a notice).
    # An unfinished plan · no plan stays a notice as before (what has not been built yet mid-work is not blocked).
    # Closing = every in-progress work has a tasks.md, at least one checked [x], zero unchecked (checkbox markers - * + 1. all count). A work with no tasks.md yet is in progress.
    # A pin outside this plan'"'"'s scope (a later phase) is taken out with `Excluded: <target> — reason` in tasks.md (the same grammar as the F-/R- exclusion).
    _sp_x=""; _sp_cx=0; _sp_open=0
    for _sp_d in "$ORANGEKIT_ROOT"/dev/active/*/; do
      [ -d "$_sp_d" ] || continue
      [ -f "$_sp_d/tasks.md" ] || { _sp_open=1; continue; }
      grep -qE '^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]+\[ \]' "$_sp_d/tasks.md" 2>/dev/null && _sp_open=1
      grep -qE '^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]+\[[xX]\]' "$_sp_d/tasks.md" 2>/dev/null && _sp_cx=1
      _sp_x="$_sp_x$(sed -nE 's/^[[:space:]]*[-*]?[[:space:]]*(제외|[Ee]xcluded?)[[:space:]]*:[[:space:]]*(.*)[[:space:]]+(—|-|–)[[:space:]].*/\2/p' "$_sp_d/tasks.md" 2>/dev/null \
        | sed -E 's/\([^)]*\)//g; s/[`*]//g' | tr ',\n' '  ' | tr '[:upper:]' '[:lower:]')"
    done
    [ "$_sp_cx" -eq 1 ] || _sp_open=1
    if [ "$_sp_open" -eq 0 ]; then
      _sp_v=$(printf '%s\n%s' "$_sp_v" "$(awk <<<"$_sp" -F'\t' -v xs="$_sp_x" 'BEGIN { n = split(xs, a, " "); for (i = 1; i <= n; i++) if (a[i] != "") ex[a[i]] = 1 }
        $1 == "MISS" && !(tolower($2) in ex) { print "  - " $2 " pinned " $3 " — declared in no package.json" }')" | grep -v '^$' || true)
    fi
    _sp_u=$(awk <<<"$_sp" -F'\t' -v o="$_sp_open" '$1 == "UNDEC" || ($1 == "MISS" && o == 1) { printf "%s ", $2 }')
    # with only undecidable ones (no violation) it does not block, and the list is only announced by the notice below
    [ -z "$_sp_v" ] && [ -n "$_sp_u" ] && _SP_UNDEC="$_sp_u"
    if [ -n "$_sp_v" ]; then
      FR_BLOCK=$(printf '**A package.json declares a version different from the PRD "Stack pins", or a target is not declared at all while the plan is closing** — a pin is something the user decided, with its grounds (it is not bumped to the latest or dropped).\n\n%s\n\nMake the declaration match the pin (implement a missing target as the PRD · plan says — if the pin is outside this plan'"'"'s scope, write `Excluded: <target> — reason` in tasks.md). If the pin is wrong, fix the PRD "Stack pins" table together with its grounds and tell the user.%s' \
        "$_sp_v" "$([ -n "$_sp_u" ] && printf '\n\n(undecidable — no declaration, or a workspace/file/range spec: %s)' "$_sp_u")")
    fi
  fi

  # H5 (2-h) — usage-test evidence. The order is behavior proof -> usage test -> picture comparison, so it is looked at ahead of the plan gate (2-f) and the screen comparison evidence (2-g)
  if [ -z "$FR_BLOCK" ]; then
    _usage_gate 2>/dev/null || true
    if [ -n "$_UG_WEB" ]; then
      FR_BLOCK=$(printf 'The usage-test evidence is empty or defective — you cannot finish before fixing the items below.\n\n%s\nFix them and run `usage-test.sh --flows dev/active/<work>/usage-flows.json --base <URL>` (the `ui-ux-design` skill · running instructions in `real-env-checks.md` section 2) again with **the same command** — the new line becomes the latest. If you changed the flow file it is accepted as evidence only after running again (hash). A skeleton that covers the FRs · input fields of the PRD is `usage-test.sh --scaffold --prd <PRD>`.%s' "$_UG_WEB" "${_UG_NOTE:+$'\n\n'$_UG_NOTE}")
    fi
  fi
fi

# If the PRD is a draft, the tables and the plan on top of it are unsettled too — name the earlier cause first
if [ "$PLAN_EVAL" -eq 1 ] && [ -n "$PRD_BLOCK" ]; then FR_BLOCK="$PRD_BLOCK"; PLAN_KEY="$PRD_KEY"; fi

# ── 2-f. Trying to finish with items left in the plan — the unfinished-close gate ───
# Two runs from the same input (2026-12) ended as "done" with the last slices of their own tasks.md left over (doc sync · every screen map row done · /completion-review):
# one run finished with 0/28 checked · 381 of 385 screen map rows not started, and both ran /completion-review zero times. Check 2-e above only looks at whether the table
# **exists**, so creating the table and nothing else passed. A plan is text that gets read, and at the moment of finishing this gate is the only thing that takes it out again.
#   (a) items remain (an unchecked `[ ]` · an unfinished row in the screen map table) -> send back once: reflect finished work in the documents, continue the rest, report why if stopping
#   (b) no items remain but it was not closed (still in dev/active · no sign of /completion-review) -> send back once
# **Stopping again in the same state is not blocked** (a state fingerprint is left in the state dir) — stopping mid-work is legitimate, and a gate that blocks every turn gets turned off.
# A screen map "closed state" = a cell that starts with `excluded · n/a` (or the Korean 제외), or starts with `done · implemented` (or the Korean 구현 · 완료) **and** has a comparison record (`compared|verified` or the Korean 대조 + a date).
# Anything else (todo · blank · missing elements · done with no comparison record) is unfinished — 21 browser scenarios passed and a whole-sheet image and a covered card still remained in the deliverable (2026-12): "drawn" and "same as the design" are different.
# A finished Costly-or-higher slice with no dated review record counts as unreviewed — one run finished having skipped the required review of 8 auth · ledger slices (the 17 that were reviewed yielded Critical 2 · Important 69).
# If tasks.md is missing or the fingerprint cannot be written, nothing is judged (undecidable != block).
# Costly-or-higher paths — the path judgement of the T0 "reversibility class" table (templates/operating-contract.md) transcribed as regexes. There is no separate script that classifies paths (the canonical source is that table · rules/reversibility.md).
# When the table changes, look here too. Test code is Reversible (the table's default). Because of the rule "when unsure, treat it as Costly" it is cast wide.
# A seed `.sql` is Costly only inside a migrations directory (`migrations?/` already catches it) — which is why there is no standalone `\.sql$` entry.
_COSTLY_RE='(^|/)(migrations?|supabase|api|auth|payments?|billing|settlement|checkout|contracts?|generated)/|^packages/|(^|/)(actions|middleware)\.(ts|js|mjs)x?$|\.(generated|gen)\.|(^|/)\((auth)\)/|(^|/)schema\.prisma$'
# File-name-level reinforcement — auth/RLS · payment · settlement · schema of the T0 table (`auth.ts` · `*payment*` · `*billing*` · `*settlement*`). Case-insensitive, screen extensions excluded
_COSTLY_NAME_RE='(^|/)auth\.[A-Za-z0-9]+$|(^|/)[^/]*(payment|billing|settlement)[^/]*\.[A-Za-z0-9]+$'
# Not in the Costly table — documents · harness output · screen components · the frontend client (API call wrappers). The principle "when unsure, leave it Costly" stands; **only what is not in the table** is removed
_NOTCOSTLY_RE='\.md$|^(dev|docs|\.claude)/|(^|/)components/.*\.(tsx|jsx|vue|svelte|css|scss)$|(^|/)clients?/|(^|/)(api[-_.]?)?client\.(ts|tsx|js|jsx|mjs)$|\.client\.(ts|tsx|js|jsx)$'
_costly_paths() {   # stdin: a path list -> only the Costly-or-higher paths
  local l; l=$(cat)
  { grep <<<"$l" -E "$_COSTLY_RE" || true
    grep <<<"$l" -iE "$_COSTLY_NAME_RE" | grep -vE '\.(tsx|jsx|vue|svelte|css|scss)$' || true
  } | sort -u | grep -vE "$_NOTCOSTLY_RE" | grep -vE "$_TEST_RE" || true
}
_TEST_RE='\.(test|spec)\.|(^|/)__tests__/|(^|/)tests?/|_test\.go$|(^|/)test_[^/]*\.py$'
# G3 — this session changed a Costly-or-higher path but skilluse.log has not a single reviewer call (`agent:...reviewer`). It does not matter whether the check or review record exists (the record must be the result of the call).
# When skilluse.log is missing, nothing is judged (undecidable != block). "This session" is filtered the same way as 1-b (the files the transcript touched).
# Only the reviewer calls "of this session" are counted — skilluse.log accumulates across sessions. The session start time is the modification time of the state file (session-base-head) that SessionStart wrote.
# When the start time is unknown it is the old judgement (pass if there is even one line in the whole record), and when a reviewer line has no time it is undecidable (pass).
_session_start_iso() {   # stdout: the session start as a UTC ISO time · nothing when unknown
  local f e
  for f in "$_BASEHEAD"; do   # SessionStart writes it at the session's first start (resume · compaction do not rewrite it — session-baseline is written at the same time, but only one reference is kept)
    [ -f "$f" ] || continue
    e=$(stat -c '%Y' "$f" 2>/dev/null || true); [[ "$e" =~ ^[0-9]+$ ]] || e=$(stat -f '%m' "$f" 2>/dev/null || true)
    [[ "$e" =~ ^[0-9]+$ ]] || continue
    date -u -d "@$e" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -r "$e" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || true
    return 0
  done
  return 0
}
_norevpath() {   # stdout: "NOREVPATH n" · "REVPATH <path>" (at most 5)
  local sl cp t st
  sl="$(orangekit_state_dir)/skilluse.log"; [ -f "$sl" ] || return 0
  st=$(_session_start_iso 2>/dev/null || true)
  if [ -z "$st" ]; then
    ! grep -qE '\|agent:[^|]*reviewer$' "$sl" 2>/dev/null || return 0
  else
    # if any reviewer line is not in the time format it is undecidable · if there is even one line since this session started, pass
    # awk exit code: 1 = no reviewer call in this session (proceed to judgement) · anything else (0 = pass · undecidable, 2 = awk error) passes
    awk -F'|' -v s="$st" '$2 ~ /^agent:.*reviewer$/ { if ($1 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) bad = 1; else if ($1 >= s) ok = 1 } END { exit (ok || bad) ? 0 : 1 }' "$sl" 2>/dev/null
    [ "$?" -eq 1 ] || return 0
  fi
  cp=$(printf '%s\n' "$CHANGED" | _costly_paths); [ -n "$cp" ] || return 0
  t=$(_session_touched "$cp" 2>/dev/null || true); [ -n "$t" ] || return 0
  printf 'NOREVPATH %s\n' "$(orangekit_num "$(grep <<<"$t" -c . || true)")"
  head <<<"$t" -5 | sed 's/^/REVPATH /'
  return 0
}
# G4 — is the `full verification @ <commit>` written by the last slice (integration verification) stale: there are file changes outside the documents (dev/ · docs/ · *.md · .claude/) **committed after** that commit.
# Everything undecidable passes: the commit is not in the repository (squash · shallow · a new clone) · git cannot decide · the working tree has **uncommitted** changes outside the documents
# (commits are made only when the user asks — committing is not forced) · untracked files are not counted. The path base is ORANGEKIT_ROOT (`--relative` even for a subdirectory of the repository root).
# stdout: one line giving the stale reason, otherwise nothing
_stale_commit() {   # $1 = commit hash
  local h="$1" ch wt
  git -C "$ORANGEKIT_ROOT" cat-file -e "$h^{commit}" 2>/dev/null || return 0
  wt=$(git -C "$ORANGEKIT_ROOT" -c core.quotePath=false status --short --untracked-files=all 2>/dev/null) || return 0
  wt=$(sed <<<"$wt" -E 's/^.{3}//; s/^.* -> //' | grep -vE '^(dev|docs|\.claude)/|\.md$|^$' | head -1 || true)
  [ -z "$wt" ] || return 0
  ch=$(git -C "$ORANGEKIT_ROOT" -c core.quotePath=false diff --relative --name-only "$h" HEAD 2>/dev/null) || return 0
  ch=$(grep <<<"$ch" -vE '^(dev|docs|\.claude)/|\.md$|^$' | head -3 | tr '\n' ' ' || true)
  [ -z "$ch" ] || printf 'files outside the documents were changed in commits after that commit (%s): %s' "$h" "$ch"
  return 0
}
_plan_open() {   # stdout: "BOX n" · "SCREEN n" · "SLICE <title>" (a slice with unchecked boxes, at most 6) · NOEVID · NOREVPATH · STALE (3.55.0)
  local tfiles _g3 _ao _k _s _t _d _prev="" _found=1 _nev=0 _evl="" _miss="" _hs _sr
  _g3=$(_norevpath 2>/dev/null || true)
  tfiles=$({ ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; })
  if [ -z "$tfiles" ]; then [ -z "$_g3" ] || printf '%s\n' "$_g3"; return 0; fi
  # "Compared" is counted by the **result of the evidence**, not by the row's text — in the `conformance.log` that `/design-conformance` (conformance.sh compare)
  # leaves for each screen, the **latest line** whose 2nd field equals that row's id (the first token of the first cell) must have a 6th field (the ui-probe exit code)
  # of `0`, or `shot` with an interaction test attached (3rd field `shot:<file>`), to count as compared — a screenshot-only line looked at the appearance alone and counts as no evidence (same verdict as ev_state in conformance.sh). If the latest line has any other code it is "compared with defects" — compared but not closed (fix and compare again).
  # Measured 2026-12: a run that never compared once ended with "screen map all done · /completion-review" ticked — writing a date is not a comparison.
  # While the evidence recorded only the run and not its result, a comparison that reported defects (exit 1) was still counted as "compared" (calm-weather rehearsal · static review A).
  local _log _ev _as _noagent=0
  _log="$(orangekit_state_dir)/conformance.log"
  _ev=$(awk -F'|' '$2 != "" && $2 != "@assets" { c[$2] = $6; u[$2] = $3 } END { for (k in c) { if (c[k] == "look" || (c[k] == "shot" && u[k] !~ /^shot:./)) continue; print k "\t" ((c[k] == "0" || c[k] == "shot") ? "clean" : "defect") } }' "$_log" 2>/dev/null || true)
  # Asset-check evidence — the 6th field of the latest `@assets` line that `conformance.sh assets` leaves on every run (0 means pass)
  _as=$(awk -F'|' '$2 == "@assets" { c = $6; f = 1 } END { if (!f) print "none"; else if (c == "0") print "ok"; else print "fail" }' "$_log" 2>/dev/null || true)
  # Evidence of a review call — is there an `agent:…reviewer` line in skilluse.log? If the file itself is missing, nothing is judged (undecidable != block)
  local _sl; _sl="$(orangekit_state_dir)/skilluse.log"
  if [ -f "$_sl" ] && ! grep -qE '\|agent:[^|]*reviewer$' "$_sl" 2>/dev/null; then _noagent=1; fi
  _ao=$(printf '%s\n' "$tfiles" | _each cat 2>/dev/null | ORANGEKIT_CONF_EV="$_ev" ORANGEKIT_ASSET_STATE="$_as" ORANGEKIT_NO_REVIEWER_AGENT="$_noagent" awk '
    BEGIN { k = split(ENVIRON["ORANGEKIT_CONF_EV"], e, "\n"); for (i = 1; i <= k; i++) if (e[i] != "") { split(e[i], kv, "\t"); ev[kv[1]] = kv[2] } }
    function flush_slice(   j) {   # a finished slice (has checks, none unchecked) of Costly or higher with no dated review record is unreviewed
      # G2 — emit the path-like tokens from the "Completion evidence" line of a finished slice (the shell checks whether they exist). With no such token nothing is judged
      if (slice != "" && s_box > 0 && s_open == 0) for (j = 1; j <= s_ntok; j++) print "EVTOK\t" slice "\t" stok[j]
      # G4 — keep only the last integration-verification slice (it is a subject of judgement only when it is finished)
      if (s_integ) { if (s_box > 0 && s_open == 0) { g4 = 1; g4s = slice; g4h = s_hash } else g4 = 0 }
      s_ntok = 0; s_integ = 0; s_hash = ""
      if (slice != "" && s_costly && s_box > 0 && s_open == 0) {
        if (!s_review) { norev++; if (nr < 6) { nr++; rv[nr] = slice } }
        # the record names the plugin reviewer (orangekit-reviewer) but there is no trace that subagent was called — other reviewers (a person, codex, ...) are not judged
        else if (s_rvplug && ENVIRON["ORANGEKIT_NO_REVIEWER_AGENT"] == "1") { noinv++; if (ni < 6) { ni++; iv[ni] = slice } }
      }
      s_costly = 0; s_box = 0; s_open = 0; s_review = 0; s_rvplug = 0
    }
    /^## *(화면 대조|Screen map)/ { flush_slice(); slice = ""; sm = 1; hdr = 0; smtab = 1; next }
    /^## / { flush_slice(); slice = ""; sm = 0 }
    /^###+ / { flush_slice(); slice = $0; sub(/^#+ */, "", slice); s_integ = (tolower(slice) ~ /통합 검증|integration verification/) }
    /^[ \t]*-[ \t]*(양식|[Ff]ormat)[ \t]*:[ \t]*2([^0-9]|$)/ { fmt2 = 1 }
    slice != "" && tolower($0) ~ /(완료 증거|completion evidence)/ {
      t = $0
      while (match(t, /`[^`]+`/)) {
        tok = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
        if (tok ~ /[ \t*<{]/ || tok !~ /\// || tok ~ /:\/\// || tok ~ /^-/) continue
        # Only repository-relative paths count as evidence — absolute · home · variable · drive · parent (`..`) paths and URL shapes (`example.com/...`) are outside the repository (undecidable).
        # The template tells you to keep intermediate output outside the repository, so such a path written as evidence does not block
        if (tok ~ /^[\/~$]/ || tok ~ /^[A-Za-z]:[\\\/]/ || tok ~ /^\.\.\// || tok ~ /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+\//) continue
        sub(/^\.\//, "", tok)
        sub(/#.*$/, "", tok); sub(/:[0-9]+(-[0-9]+)?$/, "", tok)
        if (tok ~ /\.[A-Za-z0-9]+$/) stok[++s_ntok] = tok
      }
    }
    slice != "" && s_integ {
      l4 = tolower($0)
      if (match(l4, /(전체 검증|full verification)[^@]*@[ \t]*[0-9a-f]+/)) {
        t4 = substr(l4, RSTART, RLENGTH); nx = substr(l4, RSTART + RLENGTH, 1); sub(/.*@[ \t]*/, "", t4)
        if (length(t4) >= 7 && length(t4) <= 40 && nx !~ /[a-z0-9]/) s_hash = t4
        else if (nx !~ /[a-z0-9]/) s_hash = "-"   # outside 7~40 characters (a 6-or-fewer abbreviation · a 64-character sha256) is undecidable — do not block as "no @"
      }
    }
    sm && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); st = c[n - 1]; gsub(/^[ \t*`]+|[ \t*`]+$/, "", st); st = tolower(st)
      if (st ~ /^(제외|excluded|n\/a)/) next
      # unverified (simulator required, etc.) — not an open row. Instead the existence of one verification path is looked at by conformance.sh status. Only the count is printed in the tail when there is a separate blocking reason
      if (st ~ /^(미검증|unverified)/) { unv++; next }
      if (st ~ /^(구현|완료|done|implemented)/) {
        done++
        id = c[2]; gsub(/[`*]/, "", id); sub(/^[ \t]+/, "", id); split(id, tk, /[ \t]/); id = tk[1]
        if (st !~ /(대조|compared|verified)[^|]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || !(id in ev)) nocmp++
        else if (ev[id] == "defect") cmpdef++
        next }
      scr++
      next
    }
    slice != "" && /(되돌림 클래스|Reversibility class)[^:]*:/ { if ($0 ~ /(Costly|Irreversible)/ && $0 !~ /Reversible *\//) s_costly = 1 }
    slice != "" && /(리뷰|Review)[^|]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ { s_review = 1; if ($0 ~ /orangekit-reviewer/) s_rvplug = 1 }
    /^[[:space:]]*- \[[ xX]\]/ {
      s_box++; k = gsub(/\[ \]/, "&")
      if (k > 0) { box += k; s_open += k; if (slice != "" && !(slice in seen) && ns < 6) { seen[slice] = 1; ns++; order[ns] = slice } }
    }
    END { flush_slice()
          if (g4) { if (g4h == "-") { } else if (g4h != "") print "G4HASH\t" g4s "\t" g4h; else if (fmt2) print "G4NOHASH\t" g4s }
          # every screen is closed (there are done rows and no unfinished ones) but the asset-check evidence is missing or has defects
          noasset = (smtab && done > 0 && scr == 0 && ENVIRON["ORANGEKIT_ASSET_STATE"] != "ok") ? 1 : 0
          printf "BOX %d\nSCREEN %d\nNOCMP %d\nNOREVIEW %d\nCMPDEF %d\nNOINVOKE %d\nASSET %d %s\nUNVERIFIED %d\n", box + 0, scr + 0, nocmp + 0, norev + 0, cmpdef + 0, noinv + 0, noasset, ENVIRON["ORANGEKIT_ASSET_STATE"], unv + 0
          for (i = 1; i <= ns; i++) print "SLICE " order[i]; for (i = 1; i <= nr; i++) print "UNREVIEWED " rv[i]; for (i = 1; i <= ni; i++) print "UNINVOKED " iv[i] }')
  # G2 post-processing — **every** path token of a slice must be in the repository for the evidence to exist. If even one is missing it is counted, and the missing paths are printed with it.
  # (it used to be "pass if any one exists" — run9 S9: one existing file was mixed into the completion evidence, so a missing proof test was hidden and the [x] stood)
  _flush_ev() { if [ -n "$_miss" ]; then _nev=$((_nev + 1)); if [ "$_nev" -le 6 ]; then _evl="$_evl$_prev — missing path:$_miss"$'\n'; fi; fi; _miss=""; return 0; }
  while IFS=$'\t' read -r _k _s _t; do
    [ "$_k" = EVTOK ] || continue
    if [ "$_s" != "$_prev" ]; then _flush_ev; _prev="$_s"; fi
    # a relative path is looked for in both the repository root and `dev/active/<slug>/`
    _found=0; [ -e "$ORANGEKIT_ROOT/$_t" ] && _found=1
    for _d in "$ORANGEKIT_ROOT"/dev/active/*/; do [ "$_found" -eq 1 ] || { [ -e "$_d$_t" ] && _found=1; }; done
    [ "$_found" -eq 1 ] || _miss="$_miss \`$_t\`"
  done <<<"$_ao"
  _flush_ev
  grep <<<"$_ao" -vE '^(EVTOK|G4HASH|G4NOHASH)' || true
  [ "$_nev" -eq 0 ] || { printf 'NOEVID %s\n' "$_nev"; printf '%s' "$_evl" | sed 's/^/NOEVIDSLICE /'; }
  # G4 post-processing
  while IFS=$'\t' read -r _k _s _t; do
    case "$_k" in
      G4HASH) _sr=$(_stale_commit "$_t" 2>/dev/null || true); [ -z "$_sr" ] || printf 'STALE %s — %s\n' "$_s" "$_sr" ;;
      G4NOHASH) printf 'STALE %s — a closed integration-verification slice has no `full verification @ <commit>`\n' "$_s" ;;
    esac
  done <<<"$_ao"
  [ -z "$_g3" ] || printf '%s\n' "$_g3"
  return 0
}
# A table reason (2-e) already sent back in this chain steps aside so the unfinished plan is judged; with nothing unfinished it is restored below.
_FR_HELD=""
if [ -n "$FR_BLOCK" ] && [ "$STOP_ACTIVE" = "true" ] \
   && grep -qxF "plan $(printf '%s' "$FR_BLOCK" | cksum | awk '{ print $1 }')" "$(orangekit_state_dir)/stop-blocks.$(s=${SESSION_ID//[^A-Za-z0-9._-]/}; printf '%s' "${s:-nosession}")" 2>/dev/null; then
  _FR_HELD="$FR_BLOCK"; FR_BLOCK=""
fi
if [ "$PLAN_EVAL" -eq 1 ] && [ -z "$FR_BLOCK" ]; then
  _po=$(_plan_open 2>/dev/null || true)
  if [ -n "$_po" ]; then
    _po_n() { orangekit_num "$(awk <<<"$_po" -v k="$1" '$1 == k { print $2 }')"; }
    _po_box=$(_po_n BOX); _po_scr=$(_po_n SCREEN); _po_cmp=$(_po_n NOCMP); _po_rev=$(_po_n NOREVIEW)
    _po_def=$(_po_n CMPDEF); _po_inv=$(_po_n NOINVOKE); _po_ast=$(_po_n ASSET)
    _po_nev=$(_po_n NOEVID); _po_nrp=$(_po_n NOREVPATH); _po_stl=$(orangekit_num "$(awk <<<"$_po" '$1 == "STALE" { n++ } END { print n + 0 }')")
    _po_unv=$(_po_n UNVERIFIED); _po_msg=""; _po_kind=""
    if [ "$_po_box" -gt 0 ] || [ "$_po_scr" -gt 0 ] || [ "$_po_cmp" -gt 0 ] || [ "$_po_rev" -gt 0 ] || [ "$_po_def" -gt 0 ] || [ "$_po_inv" -gt 0 ] || [ "$_po_ast" -gt 0 ] \
       || [ "$_po_nev" -gt 0 ] || [ "$_po_nrp" -gt 0 ] || [ "$_po_stl" -gt 0 ]; then
      _po_kind=open
      # Make the next action concrete — if a screen has no clean comparison evidence, name `/design-conformance` (so it is not skipped on an environment excuse)
      _po_next=""
      if [ "$_po_scr" -gt 0 ] || [ "$_po_cmp" -gt 0 ] || [ "$_po_def" -gt 0 ]; then
        _po_next=$(printf '\n\n**Next action — `/design-conformance`**: look at the remaining screens with `conformance.sh plan`, run `compare --screen <screen id> --url <URL>` for each screen, then open the composite PNG yourself and fix what it shows (the same command really presses the input fields — use `--state` · `--setup` for screens behind a login or sheets, `--devices fake` for camera · location. A screenshot-only line does not count, so screens closed earlier with `--shot` alone reopen: record them again with `--url` when a browser can open them, or with `--shot … --acted <the test that presses that screen>` for native screens). Screens left with defects after comparison: %s — fix and compare again with the same command (a latest evidence line with defects does not close the screen). **A missing browser is not a reason to skip** — ui-probe installs one by itself. If even the install fails, report "blocked" with that reason and leave the row open (do not close it).' "$_po_def")
      fi
      [ "$_po_ast" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**Asset check**: every screen is closed but the latest result of `conformance.sh assets` is missing (%s) or has defects — run it, fix, and pass it (the latest line with exit code 0). tasks.md also needs a "## Live functions" table (what really opens where the design drew a camera · map · OS dialog; if there are none, `| none | - | - | - |`).' "$(awk <<<"$_po" '$1 == "ASSET" { print $3 }')")"
      # 3.55.0 — does the evidence exist · was a reviewer called for the Costly paths · is the full verification stale. One short paragraph each (when it passes, nothing is said)
      [ "$_po_nev" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**The completion evidence does not exist**: among the file paths written in the "Completion evidence" of %s finished slice(s), some are not in the repository. Actually create that file (the test · the artifact), or fix the path if it is wrong — uncheck the item that has no evidence.\n%s' "$_po_nev" "$(awk <<<"$_po" '/^NOEVIDSLICE /{ sub(/^NOEVIDSLICE /, ""); print "  - " $0 }')")"
      [ "$_po_nrp" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**A Costly-or-higher path was changed but there is no trace of a reviewer call**: %s path(s) changed by this session — actually call the `orangekit-reviewer` subagent (regardless of the checks · the record).\n%s' "$_po_nrp" "$(awk <<<"$_po" '/^REVPATH /{ sub(/^REVPATH /, ""); print "  - " $0 }')")"
      [ "$_po_stl" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**The full verification is stale**: the `full verification @ <commit>` of the last slice does not account for the code committed after it — run the full verification again and write the commit that produced the result (`git rev-parse --short HEAD`). While there are uncommitted changes this check does not judge, so there is no need to hurry a commit.\n%s' "$(awk <<<"$_po" '/^STALE /{ sub(/^STALE /, ""); print "  - " $0 }')")"
      [ "$_po_unv" -gt 0 ] && _po_next="$_po_next$(printf '\n\n(Note: the %s screen(s) marked "unverified: simulator required" are not counted as open rows — compare them where a simulator is available)' "$_po_unv")"
      [ "$_po_inv" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**Reviewer call**: there is a review record but no trace that the reviewer was called — actually call the `orangekit-reviewer` subagent (the record must be the result of the call).')"
      if [ $((_po_box + _po_scr + _po_cmp + _po_rev + _po_def + _po_inv + _po_ast)) -eq 0 ]; then
        # the plan items are all closed and only the 3.55.0 judgements remain (evidence paths · reviewer on Costly paths · stale full verification) — say only those reasons, not the "0 checks" frame.
        # The Costly-path judgement of a session with no tasks.md comes here too.
        _po_msg=$(printf '**There is something to confirm before finishing** — not a check item of the plan but the evidence judgements below.%s\n\nIf it is true, fix it now. If it is already handled but not reflected in the documents · records, reflect it. If you have to stop now, report what remains and why — stopping again in the same state is not blocked.' "$_po_next")
      else
        _po_msg=$(printf 'The plan (`dev/active/*/tasks.md`) **still has unfinished items** — Unchecked items: %s · Unfinished screen map rows: %s · Screens marked done with no comparison evidence: %s · Screens left with defects after comparison: %s · Costly-or-higher slices finished with no review record: %s · Slices with a review record but no trace of the reviewer being called: %s · Asset checks not passed: %s.\n\n%s%s%s%s\n\nIf the work is done, reflect it in the documents now (the checks · the screen row status as `done · compared YYYY-MM-DD` / `excluded: reason` — `/design-conformance` makes a side-by-side image for each screen and leaves an evidence line — a row with only a date is not counted as a comparison · on each slice a `Review: <reviewer> YYYY-MM-DD` line). If work remains, continue. If you have to stop now, report what remains and why — stopping again in the same state is not blocked.\n\n(Writing it in the plan is not the same as doing it — the work runs through the last slice.)' \
        "$_po_box" "$_po_scr" "$_po_cmp" "$_po_def" "$_po_rev" "$_po_inv" "$_po_ast" \
        "$(awk <<<"$_po" '/^SLICE /{ sub(/^SLICE /, ""); print "  - " $0 }')" "$(awk <<<"$_po" '/^UNREVIEWED /{ sub(/^UNREVIEWED /, ""); print "  - Unreviewed: " $0 }')" \
        "$(awk <<<"$_po" '/^UNINVOKED /{ sub(/^UNINVOKED /, ""); print "  - No trace of the reviewer call: " $0 }')" "$_po_next")
      fi
    elif ! grep -q 'completion-review' "$(orangekit_state_dir)/skilluse.log" 2>/dev/null; then
      _po_kind=close
      _po_msg='Every item in the plan is done, but **the work was not closed** — it is still in `dev/active/` and there is no sign that `/completion-review` ran.\n\nCross-check the documents with `/completion-review` (the FR mapping · the screen map · the review records of Costly-or-higher slices). Do the cross-check without asking the user, and defer only the archive move if it needs confirmation. If there is a reason not to close, report it — stopping again in the same state is not blocked.'
      _po_msg=$(printf "$_po_msg")
    fi
    if [ -n "$_po_msg" ]; then
      # The already-announced state (closure-seen) silences only **the first stop of a new prompt**. Inside a chain (stop_hook_active) `_block`
      # judges — the same reason in a row is a notice, and a verify block in between blocks it again. The marker is written when it is actually **emitted** (_emit_plan below)
      PLAN_KEY=$(printf '%s|%s' "$_po_kind" "$_po" | cksum | awk '{ print $1 }')
      if [ "$STOP_ACTIVE" = "true" ] || [ "$(cat "$(orangekit_state_dir)/closure-seen" 2>/dev/null || true)" != "$PLAN_KEY" ]; then
        FR_BLOCK="$_po_msg"
      fi
    fi
  fi
fi

[ -n "$FR_BLOCK" ] || FR_BLOCK="$_FR_HELD"

# ── 2-g. The screen source was edited after the comparison — that comparison evidence is stale ──────────────
# Evidence is about "the screen as it was then". 2026-12-06 full inspection, round 2: a job that went through 5 comparisons · the asset check · the reviewer · /completion-review · the archive had a requirement added
# and the screen source edited, and ended with 0 re-comparisons — the job had been moved to dev/archive so there was no tasks.md for the plan gate to look at, and the latest line of conformance.log was a "0 defects" from **before** the edit.
# So it is looked at whether or not tasks.md exists: (1) there is a design bundle (`_has_design_bundle`) (2) the log has a screen evidence line (not `@assets`), i.e. the project does comparisons, and
# (3) the **last edit time** of a screen source this session changed (tsx · jsx · vue · svelte · css · scss — test and config files excluded) is later than the **newest time** of the screen evidence **at second precision**
# (the index has `…:14.857Z`, the log `…:18Z` — compared as raw strings, the result flips inside the same second). If the edit time cannot be known (`?` · none) nothing is judged.
# If another plan reason (FR table · unfinished items) already exists, that one comes first. Repeat control is `_block`'s rule as it is (a notice when the same reason repeats). closure-seen is not used —
# a new prompt blocks again until it is re-compared. Limit: css · scss reach here only when the same session also changed a file with a source extension (step 1 above falls out if there is no source extension).
if [ "$PLAN_EVAL" -eq 1 ] && [ -z "$FR_BLOCK" ] && [ -z "${_po_msg:-}" ]; then
  _clog="$(orangekit_state_dir)/conformance.log"
  _evt=$(awk -F'|' '$2 != "" && $2 != "@assets" && $1 > m { m = $1 } END { print m }' "$_clog" 2>/dev/null || true)
  if [ -n "$_evt" ] && _has_design_bundle; then
    _screen_stale_since "${_evt%Z}"
    if [ -n "$_stale" ]; then
      FR_BLOCK=$(printf 'The **screen source changed** after the screen comparison — %s screen file(s) edited after the last comparison evidence (%s) (last edit %s):\n\n%s\n\nThat comparison was of the screen as it was before the fix. **Compare again** the changed screens with `conformance.sh compare --screen <screen id> --url <URL>` (`/design-conformance`) — the evidence must be later than the last edit. This list is only the files actually edited after the evidence, and the logic files with no JSX · styles · copy (%s) are already left out. A single line of copy is also a screen change, and a report that "it is logic so no pixel changed" does not close it.' \
        "$_scr_n" "$_evt" "$_last" "$(head <<<"$_stale" -5 | sed 's/^/  - /')" "$_skipped")
    fi
  fi
fi

# ── 2-b. Source changed but not a single test file did (notice, not a block) ──────
# OT26 evaluation (2026-11): across one tool's 3 runs, 250 implementations before any test · 244 fixes without verification — the "test before a behavior
# change" rule was on the card but was ignored 3/3 in the defect-fix phase. Say it once, at a spot the advice does not reach. Why it does not block: it is a
# false positive on refactors, config-like edits, and changes existing tests already cover, and false positives make people turn the hook off. Once per session
# (the same marker discipline as the UI notice). "Did a test file change" is judged on the whole working-tree change (CHANGED), without attributing it to a
# session — staying silent when another session wrote the tests is the conservative side. A repo with no test runner (the premise of routing P4) is not notified.
_tests_unchanged_notice() {
  local tests_changed stamp
  tests_changed=$(grep <<<"$CHANGED" -E '(\.(test|spec)\.|(^|/)__tests__/|(^|/)tests?/|_test\.go$|(^|/)test_[^/]*\.py$|_test\.dart$)' || true)
  [ -n "$tests_changed" ] && return 0
  { [ -f "$ORANGEKIT_ROOT/package.json" ] && grep -q '"test"[[:space:]]*:' "$ORANGEKIT_ROOT/package.json" 2>/dev/null; } \
    || [ -f "$ORANGEKIT_ROOT/pytest.ini" ] || [ -f "$ORANGEKIT_ROOT/go.mod" ] || [ -f "$ORANGEKIT_ROOT/pubspec.yaml" ] \
    || { [ -f "$ORANGEKIT_ROOT/pyproject.toml" ] && grep -q 'pytest' "$ORANGEKIT_ROOT/pyproject.toml" 2>/dev/null; } \
    || { [ -f "$ORANGEKIT_ROOT/setup.cfg" ] && grep -q 'pytest' "$ORANGEKIT_ROOT/setup.cfg" 2>/dev/null; } \
    || return 0
  # Once per session — the marker is keyed by session id (so a new session notifies again without adding a clearing line to session-brief). Markers of earlier sessions are cleared here
  stamp="$(orangekit_state_dir)/tests-notice.${SESSION_ID:-nosession}.stamp"
  [ -f "$stamp" ] && return 0
  find "$(orangekit_state_dir)" -maxdepth 1 -name 'tests-notice.*.stamp' ! -name "$(basename "$stamp")" -delete 2>/dev/null || true
  : > "$stamp" 2>/dev/null || true
  orangekit_emit_notice "Stop" "$(printf '%s source files changed this session and verification ran, but **not a single test file changed.**\n\n%s\n\nIf the change altered behavior, write the regression test first (`/test-driven-development`). If it is a refactor or a change existing tests already cover, move on — this does not block.' \
    "$SRC_COUNT" "$(printf '%s\n' "$SRC_CHANGED" | head -3 | sed 's/^/  - /')")" 2>/dev/null || true
  return 0
}

# ── 2-a. A UI file is not finished when the build passes (notice, not a block) ───
# tsc passes a blank screen and a screen whose console explodes alike. So this **notifies** here.
# Why it does not block: false positives arise in environments with no headless browser and on component edits that need no server,
# and repeated false positives make the user turn the hook off (the principle in security-check.sh).
_ui_render_notice() {
  local ui_changed ui_count stamp
  ui_changed=$(grep <<<"$SRC_CHANGED" -E '\.(tsx|jsx|vue|svelte)$' || true)
  [ -z "$ui_changed" ] && return 0
  ui_count=$(orangekit_num "$(grep <<<"$ui_changed" -c . || printf '0')")
  [ "$ui_count" -eq 0 ] && return 0

  stamp="$(orangekit_state_dir)/ui-notice.stamp"
  [ -f "$stamp" ] && return 0   # once per session (session-brief clears it each session)

  # A trace that the render was checked — a probe or browser-automation Bash call, or a built-in /run skill call.
  # Not the presence of a string but **an actual tool call** (the lesson of v2's stop-guard).
  # The U lines of the transcript index (Bash commands and Skill names, as the old pass printed them), into the same grep
  if { awk 'substr($0, 1, 2) == "U\t" { print substr($0, 3) }' "$ORANGEKIT_TI" 2>/dev/null || true; } \
     | grep -qiE '(ui-probe|playwright|puppeteer|chromium|(^|:)run$)'; then
    return 0
  fi

  : > "$stamp" 2>/dev/null || true
  orangekit_emit_notice "Stop" "$(printf '%s UI files changed this session and the build passed, but **there is no trace that the render was checked.**\n\n%s\n\nBring it up with the built-in `/run`, then point the `ui-ux-design` skill ui-probe at that URL.\nA passing typecheck is not evidence that a screen appears — this does not block, so skip it if you do not need it.' \
    "$ui_count" "$(printf '%s\n' "$ui_changed" | head -3 | sed 's/^/  - /')")" 2>/dev/null || true
  return 0
}

# Stack pin "undecidable" alone — announce the targets that could not be compared because there is no declaration or it is a workspace/file/range spec (no block, once per session)
_stack_undec_notice() {
  local stamp
  [ -n "${_SP_UNDEC:-}" ] || return 0
  stamp="$(orangekit_state_dir)/stackpin-notice.${SESSION_ID:-nosession}.stamp"
  [ -f "$stamp" ] && return 0
  find "$(orangekit_state_dir)" -maxdepth 1 -name 'stackpin-notice.*.stamp' ! -name "$(basename "$stamp")" -delete 2>/dev/null || true
  : > "$stamp" 2>/dev/null || true
  orangekit_emit_notice "Stop" "$(printf 'Some of the PRD "Stack pins" targets are **undecidable** — package.json has no declaration, or it is a workspace/file/range spec, so they could not be compared with the pin: %s\n\nThis does not block — check yourself that the version actually installed matches the pin.' "$_SP_UNDEC")" 2>/dev/null || true
  return 0
}

# Usage-test notice (not a block) — B7: a flow that passed but whose mistake paths are 0/0 (only the normal path was tested) · exemption status: the counts of dead-end exemptions · exploration off · PRD exclusions.
# Blocking would make people put in a flow with an empty definition on purpose · once per session
_usage_zero_notice() {
  local stamp msg=""
  [ -n "${_UG_ZERO:-}" ] || [ -n "${_UG_NOTE:-}" ] || [ -n "${_UG_UNV:-}" ] || return 0
  stamp="$(orangekit_state_dir)/usagezero-notice.${SESSION_ID:-nosession}.stamp"
  [ -f "$stamp" ] && return 0
  find "$(orangekit_state_dir)" -maxdepth 1 -name 'usagezero-notice.*.stamp' ! -name "$(basename "$stamp")" -delete 2>/dev/null || true
  : > "$stamp" 2>/dev/null || true
  [ -z "${_UG_ZERO:-}" ] || msg=$(printf 'The usage test passed, but there is a **flow with no mistake path at all** (mistake paths 0/0): %s\n\nOnly the normal path was tested — put mistake paths such as a wrong value · going back · pressing twice into the flow (derived from the behavior-contract "interaction quality criteria" · the common-feature catalog). This does not block.' "$_UG_ZERO")
  [ -z "${_UG_NOTE:-}" ] || msg="${msg:+$msg"$'\n\n'"}$_UG_NOTE"
  [ -z "${_UG_UNV:-}" ] || msg="${msg:+$msg"$'\n\n'"}Unverified: the usage test could not be run in this environment — $_UG_UNV"$'\n'"The usage test has NOT passed. Run \`usage-test.sh\` in an environment where a browser is available, or hand the test to the user. Not blocking."
  orangekit_emit_notice "Stop" "$msg" 2>/dev/null || true
  return 0
}

if [ "$BUILD_RAN" -eq 1 ] && [ -n "$FR_BLOCK" ]; then
  _emit_plan
  exit 0
fi

if [ "$BUILD_RAN" -eq 1 ]; then
  # The two notices are independent — both can go out in one Stop (each once per session). If two JSON fragments were concatenated, a Stop hook's output would
  # read only the first object, so when both apply they are merged into a single systemMessage
  _n1=$(_ui_render_notice); _n2=$(_tests_unchanged_notice); _n3=$(_stack_undec_notice); _n4=$(_usage_zero_notice)
  _nmsg=""; _ncnt=0; _nsep=$'\n\n---\n\n'
  for _nx in "$_n1" "$_n2" "$_n3" "$_n4"; do if [ -n "$_nx" ]; then _ncnt=$((_ncnt + 1)); fi; done
  if [ "$_ncnt" -gt 1 ] && command -v jq >/dev/null 2>&1; then
    for _nx in "$_n1" "$_n2" "$_n3" "$_n4"; do
      [ -n "$_nx" ] || continue
      _nmsg="${_nmsg:+$_nmsg$_nsep}$(printf '%s' "$_nx" | jq -r '.systemMessage')"
    done
    jq -n --arg m "$_nmsg" '{systemMessage:$m}'
  else
    printf '%s' "$_n1$_n2$_n3$_n4"
  fi
  exit 0
fi

# ── 3. Block ──────────────────────────────────────────────────────────
# Reads the real commands out of config and gives specific guidance (CFG and *_CMD were read in 2-v). When verify exists, that is the guidance —
# the end of a task is not a passing build but migration·boot·readiness signal
HINT="build and test"
[ -n "$BUILD_CMD" ] && HINT="$BUILD_CMD"
[ -n "$BUILD_CMD" ] && [ -n "$TEST_CMD" ] && HINT="$BUILD_CMD && $TEST_CMD"
[ -n "$VERIFY_CMD" ] && HINT="$VERIFY_CMD"

FILES=$(printf '%s\n' "$SRC_CHANGED" | head -5 | sed 's/^/  - /')
MORE=""
[ "$SRC_COUNT" -gt 5 ] && MORE=$(printf '\n  ... and %s more' "$((SRC_COUNT-5))")

orangekit_edge "build-gate" "build"   # block → re-enter build
if [ -n "${STALE_VERIFY:-}" ]; then
  _vmsg=$(printf '%s source files changed this session and verification ran, but **the last edit (%s) is after the last verification (%s)** — that edit has never been verified.\n\n%s%s\n\nRun again: %s\n\n(a file edited after the tests ran is an unverified file)' \
    "$SRC_COUNT" "$EDIT_TS" "$STALE_VERIFY" "$FILES" "$MORE" "$HINT")
else
  _vmsg=$(printf '%s source files changed this session but the build/tests were not run.\n\n%s%s\n\nRun: %s\n\n(written ≠ working — verification is part of the same action)' \
    "$SRC_COUNT" "$FILES" "$MORE" "$HINT")
fi
# If the verify reason is the same as the block just before it and would drop to a notice, but the plan reason can still block, emit the plan block — one JSON per stop.
# (the hole where the plan gate was not even evaluated when verify repeated and released: calm-weather rehearsal 2026-12-06)
# But if this chain has no plan block yet and that state was already announced at a previous prompt (closure-seen), do not switch — the repeat where the same plan block
# went out at every prompt in a session that could not run verification (3.55.3 review · same rule as ⓒ). If the plan moves on (the key changes) it blocks again.
_sbl="$(orangekit_state_dir)/stop-blocks.$(s=${SESSION_ID//[^A-Za-z0-9._-]/}; printf '%s' "${s:-nosession}")"
if [ -n "$FR_BLOCK" ] && _would_degrade verify "$_vmsg" && ! _would_degrade plan "$FR_BLOCK" \
   && { [ -z "$PLAN_KEY" ] || [ "$(cat "$(orangekit_state_dir)/closure-seen" 2>/dev/null || true)" != "$PLAN_KEY" ] || grep -q '^plan ' "$_sbl" 2>/dev/null; }; then
  _emit_plan
else
  _block verify "$_vmsg"
fi
exit 0
