#!/bin/bash
# Run before committing/pushing. Fails if personal signing data would be committed:
#  - Config/Local.xcconfig is tracked or staged
#  - the project file has a hard-coded DEVELOPMENT_TEAM or bundle ID (Xcode's Signing & Capabilities tab writes
#    these when you change the team there instead of in Config/Local.xcconfig)
#  - any staged file contains your team ID or bundle ID prefix from Config/Local.xcconfig
#
#   ./scripts/check-before-push.sh      (after `git add`)

set -u
cd "$(dirname "$0")/.."
PBX="PasskeyTestApp.xcodeproj/project.pbxproj"
LOCAL="Config/Local.xcconfig"
fail=0

problem() { echo "✗ $*"; fail=1; }

if git ls-files --error-unmatch "$LOCAL" >/dev/null 2>&1; then
    problem "$LOCAL is tracked by git. Run: git rm --cached $LOCAL"
fi

if grep -nE '^[[:space:]]*DEVELOPMENT_TEAM = [^;]+;' "$PBX" | grep -vE 'DEVELOPMENT_TEAM = "";' >/dev/null; then
    problem "$PBX contains a DEVELOPMENT_TEAM. Set your team in $LOCAL instead, and remove these lines:"
    grep -nE '^[[:space:]]*DEVELOPMENT_TEAM = ' "$PBX"
fi

if grep -nE 'PRODUCT_BUNDLE_IDENTIFIER = ' "$PBX" | grep -v 'BUNDLE_ID_PREFIX' >/dev/null; then
    problem "$PBX contains a hard-coded bundle ID. It should be \"\$(BUNDLE_ID_PREFIX)\" or \"\$(BUNDLE_ID_PREFIX).provider\":"
    grep -nE 'PRODUCT_BUNDLE_IDENTIFIER = ' "$PBX" | grep -v 'BUNDLE_ID_PREFIX'
fi

value() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p" "$LOCAL" 2>/dev/null | tail -1; }
TEAM="$(value DEVELOPMENT_TEAM)"
PREFIX="$(value BUNDLE_ID_PREFIX)"
for secret in "$TEAM" "$PREFIX"; do
    [ -n "$secret" ] || continue
    if hits="$(git grep --cached -n -F -e "$secret" 2>/dev/null)"; [ -n "$hits" ]; then
        problem "Staged files contain a value from $LOCAL ($secret):"
        echo "$hits"
    fi
done

if [ "$fail" -eq 0 ]; then
    echo "✓ No personal signing data in the project file or staged files."
fi
exit "$fail"
