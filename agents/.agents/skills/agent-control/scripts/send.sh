#!/bin/sh
set -eu

usage() { echo 'Usage: send.sh %pane [Enter|Tab|M-m] < message.txt' >&2; exit 1; }

[ "$#" -le 2 ] || usage
pane=${1-}
key=${2-Enter}
case "$pane" in ''|%|[!%]*|%*[!0-9]*) usage ;; esac
case "$key" in
  Enter) clients='codex|agy|antigravity' ;;
  Tab) clients=codex ;;
  M-m) clients='agy|antigravity' ;;
  *) usage ;;
esac

message=$(cat)
paste='[01]'
case "$message" in
  *'
'*|*"$(printf '\r')"*) paste=1 ;;
esac

# Check the foreground client on the server immediately before pasting.
state='#{pane_id}:#{pane_current_command}:#{bracket_paste_flag}'
ready="#{m/r,^$pane:($clients):$paste\$,$state}"
buffer="agent-$$"
trap 'tmux delete-buffer -b "$buffer" 2>/dev/null || true' EXIT
trap 'exit 1' HUP INT TERM

refusal=$(printf '%s' "$message" | tmux load-buffer -b "$buffer" - \; \
  if-shell -F -t "$pane" "$ready" \
    "paste-buffer -dpr -b $buffer -t $pane ; send-keys -t $pane $key" \
    "display-message -p -t $pane 'Refused (pane:client:bracketed-paste) $state'")
if [ -n "$refusal" ]; then echo "$refusal" >&2; exit 1; fi
trap - EXIT
