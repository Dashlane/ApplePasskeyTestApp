#!/bin/bash
# Run on the Mac. Copies Passkey Test's Library/log.txt from the connected iPad/iPhone's App Group container into
# logs/device-log.txt every few seconds, so it can be read without copying it by hand.
#
#   ./scripts/pull-logs.sh                 # first paired iOS device
#   ./scripts/pull-logs.sh <device-name|udid>
#
# Requires Xcode 15+ (xcrun devicectl) and a Debug build installed from Xcode. Stop with Ctrl-C.

set -u
cd "$(dirname "$0")/.."

# App Group: $APP_GROUP if set, otherwise group.<BUNDLE_ID_PREFIX> from Config/Local.xcconfig (or Base.xcconfig).
read_prefix() { sed -n 's/^[[:space:]]*BUNDLE_ID_PREFIX[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$1" 2>/dev/null | tail -1; }
PREFIX="$(read_prefix Config/Local.xcconfig)"
[ -n "$PREFIX" ] || PREFIX="$(read_prefix Config/Base.xcconfig)"
APP_GROUP="${APP_GROUP:-group.$PREFIX}"
INTERVAL=3
OUT_DIR="logs"
OUT="$OUT_DIR/device-log.txt"
STATUS="$OUT_DIR/pull-status.txt"
mkdir -p "$OUT_DIR"

status() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$STATUS"
}

DEVICE="${1:-}"
if [ -z "$DEVICE" ]; then
    JSON="$(mktemp)"
    if ! xcrun devicectl list devices --json-output "$JSON" >/dev/null 2>"$OUT_DIR/devicectl-list-error.txt"; then
        status "ERROR: 'xcrun devicectl list devices' failed, see $OUT_DIR/devicectl-list-error.txt"
        exit 1
    fi
    DEVICE="$(/usr/bin/python3 - "$JSON" <<'EOF'
import json, sys
devices = json.load(open(sys.argv[1])).get("result", {}).get("devices", [])
def ios(d): return d.get("hardwareProperties", {}).get("platform") == "iOS"
def connected(d): return d.get("connectionProperties", {}).get("tunnelState") == "connected"
def paired(d): return d.get("connectionProperties", {}).get("pairingState") == "paired"
for test in (lambda d: ios(d) and connected(d), lambda d: ios(d) and paired(d)):
    match = [d for d in devices if test(d)]
    if match:
        print(match[0]["identifier"])
        break
EOF
)"
    rm -f "$JSON"
    if [ -z "$DEVICE" ]; then
        status "ERROR: no paired iOS device found. Connect the iPad, unlock it, or pass its name: $0 \"My iPad\""
        exit 1
    fi
fi

status "Pulling $APP_GROUP/Library/log.txt from device $DEVICE every ${INTERVAL}s into $OUT (Ctrl-C to stop)"

LAST_ERROR=""
while true; do
    TMP="$OUT_DIR/.device-log.tmp"
    if ERR="$(xcrun devicectl device copy from \
            --device "$DEVICE" \
            --domain-type appGroupDataContainer \
            --domain-identifier "$APP_GROUP" \
            --source Library/log.txt \
            --destination "$TMP" 2>&1 >/dev/null)"; then
        mv -f "$TMP" "$OUT"
        if [ -n "$LAST_ERROR" ]; then status "Recovered, copying again"; LAST_ERROR=""; fi
    else
        rm -f "$TMP"
        # Only log an error when it changes, so the status file stays short.
        if [ "$ERR" != "$LAST_ERROR" ]; then
            status "ERROR copying log (no log yet is normal before the first test):"
            echo "$ERR" | tee -a "$STATUS"
            LAST_ERROR="$ERR"
        fi
    fi
    sleep "$INTERVAL"
done
