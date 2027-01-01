#!/bin/bash
# On a Mac: an old Ledge finds a newer one, replaces itself and opens again. For GitHub's build, as it
# installs to /Applications. Needs Ledge.app built already. GitHub is played by a small local server.
set -euo pipefail
cd "$(dirname "$0")/.."
[ ! -e /Applications/Ledge.app ] || { echo "Ledge is installed here; not touching it."; exit 1; }
WORK=$(mktemp -d); HERE=http://127.0.0.1:8123
NEW=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
mkdir "$WORK/web" "$WORK/old"
ditto -c -k --keepParent Ledge.app "$WORK/web/Ledge-update.zip"
echo "{\"tag_name\":\"v$NEW\",\"assets\":[{\"name\":\"Ledge-update.zip\",\"browser_download_url\":\"$HERE/Ledge-update.zip\"}]}" > "$WORK/web/latest"
python3 -m http.server 8123 --bind 127.0.0.1 --directory "$WORK/web" >/dev/null 2>&1 & SERVER=$!
trap 'kill $SERVER 2>/dev/null; pkill -x Ledge || true' EXIT

cp -R README.md LICENSE build.sh install.sh Resources Sources Tests "$WORK/old/"
(
  cd "$WORK/old"
  sed -i '' -e "s#@\"https://api.github.com[^\"]*\"#@\"$HERE/latest\"#" -e "s#@\"https://github.com[^\"]*download/\"#@\"$HERE/\"#" -e 's/20 \* NSEC_PER_SEC/2 * NSEC_PER_SEC/' Sources/updates.m
  sed -i '' 's/if (app_ask(title,/if (1 || app_ask(title,/' Sources/main.m
  /usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.1' -c 'Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true' Resources/Info.plist
  ./build.sh >/dev/null
)
ditto "$WORK/old/Ledge.app" /Applications/Ledge.app
open /Applications/Ledge.app; sleep 1; OLD=$(pgrep -x Ledge)
version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/Ledge.app/Contents/Info.plist 2>/dev/null; }
for _ in $(seq 40); do
  NOW=$(pgrep -x Ledge || true)
  if [ "$(version)" = "$NEW" ] && [ -n "$NOW" ] && [ "$NOW" != "$OLD" ]; then
    codesign --verify --deep --strict /Applications/Ledge.app
    [ "$(ls -A /Applications | grep -c Ledge)" = 1 ]
    echo "updated from 0.1 to $NEW and opened again"; exit 0
  fi
  sleep 1
done
echo "still $(version), running: ${NOW:-nothing}"; log show --last 2m --predicate 'process == "Ledge"' --style compact | grep -i "update" | tail -20; exit 1
