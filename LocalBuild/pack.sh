source common.sh
app="$base/Dynamic Island for Mac.app"
target="$app/Contents"
original="$ATOLL_APP"
test -f "$original/Contents/Resources/Assets.car"
mkdir -p "$target/MacOS" "$target/Frameworks" "$target/Resources"
# Strip compiler debug tables before signing the copy inside the package.
strip -S -x -o "$target/MacOS/AtollLocal" AtollLocal
for name in Sparkle Lottie; do
  ditto "$base/deps/$name-bin/$name.xcframework/macos-arm64_x86_64/$name.framework" "$target/Frameworks/$name.framework"
done
# Take only the supported runtime assets. Do not mirror the user's entire
# Resources directory, legacy sounds, videos or other installed add-ons.
resources="$original/Contents/Resources"
for name in AppIconBeta.icns Assets.car MediaRemoteAdapter.framework mediaremote-adapter.pl; do
  ditto --norsrc "$resources/$name" "$target/Resources/$name"
done
mkdir -p "$target/Resources/zh-Hans.lproj"
cp "$resources/zh-Hans.lproj/Localizable.strings" "$target/Resources/zh-Hans.lproj/"
for name in default.metallib 'Dog waiting.json' Lock.json 'Moody Dog.json' 'Orange Cat Peeping.json' Reindeer.json; do
  if [[ -f "$resources/$name" ]]; then cp "$resources/$name" "$target/Resources/$name"; fi
done
cp "$src/managers/LLMUsage/pricing.json" "$target/Resources/"
notices="$target/Resources/ThirdPartyNotices"
mkdir -p "$notices"
cp "$src/../LocalBuild/Notices/"*.txt "$notices/"
for name in keyboardshortcuts skylightwindow macrovisionkit launchatlogin-modern defaults swiftterm swift-collections swiftui-introspect Sparkle-bin lottieui; do
  license=$(find "$base/deps/$name" -maxdepth 1 -type f \( -iname license -o -iname license.txt \) -print -quit)
  test -n "$license"
  cp "$license" "$notices/$name.txt"
done
python3 "$src/../LocalBuild/chinese.py" "$target/Resources" "$src"
cp "$src/Island/AlmondBlossom.png" "$target/Resources/"
mkdir -p "$target/Helpers"
ditto --norsrc "$original/Contents/Helpers/NowPlayingTestClient" "$target/Helpers/NowPlayingTestClient"
for bundle in "$b"/Local_*.bundle; do ditto "$bundle" "$target/Resources/$(basename "$bundle")"; done
cp "$src/../LICENSE" "$src/../NOTICE" "$src/../TRADEMARKS" "$src/../COPYRIGHT_ASSETS" "$src/../CREDITS.md" "$target/Resources/"
python3 - "$original/Contents/Info.plist" "$target/Info.plist" "$src/Info.plist" <<'PY'
import plistlib,sys
p=plistlib.load(open(sys.argv[1],'rb'))
# The donor app can enable Metal frame debugging, which starts GPU Tools
# and can prompt for developer authorization on every ordinary launch.
p.pop('MetalCaptureEnabled', None)
for k in list(p):
 if k.startswith(('DT','BuildMachine','SU','UTImported')):del p[k]
p.update(CFBundleIdentifier='io.github.xiangcainoeat.DynamicIslandForMac',CFBundleName='Dynamic Island for Mac',CFBundleDisplayName='灵动岛 for Mac',CFBundleExecutable='AtollLocal',CFBundleShortVersionString='1.3.17',CFBundleVersion='35',CFBundleDevelopmentRegion='zh-Hans',LSMinimumSystemVersion='15.0')
source=plistlib.load(open(sys.argv[3],'rb'))
for name, value in source.items():
 if name.endswith('UsageDescription'): p[name]=value
plistlib.dump(p,open(sys.argv[2],'wb'))
from pathlib import Path
names = Path(sys.argv[2]).parent / 'Resources' / 'zh-Hans.lproj' / 'InfoPlist.strings'
names.write_bytes(plistlib.dumps({'CFBundleName': '灵动岛 for Mac', 'CFBundleDisplayName': '灵动岛 for Mac'}))
PY
xattr -cr "$app"
codesign --force --sign - "$target/Helpers/NowPlayingTestClient"
codesign --force --sign - "$target/Resources/MediaRemoteAdapter.framework"
codesign --force --sign - "$target/Frameworks/Lottie.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=1 "$app"
