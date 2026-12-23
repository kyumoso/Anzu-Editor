#!/bin/bash
# 使い方: Tests/TypingBenchmark/run.sh [5:txt 20:log ...]   (PROFILE=1 で処理ごとの内訳も出す)
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# -gt 0 ] || set -- 1:txt 5:txt 5:log 5:csv
WORK="$(mktemp -d)"
SRC="${SRC:-Sources}"
cp -R "$SRC" "$WORK/Sources"
sed -i '' '/^let app = NSApplication.shared/,$d' "$WORK/Sources/main.swift"
cat Tests/TypingBenchmark/bench.swift >> "$WORK/Sources/main.swift"
FLAGS=(); [ -f "$SRC/TextTracker.swift" ] && FLAGS=(-D CHECK); LIBS=(); HDR=RustGrepCore/anzu_grep_core.h
if [ -n "${PROFILE:-}" ]; then
    python3 Tests/TypingBenchmark/profile_inject.py "$WORK/Sources"
    cat > "$WORK/b.rs" <<'RS'
#[no_mangle]
pub unsafe extern "C" fn bench_count_lf(p: *const u16, n: usize) -> usize {
    std::slice::from_raw_parts(p, n).iter().filter(|&&u| u == 0x0A).count()
}
RS
    rustc --crate-type cdylib -C opt-level=3 "$WORK/b.rs" -o "$WORK/libbenchrs.dylib"
    cp RustGrepCore/anzu_grep_core.h "$WORK/h.h"; echo '#include <stddef.h>
size_t bench_count_lf(const unsigned short *p, size_t n);' >> "$WORK/h.h"; HDR="$WORK/h.h"
    FLAGS+=(-D PROFILE); LIBS=("$WORK/libbenchrs.dylib")
fi
cargo build --release --manifest-path RustGrepCore/Cargo.toml
swiftc -swift-version 5 -Osize -whole-module-optimization -target "$(uname -m)-apple-macos13.0" -import-objc-header "$HDR" ${FLAGS[@]+"${FLAGS[@]}"} \
    "$WORK"/Sources/*.swift RustGrepCore/target/release/libanzu_grep_core.a ${LIBS[@]+"${LIBS[@]}"} \
    -framework Cocoa -framework WebKit -o "$WORK/typing_benchmark"
"$WORK/typing_benchmark" "$@" || {
    lldb --batch -o run -k "bt 40" -k quit -- "$WORK/typing_benchmark" "$@"
    exit 1
}
