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
_would_degrade() {   # $1 kind  $2 reason — would `_block` lower this reason to a notice? (no side effects). Not so at the first stop of a new chain
  local kind="$1" reason="$2" sid log last n same key
  [ "$STOP_ACTIVE" = "true" ] || return 1
  sid=${SESSION_ID//[^A-Za-z0-9._-]/}; log="$(orangekit_state_dir)/stop-blocks.${sid:-nosession}"
  key="$kind $(printf '%s' "$reason" | cksum | awk '{ print $1 }')"
  last=$(tail -1 "$log" 2>/dev/null || true)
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
  last=$(tail -1 "$log" 2>/dev/null || true)
  n=$(orangekit_num "$(grep -c "^$kind " "$log" 2>/dev/null || true)"); same=$(orangekit_num "$(grep -cxF "$key" "$log" 2>/dev/null || true)")
  if [ "$last" = "$key" ] || [ "$same" -ge 3 ] || [ "$n" -ge "$(_kind_cap "$kind")" ]; then
    orangekit_emit_notice "Stop" "$(printf '%s\n\n(Already sent back for the same reason — not blocking any more. What remains is as above)' "$reason")"
    return 0
  fi
  { mkdir -p "$(orangekit_state_dir)" && printf '%s\n' "$key" >> "$log"; } 2>/dev/null || true
  orangekit_emit_block "Stop" "$reason"
}
FR_BLOCK=""; PLAN_KEY=""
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
BASELINE="$(orangekit_state_dir)/session-baseline.txt"
CURRENT=$(orangekit_worktree_snapshot)

# **Committed** changes of this session are "changed" too. The snapshot difference sees only uncommitted changes, but a flow that commits per slice has a clean tree at the end —
# measured 2026-12: in a session where 27 subagents wrote hundreds of sources and committed 3 times, this gate did exit 0 here and never reached the
# verification · plan · screen-comparison verdicts below (2 to 2-f). The baseline is the HEAD SessionStart left (`session-base-head`).
# With no baseline (before the first commit · an old session) or HEAD unchanged, git is not called any further — a session that did no work costs 0.
# Other people's commits brought in by pull · rebase get mixed in here, but 1-b filters again by "files this session's transcript touched".
COMMITTED=""
_bh=$(cat "$(orangekit_state_dir)/session-base-head" 2>/dev/null || true)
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
  | grep -vE '\.(config|test|spec)\.' | grep -vE '^\s*$' || true)

