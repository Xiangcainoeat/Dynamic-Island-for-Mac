source common.sh
app="$base/Dynamic Island for Mac.app"
target="$app/Contents"
original="$ATOLL_APP"
test -f "$original/Contents/Resources/Assets.car"
mkdir -p "$target/MacOS" "$target/Frameworks" "$target/Resources"
cp AtollLocal "$target/MacOS/AtollLocal"
for name in Sparkle Lottie; do
  ditto "$base/deps/$name-bin/$name.xcframework/macos-arm64_x86_64/$name.framework" "$target/Frameworks/$name.framework"
done
# The local build offers only Simplified Chinese, without changing macOS preferences.
for item in "$original/Contents/Resources/"*; do
  case "$(basename "$item")" in
    zh-Hans.lproj|Base.lproj) ;;
    *.lproj) continue ;;
  esac
  ditto "$item" "$target/Resources/$(basename "$item")"
done
python3 "$src/../LocalBuild/chinese.py" "$target/Resources" "$src"
cp "$src/Island/AlmondBlossom.png" "$target/Resources/"
mkdir -p "$target/Helpers"
ditto "$original/Contents/Helpers/NowPlayingTestClient" "$target/Helpers/NowPlayingTestClient"
for bundle in "$b"/Local_*.bundle; do ditto "$bundle" "$target/Resources/$(basename "$bundle")"; done
cp "$src/../LICENSE" "$src/../NOTICE" "$src/../TRADEMARKS" "$src/../COPYRIGHT_ASSETS" "$src/../CREDITS.md" "$target/Resources/"
python3 - "$original/Contents/Info.plist" "$target/Info.plist" "$src/Info.plist" <<'PY'
import plistlib,sys
p=plistlib.load(open(sys.argv[1],'rb'))
for k in list(p):
 if k.startswith(('DT','BuildMachine','SU','UTImported')):del p[k]
p.update(CFBundleIdentifier='io.github.xiangcainoeat.DynamicIslandForMac',CFBundleName='Dynamic Island for Mac',CFBundleDisplayName='灵动岛 for Mac',CFBundleExecutable='AtollLocal',CFBundleShortVersionString='1.2.5',CFBundleVersion='8',CFBundleDevelopmentRegion='zh-Hans',LSMinimumSystemVersion='15.0')
source=plistlib.load(open(sys.argv[3],'rb'))
for name, value in source.items():
 if name.endswith('UsageDescription'): p[name]=value
plistlib.dump(p,open(sys.argv[2],'wb'))
from pathlib import Path
names = Path(sys.argv[2]).parent / 'Resources' / 'zh-Hans.lproj' / 'InfoPlist.strings'
names.write_bytes(plistlib.dumps({'CFBundleName': '灵动岛 for Mac', 'CFBundleDisplayName': '灵动岛 for Mac'}))
PY
codesign --force --sign - "$target/Helpers/NowPlayingTestClient"
codesign --force --sign - "$target/Resources/MediaRemoteAdapter.framework"
codesign --force --sign - "$target/Frameworks/Lottie.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=1 "$app"
