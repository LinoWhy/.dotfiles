#!/bin/sh
set -e

printf 'home\t%s\t%s\n' "$HOME" "$(command -v starship)"
command -v tmux >/dev/null || exit 0
clients=$(tmux -u list-clients -F 'client	#{client_tty}	#{session_id}' 2>&1) || {
  case "$clients" in
  "no server running on "* | "error connecting to "*" (No such file or directory)") exit 0 ;;
  *)
    echo "$clients" >&2
    exit 1
    ;;
  esac
}
[ -n "$clients" ] || exit 0
printf '%s\n' "$clients"

sep=$(printf '\034')
panes=$(tmux -u list-panes -a -f '#{==:#{pane_dead},0}' -F "#{pane_id}$sep#{pane_tty}$sep#{session_id}$sep#{pane_current_path}$sep#{pane_program_state}$sep#{pane_program_name}$sep#{pane_title}")
ttys=
while IFS="$sep" read -r id tty rest; do
  [ -z "$tty" ] || ttys="${ttys:+$ttys,}${tty#/dev/}"
done <<EOF
$panes
EOF
[ -n "$ttys" ] || exit 0

procs=$(LC_ALL=C ps -t "$ttys" -o pid=,tty=,lstart=,comm= 2>/dev/null) ||
  procs=$(LC_ALL=C ps -axo pid=,tty=,lstart=,comm=)
[ -n "$procs" ] || exit 0

{
  printf '%s\n' "$panes"
  printf '%s\n' "$procs"
  sessions_dir="$HOME/.claude/sessions"
  if [ -d "$sessions_dir" ] && command -v jq >/dev/null; then
    while read -r pid rest; do
      case "$pid" in '' | *[!0-9]*) continue ;; esac
      file="$sessions_dir/$pid.json"
      [ -f "$file" ] || continue
      jq -r '["claude", (.pid | tostring), ((.name // "") | gsub("[\t\r\n\u001c]"; " "))] | join("\u001c")' "$file" 2>/dev/null || true
    done <<EOF
$procs
EOF
  fi
} | awk -F "$sep" '
BEGIN { OFS = "\t" }
function consider(tty, provider, title, pid, app, id, matched) {
  if (!(tty in pane)) return
  id = pane[tty]
  matched = (program[id] != "" && program[id] == app) ? 1 : 0
  if (!(tty in best_pid) || (matched && !best_matched[tty])) {
    best_provider[tty] = provider
    best_title[tty] = title
    best_pid[tty] = pid
    best_app[tty] = app
    best_matched[tty] = matched
  }
}
$1 ~ /^%/ {
  sub(/^\/dev\//, "", $2)
  gsub(/[\t\r\n]/, " ", $4)
  gsub(/[\t\r\n]/, " ", $7)
  if (!($2 in pane)) pane_ttys[++pane_count] = $2
  pane[$2] = $1
  session[$1] = $3; cwd[$1] = $4; state[$1] = $5
  program[$1] = tolower($6); title[$1] = $7
  if (program[$1] == "claude-code") program[$1] = "claude"
  next
}
$1 == "claude" {
  pid = $2
  if (pid in proc_tty) consider(proc_tty[pid], "claude", $3, pid, "claude")
  next
}
{
  n = split($0, p, " ")
  if (n < 8) next
  pid = p[1]; tty = p[2]
  sub(/^.*\//, "", p[n])
  name = tolower(p[n])
  proc_tty[pid] = tty
  owner[pid] = pid ":" p[7] "-" p[4] "-" p[5] "-" p[6]
  if (tty in pane && (name == "codex" || name == "antigravity")) {
    consider(tty, name == "codex" ? "codex" : "agy", title[pane[tty]], pid, name)
  }
}
END {
  for (i = 1; i <= pane_count; i++) {
    tty = pane_ttys[i]
    if (tty in best_pid) {
      id = pane[tty]
      print id, session[id], best_provider[tty], best_title[tty], cwd[id], owner[best_pid[tty]], (program[id] == best_app[tty] ? state[id] : "")
    }
  }
}'
