#!/bin/bash
# Apple Silicon, macOS 15+, Command Line Tools with Swift 6.1.
# Run from anywhere. Does not update or restart any installed app.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
export REPO="$(cd "$scripts/.." && pwd)"
export ATOLL_APP="${ATOLL_APP:-/Applications/Atoll.app}"
if [[ "$ATOLL_APP" != /* ]]; then ATOLL_APP="$PWD/$ATOLL_APP"; fi
for item in Info.plist Resources/Assets.car Resources/zh-Hans.lproj/Localizable.strings Resources/MediaRemoteAdapter.framework Resources/mediaremote-adapter.pl Helpers/NowPlayingTestClient; do
    if [[ ! -e "$ATOLL_APP/Contents/$item" ]]; then
        echo "找不到原版 Atoll 资源。请将 ATOLL_APP 指向本机的 Atoll.app。缺少 $item" >&2
        exit 1
    fi
done
if [[ "$(uname -m)" != arm64 ]]; then
    echo "本构建脚本需要在 Apple 芯片上原生运行。" >&2
    exit 1
fi
root="$(mktemp -d "${TMPDIR:-/tmp}/AtollBuild.XXXXXXXX")"
echo "Local build directory: $root"
cd "$root"
mkdir deps
cp "$scripts"/*.sh "$scripts"/*.py .
cp "$scripts/Package.swift" deps/
python3 get.py
python3 - <<'PY'
import re,pathlib
for f in pathlib.Path('deps').glob('*/Sources/**/*.swift'):
 s=t=f.read_text()
 if '#Preview' in s:
  s=re.sub(r'^#Preview[^\n]*\{.*?^}', '',s,flags=re.S|re.M)
 if f.name=='Utilities.swift' and 'keyboardshortcuts' in f.parts:
  s=s.replace('bundle: .module','bundle: Bundle(url: Bundle.main.resourceURL!.appendingPathComponent("Local_KeyboardShortcuts.bundle")) ?? .main')
 if f.name=='MetalTerminalRenderer.swift':
  s=s.replace('bundles.append(Bundle.module)','if let url = Bundle.main.resourceURL, let bundle = Bundle(url: url.appendingPathComponent("Local_SwiftTerm.bundle")) { bundles.append(bundle) }')
 if s!=t:f.write_text(s)
PY
(cd deps && bash ../fetch.sh && swift build -j 4)
bash pre.sh
bash compile.sh
bash link.sh
bash pack.sh
echo "Built $root/Dynamic Island for Mac.app"
