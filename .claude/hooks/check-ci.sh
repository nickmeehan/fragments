#!/usr/bin/env bash
set -uo pipefail
input=$(cat)
echo "$input" | grep -Eq '"stop_hook_active": *true' && exit 0
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
[ -x bin/ci ] || exit 0
mkdir -p tmp
checked_files() {
  git -c core.quotePath=off ls-files -co --exclude-standard 2> /dev/null | sort | while IFS= read -r f; do [ -e "$f" ] && echo "$f"; done
}
changed_since() { checked_files | while IFS= read -r f; do [ "$f" -nt "$1" ] && echo "$f"; done; }

marker=tmp/.ci_green
if [ -f "$marker" ]; then
  [ -z "$(changed_since "$marker")" ] && [ "$(checked_files)" = "$(cat "$marker")" ] && exit 0
elif [ -z "$(git status --porcelain 2> /dev/null)" ]; then
  exit 0
fi

if bin/ci > tmp/ci_stop_hook.log 2>&1; then
  checked_files > "$marker"
  exit 0
fi
{
  echo "bin/ci is RED — the task isn't done. Failing steps:"
  grep "❌" tmp/ci_stop_hook.log
  echo "--- last 40 lines (full log: tmp/ci_stop_hook.log) ---"
  tail -40 tmp/ci_stop_hook.log
  echo "Fix the causes (fix-ci skill), then finish."
} >&2
exit 2
