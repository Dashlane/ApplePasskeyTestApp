#!/bin/bash
# Run on the Mac when testing the Mac Catalyst build. Copies the app's log from its App Group container into
# logs/mac-log.txt every few seconds (like pull-logs.sh does for an iPhone/iPad). Stop with Ctrl-C.
#
#   ./scripts/pull-mac-logs.sh

set -u
cd "$(dirname "$0")/.."

# App Group: $APP_GROUP if set, otherwise group.<BUNDLE_ID_PREFIX> from Config/Local.xcconfig (or Base.xcconfig).
read_prefix() { sed -n 's/^[[:space:]]*BUNDLE_ID_PREFIX[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$1" 2>/dev/null | tail -1; }
PREFIX="$(read_prefix Config/Local.xcconfig)"
[ -n "$PREFIX" ] || PREFIX="$(read_prefix Config/Base.xcconfig)"
APP_GROUP="${APP_GROUP:-group.$PREFIX}"

SOURCE="$HOME/Library/Group Containers/$APP_GROUP/Library/log.txt"
OUT_DIR="logs"
OUT="$OUT_DIR/mac-log.txt"
mkdir -p "$OUT_DIR"

echo "Copying \"$SOURCE\" to $OUT every 3s (Ctrl-C to stop)"
warned=0
while true; do
    if [ -f "$SOURCE" ]; then
        cp -f "$SOURCE" "$OUT.tmp" && mv -f "$OUT.tmp" "$OUT"
        warned=0
    elif [ "$warned" -eq 0 ]; then
        echo "$(date '+%H:%M:%S') No log yet. Open the Mac app once, or check the App Group name ($APP_GROUP)." | tee "$OUT_DIR/mac-pull-status.txt"
        warned=1
    fi
    sleep 3
done
