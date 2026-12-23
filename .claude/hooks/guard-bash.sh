#!/usr/bin/env bash
set -uo pipefail
input=$(cat)
hooks_dir="$(cd "$(dirname "$0")" && pwd)"
cmd=$(echo "$input" | python3 -I "$hooks_dir/json-field.py" tool_input.command)
[ -n "$cmd" ] || exit 0

deny() {
  session=$(echo "$input" | python3 -I "$hooks_dir/json-field.py" session_id)
  "$hooks_dir/audit-log.sh" guard-bash deny "$cmd" "$session"
  echo "BLOCKED (hard guardrail): $1" >&2
  exit 2
}

dir_or_config_flags='( +-[Cc] +[^ |&;]+)*'
push='\bgit'"$dir_or_config_flags"' +push\b'
echo "$cmd" | grep -qE "$push"'[^|&;]*(--force|-f\b)' &&
  deny "force-push. Fix history locally or stop and ask the user."
echo "$cmd" | grep -qE "$push"'[^|&;]*\bmain\b' &&
  deny "direct push to main. Open a PR."
unquoted=$(echo "$cmd" | sed -E "s/'[^']*'/QUOTED/g; s/\"[^\"]*\"/QUOTED/g; s/[0-9]*[<>]+&? *[^ ;|&)]+//g")
echo "$unquoted" | grep -qE "$push"'[^|&;]*--no-veri' &&
  deny "push without its check (--no-verify). Fix what bin/ci found, commit, and push again."
echo "$unquoted" | grep -oE 'core\.hooksPath(=| +)[^] ;|&()#]+|\bunset(-all)? +([^;|&]* )?core\.hooksPath' |
  grep -qvE '^core\.hooksPath[ =]+\.githooks/?$' &&
  deny "pointing core.hooksPath elsewhere turns off the check before a push. bin/setup sets it to .githooks."
echo "$cmd" | grep -qE 'rm -r[f ]*[^|&;]*(~|\$HOME|/Users/[^/ ]+)/Fragments\b' &&
  deny "deleting the user's real fragments folder. Tests use FRAGMENTS_DIR in a temp dir."
echo "$cmd" | grep -qE '\btccutil\b' &&
  deny "resetting privacy permissions (tccutil). The user grants Accessibility by hand."
exit 0
