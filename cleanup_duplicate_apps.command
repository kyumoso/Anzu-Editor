#!/bin/bash
set -e

cd "$(dirname "$0")"
BUILDER_DIR="$(pwd)"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

echo "========================================================"
echo "  Anzu Editor & MacMerge 重複アプリ整理・一本化ツール"
echo "========================================================"
echo ""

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

quit_app_gracefully "AnzuEditor" "Anzu Editor"
quit_app_gracefully "MacMerge" "MacMerge"

# 1. Anzu Editor.app (半角スペース入り) を /Applications へ確実に一本化
ANZU_LOCAL="${BUILDER_DIR}/Anzu Editor.app"
ANZU_DEST="/Applications/Anzu Editor.app"
ANZU_OLD_APPLICATIONS="/Applications/AnzuEditor.app"

if [ -d "$ANZU_LOCAL" ]; then
    echo "[更新] 最新ビルドを /Applications/Anzu Editor.app へ配置中..."
    rm -rf "$ANZU_DEST"
    ditto "$ANZU_LOCAL" "$ANZU_DEST"
    xattr -cr "$ANZU_DEST" 2>/dev/null || true
    codesign --force --deep --sign - "$ANZU_DEST" 2>/dev/null || true
    "$LSREGISTER" -u "$ANZU_LOCAL" 2>/dev/null || true
    rm -rf "$ANZU_LOCAL"
elif [ ! -d "$ANZU_DEST" ]; then
    echo "[ビルド] /Applications/Anzu Editor.app を最新ソースから生成中..."
    NO_OPEN=1 bash "${BUILDER_DIR}/build_anzu.command"
fi

# /Applications 内に旧名 (スペースなしの AnzuEditor.app) が残っていれば削除
if [ -d "$ANZU_OLD_APPLICATIONS" ]; then
    "$LSREGISTER" -u "$ANZU_OLD_APPLICATIONS" 2>/dev/null || true
    rm -rf "$ANZU_OLD_APPLICATIONS"
    echo "  - 旧名アプリを削除完了: $ANZU_OLD_APPLICATIONS"
fi

# 2. MacMerge.app (1語表記) を /Applications へ確実に一本化
MERGE_LOCAL="${BUILDER_DIR}/MacMerge.app"
MERGE_DEST="/Applications/MacMerge.app"

if [ -d "$MERGE_LOCAL" ]; then
    echo "[更新] 最新ビルドを /Applications/MacMerge.app へ配置中..."
    rm -rf "$MERGE_DEST"
    ditto "$MERGE_LOCAL" "$MERGE_DEST"
    xattr -cr "$MERGE_DEST" 2>/dev/null || true
    codesign --force --deep --sign - "$MERGE_DEST" 2>/dev/null || true
    "$LSREGISTER" -u "$MERGE_LOCAL" 2>/dev/null || true
    rm -rf "$MERGE_LOCAL"
elif [ ! -d "$MERGE_DEST" ] && [ -f "${BUILDER_DIR}/build_macmerge.command" ]; then
    # v3.25.3: build_macmerge.command はこのリポジトリにないため、存在するときだけ実行する
    # (以前は存在しないスクリプトを実行して set -e で途中終了し、整理処理が行われなかった)
    echo "[ビルド] /Applications/MacMerge.app を最新ソースから生成中..."
    NO_OPEN=1 bash "${BUILDER_DIR}/build_macmerge.command"
fi

echo ""
echo "[検索] 不要な重複 .app をスキャンして整理中..."
CLEANED_COUNT=0
STAMP="$(date +%Y%m%d_%H%M%S)"

move_or_remove_dup() {
    local target="$1"
    # /Applications 直下の正規版 2 つは絶対に保護
    if [ "$target" = "/Applications/Anzu Editor.app" ] || [ "$target" = "/Applications/MacMerge.app" ]; then
        return
    fi
    "$LSREGISTER" -u "$target" 2>/dev/null || true

    case "$target" in
        /private/tmp/*|/tmp/*|"${BUILDER_DIR}/"*)
            rm -rf "$target"
            echo "  - 削除完了 (作業用重複): $target"
            ;;
        *)
            local base
            base="$(basename "$target" .app)"
            local trash_dest="${HOME}/.Trash/${base}_old_${STAMP}_${CLEANED_COUNT}.app"
            mv "$target" "$trash_dest"
            echo "  - ゴミ箱へ移動: $target"
            ;;
    esac
    CLEANED_COUNT=$((CLEANED_COUNT + 1))
}

for SEARCH_DIR in "${HOME}/Downloads" "${HOME}/Desktop" "/private/tmp"; do
    if [ -d "$SEARCH_DIR" ]; then
        while IFS= read -r -d '' found_app; do
            move_or_remove_dup "$found_app"
        done < <(find "$SEARCH_DIR" -maxdepth 4 \( -iname "AnzuEditor*.app" -o -iname "Anzu Editor*.app" -o -iname "MacMerge*.app" -o -iname "Mac Merge*.app" \) -prune -print0 2>/dev/null)
    fi
done

echo ""
echo "[登録更新] macOS LaunchServices (このアプリケーションで開く) を再構築中..."
"$LSREGISTER" -r -domain local -domain user 2>/dev/null || true
if [ -d "/Applications/Anzu Editor.app" ]; then
    "$LSREGISTER" -f "/Applications/Anzu Editor.app" 2>/dev/null || true
fi
if [ -d "/Applications/MacMerge.app" ]; then
    "$LSREGISTER" -f "/Applications/MacMerge.app" 2>/dev/null || true
fi

echo ""
echo "========================================================"
echo "  整理完了: 重複アプリ ${CLEANED_COUNT} 個を整理しました"
echo "  残っている正規版:"
[ -d "/Applications/Anzu Editor.app" ] && echo "    - /Applications/Anzu Editor.app"
[ -d "/Applications/MacMerge.app" ]    && echo "    - /Applications/MacMerge.app"
exit 0
echo "========================================================"
