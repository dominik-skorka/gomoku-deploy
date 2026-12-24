#!/usr/bin/env bash
# Checks that compose.yaml names one commit per component: the commit it
# builds (context) is the commit it tells the image (REVISION).
#
#   scripts/check_pins.sh [FILE]
set -euo pipefail

file=${1:-$(dirname "$0")/../compose.yaml}
status=0
# Repository on GitHub and the prefix of its variables.
for component in gomoku:GOMOKU gomoku-rs:GOMOKU_RS gomoku-web:GOMOKU_WEB; do
  repository=${component%:*} prefix=${component#*:}
  built=$(sed -nE "s|^ +context: \\\$\{${prefix}_CONTEXT:-https://github\.com/dominik-skorka/$repository\.git#([0-9a-f]{40})\}\$|\1|p" "$file")
  told=$(sed -nE "s|^ +REVISION: \\\$\{${prefix}_REVISION:-\\\$\{${prefix}_CONTEXT:-([0-9a-f]{40})\}\}\$|\1|p" "$file")
  if [[ $built =~ ^[0-9a-f]{40}$ && $built = "$told" ]]; then
    echo "ok    $repository at $built"
  else
    echo "FAILED: $repository is built from '$built', but told '$told'" >&2
    status=1
  fi
done
exit "$status"
