#!/bin/bash
# 入力の速さを測る:   Tests/TypingBenchmark/run.sh [5:txt 20:log ...]   (大きさMB:拡張子)
# 編集の結果を確かめる: Tests/TypingBenchmark/run.sh check
# 別の版を測る:       SRC=<その版の Sources> Tests/TypingBenchmark/run.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# -gt 0 ] || set -- 1:txt 5:txt 5:log 5:csv
SRC="${SRC:-Sources}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# 本物のアプリの起動部分だけを、計測用の起動処理に差し替える
cp -R "$SRC" "$WORK/Sources"
sed -i '' '/^let app = NSApplication.shared/,$d' "$WORK/Sources/main.swift"
cat Tests/TypingBenchmark/bench.swift >> "$WORK/Sources/main.swift"

FLAGS=()
if [ "$1" = check ]; then FLAGS=(-D CHECK); fi
cargo build --release --manifest-path RustGrepCore/Cargo.toml
swiftc -swift-version 5 -Osize -whole-module-optimization -target "$(uname -m)-apple-macos13.0" \
    -import-objc-header RustGrepCore/anzu_grep_core.h ${FLAGS[@]+"${FLAGS[@]}"} \
    "$WORK"/Sources/*.swift RustGrepCore/target/release/libanzu_grep_core.a \
    -framework Cocoa -framework WebKit -o "$WORK/typing_benchmark"
# 自動保存の控えや設定を、普段使っている Anzu Editor のものと分ける
mkdir -p "$WORK/home"
CFFIXED_USER_HOME="$WORK/home" CASES="$*" "$WORK/typing_benchmark"
