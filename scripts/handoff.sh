#!/bin/bash
# scripts/handoff.sh — PreCompact + SessionEnd
#
# Preserves the work state when the context is compacted or the session ends.
#
# The delivery path differs per event (checked against the official hooks docs 2026-12-11 — docs/platform-contract.md section 5):
#   PreCompact — plain stdout becomes the **summary instructions**. So it prints plain text that starts with "copy this section into the summary verbatim".
#   SessionEnd — output is discarded. Only the file (`dev/handoff/<timestamp>.md`) is left, and the next session's briefing (session-brief.sh) points at the newest file.
#                The default budget is 1.5 seconds and a plugin hook's timeout cannot raise it — this script must be one git status and a small awk, nothing more.
# History: v2 used a plain echo on PreCompact (which did not reach anything under the spec of the time); up to 3.54 both events emitted additionalContext JSON —
# PreCompact and SessionEnd are not in that field's supported list, so it reached nowhere, and nothing read the file that was left.

INPUT=$(cat 2>/dev/null || printf '{}')
# shellcheck source=lib/common.sh
source "${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/scripts/lib/common.sh"
orangekit_begin "handoff" "$INPUT"

cd "$ORANGEKIT_ROOT" 2>/dev/null || exit 0

EVENT=$(orangekit_field "$INPUT" '.hook_event_name'); EVENT="${EVENT:-PreCompact}"

OUT=""
add() { OUT="${OUT}$1"$'\n'; }

# ── git state ─────────────────────────────────────────────────────────
if git rev-parse --git-dir >/dev/null 2>&1; then
  # A repo with 0 commits (right after git init): git log and rev-parse HEAD exit 128 →
  # the pipefail+ERR trap kills the whole hook and **all** of the handoff disappears.
  # The first session of a new project is exactly this state (session-brief already blocked the same trap).
  if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
    BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
    HEADL=$(git log -1 --format='%h %s' 2>/dev/null | cut -c1-64)
  else
    BRANCH=$(git branch --show-current 2>/dev/null)
    HEADL="none (before the first commit)"
  fi
  add "## Work state preserved"
  add ""
  add "- branch \`${BRANCH:-?}\` · HEAD \`${HEADL:-none}\`"

  # One git status for both the list and the count (it used to run twice)
  ST=$(git status --porcelain 2>/dev/null || true)
  if [ -n "$ST" ]; then
    # Lines counted while reading (= wc -l of the porcelain, which ends every line with a newline); the first 12 are listed
    N=0; LIST=""
    while IFS= read -r l; do N=$((N + 1)); [ "$N" -le 12 ] && LIST+="$l"$'\n'; done <<< "$ST"
    add "- ${N} uncommitted:"
    while IFS= read -r l; do [ -n "$l" ] && add "  - \`${l}\`"; done <<< "${LIST%$'\n'}"
  fi
fi

# ── Open workspaces ───────────────────────────────────────────────────
if [ -d "$ORANGEKIT_ROOT/dev/active" ]; then
  while IFS= read -r d; do
    [ -z "$d" ] && continue
    NAME=$(basename "$d")
    add ""
    add "### In progress: ${NAME}"
    TF=$({ find "$d" -name '*task*' -type f 2>/dev/null || true; } | head -1)
    if [ -n "$TF" ] && [ -f "$TF" ]; then
      DONE=$(orangekit_num "$(grep -c '^[[:space:]]*- \[x\]' "$TF" 2>/dev/null || true)")
      TODO=$(orangekit_num "$(grep -c '^[[:space:]]*- \[ \]' "$TF" 2>/dev/null || true)")
      add "- progress ${DONE}/$((DONE+TODO))"
      if [ "$TODO" -gt 0 ]; then
        add "- remaining work:"
        # The last stage of a pipe runs in a subshell, so add() would only change a copy of OUT — process substitution keeps the loop in this shell
        while IFS= read -r t; do add "$t"; done < <({ grep '^[[:space:]]*- \[ \]' "$TF" 2>/dev/null || true; } | head -5 | sed 's/^[[:space:]]*- \[ \]/  -/')
      fi
      add "- file: \`${TF#$ORANGEKIT_ROOT/}\`"
      # Shared run — carry the address and command as they are so a session after compaction or resume does not start again what is already up (a placeholder line is skipped)
      SR=$({ grep -m1 -E '^[[:space:]]*([-*+][[:space:]]*)?[*_`]*[[:space:]]*(공용 ?실행|공유 ?실행|[Ss]hared run)[*_`]*[[:space:]]*(\([^)]*\))?[[:space:]]*[*_`]*[[:space:]]*:' "$d/plan.md" 2>/dev/null || true; })
      case "$SR" in ''|*'{'*) ;; *) add "$SR" ;; esac
      # Slice status snapshot — the resuming session sees "which slice was in progress" per slice, not as a checkbox total.
      # (OT26 2026-11: in all 3 runs the tasks.md progress and the working tree disagreed on resume, and the next phase started anyway)
      SL=$(awk '/^### S[0-9]+/ { if (name != "") printf "%s|%d|%d\n", name, d, t; name = $0; sub(/^### /, "", name); d = 0; t = 0; next }
                /^[[:space:]]*- \[x\]/ { d++ } /^[[:space:]]*- \[ \]/ { t++ }
                END { if (name != "") printf "%s|%d|%d\n", name, d, t }' "$TF" 2>/dev/null || true)
      if [ -n "$SL" ]; then
        add "- slices:"
        while IFS='|' read -r sn sd st; do
          [ -z "$sn" ] && continue
          if [ "$st" -eq 0 ] 2>/dev/null; then mark="done"; elif [ "$sd" -eq 0 ] 2>/dev/null; then mark="not started"; else mark="**in progress**"; fi
          add "  - ${sn} — ${sd}/$((sd + st)) ${mark}"
        done <<< "$SL"
      fi
    fi
  done < <({ find "$ORANGEKIT_ROOT/dev/active" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true; } | head -3)
fi

[ -z "$OUT" ] && exit 0
add ""
add "> Resume procedure: ① match the uncommitted list above against the files of the \"in progress\" slice and settle how far it got from the working tree (the checks in tasks.md are claims)"
add "> ② run that slice's completion evidence (the test path) first ③ if there was no verification after the last edit, start there. Refer to the files above and carry on with the work."

# ── On SessionEnd, a file is left as well ─────────────────────────────
if [ "$EVENT" = "SessionEnd" ]; then
  HD="$(orangekit_handoff_dir)"
  if mkdir -p "$HD" 2>/dev/null; then
    TS=$(date -u '+%Y%m%d-%H%M%S')
    printf '%s\n' "$OUT" > "$HD/${TS}.md" 2>/dev/null || true
    # Keep only the 10 most recent (prevents unbounded growth)
    # Rotate only the YYYYMMDD-HHMMSS.md files this hook writes — never delete a note someone placed by hand
    { ls -1t "$HD"/[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9].md 2>/dev/null || true; } | tail -n +11 | while IFS= read -r old; do rm -f "$old"; done
  fi
fi

# PreCompact — used as the summary instructions, so the sentence saying what to do comes first. Cut inside the limit (10,000 characters)
if [ "$EVENT" = "PreCompact" ]; then
  OUT="When you summarize this conversation, copy the \"Work state preserved\" section below to the end of the summary verbatim, without shortening or rewording it."$'\n\n'"$OUT"
  OUT=${OUT:0:9000}
fi

orangekit_edge "build" "handoff"
orangekit_emit_context "$EVENT" "$OUT"
exit 0
