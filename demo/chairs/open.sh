#!/bin/zsh
# Opens the chair-incident demo: the mail client and portal admin in Chrome, the order book and the letter template.
cd "$(dirname "$0")"
for page in "$PWD/mail.html" "$PWD/../admin.html"; do
  osascript -e 'tell application "Google Chrome"' -e 'make new window' -e "set URL of active tab of front window to \"file://$page\"" -e 'end tell' >/dev/null 2>&1 || open "$page"
done
cp -n "Sit Happens - Orders November.xlsx" "Orders (working copy).xlsx"
cp -n "Apology letter template SH-7.docx" "Apology to customer (working copy).docx"
open "Orders (working copy).xlsx"
open -a "Microsoft Word" "Apology to customer (working copy).docx"
