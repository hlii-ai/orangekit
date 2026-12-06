#!/bin/bash
# scripts/track-skill.sh — PostToolUse (Skill|Agent|Task)
#
# Records skill calls and subagent calls. A subagent is one line `time|agent:<subagent_type>` (general-purpose when there is no type) —
# the evidence by which the stop gate tells "there is a review record but no trace of the reviewer being called" (the record must be the result of the call).
# An `agent:` line is not a skill: doctor's skill-usage report does not count it and shows it separately.
#
# Records skill invocations. Without this, "culling unused skills" is forever possible only by
# guesswork — the reason the v2 audit had to treat "the output directory is empty" as evidence of use.
#
# Anti-goal 8: do not cull without measuring.
#
# How it differs from v2's three PostToolUse trackers:
#   - reacts only to a Skill call, not to every tool call
#   - no full /tmp scan (what those hooks did on every single call)
#   - the consumer really exists (doctor --usage)

INPUT=$(cat 2>/dev/null || printf '{}')
# shellcheck source=lib/common.sh
source "${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/scripts/lib/common.sh"

ORANGEKIT_HOOK_NAME="track-skill"
# Through orangekit_slashes like every path from Claude Code — on Windows CLAUDE_PROJECT_DIR is C:\…, and a root left in that
# form never prefixes a normalized C:/… file path (the knowledge gate then found no owner: fail-open)
ORANGEKIT_ROOT=$(orangekit_slashes "${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || printf '')}")
[ -z "$ORANGEKIT_ROOT" ] && exit 0

# The heartbeat is **the first action** (the same placement as security-check.sh). Placed after the early exit below,
# "this hook ran" would depend on whether .skill exists, and the liveness metric would report a hook that really ran
# as "never executed". That the hook ran and that there was a skill to record are different things.
orangekit_heartbeat 0

SKILL=$(orangekit_field "$INPUT" '.tool_input.skill')
if [ -z "$SKILL" ]; then
  # If it is not a Skill, record only a subagent call (tool name Agent · the old name Task)
  case "$(orangekit_field "$INPUT" '.tool_name')" in
    Agent|Task)
      AGENT=$(orangekit_field "$INPUT" '.tool_input.subagent_type' | tr -cd 'A-Za-z0-9:._-')
      SKILL="agent:${AGENT:-general-purpose}" ;;
    *) exit 0 ;;
  esac
fi

DIR="$(orangekit_state_dir)"
mkdir -p "$DIR" 2>/dev/null || exit 0
printf '%s|%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$SKILL" >> "$DIR/skilluse.log" 2>/dev/null || true
orangekit_edge "build" "track-skill"   # an edge the graph declares as instrumented:true — with no emission the 'not executed' warning stays forever

# Rotation (prevents unbounded growth)
N=$(orangekit_count_lines "$DIR/skilluse.log")
if [ "$N" -gt 5000 ]; then
  tail -2500 "$DIR/skilluse.log" > "$DIR/skilluse.log.tmp" 2>/dev/null \
    && mv "$DIR/skilluse.log.tmp" "$DIR/skilluse.log" 2>/dev/null || true
fi

exit 0
