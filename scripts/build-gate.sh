#!/bin/bash
# scripts/build-gate.sh — Stop · PostToolUse(Edit · Write — the moment an active work's tasks.md is edited: the same judges tell the gaps · does not block)
#
# When this session changed source and tries to finish, two things are checked (1.25.0 — only the essential criteria are kept): (1) were the build and tests actually run (after the last edit)?
# (2) does the result match the absolute standard (the stack · folders the planning and technical documents decided)? (2-r). The "plan" chain below carries the block of (2).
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
#   (a) the verify gate and the result check (plan chain · 2-r) are independent — even when verify is stale (the last edit is after the last verification) the result check is **evaluated together**
#   (b) a stop emits only one JSON object. If the verify reason is the same as the block just before it and would drop to a notice, but the plan reason can still
#      block, the plan block is emitted (so the side that is blocked is never released, instead of verify → plan → verify …)
#   (c) `closure-seen` (the state already announced) turns the same result-check reason into a notice at **the first stop of a new prompt** (not stop_hook_active).
#      Inside a chain, only `_block`'s rule (a notice when the same reason repeats in a row or after its 3rd time · a cap per kind) judges

# Read directly from fd 0 — reopening it by the `/dev/stdin` path cannot read a socket stdin on Linux (security-check.sh line 17 comment is the source of truth)
INPUT=$(cat 2>/dev/null) || INPUT=''; ORANGEKIT_BLIND=0; [ -n "$INPUT" ] || { INPUT='{}'; ORANGEKIT_BLIND=1; }
# shellcheck source=lib/common.sh
_OK_PY_LAZY=1   # never runs Python: skip win-compat's Windows python probes on every call
source "${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/scripts/lib/common.sh"
# One jq for all three fields (and the heartbeat's timestamp) — read first, it has no side effect
orangekit_fields "$INPUT" STOP_ACTIVE '.stop_hook_active' TRANSCRIPT '.transcript_path' SESSION_ID '.session_id'  \
  HOOK_EVENT '.hook_event_name' EDITED '.tool_input.file_path' \
  BG_WORK '([.background_tasks[]? | select(.type == "subagent" or .type == "workflow" or .type == "teammate" or .type == "cloud session")] | length)'
orangekit_begin "build-gate" "$INPUT"
[ "$ORANGEKIT_BLIND" = 1 ] && orangekit_heartbeat 3 "hook input unreadable — this call judged nothing (the blocking device did not work)"

