
// 大きなファイルでの入力の速さを、本物の画面を使って測る。run.sh から main.swift の末尾に連結してコンパイルする。
final class TypingBenchmark {
    private func makeText(bytes: Int, ext: String) -> String {
        var out = ""
        out.reserveCapacity(bytes + 200)
        var n = 0
        while out.utf8.count < bytes {
            n += 1
            switch ext {
            case "csv": out += "\(n),\"株式会社サンプル\",tokyo,\(n * 37 % 9973),2026-12-23,\"備考, 引用符つき\"\n"
            case "log": out += "2026-12-23 10:15:\(n % 60) INFO [worker-\(n % 8)] request id=\(n) path=\"/api/items/\(n % 977)\" 処理が完了しました\n"
            default: out += "\(n): これは入力速度を測るための行です。The quick brown fox (jumps) over the lazy dog.\n"
            }
        }
        return out
    }

    private func clock<T>(_ body: () -> T) -> (T, Double) {
        let t = CFAbsoluteTimeGetCurrent()
        let r = body()
        return (r, (CFAbsoluteTimeGetCurrent() - t) * 1000)
    }

    private func settle(_ sec: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: sec)) }

    /// 1 文字入れて、画面に出るまでの時間 (ミリ秒)
    private func keystroke(_ wc: MainWindowController, _ s: String) -> Double {
        let tv = wc.currentEditor
        return clock {
            tv.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
            wc.window?.displayIfNeeded()
            CATransaction.flush()
        }.1
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let args = CommandLine.arguments.dropFirst()
        let cases = args.isEmpty ? ["1:txt", "5:txt", "5:log", "5:csv", "20:txt"] : Array(args)
        guard let wc = AppDelegate.shared?.windowControllers.first else { print("no window"); exit(1) }
        PreferencesManager.shared.autoOpenCSVViewer = false
        settle(1)
        for c in cases {
            let parts = c.split(separator: ":")
            let mb = Int(parts[0])!, ext = String(parts[1])
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_bench_\(mb).\(ext)")
            try! makeText(bytes: mb * 1_000_000, ext: ext).write(to: url, atomically: true, encoding: .utf8)
            print("== \(mb)MB .\(ext)")
            let open = clock { wc.openFile(url: url, jumpLine: nil); wc.window?.displayIfNeeded(); CATransaction.flush() }.1
            print(String(format: "  開く: %.0f ms", open))
            let tv = wc.currentEditor
            #if PROFILE
            Prof.reset()
            #endif
            let len = { (tv.string as NSString).length }
            for (name, pos) in [("末尾(初回)", 1.0), ("末尾", 1.0), ("中央", 0.5), ("先頭", 0.0)] {
                var loc = Int(Double(len()) * pos)
                if pos == 0.5 { loc = (tv.string as NSString).lineRange(for: NSRange(location: loc, length: 0)).location + 5 }
                let move = clock {
                    tv.setSelectedRange(NSRange(location: loc, length: 0))
                    tv.scrollRangeToVisible(NSRange(location: loc, length: 0))
                    wc.window?.displayIfNeeded()
                    CATransaction.flush()
                }.1
                if name != "末尾(初回)" { settle(1.0); _ = keystroke(wc, "x"); settle(0.3) }
                #if PROFILE
                Prof.reset()
                #endif
                let reps = name == "末尾(初回)" ? 1 : 10
                var times: [Double] = []
                for i in 0..<reps {
                    times.append(keystroke(wc, i % 2 == 0 ? "a" : "あ"))
                    settle(0.02)
                }
                let sorted = times.sorted()
                print(String(format: "  %@: 1文字 中央値 %.1f ms / 最大 %.1f ms (移動 %.0f ms)", name, sorted[sorted.count / 2], sorted.last!, move))
                #if PROFILE
                Prof.report(reps: reps)
                #endif
            }
            #if PROFILE
            if mb == 5 && ext == "txt" { sampleTyping(wc) }
            computeComparison(tv)
            #endif
            tv.undoManager?.removeAllActions()
            wc.activeTab.markSaved()
        }
        fflush(stdout)
        exit(0)
    }

    #if PROFILE
    private func sampleTyping(_ wc: MainWindowController) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(getpid())", "5", "1", "-mayDie", "-file", "/tmp/anzu_sample.txt"]
        try? p.run()
        let end = Date(timeIntervalSinceNow: 6)
        while Date() < end { _ = keystroke(wc, "a") }
        p.waitUntilExit()
    }

    /// 文字の計算だけを抜き出して、今の Swift / 書き直した Swift / Rust を比べる
    private func computeComparison(_ tv: AnzuTextView) {
        let ns = tv.string as NSString
        let n = ns.length
        func med(_ f: () -> Void) -> Double { (0..<5).map { _ in clock(f).1 }.sorted()[2] }
        var buf = [unichar](repeating: 0, count: n)
        let copy = med { buf.withUnsafeMutableBufferPointer { ns.getCharacters($0.baseAddress!, range: NSRange(location: 0, length: n)) } }
        var c1 = 0
        let swiftFast = med { c1 = 0; buf.withUnsafeBufferPointer { for u in $0 where u == 0x0A { c1 &+= 1 } } }
        var c2 = 0
        let rust = med { c2 = Int(bench_count_lf(buf, buf.count)) }
        let now = med { tv.invalidateLineCache(); _ = tv.lineNumberAtUTF16Offset(n) }
        let str = tv.string
        let utf8 = med { _ = LineEndingOption.detectIfAny(in: str) }
        print(String(format: "  [計算だけの比較] 行の索引(現行) %.1f / 改行判定(現行) %.1f / 本文コピー %.1f / 改行走査 Swift書き直し %.2f / 改行走査 Rust %.2f ms (%d=%d)", now, utf8, copy, swiftFast, rust, c1, c2))
    }
    #endif
}

final class BenchDelegateHook {
    static func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { TypingBenchmark().run() }
    }
}
BenchDelegateHook.start()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
