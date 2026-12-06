#!/bin/bash
# scripts/build-gate.sh — Stop
#
# Blocks an attempt to finish after editing source code without running the build/tests.
#
# There were two reasons v2's stop-guard never blocked even once:
#   1. It emitted {"decision":"block","reason":...} — the Stop event does not support that field.
#      The only supported fields are additionalContext / continue / systemMessage.
#   2. `tail -200 transcript | grep -qE "(build|test)"` — the word "test" appearing
#      anywhere in the conversation was enough to pass.
#
# v3 (1) emits decision:block + reason, which **sends the model back** (up to 3.50.0 it was continue:false — that ended the session) and
#     (2) parses the transcript JSONL and looks only at actual Bash tool calls.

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
# immediately preceding block (nothing changed) it is lowered to a notice, and ⓑ blocks of the same kind are issued at most 3 times per session. The platform also cuts off at 8 consecutive calls without a tool call.
_block() {   # $1 kind (verify · plan)  $2 reason
  local kind="$1" reason="$2" sid log last n key
  sid=${SESSION_ID//[^A-Za-z0-9._-]/}; log="$(orangekit_state_dir)/stop-blocks.${sid:-nosession}"
  key="$kind $(printf '%s' "$reason" | cksum | awk '{ print $1 }')"
  # The repeat record is only consulted at a stop **that follows a send-back** (`stop_hook_active`) — the first stop of a new prompt is a new chain, so the record is cleared.
  # (without telling chains apart, the gate goes silent when the next prompt ends in the same state)
  [ "$STOP_ACTIVE" = "true" ] || rm -f "$log" 2>/dev/null || true
  last=$(tail -1 "$log" 2>/dev/null || true)
  n=$(orangekit_num "$(grep -c "^$kind " "$log" 2>/dev/null || true)")
  if [ "$last" = "$key" ] || [ "$n" -ge 3 ]; then
    orangekit_emit_notice "Stop" "$(printf '%s\n\n(Already sent back for the same reason — not blocking any more. What remains is as above)' "$reason")"
    return 0
  fi
  { mkdir -p "$(orangekit_state_dir)" && printf '%s\n' "$key" >> "$log"; } 2>/dev/null || true
  orangekit_emit_block "Stop" "$reason"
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
    COMMITTED=$(git diff --name-only "$_bh" "$_hd" 2>/dev/null || true)
  fi
fi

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
[ -z "$CHANGED" ] && exit 0   # = SRC_CHANGED empty below, without its three greps
SRC_CHANGED=$(grep <<<"$CHANGED" -E '\.(ts|tsx|js|jsx|mjs|cjs|py|go|rs|java|kt|swift|dart|rb|php|vue|svelte)$' \
  | grep -vE '\.(config|test|spec)\.' | grep -vE '^\s*$' || true)

[ -z "$SRC_CHANGED" ] && exit 0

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
  ORANGEKIT_SRC_LIST="$SRC_CHANGED" ORANGEKIT_ROOTS="$ORANGEKIT_ROOT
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
SRC_CHANGED=$(_session_touched)
[ -z "$SRC_CHANGED" ] && exit 0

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
        if (t ~ /^(pytest|jest|vitest|mocha|tsc|vue-tsc|ruff|mypy|pyright|eslint|biome|tox|nox|gradlew|gradle|mvnw|mvn|make|xcodebuild)$/) { found = 1; last = ts; next }
        if (s ~ /(^|[ \t])(install|add|i)([ \t]|$)/) continue
        if (t ~ /^(pnpm|npm|yarn|bun|npx|bunx|uv|poetry|pipx|python|python3|py|deno)$/ \
            && s ~ /[ \t][a-z:_-]*(build|test|typecheck|check|lint|pytest|unittest|jest|vitest|mocha|tsc|ruff|mypy|clippy)[a-z:_-]*([ \t"\047]|$)/) { found = 1; last = ts; next }
        if (t ~ /^(cargo|go|dotnet|swift)$/ && s ~ /^[a-z0-9.\/-]+[ \t]+(build|test|check|clippy|vet)([ \t]|$)/) { found = 1; last = ts; next }
        # App axis — flutter·dart count only when the subcommand is a verification (flutter pub get·flutter run are not)
        if (t ~ /^(flutter|dart)$/ && s ~ /^[a-z0-9.\/-]+[ \t]+(analyze|test|build)([ \t]|$)/) { found = 1; last = ts; next }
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
      found = 1; last = ts }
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
_last_edit_ts() {
  ORANGEKIT_SRC_LIST="$SRC_CHANGED" awk '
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
_missing_tables() {   # stdout: "FR" · "SCREEN" lines — tables that should exist but do not
  local tf
  tf=$({ ls "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; } | head -1); [ -n "$tf" ] || return 0
  # Give ls several globs and one empty one makes ls fail, so the condition goes false — use find to ask "is there at least one"
  if { find "$ORANGEKIT_ROOT/dev/docs/prd" "$ORANGEKIT_ROOT/docs/prd" -name '*.md' -type f 2>/dev/null || true; } | grep -q .; then
    grep -qE '^\| *\**FR[-_ ]?[0-9]+' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || printf 'FR\n'
  fi
  if { find "$ORANGEKIT_ROOT/dev/docs/design" -maxdepth 3 -type f \( -name manifest.json -o -name MASTER.md \) 2>/dev/null || true; } | grep -q .; then
    grep -qE '^## *(Screen map|화면 대조)' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || printf 'SCREEN\n'
  fi
  return 0
}
_fr_unmapped() {   # stdout: one unresolved FR id per line, last line "BLANK <number of rows with a blank cell>"
  local tfiles pfiles="" ref p
  tfiles=$(grep -lE '^\| *\**FR[-_ ]?[0-9]+' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true)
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
    match($0, /^\|[[:space:]]*\**FR[-_ ]?[0-9]+\**[[:space:]]*\|/) || match($0, /^#{1,6}[[:space:]]+\**FR[-_ ]?[0-9]+/) {
      s = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", s); print "FR-" (s + 0) }' {} 2>/dev/null | sort -u)
  [ -n "$defined" ] || return 0
  mentioned=$(grep <<<"$tfiles"$'\n'"$(ls "$ORANGEKIT_ROOT"/dev/archive/*/tasks.md 2>/dev/null || true)" -v '^$' | xargs -I{} awk '
    { s = $0
      while (match(s, /FR[-_ ]?[0-9]+(([[:space:]]*(·|,|~)[[:space:]]*(FR[-_ ]?)?[0-9]+)*)/)) {
        tok = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        k = split(tok, part, /[[:space:]]*(·|,)[[:space:]]*/); prev = ""
        for (i = 1; i <= k; i++) {
          m = split(part[i], rg, /[[:space:]]*~[[:space:]]*/)
          a = rg[1]; gsub(/[^0-9]/, "", a); a = a + 0; print "FR-" a; prev = a
          if (m == 2) { bb = rg[2]; gsub(/[^0-9]/, "", bb); bb = bb + 0; if (bb >= a && bb - a <= 500) for (j = a; j <= bb; j++) print "FR-" j }
        } } }' {} 2>/dev/null | sort -u)
  comm -23 <(printf '%s\n' "$defined") <(printf '%s\n' "$mentioned")
  printf 'BLANK %s\n' "$(printf '%s\n' "$tfiles" | xargs -I{} awk -F'|' '
    /^\|[[:space:]]*\**FR[-_ ]?[0-9]+/ { sub(/^\|/, ""); sub(/\|[[:space:]]*$/, ""); n = split($0, c, "|")
      for (i = 2; i <= n; i++) { v = c[i]; gsub(/[[:space:]]/, "", v); if (v == "") { blank++; break } } }
    END { print blank + 0 }' {} 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
}
FR_BLOCK=""
if [ "$BUILD_RAN" -eq 1 ]; then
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
  # "Compared" is counted by **evidence**, not by the row's text — the 2nd field of the `conformance.log` that `/design-conformance` (conformance.sh compare)
  # leaves for each screen (the screen id) must equal that row's id (the first token of the first cell). Measured 2026-12: a run that never compared once
  # ended with "screen map all done · /completion-review" ticked — writing a date is not a comparison.
  local _ev; _ev=$(cut -d'|' -f2 "$(orangekit_state_dir)/conformance.log" 2>/dev/null | sort -u || true)
  printf '%s\n' "$tfiles" | xargs -I{} cat {} 2>/dev/null | ORANGEKIT_CONF_IDS="$_ev" awk '
    BEGIN { k = split(ENVIRON["ORANGEKIT_CONF_IDS"], e, "\n"); for (i = 1; i <= k; i++) if (e[i] != "") ev[e[i]] = 1 }
    function flush_slice() {   # a finished slice (has checks, none unchecked) of Costly or higher with no dated review record is unreviewed
      if (slice != "" && s_costly && s_box > 0 && s_open == 0 && !s_review) { norev++; if (nr < 6) { nr++; rv[nr] = slice } }
      s_costly = 0; s_box = 0; s_open = 0; s_review = 0
    }
    /^## *(화면 대조|Screen map)/ { flush_slice(); slice = ""; sm = 1; hdr = 0; next }
    /^## / { flush_slice(); slice = ""; sm = 0 }
    /^###+ / { flush_slice(); slice = $0; sub(/^#+ */, "", slice) }
    sm && /^\|/ {
      if ($0 ~ /^\|[ :|-]+$/) next
      if (!hdr) { hdr = 1; next }
      n = split($0, c, "|"); st = c[n - 1]; gsub(/^[ \t*`]+|[ \t*`]+$/, "", st); st = tolower(st)
      if (st ~ /^(제외|excluded|n\/a)/) next
      if (st ~ /^(구현|완료|done|implemented)/) {
        id = c[2]; gsub(/[`*]/, "", id); sub(/^[ \t]+/, "", id); split(id, tk, /[ \t]/); id = tk[1]
        if (st !~ /(대조|compared|verified)[^|]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || !(id in ev)) nocmp++
        next }
      scr++
      next
    }
    slice != "" && /(되돌림 클래스|Reversibility class)[^:]*:/ { if ($0 ~ /(Costly|Irreversible)/ && $0 !~ /Reversible *\//) s_costly = 1 }
    slice != "" && /(리뷰|Review)[^|]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ { s_review = 1 }
    /^[[:space:]]*- \[[ xX]\]/ {
      s_box++; k = gsub(/\[ \]/, "&")
      if (k > 0) { box += k; s_open += k; if (slice != "" && !(slice in seen) && ns < 6) { seen[slice] = 1; ns++; order[ns] = slice } }
    }
    END { flush_slice(); printf "BOX %d\nSCREEN %d\nNOCMP %d\nNOREVIEW %d\n", box + 0, scr + 0, nocmp + 0, norev + 0
          for (i = 1; i <= ns; i++) print "SLICE " order[i]; for (i = 1; i <= nr; i++) print "UNREVIEWED " rv[i] }'
}
if [ "$BUILD_RAN" -eq 1 ] && [ -z "$FR_BLOCK" ]; then
  _po=$(_plan_open 2>/dev/null || true)
  if [ -n "$_po" ]; then
    _po_box=$(orangekit_num "$(awk <<<"$_po" '/^BOX /{ print $2 }')"); _po_scr=$(orangekit_num "$(awk <<<"$_po" '/^SCREEN /{ print $2 }')")
    _po_cmp=$(orangekit_num "$(awk <<<"$_po" '/^NOCMP /{ print $2 }')"); _po_rev=$(orangekit_num "$(awk <<<"$_po" '/^NOREVIEW /{ print $2 }')")
    _po_msg=""; _po_kind=""
    if [ "$_po_box" -gt 0 ] || [ "$_po_scr" -gt 0 ] || [ "$_po_cmp" -gt 0 ] || [ "$_po_rev" -gt 0 ]; then
      _po_kind=open
      _po_msg=$(printf 'The plan (`dev/active/*/tasks.md`) **still has unfinished items** — Unchecked items: %s · Unfinished screen map rows: %s · Screens marked done with no comparison evidence: %s · Costly-or-higher slices finished with no review record: %s.\n\n%s%s\n\nIf the work is done, reflect it in the documents now (the checks · the screen row status as `done · compared YYYY-MM-DD` / `excluded: reason` — `/design-conformance` makes a side-by-side image for each screen and leaves an evidence line — a row with only a date is not counted as a comparison · on each slice a `Review: <reviewer> YYYY-MM-DD` line). If work remains, continue. If you have to stop now, report what remains and why — stopping again in the same state is not blocked.\n\n(Writing it in the plan is not the same as doing it — the work runs through the last slice.)' \
        "$_po_box" "$_po_scr" "$_po_cmp" "$_po_rev" "$(awk <<<"$_po" '/^SLICE /{ sub(/^SLICE /, ""); print "  - " $0 }')" "$(awk <<<"$_po" '/^UNREVIEWED /{ sub(/^UNREVIEWED /, ""); print "  - Unreviewed: " $0 }')")
    elif ! grep -q 'completion-review' "$(orangekit_state_dir)/skilluse.log" 2>/dev/null; then
      _po_kind=close
      _po_msg='Every item in the plan is done, but **the work was not closed** — it is still in `dev/active/` and there is no sign that `/completion-review` ran.\n\nCross-check the documents with `/completion-review` (the FR mapping · the screen map · the review records of Costly-or-higher slices). Do the cross-check without asking the user, and defer only the archive move if it needs confirmation. If there is a reason not to close, report it — stopping again in the same state is not blocked.'
      _po_msg=$(printf "$_po_msg")
    fi
    if [ -n "$_po_msg" ]; then
      _po_key=$(printf '%s|%s' "$_po_kind" "$_po" | cksum | awk '{ print $1 }'); _po_mark="$(orangekit_state_dir)/closure-seen"
      if [ "$(cat "$_po_mark" 2>/dev/null)" != "$_po_key" ] && { mkdir -p "$(orangekit_state_dir)" && printf '%s' "$_po_key" > "$_po_mark"; } 2>/dev/null; then
        FR_BLOCK="$_po_msg"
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
  orangekit_edge "build-gate" "build"
  _block plan "$FR_BLOCK"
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
  _block verify "$(printf '%s source files changed this session and verification ran, but **the last edit (%s) is after the last verification (%s)** — that edit has never been verified.\n\n%s%s\n\nRun again: %s\n\n(a file edited after the tests ran is an unverified file)' \
    "$SRC_COUNT" "$EDIT_TS" "$STALE_VERIFY" "$FILES" "$MORE" "$HINT")"
else
  _block verify "$(printf '%s source files changed this session but the build/tests were not run.\n\n%s%s\n\nRun: %s\n\n(written ≠ working — verification is part of the same action)' \
    "$SRC_COUNT" "$FILES" "$MORE" "$HINT")"
fi
exit 0
