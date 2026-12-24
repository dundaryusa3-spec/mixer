set -euo pipefail
APP=Payload/GlassFlow.app
W=$APP/PlugIns/Pulse.appex
mkdir -p "$W"
python3 - <<'PY'
import plistlib,struct,zlib,math
app="Payload/GlassFlow.app"
def info(name,path):
 d=dict(CFBundleIdentifier="com.sosymixer.glassflow"+("" if name=="GlassFlow" else ".pulse"),CFBundleName=name,CFBundleDisplayName=name,CFBundleExecutable=name,CFBundlePackageType="APPL" if name=="GlassFlow" else "XPC!",CFBundleVersion="2",CFBundleShortVersionString="1.1",MinimumOSVersion="26.0",UIDeviceFamily=[1],CFBundleSupportedPlatforms=["iPhoneOS"],CFBundleInfoDictionaryVersion="6.0")
 if name=="GlassFlow":
  d.update(UILaunchScreen={},CFBundleIconFiles=["Icon60"],CFBundleIcons={"CFBundlePrimaryIcon":{"CFBundleIconFiles":["Icon60"]}},NSSupportsLiveActivities=True,UIFileSharingEnabled=True,LSSupportsOpeningDocumentsInPlace=True,UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"])
 else:d["NSExtension"]={"NSExtensionPointIdentifier":"com.apple.widgetkit-extension"}
 plistlib.dump(d,open(path+"/Info.plist","wb"))
info("GlassFlow",app)
info("Pulse",app+"/PlugIns/Pulse.appex")
def chunk(k,d):return struct.pack(">I",len(d))+k+d+struct.pack(">I",zlib.crc32(k+d))
for n in [2,3]:
 w=60*n
 data=bytearray()
 for j in range(w):
  data.append(0)
  for i in range(w):
   x,y=i/w,j/w
   a=min(abs(y-.5-.13*math.cos(8*x)-t) for t in [-.17,0,.17])
   r=math.hypot(x-.5,y-.5)
   glow=math.exp(-a*26)*max(0,min(1,(.4-r)*25))
   data.extend([min(255,int(v)) for v in ((18+72*y,23+75*x,68+100*x) if a>.038 or r>.355 else (100+140*y,254,255))])
 open(app+"/Icon60@%dx.png"%n,"wb").write(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,w,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(data))+chunk(b"IEND",b""))
PY
# Smoke test the same extractor on macOS before packaging.
mkdir -p check
python3 - <<'PY'
import zipfile
for m in (0,8):
 with zipfile.ZipFile("check/%d.zip"%m,"w",compression=m) as z:
  z.writestr("Products/Test.ipa",b"PK\x03\x04"+b"abc"*50000)
PY
cat > check/main.swift <<'SWIFT'
import Foundation
struct Problem: Error { init(_ text: String) {} }
func destination(_ name:String) -> URL { URL(fileURLWithPath:"check/"+name) }
for n in [0,8] {
 let result=try Archive.extract(URL(fileURLWithPath:"check/\(n).zip"))
 let data=try Data(contentsOf:result[0])
 precondition(data.count==150004)
 try FileManager.default.removeItem(at:result[0])
}
print("IPA extraction passed")
SWIFT
xcrun --sdk macosx swiftc -import-objc-header Inflate.h Archive.swift check/main.swift -lz -o check/test
check/test
compile() {
 xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios26.0 -swift-version 5 -parse-as-library -Xlinker -rpath -Xlinker '@executable_path/Frameworks' "$@"
}
compile -module-name GlassPulse -application-extension Shared.swift Pulse.swift -o "$W/Pulse"
compile -module-name GlassApp Shared.swift App.swift Archive.swift -import-objc-header Inflate.h -lz Flow.swift -o "$APP/GlassFlow"
ditto -c -k --keepParent Payload GlassFlow.ipa
