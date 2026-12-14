#!/bin/sh
# Uploads build/release/<version>/ (from scripts/release.sh) to GitHub Releases
# as tag v<version>, as a draft: review it on GitHub, then publish it with
#   gh release edit v<version> --draft=false
# Only the newest published release (not drafts or pre-releases) is "latest",
# which is where the app looks for feed.json.
#
#   scripts/publish-release.sh [--source FILE]... [--source-tag TAG]
#
# --source attaches the runtime's corresponding source (Wine is LGPL 2.1),
# e.g. the pinned crossover-sources tarball the runtime was built from. It
# goes to its own release, sources-<runtime id> (a pre-release, so it is never
# "latest"), not to v<version>, whose notes link to it. If that release already
# exists (a runtime reused by a later app version), nothing is uploaded again.
# --source-tag names that release when the feed lists more than one runtime.
set -eu

cd "$(dirname "$0")/.."
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" app/Info.plist)"
DIR="build/release/$VERSION"
[ -f "$DIR/feed.json.sig" ] || { echo "No signed release in $DIR; run scripts/release.sh first" >&2; exit 1; }
SOURCES=""
SOURCE_TAG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --source) SOURCES="$SOURCES $2"; shift 2 ;;
        --source-tag) SOURCE_TAG="$2"; shift 2 ;;
        *) echo "unknown option $1" >&2; exit 64 ;;
    esac
done

# The feed must verify before anything is uploaded.
swift run -c release riftway-release verify "$DIR/feed.json"
NOTES="$(/usr/bin/python3 -I -c 'import json,sys; print((json.load(open(sys.argv[1])).get("app") or {}).get("notes") or "")' "$DIR/feed.json")"
NOTES="${NOTES:-Riftway $VERSION}"

if [ -n "$SOURCES" ]; then
    if [ -z "$SOURCE_TAG" ]; then
        RUNTIME="$(/usr/bin/python3 -I -c 'import json,sys; r=[x["version"] for x in json.load(open(sys.argv[1])).get("runtimes") or []]; print(r[0] if len(r)==1 else "")' "$DIR/feed.json")"
        [ -n "$RUNTIME" ] || { echo "The feed does not list exactly one runtime; pass --source-tag" >&2; exit 64; }
        SOURCE_TAG="sources-$RUNTIME"
    fi
    REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
    if gh release view "$SOURCE_TAG" >/dev/null 2>&1; then
        echo "$SOURCE_TAG already exists; not uploading the sources again."
    else
        # shellcheck disable=SC2086
        gh release create "$SOURCE_TAG" --target "$(git rev-parse HEAD)" --prerelease --latest=false \
            --title "Fuentes del runtime ${SOURCE_TAG#sources-}" \
            --notes "Código fuente correspondiente del runtime ${SOURCE_TAG#sources-} (Wine y DXMT son LGPL 2.1). No hace falta para usar Riftway. Los parches, los scripts de compilación y \`runtime/sources.lock.json\` están en el repositorio; los pasos, en docs/RUNTIME-BUILD.md." \
            $SOURCES
    fi
    NOTES="$NOTES

Código fuente del runtime (LGPL): [Fuentes del runtime ${SOURCE_TAG#sources-}](https://github.com/$REPO/releases/tag/$SOURCE_TAG)."
fi

gh release create "v$VERSION" --draft --title "Riftway $VERSION" --notes "$NOTES" "$DIR"/*
echo "Draft v$VERSION created. Publish it with: gh release edit v$VERSION --draft=false"
