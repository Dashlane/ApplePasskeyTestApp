#!/bin/sh
# Xcode Cloud runs this after each xcodebuild action. For builds going to TestFlight it:
#
# 1. Writes TestFlight/WhatToTest.en-US.txt, which Xcode Cloud uploads as the build's "What to Test" notes.
#    The notes list every change since the previous TestFlight build (its "testflight/<build>" tag): for each merged
#    pull request, its number, title and the message of each of its commits. With no earlier tag, they describe only
#    the commit being built.
# 2. Tags the commit "testflight/<build number>" on GitHub, so the next build, and anyone, can tell what's new:
#        git fetch --tags && git log --oneline --first-parent testflight/12..origin/main
#
# Tagging needs a GitHub token, because Xcode Cloud's own access to the repository is read-only. Add a secret
# environment variable named GITHUB_TOKEN to the workflow: a fine-grained token for this repository with
# "Contents: Read and write" (authorized for the organization's SSO, if it has one). Without it, nothing is tagged.
#
# The notes and the tag are optional: this script never fails the build.

set -u

# Only App Store Connect (TestFlight) distributions have this; skip plain builds, tests and analyses.
if [ -z "${CI_APP_STORE_SIGNED_APP_PATH:-}" ] || [ ! -d "$CI_APP_STORE_SIGNED_APP_PATH" ]; then
    exit 0
fi

REPO="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
BUILD="${CI_BUILD_NUMBER:-}"
TAG_PREFIX="testflight/"
OUT_DIR="$REPO/TestFlight"
OUT="$OUT_DIR/WhatToTest.en-US.txt"
MAX_CHARS=4000   # TestFlight's limit for "What to Test"

cd "$REPO" || exit 0

# Xcode Cloud clones with little history and no tags; fetch enough to reach the previous build.
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
    git fetch --quiet --deepen 200 2>/dev/null || true
fi
git fetch --quiet --tags 2>/dev/null || true

# The newest earlier TestFlight tag that this commit contains.
PREVIOUS="$(git tag --list "${TAG_PREFIX}*" --merged HEAD --sort=-v:refname 2>/dev/null \
    | grep -v -x "${TAG_PREFIX}${BUILD}" | head -1)"

# A commit's message without trailers such as Co-Authored-By, and without trailing blank lines.
message() {
    git log -1 --format='%B' "$1" \
        | sed -E '/^[A-Za-z-]+-[Bb]y: /d' \
        | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
}

# One change on main: a merged pull request (its title and commits) or a single commit.
describe() {
    subject="$(git log -1 --format='%s' "$1")"
    pr="$(printf '%s\n' "$subject" | sed -n 's/^Merge pull request #\([0-9]*\).*/\1/p')"
    if [ -n "$pr" ] && git rev-parse --quiet --verify "$1^2" >/dev/null; then
        title="$(git log -1 --format='%b' "$1" | sed -n '/./{p;q;}')"
        echo "Pull request #$pr: ${title:-$subject}"
        for commit in $(git rev-list --reverse --no-merges "$1^1..$1^2" 2>/dev/null); do
            echo
            if [ "$(git log -1 --format='%s' "$commit")" = "$title" ]; then
                message "$commit" | sed '1,2d'   # the title again: keep only the description
            else
                message "$commit"
            fi
        done
    else
        message "$1"
    fi
}

notes() {
    echo "Build ${BUILD:-?} · commit $(git rev-parse --short HEAD)"
    if [ -n "$PREVIOUS" ]; then
        changes="$(git rev-list --reverse --first-parent "$PREVIOUS..HEAD")"
        echo "Changes since build ${PREVIOUS#"$TAG_PREFIX"}:"
        [ -n "$changes" ] || { echo; echo "No changes."; }
    else
        changes="$(git rev-parse HEAD)"
    fi
    for change in $changes; do
        echo
        echo "———"
        describe "$change"
    done
}

# 1. What to Test notes.
if mkdir -p "$OUT_DIR" && notes > "$OUT.tmp" 2>/dev/null; then
    if [ "$(wc -c < "$OUT.tmp")" -gt "$MAX_CHARS" ]; then
        head -c $((MAX_CHARS - 20)) "$OUT.tmp" > "$OUT"
        printf '\n… (shortened)\n' >> "$OUT"
    else
        cp "$OUT.tmp" "$OUT"
    fi
    echo "Wrote $OUT:"
    cat "$OUT"
fi
rm -f "$OUT.tmp"

# 2. Tag this build. Mac and iOS archives of the same build share a number, so an existing tag is left alone.
if [ -z "${GITHUB_TOKEN:-}" ] || [ -z "$BUILD" ]; then
    echo "Not tagging: GITHUB_TOKEN or CI_BUILD_NUMBER isn't set."
    exit 0
fi
TAG="${TAG_PREFIX}${BUILD}"
# <owner>/<repo> from the origin URL, whatever its form: Xcode Cloud's is http://github.com/<owner>/<repo>.git,
# and it can also be https:// (possibly with credentials) or git@github.com:<owner>/<repo>.git.
ORIGIN="$(git config --get remote.origin.url 2>/dev/null)"   # as configured, before any URL rewriting
SLUG="$(printf '%s\n' "$ORIGIN" | sed -E 's#^.*github\.com[:/]##; s#/+$##; s#\.git$##')"
case "$SLUG" in
    */*/*|*:*|*@*) SLUG="" ;;   # still has a host, scheme or credentials in it: not a plain <owner>/<repo>
    */*) ;;
    *) SLUG="" ;;
esac
if [ -z "$SLUG" ]; then
    echo "Not tagging: can't tell the GitHub repository from the origin URL ($ORIGIN)."
    exit 0
fi
PUSH_URL="https://x-access-token:${GITHUB_TOKEN}@github.com/${SLUG}.git"
# Show git's own error if something fails, with the token hidden.
redact() { sed "s#${GITHUB_TOKEN}#***#g"; }
if git ls-remote --exit-code --tags "$PUSH_URL" "refs/tags/$TAG" >/dev/null 2>&1; then
    echo "Tag $TAG already exists in $SLUG."
elif output="$(git push --quiet "$PUSH_URL" "HEAD:refs/tags/$TAG" 2>&1)"; then
    echo "Tagged $(git rev-parse --short HEAD) as $TAG in $SLUG."
else
    echo "Couldn't push tag $TAG to $SLUG. Check that GITHUB_TOKEN can write to it. Git said:"
    printf '%s\n' "$output" | redact
fi
exit 0
