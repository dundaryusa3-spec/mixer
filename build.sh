#!/bin/bash
set -euo pipefail
function fetch_source(){
 local slug=$1 rev=$2 dir=$3
 if [ ! -f "$dir/CMakeLists.txt" ]; then
   mkdir -p "$dir"
   curl -fsSL --retry 4 "https://codeload.github.com/$slug/tar.gz/$rev" | tar -xz -C "$dir" --strip-components=1
 fi
}
fetch_source ServeurpersoCom/acestep.cpp dea01b490beb0a58dfd6d4b8d37bfb8392236176 engine
fetch_source ServeurpersoCom/ggml 9b044a1dabb929ba14444fab3fdff5ddebe067ee engine/ggml
if [ ! -d Source/Koda.xcodeproj ]; then
  fetch_source Ivorisnoob/iKoda 44fb8e1415c33fc9e8c1ced36e276ca88e406064 Source
fi
python3 integrate.py
if [ "${1:-}" != "engine" ]; then
  eqtmp=$(mktemp -d)
  { echo 'import Foundation'; sed -n '/^nonisolated struct Biquad {/,$p' Source/KodaCore/Sources/KodaCore/Playback/AutoMix/TransitionDSP.swift; } > "$eqtmp/Biquad.swift"
  swiftc -swift-version 6 -parse-as-library "$eqtmp/Biquad.swift" Source/KodaCore/Sources/KodaCore/Playback/Equalizer.swift Tests/rage_eq.swift -o "$eqtmp/rage-eq"
  "$eqtmp/rage-eq"
  rm -rf "$eqtmp"
fi
if [ ! -s libMixer.a ]; then
 cmake -S . -B engine-build -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO -DGGML_METAL=ON -DGGML_BLAS=OFF -DGGML_ACCELERATE=ON
 cmake --build engine-build --config Release --target music -- -quiet CODE_SIGNING_ALLOWED=NO
 find engine-build -type f -path '*/Release-iphoneos/lib*.a' ! -path '*/Objects-normal/*' > libs.txt
 cat libs.txt
 xcrun libtool -static -o libMixer.a -filelist libs.txt
fi
lipo libMixer.a -verify_arch arm64
if [ "${1:-}" = "engine" ]; then exit 0; fi
mkdir -p studio-obj
for src in Kernel/*.cpp Analysis/*.cpp; do
 xcrun --sdk iphoneos clang++ -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" -arch arm64 -std=c++20 -O3 -fno-fast-math -miphoneos-version-min=26.0 -c "$src" -o "studio-obj/$(basename "$src").o"
done
xcrun libtool -static -o libStudio.a libMixer.a studio-obj/*.o
sed -i '' 's/libMixer.a/libStudio.a/g' Source/Koda.xcodeproj/project.pbxproj
xcodebuild -project Source/Koda.xcodeproj -scheme Koda -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" SWIFT_COMPILATION_MODE=incremental SWIFT_OPTIMIZATION_LEVEL=-Onone ENABLE_DEBUG_DYLIB=NO build > build.log 2>&1 || { grep -E 'error:|undefined symbol|Undefined symbols|referenced from|ld: ' build.log |cut -c1-450 |head -70; tail -10 build.log; exit 1; }
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/Koda.app Payload/
app=Payload/Koda.app
cp models.json HTDemucs-LICENSE.txt "$app/"
for file in iOS/*.metal; do if [ -f "$file" ]; then cp "$file" "$app/"; fi; done
cp Source/LICENSE "$app/iKoda-LICENSE.txt"
cp engine/LICENSE "$app/ACE-LICENSE.txt"
cp engine/ggml/LICENSE "$app/GGML-LICENSE.txt"
plutil -lint "$app/Info.plist"
lipo "$app/Koda" -verify_arch arm64
codesign --force --sign - "$app/PlugIns/KodaShare.appex"
codesign --force --sign - --entitlements Source/Koda-iOS.entitlements "$app/PlugIns/KodaWidgets.appex"
codesign --force --sign - --entitlements Source/Koda-iOS.entitlements "$app"
codesign --verify --deep --strict "$app"
zip -qry Mixer-iKoda.ipa Payload
unzip -tq Mixer-iKoda.ipa
shasum -a 256 Mixer-iKoda.ipa

