#!/bin/bash
# Use the tools included in the pinned Sparkle package. The directory contains
# only the final, stapled Overlook.zip and optional Overlook.md release notes.
set -euo pipefail
tools=${1:?Expected Sparkle bin directory}
assets=${2:?Expected release directory}
key=${SPARKLE_PRIVATE_KEY:?Configure the Sparkle signing secret before publishing updates}
unset SPARKLE_PRIVATE_KEY
base="https://github.com/${GITHUB_REPOSITORY:?}/releases"
tag=${GITHUB_REF_NAME:?Expected a release tag}
feed="$assets/appcast.xml"

printf '%s' "$key" | "$tools/generate_appcast" --ed-key-file - \
    --download-url-prefix "$base/download/$tag/" \
    --full-release-notes-url "$base/tag/$tag" \
    --embed-release-notes --maximum-deltas 0 "$assets"

# A mismatched public key can leave an unsigned enclosure even when the
# generator exits successfully. Verify both signatures before publishing.
signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$feed")
if [[ -z "$signature" ]]; then
    echo "Missing update signature. Check that the Sparkle public and private keys match." >&2
    exit 1
fi
url=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feed")
if [[ "$url" != "$base/download/$tag/Overlook.zip" ]]; then
    echo "The update feed does not point to this tag's Overlook.zip." >&2
    exit 1
fi
printf '%s' "$key" | "$tools/sign_update" --verify --ed-key-file - "$feed"
printf '%s' "$key" | "$tools/sign_update" --verify --ed-key-file - "$assets/Overlook.zip" "$signature"
