#!/bin/sh
# Xcode Cloud runs this right after cloning the repo.
#
# Config/Local.xcconfig (team ID and bundle ID prefix) is git-ignored, so Xcode Cloud doesn't have it.
# Create it from the variables Xcode Cloud sets for the workflow's app:
#   CI_TEAM_ID    the team that owns the App Store Connect app
#   CI_BUNDLE_ID  the app's bundle ID (the extension is <bundle ID>.provider)
# To override, set DEVELOPMENT_TEAM and/or BUNDLE_ID_PREFIX as environment variables in the workflow.

set -eu
cd "$(dirname "$0")/.."

TEAM="${DEVELOPMENT_TEAM:-${CI_TEAM_ID:-}}"
PREFIX="${BUNDLE_ID_PREFIX:-${CI_BUNDLE_ID:-}}"

if [ -z "$TEAM" ] || [ -z "$PREFIX" ]; then
    echo "error: missing team ID or bundle ID (CI_TEAM_ID='${CI_TEAM_ID:-}', CI_BUNDLE_ID='${CI_BUNDLE_ID:-}')." >&2
    echo "Set DEVELOPMENT_TEAM and BUNDLE_ID_PREFIX as environment variables in the Xcode Cloud workflow." >&2
    exit 1
fi

cat > Config/Local.xcconfig <<XCCONFIG
// Written by ci_scripts/ci_post_clone.sh for Xcode Cloud.
DEVELOPMENT_TEAM = $TEAM
BUNDLE_ID_PREFIX = $PREFIX
XCCONFIG

echo "Wrote Config/Local.xcconfig: team $TEAM, bundle ID prefix $PREFIX"