cd "$ORANGEKIT_ROOT" 2>/dev/null || exit 0
# ── Completeness judges — at the end (Stop) and at the moment the list is written (PostToolUse) the same functions are called ─────────────────────
# run11: the judges existed, but the only moment they reached the model was "when it tries to finish" — twice during 32 hours of implementation (at hour 12: 873 of 1227 design screens uncompared ·
# at hour 28: 12). In between, slices were checked off as done, and the 118 plan gaps were seen by no one at stage 0 where the plan was written (no source changed, so the Stop judgment does not run).
# Gaps piled up at the end were closed in a hurry and leaked out as unfounded exclusions · unverified rows. The same judgment is shown at the moment the list appears · the moment a completion is checked off
_prd_ref_files() {   # only the PRD files that the active work's plan.md · tasks.md point to (empty output when there are none — it does not fall through to all of them)
  local pf="" ref p
  ref=$({ grep -hoE '[A-Za-z0-9_./-]*(^|/)prd/[A-Za-z0-9_./-]*' "$ORANGEKIT_ROOT"/dev/active/*/plan.md "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null || true; } | sed 's#^\./##' | sort -u)
  for p in $ref; do
    [ -d "$ORANGEKIT_ROOT/$p" ] && pf="$pf"$'\n'"$(find "$ORANGEKIT_ROOT/$p" -name '*.md' 2>/dev/null)"
    [ -f "$ORANGEKIT_ROOT/$p" ] && pf="$pf"$'\n'"$ORANGEKIT_ROOT/$p"
  done
  { grep <<<"$pf" -v '^$' | grep -vE '(^|/)input-text/' | sort -u; } || true
  return 0
}
_manifest_screens() {   # screens of the design bundles (a manifest carrying the extracted-original marker schema/source) → "id \t preview file name \t name". All of them when there are several bundles
  local _m
  while IFS= read -r _m; do
    jq -e '((.screens // []) | length > 0) and (has("schema") or has("source"))' "$_m" >/dev/null 2>&1 || continue
    { jq -r '.screens[]? | select(type == "object") | [((.id // "") | tostring), ((.preview // "") | tostring | split("/") | last // ""), ((.name // "") | tostring)] | @tsv' "$_m" 2>/dev/null || true; } | awk -F'\t' '$1 != "" || $2 != ""'
  done < <(find "$ORANGEKIT_ROOT/dev/docs/design" "$ORANGEKIT_ROOT/docs/input" -maxdepth 4 -name manifest.json -type f 2>/dev/null || true)
  return 0
}
_plan_gap() {   # $1 PRD files (one per line) · the rest tasks.md → requirement ids with neither a table row nor "Excluded: <id> — reason". An exclusion with an empty reason is not an exclusion
  local _pf="$1" _f _t; shift
  comm -23 <(while IFS= read -r _f; do [ -f "$_f" ] && awk -F'|' '/^\|/ { id = $2; b = $3; gsub(/^[ \t`*]+|[ \t`*]+$/, "", id); gsub(/^[ \t]+/, "", b); sub(/[.\/].*/, "", id)
      if (id ~ /^[A-Z][A-Za-z]*-[0-9]+$/ && id !~ /^Q-/ && tolower(b) !~ /^(none|n\/a)/) print id }' "$_f"; done <<<"$_pf" | sort -u) \
    <(for _t in "$@"; do [ -f "$_t" ] || continue
      awk -F'|' '/^\|/ { id = $2; gsub(/^[ \t`*]+|[ \t`*]+$/, "", id); sub(/[.\/].*/, "", id); if (id ~ /^[A-Z][A-Za-z]*-[0-9]+$/) print id }' "$_t"
      { grep -oE '(제외|[Ee]xcluded?):[[:space:]]*`?[A-Z][A-Za-z]*-[0-9]+`?[[:space:]]*(—|–|-|:)[[:space:]]*[^[:space:]|]' "$_t" || true; } \
        | sed -E 's/^[^:]*:[[:space:]]*`?([A-Z][A-Za-z]*-[0-9]+).*/\1/'; done | sort -u) 2>/dev/null || true
  return 0
}
_usage_left() {   # PRD features · input fields (FR · F-) with no passing usage test → _ucov (the list) · _um · _unat · _unrc · _uex. _UT_RAN=1 when it ran
  _UT_RAN=0
  _UT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/skills/ui-ux-design/scripts/usage-test.sh"
  # Only the PRDs **the active work's plan points to** — so an unrelated new work folder does not pull in every finished old PRD as "not passed" (1.25.0 review)
  _UPRD=""; _uprf=$(_prd_ref_files)
  if [ -n "$_uprf" ]; then
    _UPRD=$(mktemp -d 2>/dev/null || true)
    if [ -n "$_UPRD" ]; then _ui=0; while IFS= read -r _f; do _ui=$((_ui + 1)); cp "$_f" "$_UPRD/$_ui-$(basename "$_f")" 2>/dev/null || true; done <<<"$_uprf"; fi
  fi
  if [ -n "$_UPRD" ] && [ -f "$_UT" ]; then
    # Each active work may have a flow file — per file, collect only the flows counted as passes.
    # With 0 flows usage-test emits only "undecidable" and no list, so one empty flow that covers nothing is put first to receive the PRD's full list
    _ut_tmp=$(mktemp 2>/dev/null || printf '%s' "$(orangekit_state_dir)/uflows.tmp")
    _upf=""; _unat=0; _unrc=0; _uerr=$(mktemp 2>/dev/null || printf '%s' "$(orangekit_state_dir)/usettled.err")
    for _uf in "$ORANGEKIT_ROOT"/dev/active/*/usage-flows.json; do
      [ -f "$_uf" ] || continue
      # a pass line counts only if it ran **after** this session's last source edit — the same principle as 2-d (a pass not re-run after a fix is evidence about the product before the fix · run10 fix: 129 old passes were accepted as they were). The reference time is UT_EDIT_TS above (product source · edits with a known time only)
      # A pass line with no run record (usage-runs/) is not counted — run11: when the checker did not fit, a tool appeared that rewrote old pass lines under the new hash. The tool is free, but the evidence must be a run this script made
      _upass=$({ CLAUDE_PROJECT_DIR="$ORANGEKIT_ROOT" ORANGEKIT_STATE_DIR="$(orangekit_state_dir)" bash "$_UT" --settled --flows "$_uf" ${UT_EDIT_TS:+--since "$UT_EDIT_TS"} 2>"$_uerr" || true; } | sort -u)
      _unat=$((_unat + $(orangekit_num "$(grep -c '^unattested ' "$_uerr" 2>/dev/null || true)")))
      # Recheck — a sample of passing flows that the script picked at random, re-run after the source edit (@recheck). Per flow file that has passes
      grep -qx '@recheck' <<<"$_upass" || { [ -n "$(grep -vx '@recheck' <<<"$_upass")" ] && _unrc=$((_unrc + 1)); }
      _upf="$_upf$(jq -c --arg p "$_upass" '($p | split("\n")) as $ok | .flows[]? | select(.id as $i | $ok | index($i))' "$_uf" 2>/dev/null || true)"$'\n'
    done
    rm -f "$_uerr" 2>/dev/null || true
    { printf '{"id":"_none","name":"none","covers":[],"steps":[{"goto":"/"}]}\n'; printf '%s' "$_upf"; } | jq -s '{flows: ., excluded: []}' > "$_ut_tmp" 2>/dev/null \
      || printf '{"flows":[{"id":"_none","name":"none","covers":[],"steps":[{"goto":"/"}]}],"excluded":[]}' > "$_ut_tmp"
    _ucov=$({ bash "$_UT" --coverage-only --flows "$_ut_tmp" --prd "$_UPRD" 2>/dev/null || true; } | { grep -oE '(FR|F)-[A-Za-z0-9_.-]+' || true; } | sort -u)
    rm -f "$_ut_tmp" 2>/dev/null || true; rm -rf "$_UPRD" 2>/dev/null || true
    _um=$(grep -c . <<<"$_ucov" || true)
    # Of what is left, count separately the ones a flow file "excluded" with a reason (it wrote that the browser cannot confirm them) — they are not treated as passed; this only separates what is for a person to look at from what has not been done yet (run10: 53 were one lump)
    _uex=$(jq -r '(.excluded // [])[] | select(((.reason // "") | tostring | gsub("[[:space:]]"; "")) != "") | .id | tostring | sub("\\.[A-Za-z]+$"; "")' "$ORANGEKIT_ROOT"/dev/active/*/usage-flows.json 2>/dev/null | sort -u | grep -cxFf - <(printf '%s\n' "$_ucov") || true)
    _UT_RAN=1
  fi
  return 0
}
_progress() {   # PostToolUse(Edit · Write · MultiEdit) — the moment an active work's tasks.md is written, tell the model the gaps of that list with the judges above (does not block)
  local _t _out="" _prf _miss _n _scr _tmp _sec _sm _done _CF _ok _left _key _seen
  _t=$(orangekit_slashes "${EDITED:-}"); case "$_t" in */dev/active/*/tasks.md) ;; *) return 0 ;; esac
  [ -f "$_t" ] && command -v jq >/dev/null 2>&1 || return 0
  _prf=$(_prd_ref_files)
  # (1) Plan gap — every requirement id in the PRD tables has a row (or an exclusion with a reason)
  if [ -n "$_prf" ]; then _miss=$(_plan_gap "$_prf" "$_t"); _n=$(grep -c . <<<"$_miss" || true)
    [ "${_n:-0}" -eq 0 ] || _out="$_out"$'\n'"  - Plan gap: ${_n} requirements the PRD defines have no row in this task list (e.g. $(awk 'NR <= 8' <<<"$_miss" | paste -sd ' ' -)) — not only features: decisions that span several screens · device behavior · non-functional requirements are requirements too. For each row, decide the slice and a test from the user's point of view (what is not done is \`Excluded: <id> — reason\`)"; fi
  _scr=$(_manifest_screens); _tmp=$(mktemp 2>/dev/null) || return 0
  # (2) Screen assignment — every screen of the bundle has a row in the Screen map table (the id in the first column). With no table, all screens are outside the plan
  if [ -n "$_scr" ] && [ -n "$_prf" ]; then
    _sec=$(awk '/^##[[:space:]]+(화면 대조|[Ss]creen map)/ { on = 1; next } /^## / { on = 0 } on' "$_t")
    if [ -z "$_sec" ]; then _out="$_out"$'\n'"  - No Screen map table: $(grep -c . <<<"$_scr" || true) design screens are outside the plan — make a row per screen (route · state) in a \`## Screen map\` section and list it in the slice that builds that screen"
    else
      printf '%s\n' "$_sec" > "$_tmp"
      _sm=$(awk -F'\t' 'NR == FNR { if ($0 ~ /^\|/ && $0 !~ /^\|[ :|-]+$/) { split($0, c, "|"); f = c[2]; gsub(/^[ \t*`]+/, "", f); sub(/[ \t`*].*$/, "", f); has[f] = 1 }; next }
        !(($1 != "" && ($1 in has)) || ($1 == "" && ($2 in has))) { print ($1 != "" ? $1 : $2) ($3 != "" ? " " $3 : "") }' "$_tmp" - <<<"$_scr")
      _n=$(grep -c . <<<"$_sm" || true)
      [ "${_n:-0}" -eq 0 ] || _out="$_out"$'\n'"  - Screen assignment gap: ${_n} design screens have no row in the Screen map table (e.g. $(awk 'NR <= 5' <<<"$_sm" | paste -sd ',' - | sed 's/,/, /g')) — make a row and list it in the slice that builds that screen (if it will not be built, \`Excluded: <basis>\`)"
    fi
  fi
  # (3) Slices checked as done — a "### <id>. title" block that has check boxes and no empty one. The screens the block points to (bundle id · preview file) need comparison evidence,
  #     and the features of that slice in the FR mapping need a passing usage test (the same judges as the end check — check the box after the completion evidence is in)
  _done=$(awk 'function fl() { if (sid != "" && x > 0 && o == 0) { gsub(/\t/, " ", b); print sid "\t" b } sid = ""; b = ""; x = 0; o = 0 }
    /^### / { fl(); h = $0; sub(/^###[ \t]+/, "", h); sid = h; sub(/[.:[:space:]].*$/, "", sid); b = h; next }
    /^## / { fl(); next }
    sid != "" { b = b " " $0; l = $0; x += gsub(/\[[xX]\]/, "", l); l = $0; o += gsub(/\[ \]/, "", l) }
    END { fl() }' "$_t")
  if [ -n "$_done" ]; then
    _CF="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/skills/design-conformance/scripts/conformance.sh"
    _ok=""; [ -n "$_scr" ] && [ -f "$_CF" ] && _ok=$(CLAUDE_PROJECT_DIR="$ORANGEKIT_ROOT" ORANGEKIT_STATE_DIR="$(orangekit_state_dir)" bash "$_CF" settled --tasks "$_t" 2>/dev/null | sort -u || true)
    _left=""; [ -n "$_prf" ] && { UT_EDIT_TS=""; _usage_left; [ "$_UT_RAN" -eq 1 ] && _left="$_ucov"; }
    printf '%s\n' "$_ok" > "$_tmp"
    _sm=$(while IFS=$'\t' read -r _sid _blk; do
      [ -n "$_sid" ] || continue
      _a=$(awk -F'\t' -v b="$_blk" 'NR == FNR { ok[$0] = 1; next }
        function at(s, t,  p, r, q, c1, c2) { r = s; q = 0; while ((p = index(r, t)) > 0) { c1 = substr(r, p - 1, 1); c2 = substr(r, p + length(t), 1)
            if (c1 !~ /[0-9:]/ && c2 !~ /[0-9:]/) return 1; r = substr(r, p + length(t)) } return 0 }
        (($1 != "" && at(b, $1)) || ($2 != "" && index(b, $2))) && !(($1 != "" && ($1 in ok)) || ($2 != "" && ($2 in ok))) { printf "%s%s", (n++ ? ", " : ""), ($1 != "" ? $1 : $2) }' "$_tmp" - <<<"$_scr")
      _f=""; if [ -n "$_left" ]; then _f=$(awk -F'|' -v s="$_sid" '/^##[[:space:]]+FR/ { on = 1; next } /^## / { on = 0 }
          on && /^\|/ { id = $2; gsub(/^[ \t`*]+|[ \t`*]+$/, "", id); if ($3 ~ ("(^|[^A-Za-z0-9])" s "([^A-Za-z0-9]|$)")) print id }' "$_t" | grep -xFf <(printf '%s\n' "$_left") | paste -sd ' ' - || true); fi
      [ -z "$_a$_f" ] || printf '%s — %s%s%s\n' "$_sid" "${_a:+$(awk -F', ' '{ print NF }' <<<"$_a") screens with no comparison record ($(cut -d, -f1-5 <<<"$_a"))}" "${_a:+${_f:+ · }}" "${_f:+$(wc -w <<<"$_f" | tr -d ' ') features with no passing usage test ($(awk '{ for (i = 1; i <= 6 && i <= NF; i++) printf "%s%s", (i > 1 ? " " : ""), $i }' <<<"$_f"))}"
    done <<<"$_done")
    [ -z "$_sm" ] || _out="$_out"$'\n'"  - Slices checked as done without completion evidence: $(awk 'NR <= 6' <<<"$_sm" | paste -sd ';' - | sed 's/;/ ; /g') — check the box after the evidence is in. Go back to that slice now, run the \`/design-conformance\` comparison · the \`usage-test.sh\` usage tests, and make them pass (piling them up at the end is how run11 got 873 of 1227 left)"
  fi
  rm -f "$_tmp" 2>/dev/null || true
  _seen="$(orangekit_state_dir)/progress-seen"
  if [ -z "$_out" ]; then rm -f "$_seen" 2>/dev/null || true; orangekit_heartbeat 0 "progress judgment: no gaps"; return 0; fi
  _key=$(printf '%s' "$_out" | cksum | awk '{ print $1 }')
  [ "$(cat "$_seen" 2>/dev/null || true)" = "$_key" ] && { orangekit_heartbeat 0 "progress judgment: same gaps (notice skipped)"; return 0; }
  { mkdir -p "$(orangekit_state_dir)" && printf '%s' "$_key" > "$_seen"; } 2>/dev/null || true
  orangekit_heartbeat 0 "progress judgment: gaps notified"
  orangekit_emit_context PostToolUse "$(printf 'This task list (%s) was checked against the PRD · design — the same judgment as the end check, and filling it in now keeps it from piling up at the end.%s' "${_t#"$ORANGEKIT_ROOT"/}" "$_out")"
  return 0
}
# At the moment the list is written it ends here — below is the judgment at the end (Stop)
if [ "$HOOK_EVENT" = PostToolUse ]; then _progress; exit 0; fi
orangekit_edge "build" "build-gate"   # automatic at Stop — records the traversal fact regardless of the verdict

# If the subagents · workflows we handed work to are still running, this stop is not an "end" but a "wait" — judge nothing.
# The orchestrator (routing P4) launches slices and stops many times while it waits for notifications (measured 2026-12: 23 times in one session). Sending it
# back each time with "verification did not run" would have the main session touching the same files as the subagents. Judge at the stop after all the delegated work has returned.
# (`background_tasks` = only work in progress · official docs hooks §Stop input. Shell tasks such as a dev server left running are not counted.)
# It does not block, but it does look at the result check (2-r) — only when what is left has changed does it tell the model, once (see _WAITING below). run10: across 48 stops while waiting, the number of screens left was never visible, so the check slipped to one batch at the very end
_WAITING=0; [ "$(orangekit_num "${BG_WORK:-0}")" -gt 0 ] && _WAITING=1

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
  | grep -vE '\.(config|test|spec)\.' | grep -vE '^dev/|^\s*$' || true)   # root dev/ (docs · plan helper scripts under dev/active) is not product source — a product dev folder (apps/x/dev/) still counts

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
    substr($0, 1, 2) == "Z\t" { ts = substr($0, 3); next }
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
      if (t ~ /^~\// && ENVIRON["HOME"] != "") t = ENVIRON["HOME"] substr(t, 2)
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
    # The edit time (2-d) is kept only when the **write target is exactly that file inside the project** — a source read · another repo · a container path · a command that merely names the file is not an edit
    function stamp(i) { if (ts == "") lt[i] = "?"; else if (lt[i] != "?" && ts > lt[i]) lt[i] = ts }
    function count_target(t,   r, i, k) {
      r = resolve(cwd, t)
      if (r == "?") { unresolved = 1; return }
      for (i = 1; i <= n; i++) if (touches(r, w[i])) { hit[i] = 1
        if (r == "@" w[i]) stamp(i); else for (k = 1; k <= nr; k++) if (ROOTS[k] != "" && r == ROOTS[k] "/" w[i]) stamp(i) }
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
      while (k <= nw && (W[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || W[k] ~ /^(sudo|env|time|nice|nohup|command|builtin|exec|do|then|else)$/)) k++
      c = (k <= nw) ? W[k] : ""; sub(/.*\//, "", c)
      if (c == "cd" || c == "pushd") {
        if (k < nw && W[k + 1] != "-") { j = resolve(cwd, W[k + 1]); cwd = (j == "?" || substr(j, 1, 1) == "@") ? "" : j } else cwd = ""
      } else if (c ~ /^(rm|rmdir|touch|truncate|unlink|tee|shred)$/) {
        for (j = k + 1; j <= nw; j++) if (W[j] !~ /^-/) count_target(W[j])
      } else if (c ~ /^(cp|mv|install|ln|rsync)$/) {                      # the destination; if it is a directory, <destination>/<source name>; mv also the source
        last = ""; for (j = k + 1; j <= nw; j++) if (W[j] !~ /^-/) last = W[j]
        for (j = k + 1; j <= nw; j++) if (W[j] !~ /^-/) {
          if (W[j] == last) { count_target(last); continue }
          if (c == "mv") count_target(W[j])
          d = W[j]; sub(/.*\//, "", d); count_target(last "/" d)
        }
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
               if (p == w[i] || substr(p, length(p) - length(w[i])) == "/" w[i]) { hit[i] = 1; stamp(i) }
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
    END { for (i = 1; i <= n; i++) if (hit[i]) print w[i] "\t" lt[i] }' "$ORANGEKIT_TI"   # path<TAB>last edit time (empty if none · ? for an entry with no time)
}
TOUCHED=$(_session_touched)
WORK_CHANGED=$(cut -f1 <<<"$TOUCHED")
[ -z "$WORK_CHANGED" ] && { _gate_note "not judged: no source or PRD touched by this session"; exit 0; }
_gate_note "judgement reached: this session changed source or PRD files"
PRD_CHANGED=$(grep <<<"$WORK_CHANGED" -E '(^|/)docs/prd/.*\.md$' | grep -vE '(^|/)input-text/' || true)
SRC_CHANGED=$(grep <<<"$WORK_CHANGED" -vE '(^|/)docs/prd/.*\.md$' || true)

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
      # Grouping parentheses `(a && b)` do not stick to the pieces — left as `(cd x` · `b)` they break the cd rule and a line run as `b --flag)` goes unrecognized (run10 R10-S1-3)
      for (i = 1; i <= m; i++) { q = squash(raw[i]); gsub(/^[({ ]+|[ )}]+$/, "", q); if (q != "") part[++k] = q }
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
# The time is the index's Z line (ISO UTC for main and subagents alike). The edit time comes out of the write analysis in 1-b, per file (the second column of TOUCHED) — the path of an Edit·Write,
# or a Bash write segment whose **target** is that file inside the project. Judging separately by "a write word + the file name somewhere in the command" counted a copy that only read it as the source ·
# another repo · a container path (`docker cp` + a grep inside the container) as an edit (2026-12-16). A write whose target cannot be determined leaves no time — undecidable.
# An edit and a verification inside the same assistant entry (the same time) count as the verification being later. If an entry without a time is mixed in (an old cache) no order judgment is made — undecidable.
# the last edit time is also used by the usage-test evidence ("feature verification" below) — compute it whether or not a build ran.
EDIT_TS=$(awk -F'\t' '$1 ~ /(^|\/)docs\/prd\/.*\.md$/ { next } $2 == "?" { m = 1 } $2 > l { l = $2 } END { print m ? "?" : l }' <<<"$TOUCHED")
# The edits that wipe usage-test passes are product source only — TOUCHED already comes from the source list (test · config names · docs · root dev/ left out); what remains is
# plainly named files in test directories (e2e/ · tests/ · __tests__/). An edit with an unknown time is skipped and the last known one is used — turning the filter off when unknown accepted every old pass from before the fix (3.57.9 review)
UT_EDIT_TS=$(awk -F'\t' '$1 ~ /(^|\/)(__tests__|tests?|e2e)\// || $2 == "?" { next } $2 > l { l = $2 } END { print l }' <<<"$TOUCHED")
if [ "$BUILD_RAN" -eq 1 ]; then
  if [ -n "$EDIT_TS" ] && [ "$EDIT_TS" != "?" ] && [ -n "$VERIFY_TS" ] && [[ "$EDIT_TS" > "$VERIFY_TS" ]]; then
    BUILD_RAN=0; STALE_VERIFY="$VERIFY_TS"
  fi
fi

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
_each() { local _f; while IFS= read -r _f; do [ -f "$_f" ] || continue; "$@" "$_f" || true; done; return 0; }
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
  local pfiles pins pkgs t pin f s pk sk
  pfiles=$(_prd_files); [ -n "$pfiles" ] || return 0
  pins=$(printf '%s\n' "$pfiles" | _each awk '
    /^#+[[:space:]]/ { match($0, /^#+/); lv = RLENGTH
      if ($0 ~ /^#+[[:space:]]+(스택 고정|Stack pins)/) { ins = 1; ls = lv } else if (ins && lv <= ls) ins = 0
      next }
    ins && /^\|/ { n = split($0, c, "|"); t = c[2]; p = c[3]; gsub(/[`*]/, "", t); gsub(/^[[:space:]]+|[[:space:]]+$/, "", t); gsub(/[`*[:space:]]/, "", p)
      if (t == "" || t ~ /^-+$/ || t ~ /^(대상|Target)$/ || p == "") next
      print t "\t" p }' 2>/dev/null | sort -u)
  [ -n "$pins" ] || return 0
  pkgs=$({ find "$ORANGEKIT_ROOT" \( -name node_modules -o -name dist -o -name build -o -name .git -o -name .next -o -name out -o -name coverage -o -name .venv -o -name Pods -o -name .gradle -o -name .expo -o -path "$ORANGEKIT_ROOT/.claude" \) -prune -o -name package.json -type f -print 2>/dev/null || true; } | awk 'NR <= 100')
  # one jq per package.json — "file \t name \t spec" (launching jq once per pin × file makes Stop hit its timeout in a large repo)
  local deps; deps=$(while IFS= read -r f; do [ -n "$f" ] || continue
      jq -r --arg f "${f#"$ORANGEKIT_ROOT"/}" '[.dependencies, .devDependencies, .peerDependencies, .optionalDependencies] | map(select(type == "object") | to_entries[] | select(.value | type == "string") | "\($f)\t\(.key)\t\(.value)") | .[]' "$f" 2>/dev/null || true
    done <<<"$pkgs")
  # "major", or "0.minor" for 0.x — an empty string when the digits cannot be read
  _vkey() { local v="$1"; v=$(printf '%s' "$v" | sed -E 's/^[~^<>=v[:space:]]+//'); case "$v" in [0-9]*) ;; *) return 0 ;; esac
    local a="${v%%.*}" r="${v#*.}" b=""; [ "$r" != "$v" ] && b="${r%%.*}"; a="${a//[^0-9]/}"; b="${b//[^0-9]/}"
    if [ "$a" = "0" ] && [ -n "$b" ]; then printf '0.%s' "$b"; else printf '%s' "$a"; fi; }
  while IFS=$'\t' read -r t pin; do
    [ -n "$t" ] || continue
    pk=$(_vkey "$pin"); [ -n "$pk" ] || continue
    local found=0 undec=0 tl; tl=$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')
    while IFS=$'\t' read -r f s; do
      [ -n "$f" ] || continue
      found=1
      case "$s" in workspace:*|file:*|link:*|git*|http*|github:*|npm:*|*/*|*"||"*|*" - "*|latest|'*'|'') undec=1; continue ;; esac
      sk=$(_vkey "$s"); [ -n "$sk" ] || { undec=1; continue; }
      [ "$sk" = "$pk" ] || printf 'VIOL\tStack pin violation: %s pinned %s <-> %s %s\n' "$t" "$pin" "$f" "$s"
    done < <(awk -F'\t' -v t="$tl" '$2 == t { print $1 "\t" $3 }' <<<"$deps")
    if [ "$found" -eq 0 ]; then
      # MISS only when the table's target is **exactly a package name** — a display name like "Next.js" or "NestJS" cannot be mapped to the real name (next · @nestjs/core), so it is undecidable
      if [ -n "$pkgs" ] && [[ "$t" =~ ^(@[a-z0-9._-]+/)?[a-z0-9._-]+$ ]] && [[ "$t" != *.js ]] && ! _sp_not_npm "$tl"; then printf 'MISS\t%s\t%s\n' "$t" "$pin"; else printf 'UNDEC\t%s\n' "$t"; fi
    elif [ "$undec" -eq 1 ]; then printf 'UNDEC\t%s\n' "$t"; fi
  done <<<"$pins"
  return 0
}
# ── 2-r. Does the result match the absolute standard? (1.25.0) ─────────────────────────────────
# Absolute standard = what the given planning documents · technical documents · design decided. It is checked against the result (run records · files) — the PRD "Stack pins" table (the stack · versions of the input),
# the app · web · server folders the config declares (`techStack.<axis>.sourceDir`), a conformance-pass record per design screen, a usage-test pass record per PRD feature. If they differ, it sends the model back once to keep it from finishing (a notice if it stops again in the same state).
# What is not built yet because the work is in progress is announced with the same wording — the "next thing to do" comes from the standard. The add-on checks that watched the process (plan table · screen comparison ·
# mapping tables · usage test · delegation) are gone: rules piled on rules and buried the standard itself (run10).
# What differs from the standard (_RV_STD: folders · stack pins) and what is still left (_RV_LEFT: screen conformance · feature verification) are collected separately — the former is the root, so it goes on top
_RV_STD=""; _RV_LEFT=""
if [ -f "$CFG" ] && command -v jq >/dev/null 2>&1; then
  while IFS= read -r _d; do _d=${_d%/}; _d=${_d#./}; [ -n "$_d" ] || continue
    case "$_d" in *[\*\?\[]*) continue ;; /*) [ -d "$_d" ] && continue ;; *) [ -d "$ORANGEKIT_ROOT/$_d" ] && continue ;; esac
    _RV_STD="${_RV_STD:+$_RV_STD$'\n'}  - \`$_d\` — the folder the config (techStack in \`${CFG#"$ORANGEKIT_ROOT"/}\`) declares does not exist"
  done < <(jq -r '.techStack | objects | to_entries[] | .value | objects | .sourceDir // empty | strings' "$CFG" 2>/dev/null || true)
fi
_SP=$(_stack_pin_check 2>/dev/null || true)
_sv=$(awk -F'\t' '$1 == "VIOL" { print "  - " $2 }' <<<"$_SP")
_sm=$(awk -F'\t' '$1 == "MISS" { print $2 " " $3 }' <<<"$_SP"); _smn=$(grep -c . <<<"$_sm" || true)
[ -z "$_sv" ] || _RV_STD="${_RV_STD:+$_RV_STD$'\n'}$_sv"
if [ "${_smn:-0}" -gt 5 ]; then
  _RV_STD="${_RV_STD:+$_RV_STD$'\n'}  - ${_smn} packages pinned in the PRD Stack pins table are declared in no package.json (e.g. $(awk 'NR <= 5' <<<"$_sm" | paste -sd ',' - | sed 's/,/, /g'))"
elif [ "${_smn:-0}" -gt 0 ]; then
  _RV_STD="${_RV_STD:+$_RV_STD$'\n'}$(awk '{ print "  - " $1 " pinned " $2 " — declared in no package.json" }' <<<"$_sm")"
fi
# Screen conformance and feature verification are looked at only when there is **active work** (a work folder under dev/active) — the pass evidence lives in the local state directory,
# so after the work is archived or in a freshly cloned repo even a finished product would look like "0 passed" (1.25.0 review).
_ACTIVE=0; for _d in "$ORANGEKIT_ROOT"/dev/active/*/; do [ -d "$_d" ] && { _ACTIVE=1; break; }; done
if [ "$_ACTIVE" -eq 1 ] && command -v jq >/dev/null 2>&1; then
  # Screen conformance — for every screen of a design bundle (an extracted original · a manifest carrying the schema/source marker), does conformance.log hold "conformance passed" evidence? All of them when there are several bundles.
  # The evidence is a line left after `conformance.sh compare` actually launched the screen and compared · operated it beside the preview (not text in a table): the screen id's latest line has 0 in field 6, or shot:… in field 3 and shot in field 6.
  # Only when there is work that builds screens (an active tasks.md with a "Screen map" section) — so an unrelated new work folder does not pull in a whole old bundle
  _scr_all=""; _scr_work=0
  grep -qE '^##[[:space:]]+(화면 대조|[Ss]creen map)' "$ORANGEKIT_ROOT"/dev/active/*/tasks.md 2>/dev/null && _scr_work=1
  [ "$_scr_work" -eq 1 ] && _scr_all=$(_manifest_screens)
  if [ -n "$_scr_all" ]; then
    # A screen = "id \t preview file name \t name". The ids · preview file names of closed screens (comparison pass evidence · excluded rows · unverified rows with an evidence path)
    # come from the screen-conformance judge (`conformance.sh settled`) — when the gate counted on its own, a screen rightly left unverified stayed "remaining" forever (3.57.9 review)
    _CF="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/skills/design-conformance/scripts/conformance.sh"
    _scr_ok=$(for _t in "$ORANGEKIT_ROOT"/dev/active/*/tasks.md; do [ -f "$_t" ] && [ -f "$_CF" ] || continue
      CLAUDE_PROJECT_DIR="$ORANGEKIT_ROOT" ORANGEKIT_STATE_DIR="$(orangekit_state_dir)" bash "$_CF" settled --tasks "$_t" 2>/dev/null || true; done | sort -u)
    _scr_miss=$(awk -F'\t' 'NR == FNR { ok[$0] = 1; next } !(($1 != "" && ($1 in ok)) || ($2 != "" && ($2 in ok))) { print ($1 != "" ? $1 : $2) ($3 != "" ? " " $3 : "") }' <(printf '%s\n' "$_scr_ok") <(printf '%s\n' "$_scr_all") || true)
    _scr_n=$(grep -c . <<<"$_scr_all" || true); _scr_m=$(grep -c . <<<"$_scr_miss" || true)
    [ "${_scr_m:-0}" -eq 0 ] || _RV_LEFT="${_RV_LEFT:+$_RV_LEFT$'\n'}  - Screen conformance: ${_scr_m} of ${_scr_n} design screens have no conformance-pass record yet (e.g. $(awk 'NR <= 5' <<<"$_scr_miss" | paste -sd ',' - | sed 's/,/, /g')) — compare each screen's browser result beside the design with \`/design-conformance\`"
  fi
  # Feature verification — for every PRD feature (FR) · input field (F-), did a usage-test flow that passes through it actually pass? usage-test.sh extracts the list from the PRD (the same judge).
  # A flow file's excluded entries do not count as covered — in run10 160 flows shrank to 2 and 265 features dropped out as "excluded". A pass is `usage-test.sh --settled` (the latest line · the hash of that flow · a matching run record — the same judge).
  _usage_left
  if [ "$_UT_RAN" -eq 1 ]; then
    [ "${_um:-0}" -eq 0 ] || _RV_LEFT="${_RV_LEFT:+$_RV_LEFT$'\n'}  - Feature verification: ${_um} PRD features · input fields have no passing usage test yet (of those, $(orangekit_num "${_uex:-0}") excluded with a reason · the rest have no test · only passes that ran after the last source edit count. e.g. $(awk 'NR <= 6' <<<"$_ucov" | tr '\n' ' ')) — build flows that really use them in the browser with \`usage-test.sh\` (\`/ui-ux-design\`) and make them pass. List in a flow's covers only features its steps actually pass through (excluded is not a pass · if the tool is missing and the result is \"unverified\", install it and run, or report it as left)$([ "$_unat" -eq 0 ] || printf ' · %s pass lines with no run record were not counted (only runs usage-test.sh made itself count — if the checker does not fit, do not fix the evidence lines: wrap the run with --ids · --vars · --setup, and if that still fails leave `harness defect:` in the completion report)' "$_unat")"
    [ "${_um:-0}" -gt 0 ] || [ "$_unrc" -eq 0 ] || _RV_LEFT="${_RV_LEFT:+$_RV_LEFT$'\n'}  - Recheck: every feature passed, but no random sample of the passing flows was re-run after the last source edit — \`usage-test.sh --recheck --flows <flow file> --base <URL>\` (the same options as when running the flows). The script picks the sample, and a flow that fails on the re-run drops out of the passes"
  fi
  # Plan gap — an id a PRD table defines in its first column must have a row in the active work's tasks.md mapping **whatever its prefix** (FR · R- · X- · NFR- · D- · INV- …), or be `Excluded: <id> — reason`.
  # Counting only what is confirmed by screens · flows (FR · F-) leaves decisions that span several screens out of both the plan and the tests — run11: 21 X- (including the display language, X-12) · 60 D- · 20 NFR- had
  # no row in the mapping, and the web screens only stored the received language value and kept the language drawn in the design. Questions (Q-) and rows whose content is none are not requirements
  if [ -n "$_uprf" ]; then
    _pmiss=$(_plan_gap "$_uprf" "$ORANGEKIT_ROOT"/dev/active/*/tasks.md)
    _pmn=$(grep -c . <<<"$_pmiss" || true)
    [ "${_pmn:-0}" -eq 0 ] || _RV_LEFT="${_RV_LEFT:+$_RV_LEFT$'\n'}  - Plan gap: ${_pmn} requirements the PRD defines have no row in the task list (the FR mapping in tasks.md) (e.g. $(awk 'NR <= 8' <<<"$_pmiss" | paste -sd ' ' -)) — not only features: decisions that span several screens (language · notation · lock · retention) · device behavior · non-functional requirements are requirements too. For each row, decide the slice and the test that proves it from the user's point of view, and implement it (what is not done is \`Excluded: <id> — reason\`)"
  fi
fi
# Stand-ins — code that imitates a part that does not exist yet (`ORANGEKIT-SHORTCUT: stand-in …`) means the work is not done (code-change "implementation ladder").
# Unlike a ceiling marker it is debt, so there must be none at the end — run11: a tutorial stage imitating Home stayed to the end with only a promise in a comment.
# A comment prefix is required (the same reason as shortcut-ledger — prose · rule cards that talk about the convention are not counted). Only while work is in progress.
if [ "$_ACTIVE" -eq 1 ]; then
  _sre='(#|//|--|/\*|<!--|^[[:space:]]*\*)[[:space:]]?ORANGEKIT-SHORTCUT:[[:space:]]*[Ss]tand-in'
  if git -C "$ORANGEKIT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    _stand=$(git -C "$ORANGEKIT_ROOT" grep -InE --untracked "$_sre" -- . ':!*.md' ':!.claude/' 2>/dev/null || true)
  else
    _stand=$(grep -rInE "$_sre" "$ORANGEKIT_ROOT" --exclude='*.md' --exclude-dir={node_modules,.git,.claude,dist,build,.next,vendor,target,coverage} 2>/dev/null | sed "s#^$ORANGEKIT_ROOT/##" || true)
  fi
  _stn=$(grep -c . <<<"$_stand" || true)
  [ "${_stn:-0}" -eq 0 ] || _RV_LEFT="${_RV_LEFT:+$_RV_LEFT$'\n'}  - Stand-ins: ${_stn} stand-ins imitating a part that does not exist yet remain (e.g. $(awk -F: 'NR <= 3 { printf "%s%s:%s", (NR > 1 ? ", " : ""), $1, $2 }' <<<"$_stand")) — build the imitated part for real (the slice named in the marker) and remove the stand-in and its marker. The stand-in for an asset to receive is not a marker but the file at the place where the asset will arrive"
fi
_RV="$_RV_STD${_RV_STD:+${_RV_LEFT:+$'\n'}}$_RV_LEFT"
if [ -n "$_RV_STD" ]; then
  FR_BLOCK=$(printf 'The result differs from the **absolute standard** (what the given planning and technical documents decided).\n\n%s\n\nImplement the stack and structure as decided. If there is a reason to change it, that decision belongs to the user — leave it as a `[question]`, and if there is no answer, keep what was decided (environment, time and convenience are not reasons).' "$_RV")
elif [ -n "$_RV_LEFT" ]; then
  FR_BLOCK=$(printf 'Something is **still left** against the planning documents · design standard.\n\n%s\n\nFinish implementing and verifying what is left. If you must stop now, report what is left and why.' "$_RV_LEFT")
fi
[ -z "$FR_BLOCK" ] || PLAN_KEY=$(printf 'result|%s' "$_RV" | cksum | awk '{ print $1 }')
if [ "$_WAITING" -eq 1 ]; then   # delegated work is still running — do not block. Tell the model only when what is left differs from the last notice (Stop additionalContext goes to the model · measured 2026-12-15)
  if [ -n "$FR_BLOCK" ] && [ "$(cat "$(orangekit_state_dir)/waiting-seen" 2>/dev/null || true)" != "$PLAN_KEY" ]; then
    { mkdir -p "$(orangekit_state_dir)" && printf '%s' "$PLAN_KEY" > "$(orangekit_state_dir)/waiting-seen"; } 2>/dev/null || true
    orangekit_emit_context Stop "$(printf '%s\n\n(Delegated work is still running, so this does not block — fold it into the next delegation or the slice closing. If there is nothing to do, just keep waiting)' "$FR_BLOCK")"
  fi
  exit 0
fi

# A state already announced is not blocked again at the first stop of a new prompt (a notice) — so it does not block every question · chat turn of a session that edited source once. If the state changes (PLAN_KEY) it blocks again
if [ "$BUILD_RAN" -eq 1 ] && [ -n "$FR_BLOCK" ] && [ "$STOP_ACTIVE" != "true" ] && [ -n "$PLAN_KEY" ] \
   && [ "$(cat "$(orangekit_state_dir)/closure-seen" 2>/dev/null || true)" = "$PLAN_KEY" ]; then
  orangekit_emit_notice "Stop" "$(printf '%s\n\n(the same state was already announced — this turn is not blocked)' "$FR_BLOCK")"
  exit 0
fi
if [ "$BUILD_RAN" -eq 1 ] && [ -n "$FR_BLOCK" ]; then
  _emit_plan
  exit 0
fi

[ "$BUILD_RAN" -eq 1 ] && exit 0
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
# If the result check (2-r) found something that differs from the standard, add one line to the verify block too — when the first block was verify, the root cause showed only at the second stop (1.25.0 review: run10)
[ -z "${_RV_STD:-}" ] || _vmsg=$(printf '%s

Also, the result differs from the absolute standard (the planning and technical documents) — %s' "$_vmsg" "$(awk 'NR == 1 { sub(/^  - /, ""); print }' <<<"$_RV_STD")")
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
