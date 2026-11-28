#!/bin/zsh
# Opens the four demo consoles as separate Chrome windows, ready for agents to be dropped on.
cd "$(dirname "$0")"
for page in admin crm billing helpdesk; do
  osascript -e 'tell application "Google Chrome"' -e 'make new window' -e "set URL of active tab of front window to \"file://$PWD/$page.html\"" -e 'end tell' >/dev/null 2>&1 || open "$page.html"
done
