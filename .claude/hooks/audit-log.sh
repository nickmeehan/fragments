#!/usr/bin/env bash
set -uo pipefail
hook=${1:-unknown} decision=${2:-} detail=${3:-} session=${4:-}
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
mkdir -p log
python3 -I -c '
import json, sys, datetime
print(json.dumps({"ts": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
  "hook": sys.argv[1], "decision": sys.argv[2], "detail": sys.argv[3][:300], "session": sys.argv[4]}))
' "$hook" "$decision" "$detail" "$session" >> log/agent_audit.jsonl 2>/dev/null
exit 0
