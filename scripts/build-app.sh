#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
name=CC2Codex
swift build -c release --product cc2codex
swift build -c release --product CC2CodexApp
bin=$(swift build -c release --show-bin-path)
work=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -r "$work"' EXIT
app="$work/$name.app"
root="$app/Contents"
mkdir -p "$root/MacOS" "$root/Resources" "$root/Helpers"
cp Resources/Info.plist "$root/Info.plist"
cp NOTICE.md "$root/Resources/NOTICE.md"
cp "$bin/CC2CodexApp" "$root/MacOS/$name"
cp "$bin/cc2codex" "$root/Helpers/cc2codex"
for f in "$root/MacOS/$name" "$root/Helpers/cc2codex"; do
    if codesign -d "$f" >/dev/null 2>&1; then codesign --remove-signature "$f"; fi
    xcrun strip -S -x "$f"
done
target=$(plutil -extract LSMinimumSystemVersion raw "$root/Info.plist")
xcrun actool Resources/CC2Codex.icon --platform macosx --target-device mac \
    --minimum-deployment-target "$target" --compile "$root/Resources" \
    --app-icon "$name" --output-partial-info-plist "$work/icon.plist" --output-format human-readable-text
/usr/libexec/PlistBuddy -c "Merge '$work/icon.plist'" "$root/Info.plist"
plutil -lint "$root/Info.plist"
/usr/bin/python3 -I - "$root" <<'PYTHON'
import pathlib,sys
for f in pathlib.Path(sys.argv[1]).rglob('*'):
    if f.is_file() and b'/Users/' in f.read_bytes():
        sys.exit("App 中包含本機路徑，已停止簽章。")
PYTHON
identity="${SIGN_IDENTITY:--}"
timestamp=--timestamp
if [ "$identity" = "-" ]; then timestamp=--timestamp=none; fi
codesign -fs "$identity" "$timestamp" --options runtime --identifier org.psychquantagent.CC2Codex.cli "$root/Helpers/cc2codex"
codesign -fs "$identity" "$timestamp" --options runtime "$app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$root/Info.plist")
test "$("$root/Helpers/cc2codex" --version)" = "$version"
test "$(plutil -extract version raw plugins/cc2codex/.codex-plugin/plugin.json)" = "$version"
if [ -e ".build/$name.app" ]; then mv ".build/$name.app" "$work/previous.app"; fi
mv "$app" ".build/$name.app"
echo "已建置 $name $version"
