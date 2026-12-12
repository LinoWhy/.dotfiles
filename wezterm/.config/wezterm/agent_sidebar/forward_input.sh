#!/bin/sh

# Forward raw keys and SGR mouse reports to Lua through WezTerm's SetUserVar.
stty raw -echo || exit 1
printf '\033]2;Agent sidebar\007\033[?1000h\033[?1006h\033]1337;SetUserVar=agent_sidebar=MQ==\007'

# A short read fits on one base64 line on both macOS and Linux.
exit_byte=$(printf '\035')
while :; do
  # Keep trailing newlines and replace NUL, which shell variables cannot hold.
  input=$(dd bs=48 count=1 2>/dev/null | tr '\000' ' '; printf .)
  input=${input%.}
  case "$input" in
    ""|*"$exit_byte"*) break ;;
  esac
  encoded_input=$(printf '%s' "$input" | base64)
  printf '\033]1337;SetUserVar=agent_sidebar_input=%s\007' "$encoded_input"
done
