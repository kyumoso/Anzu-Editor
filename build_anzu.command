#!/bin/bash
set -e

cd "$(dirname "$0")"

echo "========================================================"
echo "  Anzu Editor v3.25.5 ビルド開始 (Liquid Glass & 開発ユーティリティ搭載)"
echo "========================================================"

BUNDLE_NAME="Anzu Editor"
EXEC_NAME="AnzuEditor"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

LOCAL_NEW_APP="$(pwd)/${BUNDLE_NAME}.app"
LOCAL_OLD_APP="$(pwd)/AnzuEditor.app"
APPLICATIONS_OLD_APP="/Applications/AnzuEditor.app"

if [ -w "/Applications" ]; then
    OUT_APP="/Applications/${BUNDLE_NAME}.app"
else
    OUT_APP="/tmp/${BUNDLE_NAME}.app"
fi

CONTENTS="$OUT_APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

# v3.25.3: 起動中のアプリを強制終了 (pkill) すると未保存の編集が消えるため、
# 通常の「終了」を依頼し (保存確認ダイアログが出る)、終了しなければ中止する
quit_app_gracefully() {
    local proc="$1" app_name="$2"
    if pgrep -x "$proc" >/dev/null 2>&1; then
        echo "  -> 起動中の ${app_name} に終了を依頼しています (未保存の内容があれば保存を確認します)..."
        osascript -e "tell application \"${app_name}\" to quit" >/dev/null 2>&1 || true
        for _ in $(seq 1 60); do
            pgrep -x "$proc" >/dev/null 2>&1 || return 0
            sleep 0.5
        done
        echo "エラー: ${app_name} が終了しませんでした。保存してから終了し、もう一度実行してください。"
        exit 1
    fi
}

quit_app_gracefully "$EXEC_NAME" "$BUNDLE_NAME"
rm -rf "$OUT_APP"

# 旧名 (AnzuEditor.app) やローカル重複を自動クリーンアップ
if [ -d "$LOCAL_OLD_APP" ]; then
    "$LSREGISTER" -u "$LOCAL_OLD_APP" 2>/dev/null || true
    rm -rf "$LOCAL_OLD_APP"
fi
if [ "$OUT_APP" != "$LOCAL_NEW_APP" ] && [ -d "$LOCAL_NEW_APP" ]; then
    "$LSREGISTER" -u "$LOCAL_NEW_APP" 2>/dev/null || true
    rm -rf "$LOCAL_NEW_APP"
fi
if [ -w "/Applications" ] && [ -d "$APPLICATIONS_OLD_APP" ]; then
    "$LSREGISTER" -u "$APPLICATIONS_OLD_APP" 2>/dev/null || true
    rm -rf "$APPLICATIONS_OLD_APP"
fi

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "[1/3] アプリアイコン(.icns)を生成中..."
ICONSET_DIR="/private/tmp/AnzuIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
swiftc -swift-version 5 -O IconGenerator.swift -framework Cocoa -o /private/tmp/anzu_icongen
/private/tmp/anzu_icongen "/private/tmp/anzu_1024.png"

for sz in 16 32 128 256 512; do
    sips -z $sz $sz "/private/tmp/anzu_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z $sz2 $sz2 "/private/tmp/anzu_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
if ! iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns" 2>/dev/null; then
    sips -s format icns "$ICONSET_DIR/icon_256x256.png" --out "$RES_DIR/AppIcon.icns" >/dev/null 2>&1 || true
fi
rm -rf "$ICONSET_DIR" /private/tmp/anzu_icongen /private/tmp/anzu_1024.png 2>/dev/null || true

echo "[2/4] Rust 並列 Grep エンジン (libanzu_grep_core.a) を確認中..."
RUST_LIB="RustGrepCore/libanzu_grep_core.a"
CARGO_BIN=""
if command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
fi

if [ -n "$CARGO_BIN" ] && [ -f "RustGrepCore/Cargo.toml" ]; then
    if [ ! -f "$RUST_LIB" ] || [ "RustGrepCore/src/lib.rs" -nt "$RUST_LIB" ] || [ "RustGrepCore/Cargo.toml" -nt "$RUST_LIB" ]; then
        echo "  -> RustGrepCore をリリースビルド中..."
        "$CARGO_BIN" build --release --manifest-path RustGrepCore/Cargo.toml
        cp -f "RustGrepCore/target/release/libanzu_grep_core.a" "$RUST_LIB"
    fi
fi

if [ ! -f "$RUST_LIB" ]; then
    echo "エラー: $RUST_LIB が見つかりません。Rust (cargo) をインストールしてビルドしてください。"
    exit 1
fi

echo "[3/4] Anzu Editor ネイティブ本体を最適化コンパイル中 (-Osize -wmo + Rustリンク)..."
swiftc -swift-version 5 -Osize -whole-module-optimization \
    -import-objc-header RustGrepCore/anzu_grep_core.h \
    -Xlinker -dead_strip \
    Sources/Models.swift \
    Sources/SearchAndMacro.swift \
    Sources/EditorViews.swift \
    Sources/CSVTableView.swift \
    Sources/SyntaxAndMarkdown.swift \
    Sources/DevUtilityWindow.swift \
    Sources/SakuraDialogs.swift \
    Sources/MainWindowController.swift \
    Sources/main.swift \
    "$RUST_LIB" \
    -framework Cocoa \
    -framework WebKit \
    -o "$MACOS_DIR/$EXEC_NAME"

strip -x "$MACOS_DIR/$EXEC_NAME" 2>/dev/null || true

echo "[4/4] パッケージ構成(CSV/TSV・テキスト関連付け対応)と署名を実行中..."
cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AnzuEditor</string>
    <key>CFBundleIdentifier</key>
    <string>jp.anzueditor.mac</string>
    <key>CFBundleName</key>
    <string>Anzu Editor</string>
    <key>CFBundleDisplayName</key>
    <string>Anzu Editor</string>
    <key>CFBundleVersion</key>
    <string>3.25.5</string>
    <key>CFBundleShortVersionString</key>
    <string>3.25.5</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Text &amp; CSV Document</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.text</string>
                <string>public.plain-text</string>
                <string>public.comma-separated-values-text</string>
                <string>public.tab-separated-values-text</string>
                <string>public.source-code</string>
                <string>public.script</string>
                <string>public.data</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

xattr -cr "$OUT_APP" 2>/dev/null || true
if [ -f "AnzuEditor_Help.html" ]; then
    cp -f "AnzuEditor_Help.html" "$RES_DIR/AnzuEditor_Help.html"
fi
codesign --force --deep --sign - "$OUT_APP" 2>/dev/null || true
touch "$OUT_APP"
"$LSREGISTER" -f "$OUT_APP" 2>/dev/null || true

echo ""
echo "ビルド完了: $OUT_APP (v3.25.5) を更新しました。"
if [ -z "${NO_OPEN:-}" ]; then
    open "$OUT_APP" 2>/dev/null || true
fi