# PRD documents are judged too. While only source counted, a design-only session was outside the gate altogether — a PRD review raised
# serious findings, none was applied, and this gate let it through as "no changed source" (2026-12).
PRD_CHANGED=$(grep <<<"$CHANGED" -E '(^|/)docs/prd/.*\.md$' || true)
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
{ [ -n "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ] && command -v jq >/dev/null 2>&1; } || exit 0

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
  ORANGEKIT_SRC_LIST="$WORK_CHANGED" ORANGEKIT_ROOTS="$ORANGEKIT_ROOT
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
PRD_CHANGED=$(grep <<<"$WORK_CHANGED" -E '(^|/)docs/prd/.*\.md$' || true)
SRC_CHANGED=$(grep <<<"$WORK_CHANGED" -vE '(^|/)docs/prd/.*\.md$' || true)

# ── 1-d. Is the PRD this session wrote ready to implement ─────────────
# The document carries the state: `Status:` at the top of the template and the `[ ]` in §6 "Open items". `/prd-reviewer` closes them and changes it to `Reviewed`.
# A document with neither a status line nor open items (glossary · ledger · another form) is not judged, and neither is a PRD this session did not touch.
PRD_OPEN=$(while IFS= read -r f; do
  [ -f "$f" ] && awk -v f="$f" '
    !st && NR <= 15 && match($0, /(상태|Status)[*]*[[:space:]]*:[*]*[[:space:]]*/) { st = 1; v = tolower(substr($0, RSTART + RLENGTH)); draft = (v ~ /^draft/) }
    /^#+ / { sec = ($0 ~ /(열린 (항목|질문)|Open (items|questions))/) }
    sec && /^[[:space:]]*- \[ \]/ { n++ }
    END { if (draft || n) printf "  - %s — %s · open items: %d\n", f, (draft ? "Draft" : (st ? "Reviewed" : "no status")), n }' "$f"
done <<<"$PRD_CHANGED" 2>/dev/null || true)
PRD_BLOCK=""; PRD_KEY=$(printf 'prd|%s' "$PRD_OPEN" | cksum | awk '{ print $1 }')
# A state already announced stays silent at the first stop of a new prompt (same rule as closure-seen in the plan gate)
[ "$STOP_ACTIVE" = "true" ] || [ "$(cat "$(orangekit_state_dir)/closure-seen" 2>/dev/null || true)" != "$PRD_KEY" ] || PRD_OPEN=""
[ -z "$PRD_OPEN" ] || PRD_BLOCK=$(printf 'The PRD this session wrote **has not finished review** — if it ends here, the next work implements this draft.\n\n%s\n\nUse `/prd-reviewer` to fix the text and close the open items, then change the status to `Reviewed YYYY-MM-DD`. If findings you already received exist only in the conversation, put them into the document now. **No subagent is running — do not wait for more results.** If you need an answer from the user, report what you are asking and stop (stopping again in the same state is not blocked).' "$PRD_OPEN")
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
  local r
  [ -n "$VERIFY_CMD" ] || return 1
  r=$(ORANGEKIT_VERIFY_CMD="$VERIFY_CMD" awk '
    function squash(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    BEGIN { want = squash(ENVIRON["ORANGEKIT_VERIFY_CMD"]); if (want == "") exit 1 }
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
    substr($0, 1, 2) != "V\t" { next }
    { s = substr($0, 3); gsub(/\037/, " ", s); s = squash(s)
      if (index(s, want) == 0) next
      t = s; sub(/^([A-Za-z_][A-Za-z0-9_]*=[^ ]* )*/, "", t); sub(/^(time|env|nice|sudo|command) /, "", t)
      split(t, w, " "); c = w[1]; sub(/.*\//, "", c)
      if (c ~ /^(echo|printf|grep|cat)$/) next      # mentioning the string is not running it
      found = 1; if (ts > last) last = ts }
    END { if (found) print "1\t" last }' "$ORANGEKIT_TI")
  [ -n "$r" ] || return 1
  r=${r#*$'\t'}
  if [ -z "$VERIFY_TS" ] || [[ "$r" > "$VERIFY_TS" ]]; then VERIFY_TS="$r"; fi
  return 0
}
if [ "$BUILD_RAN" -eq 0 ]; then _verify_cmd_ran && BUILD_RAN=1; else _verify_cmd_ran || true; fi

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
    BEGIN { n = split(ENVIRON["ORANGEKIT_SRC_LIST"], w, "\n"); for (i = 1; i <= n; i++) { b[i] = w[i]; sub(/.*\//, "", b[i]) } }
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
    substr($0, 1, 2) != "T\t" { next }
    { l = substr($0, 3) }
    l ~ /^E\t/ { if (is_src(substr(l, 3))) { if (ts == "") miss = 1; else if (ts > last) last = ts } ; next }
    l ~ /^B\t/ { c = l; sub(/^B\t[^\t]*\t/, "", c); gsub(/\037/, " ", c)
      if (c ~ /(^|[ \t;&|(])(sed|gsed)[ \t]+-[A-Za-z]*i|(^|[ \t;&|(])tee[ \t]|[^<>]>>?[ \t]*[^ \t&|;]|(^|[ \t;&|(])(cp|mv|install)[ \t]/ && mentions(c)) {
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
  pfiles=$(grep <<<"$pfiles" -v '^$' || true)
  [ -n "$pfiles" ] || pfiles=$(find "$ORANGEKIT_ROOT/dev/docs/prd" "$ORANGEKIT_ROOT/docs/prd" -name '*.md' 2>/dev/null || true)
  [ -n "$pfiles" ] || return 0
  local defined mentioned
  defined=$(printf '%s\n' "$pfiles" | xargs -I{} awk '
    '"$_FR_ID_AWK"'
    match($0, /^\|[[:space:]]*\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+\**[[:space:]]*\|/) || match($0, /^#{1,6}[[:space:]]+\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/) {
      s = substr($0, RSTART, RLENGTH); match(s, /FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/); s = substr(s, RSTART, RLENGTH); print "FR-" fr_mod(s) fr_num(s) }' {} 2>/dev/null | sort -u)
  [ -n "$defined" ] || return 0
  mentioned=$(grep <<<"$tfiles"$'\n'"$(ls "$ORANGEKIT_ROOT"/dev/archive/*/tasks.md 2>/dev/null || true)" -v '^$' | xargs -I{} awk '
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
        } } }' {} 2>/dev/null | sort -u)
  comm -23 <(printf '%s\n' "$defined") <(printf '%s\n' "$mentioned")
  printf 'BLANK %s\n' "$(printf '%s\n' "$tfiles" | xargs -I{} awk -F'|' '
    /^\|[[:space:]]*\**FR([-_ ]?|[-_]([A-Z][A-Z0-9]*[-_])+)[0-9]+/ { sub(/^\|/, ""); sub(/\|[[:space:]]*$/, ""); n = split($0, c, "|")
      for (i = 2; i <= n; i++) { v = c[i]; gsub(/[[:space:]]/, "", v); if (v == "") { blank++; break } } }
    END { print blank + 0 }' {} 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
}
# The plan gates (2-e · 2-f) are evaluated not only when verification ran but **also when it ran but is stale** — at the moment a repeated verify block drops to a notice
# the plan gate must still be able to block (calm-weather rehearsal: plan block → verify block → verify repeats → the plan was never evaluated again and was released)
PLAN_EVAL=0; { [ "$BUILD_RAN" -eq 1 ] || [ -n "${STALE_VERIFY:-}" ]; } && PLAN_EVAL=1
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
_plan_open() {   # stdout: "BOX n" · "SCREEN n" · "SLICE <title>" (a slice with unchecked boxes, at most 6)
  local tfiles
  tfiles=$({ ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; }); [ -n "$tfiles" ] || return 0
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
  printf '%s\n' "$tfiles" | xargs -I{} cat {} 2>/dev/null | ORANGEKIT_CONF_EV="$_ev" ORANGEKIT_ASSET_STATE="$_as" ORANGEKIT_NO_REVIEWER_AGENT="$_noagent" awk '
    BEGIN { k = split(ENVIRON["ORANGEKIT_CONF_EV"], e, "\n"); for (i = 1; i <= k; i++) if (e[i] != "") { split(e[i], kv, "\t"); ev[kv[1]] = kv[2] } }
    function flush_slice() {   # a finished slice (has checks, none unchecked) of Costly or higher with no dated review record is unreviewed
      if (slice != "" && s_costly && s_box > 0 && s_open == 0) {
        if (!s_review) { norev++; if (nr < 6) { nr++; rv[nr] = slice } }
        # the record names the plugin reviewer (orangekit-reviewer) but there is no trace that subagent was called — other reviewers (a person, codex, ...) are not judged
        else if (s_rvplug && ENVIRON["ORANGEKIT_NO_REVIEWER_AGENT"] == "1") { noinv++; if (ni < 6) { ni++; iv[ni] = slice } }
      }
      s_costly = 0; s_box = 0; s_open = 0; s_review = 0; s_rvplug = 0
    }
    /^## *(화면 대조|Screen map)/ { flush_slice(); slice = ""; sm = 1; hdr = 0; smtab = 1; next }
    /^## / { flush_slice(); slice = ""; sm = 0 }
    /^###+ / { flush_slice(); slice = $0; sub(/^#+ */, "", slice) }
    sm && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); st = c[n - 1]; gsub(/^[ \t*`]+|[ \t*`]+$/, "", st); st = tolower(st)
      if (st ~ /^(제외|excluded|n\/a)/) next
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
          # every screen is closed (there are done rows and no unfinished ones) but the asset-check evidence is missing or has defects
          noasset = (smtab && done > 0 && scr == 0 && ENVIRON["ORANGEKIT_ASSET_STATE"] != "ok") ? 1 : 0
          printf "BOX %d\nSCREEN %d\nNOCMP %d\nNOREVIEW %d\nCMPDEF %d\nNOINVOKE %d\nASSET %d %s\n", box + 0, scr + 0, nocmp + 0, norev + 0, cmpdef + 0, noinv + 0, noasset, ENVIRON["ORANGEKIT_ASSET_STATE"]
          for (i = 1; i <= ns; i++) print "SLICE " order[i]; for (i = 1; i <= nr; i++) print "UNREVIEWED " rv[i]; for (i = 1; i <= ni; i++) print "UNINVOKED " iv[i] }'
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
    _po_msg=""; _po_kind=""
    if [ "$_po_box" -gt 0 ] || [ "$_po_scr" -gt 0 ] || [ "$_po_cmp" -gt 0 ] || [ "$_po_rev" -gt 0 ] || [ "$_po_def" -gt 0 ] || [ "$_po_inv" -gt 0 ] || [ "$_po_ast" -gt 0 ]; then
      _po_kind=open
      # Make the next action concrete — if a screen has no clean comparison evidence, name `/design-conformance` (so it is not skipped on an environment excuse)
      _po_next=""
      if [ "$_po_scr" -gt 0 ] || [ "$_po_cmp" -gt 0 ] || [ "$_po_def" -gt 0 ]; then
        _po_next=$(printf '\n\n**Next action — `/design-conformance`**: look at the remaining screens with `conformance.sh plan`, run `compare --screen <screen id> --url <URL>` for each screen, then open the composite PNG yourself and fix what it shows (the same command really presses the input fields — use `--state` · `--setup` for screens behind a login or sheets, `--devices fake` for camera · location. A screenshot-only line does not count, so screens closed earlier with `--shot` alone reopen: record them again with `--url` when a browser can open them, or with `--shot … --acted <the test that presses that screen>` for native screens). Screens left with defects after comparison: %s — fix and compare again with the same command (a latest evidence line with defects does not close the screen). **A missing browser is not a reason to skip** — ui-probe installs one by itself. If even the install fails, report "blocked" with that reason and leave the row open (do not close it).' "$_po_def")
      fi
      [ "$_po_ast" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**Asset check**: every screen is closed but the latest result of `conformance.sh assets` is missing (%s) or has defects — run it, fix, and pass it (the latest line with exit code 0). tasks.md also needs a "## Live functions" table (what really opens where the design drew a camera · map · OS dialog; if there are none, `| none | - | - | - |`).' "$(awk <<<"$_po" '$1 == "ASSET" { print $3 }')")"
      [ "$_po_inv" -gt 0 ] && _po_next="$_po_next$(printf '\n\n**Reviewer call**: there is a review record but no trace that the reviewer was called — actually call the `orangekit-reviewer` subagent (the record must be the result of the call).')"
      _po_msg=$(printf 'The plan (`dev/active/*/tasks.md`) **still has unfinished items** — Unchecked items: %s · Unfinished screen map rows: %s · Screens marked done with no comparison evidence: %s · Screens left with defects after comparison: %s · Costly-or-higher slices finished with no review record: %s · Slices with a review record but no trace of the reviewer being called: %s · Asset checks not passed: %s.\n\n%s%s%s%s\n\nIf the work is done, reflect it in the documents now (the checks · the screen row status as `done · compared YYYY-MM-DD` / `excluded: reason` — `/design-conformance` makes a side-by-side image for each screen and leaves an evidence line — a row with only a date is not counted as a comparison · on each slice a `Review: <reviewer> YYYY-MM-DD` line). If work remains, continue. If you have to stop now, report what remains and why — stopping again in the same state is not blocked.\n\n(Writing it in the plan is not the same as doing it — the work runs through the last slice.)' \
        "$_po_box" "$_po_scr" "$_po_cmp" "$_po_def" "$_po_rev" "$_po_inv" "$_po_ast" \
        "$(awk <<<"$_po" '/^SLICE /{ sub(/^SLICE /, ""); print "  - " $0 }')" "$(awk <<<"$_po" '/^UNREVIEWED /{ sub(/^UNREVIEWED /, ""); print "  - Unreviewed: " $0 }')" \
        "$(awk <<<"$_po" '/^UNINVOKED /{ sub(/^UNINVOKED /, ""); print "  - No trace of the reviewer call: " $0 }')" "$_po_next")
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
    _scr=$(grep <<<"$CHANGED" -E '\.(tsx|jsx|vue|svelte|css|scss)$' | grep -vE '\.(config|test|spec)\.' | grep -v '^$' || true)
    if [ -n "$_scr" ]; then
      _sedit=$(_last_edit_ts "$_scr" 2>/dev/null || true)
      if [ -n "$_sedit" ] && [ "$_sedit" != "?" ] && [[ "${_sedit%%.*}" > "${_evt%Z}" ]]; then
        _scr_n=$(orangekit_num "$(grep <<<"$_scr" -c . || true)")
        FR_BLOCK=$(printf 'The **screen source changed** after the screen comparison — there is a screen source file edit after the last comparison evidence (%s) (last edit %s · %s files):\n\n%s\n\nThat comparison was of the screen as it was before the fix. **Compare again** the changed screens with `conformance.sh compare --screen <screen id> --url <URL>` (`/design-conformance`) — the evidence must be later than the last edit. If the edit does not change how the screen looks (logic · refactoring), report it as such.' \
          "$_evt" "$_sedit" "$_scr_n" "$(head <<<"$_scr" -3 | sed 's/^/  - /')")
      fi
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

if [ "$BUILD_RAN" -eq 1 ] && [ -n "$FR_BLOCK" ]; then
  _emit_plan
  exit 0
fi

if [ "$BUILD_RAN" -eq 1 ]; then
  # The two notices are independent — both can go out in one Stop (each once per session). If two JSON fragments were concatenated, a Stop hook's output would
  # read only the first object, so when both apply they are merged into a single systemMessage
  _n1=$(_ui_render_notice); _n2=$(_tests_unchanged_notice)
  if [ -n "$_n1" ] && [ -n "$_n2" ] && command -v jq >/dev/null 2>&1; then
    jq -n --arg a "$(printf '%s' "$_n1" | jq -r '.systemMessage')" --arg b "$(printf '%s' "$_n2" | jq -r '.systemMessage')" '{systemMessage:($a + "\n\n---\n\n" + $b)}'
  else
    printf '%s' "$_n1$_n2"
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
if [ -n "$FR_BLOCK" ] && _would_degrade verify "$_vmsg" && ! _would_degrade plan "$FR_BLOCK"; then
  _emit_plan
else
  _block verify "$_vmsg"
fi
exit 0
