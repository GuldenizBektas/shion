#!/bin/sh
# Shion hook: forwards a Claude Code hook event to the Shion mascot app.
# Must never block or fail Claude Code, so every path exits 0 quickly.
SOCK="$HOME/.shion/shion.sock"
if [ ! -S "$SOCK" ]; then
  cat >/dev/null
  exit 0
fi
{
  printf '{"term":"%s","payload":' "${TERM_PROGRAM:-}"
  cat
  printf '}'
} | /usr/bin/nc -U -w 2 "$SOCK" >/dev/null 2>&1
exit 0
