#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  ''|--prepare|--test) ;;
  *) echo "Usage: bash build.sh [--prepare|--test]" >&2; exit 2 ;;
esac

revision=44fb8e1415c33fc9e8c1ced36e276ca88e406064
work=$(mktemp -d "$PWD/.mixer-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

if [[ ! -f Source/Koda.xcodeproj/project.pbxproj ]]; then
  if [[ -e Source ]]; then
    echo 'Source exists but has no iKoda project. Move that folder aside and retry.' >&2
    exit 1
  fi
  mkdir "$work/Source"
  curl --proto '=https' -fSL --retry 4 "https://codeload.github.com/Ivorisnoob/iKoda/tar.gz/$revision" -o "$work/source.tar.gz"
  tar -xzf "$work/source.tar.gz" -C "$work/Source" --strip-components=1
  test -f "$work/Source/Koda.xcodeproj/project.pbxproj"
  mv "$work/Source" Source
fi
python3 integrate.py
if [[ "${1:-}" != --test && ! -s Source/FoliaPlayer/index.html ]]; then
  bash Folia/build.sh
fi
if [[ "${1:-}" == --prepare ]]; then
  echo 'Prepared Source/Luma.xcodeproj'
  exit 0
fi

if [[ "${1:-}" == --test ]]; then
  python3 Tests/integration.py Source
  compiler=swiftc
  ios_compiler=(swiftc)
  if [[ "$(uname -s)" == Darwin ]]; then
    export MIXER_HOST_SWIFTC="$(xcrun --sdk macosx --find swiftc)"
    export MIXER_HOST_SDK="$(xcrun --sdk macosx --show-sdk-path)"
    test -d "$MIXER_HOST_SDK"
    cat > "$work/host-swiftc" <<'SWIFT_WRAPPER'
#!/bin/bash
if [[ "${1:-}" == --version ]]; then
  exec "$MIXER_HOST_SWIFTC" "$@"
fi
exec "$MIXER_HOST_SWIFTC" -sdk "$MIXER_HOST_SDK" "$@"
SWIFT_WRAPPER
    chmod +x "$work/host-swiftc"
    compiler="$work/host-swiftc"
    ios_compiler=("$(xcrun --sdk iphoneos --find swiftc)" -sdk "$(xcrun --sdk iphoneos --show-sdk-path)")
  fi
  "$compiler" --version
  bash Tests/providers.sh Source "$compiler"
  "$compiler" -swift-version 6 -parse-as-library iOS/MixerIntent.swift Tests/intent.swift -o "$work/intent"
  "$work/intent"
  playback=Source/KodaCore/Sources/KodaCore/Playback
  awk '/^public nonisolated struct BeatGrid:/ {keep=1} /^    public var summary:/ {print "}"; exit} keep {print}' "$playback/AutoMix/TrackAnalysis.swift" > "$work/LoopAnalysis.swift"
  cp Tests/bestpart.swift "$work/BestPartTests.swift"
  "$compiler" -swift-version 6 -parse-as-library "$work/LoopAnalysis.swift" Loop/BestPart.swift "$work/BestPartTests.swift" -o "$work/loop"
  "$work/loop"
  { echo 'import Foundation'; sed -n '/^nonisolated struct Biquad {/,$p' "$playback/AutoMix/TransitionDSP.swift"; } > "$work/Biquad.swift"
  "$compiler" -swift-version 6 -parse-as-library "$work/Biquad.swift" "$playback/Equalizer.swift" Tests/rage_eq.swift -o "$work/rage-eq"
  "$work/rage-eq"
  "${ios_compiler[@]}" -frontend -parse -target arm64-apple-ios26.0 iOS/*.swift "$playback/Player.swift" "$playback/AutoMix/AutoMixAnalyzer.swift" Source/Koda/Player/NowPlayingView.swift Source/Koda/App/RootView.swift Source/Koda/Images/ArtworkView.swift
  find Source/Luma -name '*.swift' -print0 | xargs -0 "${ios_compiler[@]}" -frontend -parse -target arm64-apple-ios26.0
  "${ios_compiler[@]}" -frontend -parse -target arm64-apple-ios26.0 Source/Koda/Player/KaraokeLyrics.swift Source/Koda/App/AppModel.swift Source/Koda/Screens/Profile*.swift Source/Koda/Screens/SettingsView.swift Source/Koda/Onboarding/OnboardingView.swift
  exit 0
fi

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'The iPhone build requires macOS and Xcode 26 or later.' >&2
  exit 1
fi

if ! xcodebuild -project Source/Luma.xcodeproj -scheme Luma -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" ENABLE_DEBUG_DYLIB=NO build >build.log 2>&1; then
  grep -E 'error:|undefined symbol|Undefined symbols|referenced from|ld: ' build.log | cut -c1-500 | head -70 || true
  tail -15 build.log
  exit 1
fi

mkdir "$work/Payload"
app="$work/Payload/Luma.app"
ditto build/Build/Products/Release-iphoneos/Luma.app "$app"
cp Source/LICENSE "$app/iKoda-LICENSE.txt"
cp LICENSE "$app/Mixer-LICENSE.txt"
plutil -lint "$app/Info.plist"
test -s "$app/FoliaPlayer/index.html"
lipo "$app/Luma" -verify_arch arm64
codesign --force --sign - "$app/PlugIns/KodaShare.appex"
codesign --force --sign - --entitlements Source/Koda-iOS.entitlements "$app/PlugIns/KodaWidgets.appex"
codesign --force --sign - --entitlements Source/Koda-iOS.entitlements "$app"
codesign --verify --deep --strict "$app"
(cd "$work" && zip -qry Mixer-Luma.ipa Payload)
unzip -tq "$work/Mixer-Luma.ipa"
mv -f "$work/Mixer-Luma.ipa" Mixer-Luma.ipa
shasum -a 256 Mixer-Luma.ipa
