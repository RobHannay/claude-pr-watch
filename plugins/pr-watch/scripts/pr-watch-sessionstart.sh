#!/bin/bash
# SessionStart hook: tell Claude to arm the session-scoped PR watcher.
# Creates a deterministic per-session watchlist (keyed by session_id from the
# hook's stdin JSON) so isolation never depends on the model picking a good
# path. Resumed sessions keep the same id, so their watchlist survives.
# Also seeds the watchlist with the current branch's open PR, if any.
# Resolves its own location so the instruction carries an absolute script path.
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
WATCH="$SCRIPT_DIR/watch-pr-activity.sh"

if ! command -v gh >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
  cat <<EOF
{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"The pr-watch plugin is installed but its dependencies are missing (needs the gh CLI, authenticated, and jq). Do not arm the watcher. If the user asks about PR watching, tell them to install/authenticate gh and install jq."}}
EOF
  exit 0
fi

INPUT=$(cat)
SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-')
[ -z "$SESSION_ID" ] && SESSION_ID="fallback-$$-$(date +%s)"
LIST_DIR="${TMPDIR:-/tmp}/claude-pr-watch"
mkdir -p "$LIST_DIR"
LIST="$LIST_DIR/$SESSION_ID.watchlist"
touch "$LIST"
find "$LIST_DIR" -name '*.watchlist' -mtime +14 -delete 2>/dev/null

SEED=""
BRANCH=$(git branch --show-current 2>/dev/null)
if [ -n "$BRANCH" ]; then
  BRANCH_PR=$(gh pr list --head "$BRANCH" --state open --json url --jq '.[0].url // empty' 2>/dev/null </dev/null)
  if [ -n "$BRANCH_PR" ]; then
    echo "$BRANCH_PR" >> "$LIST"
    SEED=" The current branch's open PR ($BRANCH_PR) is already on it."
  fi
fi

cat <<EOF
{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"The pr-watch plugin is installed: arm the session-scoped PR watcher. This session's watchlist file is $LIST (already created; unique to this session).$SEED Call the Monitor tool now — unconditionally safe: if a watcher is already running for this session (e.g. after /clear), the new one detects it and exits instantly — with {command: \"WATCH_LIST=$LIST bash $WATCH\", description: \"PR activity on session-registered PRs\", persistent: true}. Arm it alongside your first response without making a fuss. REGISTRATION (trigger-happy by design): whenever a specific PR comes up in this session — you open one, the user links or mentions one, you review/check/discuss one, or you notice the current branch has one — append a line ('owner/repo#123' or the PR URL) to that watchlist via Bash. The watcher re-reads the file each cycle, dedupes, and drops merged/closed PRs automatically. TRIAGE arriving events agentically. COMMENTS events are grouped per PR with a count, but snippets are truncated and more comments may be in flight — before acting on one, fetch ALL recent comments on that PR (gh api repos/{repo}/issues/{n}/comments and pulls/{n}/comments) so you respond to the complete set, not just the snippet. Human review comments deserve a drafted reply; comments addressed to claude deserve an answer; the user's OWN comments on a watched PR are actionable input, not self-noise — people drive changes by reviewing their own PRs, so treat them as requests to you and address/implement them; red CI and merges are always worth surfacing; stay quiet on deploy-preview bots, re-announced resolved findings, and green<->pending CI flips while the user is actively pushing."}}
EOF
