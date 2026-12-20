#!/bin/bash
# Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
# 將已簽章的 CC2Codex 放進獨立的安裝程式。只封裝，不安裝或上傳。
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/CC2Codex.app"
if [ "$#" -gt 0 ]; then app="$1"; fi
codesign --verify --strict --deep "$app"
version=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
test "$version" = "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")"

swift build --configuration release --product CC2CodexInstaller
binary="$(swift build --configuration release --show-bin-path)/CC2CodexInstaller"
work=$(mktemp -d "$PWD/.build/installer.XXXXXX")
trap 'rm -rf "$work"' EXIT
name="安裝 CC2Codex"
installer="$work/$name.app"
contents="$installer/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources"
ditto --noextattr "$app" "$contents/Helpers/CC2Codex.app"
cp "$app/Contents/Resources/CC2Codex.icns" "$contents/Resources/CC2Codex.icns"
program="$contents/MacOS/CC2CodexInstaller"
cp "$binary" "$program"
if codesign -d "$program" >/dev/null 2>&1; then
    codesign --remove-signature "$program"
fi
xcrun strip -S -x "$program"

/usr/bin/python3 -I - "$contents" "$name" <<'PYTHON'
import pathlib, plistlib, sys
folder = pathlib.Path(sys.argv[1])
app = plistlib.loads((folder / 'Helpers/CC2Codex.app/Contents/Info.plist').read_bytes())
fields = ('CFBundleVersion', 'CFBundleShortVersionString', 'LSMinimumSystemVersion',
          'CFBundleDevelopmentRegion', 'CFBundlePackageType', 'CFBundleInfoDictionaryVersion',
          'NSHumanReadableCopyright')
info = {key: app[key] for key in fields}
info.update(CFBundleName=sys.argv[2], CFBundleDisplayName=sys.argv[2],
            CFBundleIdentifier=app['CFBundleIdentifier'] + '.Installer',
            CFBundleExecutable='CC2CodexInstaller', CFBundleIconFile='CC2Codex.icns',
            LSUIElement=True, LSMultipleInstancesProhibited=True, NSPrincipalClass='NSApplication')
(folder / 'Info.plist').write_bytes(plistlib.dumps(info))
for path in folder.rglob('*'):
    if path.is_file() and b"/Users/" in path.read_bytes():
        sys.exit("封裝檔含本機路徑，停止簽章。")
PYTHON
plutil -lint "$contents/Info.plist"
identity="${SIGN_IDENTITY:--}"
timestamp=--timestamp
if [ "$identity" = "-" ]; then timestamp=--timestamp=none; fi
codesign --force --sign "$identity" --options runtime "$timestamp" "$installer"
codesign --verify --strict --deep --verbose=2 "$installer"
diff -qr "$app" "$contents/Helpers/CC2Codex.app"
output="$PWD/.build/$name.app"
if [ -e "$output" ]; then mv "$output" "$work/previous.app"; fi
mv "$installer" "$output"
printf '%s\n' "$output"
