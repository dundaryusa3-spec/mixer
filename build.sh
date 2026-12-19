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
if [ ! -f ace-step-ui.zip ]; then
 curl -fsSL --retry 4 https://codeload.github.com/fspecii/ace-step-ui/zip/a1fdf91829ec6f7b98844f80e323529cd155dbf2 -o ace-step-ui.zip
fi
if [ ! -f tailwind.js ]; then
 curl -fsSL --retry 4 https://cdn.tailwindcss.com/3.4.17 -o tailwind.js
fi
bash web.sh
cmake -S . -B ios -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO -DGGML_METAL=ON -DGGML_BLAS=OFF -DGGML_ACCELERATE=ON
cmake --build ios --config Release --target AcePhone -- -quiet CODE_SIGNING_ALLOWED=NO
app=$(find ios -type d -name AcePhone.app -print -quit)
test -f "$app/AcePhone"
mkdir -p Payload
cp -R "$app" Payload/
cp -R site models.json Payload/AcePhone.app/
plutil -lint Payload/AcePhone.app/Info.plist
lipo -verify_arch arm64 Payload/AcePhone.app/AcePhone
zip -qr Mixer.ipa Payload
unzip -tq Mixer.ipa
test -s Payload/AcePhone.app/site/ui.js
test -s Payload/AcePhone.app/site/bridge.js
test -s Payload/AcePhone.app/models.json
file Payload/AcePhone.app/AcePhone
shasum -a 256 Mixer.ipa
