#!/bin/bash
# Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
# 先公證 CC2Codex，再公證包含它的安裝程式。腳本不會安裝 App 或發布到 GitHub。
set -euo pipefail
umask 022
cd "$(dirname "$0")/.."
case "$#:${1:-}" in
    1:--sign-only|1:--notarize|1:--resume) mode="$1" ;;
    *) echo "用法：scripts/release.sh --sign-only | --notarize | --resume" >&2; exit 64 ;;
esac

name=$(plutil -extract CFBundleName raw Resources/Info.plist)
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ "$name" = CC2Codex && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 65
root="$PWD/.release/$version"
app="$root/$name.app"
installer="$root/安裝 $name.app"
zip="$name-$version.zip"
record="$root/notary"
if [ "$mode" != --sign-only ]; then
    test -n "${NOTARY_PROFILE:-}" || { echo "請指定 NOTARY_PROFILE" >&2; exit 64; }
fi

check_signature() {
    local signature
    codesign --verify --deep --strict --verbose=2 "$1"
    signature=$(codesign --display --verbose=4 "$1" 2>&1)
    if [[ "$signature" != *"Authority=Developer ID Application:"* ||
          "$signature" != *"Timestamp="* || "$signature" != *"(runtime)"* ]]; then
        echo "需要 Developer ID Application 簽章、安全時間戳記和強化執行環境。" >&2
        exit 1
    fi
    test "$(plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist")" = "$version"
}

select_identity() {
    local identities
    if [ -z "${SIGN_IDENTITY:-}" ]; then
        identities=$(security find-identity -v -p codesigning |
            awk '/"Developer ID Application:/ {print $2}')
        if ! [[ "$identities" =~ ^[0-9a-fA-F]{40}$ ]]; then
            echo "需要唯一有效的 Developer ID Application 憑證，或以 SIGN_IDENTITY 指定。" >&2
            exit 1
        fi
        SIGN_IDENTITY="$identities"
    fi
    [ "$SIGN_IDENTITY" != "-" ] || { echo "不能用臨時簽章發布。" >&2; exit 1; }
}

notarize() {
    local bundle="$1" dir="$2" id
    mkdir -p -m 700 "$dir"
    check_signature "$bundle"
    if [ ! -f "$dir/submission.json" ]; then
        if [ -e "$dir/pending.json" ]; then
            echo "上次提交的狀態未確認，請核對 Apple 的公證紀錄，避免重複送件。" >&2
            exit 1
        fi
        ditto -c -k --keepParent --norsrc --noextattr "$bundle" "$dir/upload.zip"
        xcrun notarytool submit "$dir/upload.zip" --keychain-profile "$NOTARY_PROFILE" \
            --no-wait --output-format json > "$dir/pending.json"
        plutil -extract id raw "$dir/pending.json" >/dev/null
        mv "$dir/pending.json" "$dir/submission.json"
    fi
    id=$(plutil -extract id raw "$dir/submission.json")
    echo "等待 Apple 公證 $(basename "$bundle")。"
    xcrun notarytool wait "$id" --keychain-profile "$NOTARY_PROFILE" \
        --output-format json > "$dir/result.json"
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" > "$dir/log.json"
    test "$(plutil -extract status raw "$dir/result.json")" = Accepted || {
        echo "公證未通過，請檢查 $dir/log.json。" >&2; exit 1;
    }
    /usr/bin/python3 -I - "$dir" <<'PYTHON'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
report = json.loads((root / "log.json").read_bytes())
if report.get("status") != "Accepted" or report.get("issues"):
    sys.exit("Apple 公證紀錄有待確認的項目。")
if report.get("sha256") != hashlib.sha256((root / "upload.zip").read_bytes()).hexdigest():
    sys.exit("公證紀錄與提交的壓縮檔不符。")
PYTHON
    if ! xcrun stapler validate "$bundle" >/dev/null 2>&1; then
        xcrun stapler staple "$bundle"
    fi
    xcrun stapler validate "$bundle"
}

build_installer() {
    select_identity
    SIGN_IDENTITY="$SIGN_IDENTITY" /bin/bash scripts/build-installer.sh "$app"
    ditto --noextattr ".build/安裝 $name.app" "$installer"
    check_signature "$installer"
}

if [ "$mode" != --resume ]; then
    if [ -e "$root/$zip" ] || [ -e "$record/app/submission.json" ] || [ -e "$record/app/pending.json" ]; then
        echo "這個版本已有發布檔或公證紀錄。若要繼續驗證，請用 --resume。" >&2
        exit 1
    fi
    select_identity
    swift test --configuration release
    SIGN_IDENTITY="$SIGN_IDENTITY" /bin/bash scripts/build-app.sh
    mkdir -p -m 700 "$record"
    ditto --noextattr ".build/$name.app" "$app"
    check_signature "$app"
    if [ "$mode" = --sign-only ]; then
        build_installer
        echo "兩個 App 已簽章，尚未送出公證。"
        exit 0
    fi
elif [ ! -f "$record/app/submission.json" ]; then
    echo "找不到可接續的公證申請，請先確認送件狀態。" >&2
    exit 1
fi

notarize "$app" "$record/app"
if [ ! -e "$record/installer/submission.json" ] && [ ! -e "$record/installer/pending.json" ]; then
    build_installer
fi
diff -qr "$app" "$installer/Contents/Helpers/CC2Codex.app"
notarize "$installer" "$record/installer"

stage=$(mktemp -d "$root/verify.XXXXXX")
trap 'rm -rf "$stage"' EXIT
if [ -e "$root/$zip" ]; then
    (cd "$root" && shasum -a 256 -c "$zip.sha256")
    archive="$root/$zip"
else
    archive="$stage/$zip"
    ditto -c -k --keepParent --norsrc --noextattr "$installer" "$archive"
fi
ditto -x -k "$archive" "$stage/unpacked"
unpacked="$stage/unpacked/安裝 $name.app"
diff -qr "$installer" "$unpacked"
for bundle in "$unpacked" "$unpacked/Contents/Helpers/CC2Codex.app"; do
    check_signature "$bundle"
    xcrun stapler validate "$bundle"
    syspolicy_check distribution "$bundle"
    spctl --assess --type execute --verbose=2 "$bundle"
done
if [ ! -e "$root/$zip" ]; then
    (cd "$stage" && shasum -a 256 "$zip" > "$zip.sha256")
    mv "$stage/$zip.sha256" "$stage/$zip" "$root/"
fi
echo "已驗證安裝程式與內含的 App：$root/$zip"
