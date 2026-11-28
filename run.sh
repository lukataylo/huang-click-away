#!/bin/zsh
# Starts the agent runner and the menu bar app together. Run it from a terminal that has
# Screen Recording and Accessibility permission: the desktop agent acts through this process.
set -eu
cd "$(dirname "$0")"
if [ ! -x sidecar/.venv/bin/python ]; then
  uv venv -q --python 3.12 sidecar/.venv
  uv pip install -q --python sidecar/.venv/bin/python "hai-agents[cli,desktop]"
fi
swift build 2>&1 | tail -1
# Stop earlier copies. The bracket keeps the pattern from matching this script's own shell.
pkill -f "[s]idecar/sidecar.py" 2>/dev/null || true
pkill -x ClickAway 2>/dev/null || true
sidecar/.venv/bin/python sidecar/sidecar.py &
RUNNER=$!
trap 'kill $RUNNER 2>/dev/null || true' EXIT INT TERM
"$(swift build --show-bin-path)/ClickAway"
