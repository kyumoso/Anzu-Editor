#!/bin/bash
set -e

cd "$(dirname "$0")"

VERSION="3.28.0"
MIN_MACOS="13.0"

# v3.26.0: 配布用ビルド (GitHub Actions が使用)。
#   ANZU_DIST_DIR=<出力先> ANZU_ARCHS="arm64 x86_64" ./build_anzu.command
# 指定すると /Applications には触れず、起動中のアプリの終了や旧版の整理、LaunchServices への登録も行わない。
DIST_DIR="${ANZU_DIST_DIR:-}"
ARCHS="${ANZU_ARCHS:-$(uname -m)}"
export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"

echo "========================================================"
echo "  Anzu Editor v${VERSION} ビルド開始 (Liquid Glass & 開発ユーティリティ搭載)"
echo "========================================================"

BUNDLE_NAME="Anzu Editor"
EXEC_NAME="AnzuEditor"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

LOCAL_NEW_APP="$(pwd)/${BUNDLE_NAME}.app"
LOCAL_OLD_APP="$(pwd)/AnzuEditor.app"
APPLICATIONS_OLD_APP="/Applications/AnzuEditor.app"

if [ -n "$DIST_DIR" ]; then
    mkdir -p "$DIST_DIR"
    OUT_APP="$(cd "$DIST_DIR" && pwd)/${BUNDLE_NAME}.app"
elif [ -w "/Applications" ]; then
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

if [ -z "$DIST_DIR" ]; then
    quit_app_gracefully "$EXEC_NAME" "$BUNDLE_NAME"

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
fi
rm -rf "$OUT_APP"

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "[1/3] アプリアイコン(.icns)を生成中..."
ICONSET_DIR="/private/tmp/AnzuIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
# v3.27.1: 元の画像は 1024x1024 (絵柄は中央の 824x824、外側は透明)
ICON_SRC="Assets/AppIcon.png"

for sz in 16 32 128 256 512; do
    sips -z $sz $sz "$ICON_SRC" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z $sz2 $sz2 "$ICON_SRC" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
if ! iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns" 2>/dev/null; then
    sips -s format icns "$ICONSET_DIR/icon_256x256.png" --out "$RES_DIR/AppIcon.icns" >/dev/null 2>&1 || true
fi
rm -rf "$ICONSET_DIR" 2>/dev/null || true

echo "[2/4] Rust 並列 Grep エンジン (libanzu_grep_core.a) を確認中..."
CARGO_BIN=""
if command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
fi

RUST_LIB="RustGrepCore/libanzu_grep_core.a"
if [ -n "$DIST_DIR" ]; then
    # 配布用は CPU ごとにビルドし、次の手順でそれぞれの本体とリンクする
    # (--target をまとめて渡すと、cargo が全 CPU 分を並列にコンパイルする)
    RUST_TARGETS=()
    for arch in $ARCHS; do
        RUST_TARGETS+=(--target "${arch/arm64/aarch64}-apple-darwin")
    done
    "$CARGO_BIN" build --release --manifest-path RustGrepCore/Cargo.toml "${RUST_TARGETS[@]}"
else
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
fi

echo "[3/4] Anzu Editor ネイティブ本体を最適化コンパイル中 (-Osize -wmo + Rustリンク)..."
BIN_DIR="$(mktemp -d)"
SWIFTC_PIDS=()
# 複数の CPU 向けは同時にコンパイルする
for arch in $ARCHS; do
    ARCH_RUST_LIB="$RUST_LIB"
    if [ -n "$DIST_DIR" ]; then
        ARCH_RUST_LIB="RustGrepCore/target/${arch/arm64/aarch64}-apple-darwin/release/libanzu_grep_core.a"
    fi
    swiftc -swift-version 5 -Osize -whole-module-optimization \
        -target "${arch}-apple-macos${MIN_MACOS}" \
        -import-objc-header RustGrepCore/anzu_grep_core.h \
        -Xlinker -dead_strip \
        Sources/Models.swift \
        Sources/TextTracker.swift \
        Sources/CodeLanguage.swift \
        Sources/SearchAndMacro.swift \
        Sources/EditorViews.swift \
        Sources/CSVTableView.swift \
        Sources/SyntaxAndMarkdown.swift \
        Sources/DevUtilityWindow.swift \
        Sources/SakuraDialogs.swift \
        Sources/LineDiff.swift \
        Sources/DiffWindow.swift \
        Sources/FileTree.swift \
        Sources/FolderSidebar.swift \
        Sources/PrintSupport.swift \
        Sources/MainWindowController.swift \
        Sources/Updater.swift \
        Sources/UpdateController.swift \
        Sources/SessionStore.swift \
        Sources/SessionController.swift \
        Sources/main.swift \
        "$ARCH_RUST_LIB" \
        -framework Cocoa \
        -framework WebKit \
        -o "$BIN_DIR/$arch" &
    SWIFTC_PIDS+=($!)
done
for pid in "${SWIFTC_PIDS[@]}"; do
    wait "$pid"  # どれかが失敗したら set -e で中止する
done
lipo -create "$BIN_DIR"/* -output "$MACOS_DIR/$EXEC_NAME"
rm -rf "$BIN_DIR"

strip -x "$MACOS_DIR/$EXEC_NAME" 2>/dev/null || true

echo "[4/4] パッケージ構成(CSV/TSV・テキスト関連付け対応)と署名を実行中..."
cat > "$CONTENTS/Info.plist" << EOF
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
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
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

if [ -n "$DIST_DIR" ]; then
    echo "配布用ビルド完了: $OUT_APP (v${VERSION}, ${ARCHS})"
    exit 0
fi

"$LSREGISTER" -f "$OUT_APP" 2>/dev/null || true

echo ""
echo "ビルド完了: $OUT_APP (v${VERSION}) を更新しました。"
if [ -z "${NO_OPEN:-}" ]; then
    open "$OUT_APP" 2>/dev/null || true
fi
