#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core="$here/../Source/KodaCore/Sources/KodaCore"
if [[ "$#" -ge 1 ]]; then core="$1/KodaCore/Sources/KodaCore"; fi
compiler=swiftc
if [[ "$#" -ge 2 ]]; then compiler=$2; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
lyrics="$core/Lyrics"

# Use the actual Song, artist, album and artwork declarations, without the UI's browse models.
awk '/^public enum ReleaseKind:/ { exit } { print }' "$core/Models/Models.swift" > "$work/Song.swift"
grep -q '^public struct Song:' "$work/Song.swift"
if [[ "$(uname -s)" == Linux ]]; then
    # Corelibs splits networking and XML into separate modules. Linux has no iOS app container.
    {
        echo 'import FoundationNetworking'
        sed 's@URL.applicationSupportDirectory@FileManager.default.temporaryDirectory@g' "$lyrics/LyricsClient.swift"
    } > "$work/LyricsClient.swift"
    { echo 'import FoundationXML'; cat "$lyrics/LyricsFormats.swift"; } > "$work/LyricsFormats.swift"
else
    cp "$lyrics/LyricsClient.swift" "$lyrics/LyricsFormats.swift" "$work/"
fi
"$compiler" -swift-version 6 -parse-as-library \
    "$work/Song.swift" "$core/JSON/JSON.swift" \
    "$lyrics/Lyrics.swift" "$work/LyricsFormats.swift" "$work/LyricsClient.swift" \
    "$lyrics/LumaCatalogues.swift" "$lyrics/AMLL.swift" "$here/providers.swift" \
    -o "$work/providers"
"$work/providers"
