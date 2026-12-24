set -euo pipefail
APP=Payload/AnimeFlow.app
W=$APP/PlugIns/Pulse.appex
mkdir -p "$W"
python3 - <<'PY'
import plistlib,struct,zlib,math
app="Payload/AnimeFlow.app"
def info(name,path):
 d=dict(CFBundleIdentifier="com.sosymixer.animeflow"+("" if name=="AnimeFlow" else ".pulse"),CFBundleName=name,CFBundleDisplayName=name,CFBundleExecutable=name,CFBundlePackageType="APPL" if name=="AnimeFlow" else "XPC!",CFBundleVersion="1",CFBundleShortVersionString="1.0",MinimumOSVersion="26.0",UIDeviceFamily=[1],CFBundleSupportedPlatforms=["iPhoneOS"],CFBundleInfoDictionaryVersion="6.0")
 if name=="AnimeFlow":
  d.update(UILaunchScreen={},CFBundleIconFiles=["Icon60"],CFBundleIcons={"CFBundlePrimaryIcon":{"CFBundleIconFiles":["Icon60"]}},NSSpeechRecognitionUsageDescription="Videodaki konuşmaları zamanlı altyazıya dönüştür.",NSSupportsLiveActivities=True,UIFileSharingEnabled=True,LSSupportsOpeningDocumentsInPlace=True,UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"])
 else:d["NSExtension"]={"NSExtensionPointIdentifier":"com.apple.widgetkit-extension"}
 plistlib.dump(d,open(path+"/Info.plist","wb"))
info("AnimeFlow",app)
info("Pulse",app+"/PlugIns/Pulse.appex")
def chunk(k,d):return struct.pack(">I",len(d))+k+d+struct.pack(">I",zlib.crc32(k+d))
for n in [2,3]:
 w=60*n
 data=bytearray()
 for j in range(w):
  data.append(0)
  for i in range(w):
   x,y=i/w,j/w
   a=min(abs(x-.49+.5*(y-.5)-t) for t in [-.14,.0,.14])
   r=math.hypot(x-.5,y-.5)
   glow=math.exp(-a*26)*max(0,min(1,(.4-r)*25))
   data.extend([min(255,int(v)) for v in ((19+85*x*y,12+15*y,35+83*x) if a>.053 or r>.355 else (255,55+155*y,85+120*x))])
 open(app+"/Icon60@%dx.png"%n,"wb").write(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,w,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(data))+chunk(b"IEND",b""))
PY
compile() {
 xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios26.0 -swift-version 5 -suppress-warnings -parse-as-library -Xlinker -rpath -Xlinker '@executable_path/Frameworks' "$@"
}
compile -module-name AnimePulse -application-extension Shared.swift Pulse.swift -o "$W/Pulse"
compile -module-name AnimeApp Shared.swift App.swift Studio.swift Engine.swift Assist.swift -o "$APP/AnimeFlow"
ditto -c -k --keepParent Payload AnimeFlow.ipa
