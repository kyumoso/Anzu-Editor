
// 大きなファイルでの入力の速さを、本物の画面を使って測る。run.sh から main.swift の末尾に連結してコンパイルする。
func log(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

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

    #if CHECK
    /// 自動字下げ、閉じ括弧、コメントの切替を、本物のエディタで確かめる
    private func checkCodeEditing(_ wc: MainWindowController, _ expect: (Bool, String) -> Void) {
        func open(_ ext: String, _ text: String) -> AnzuTextView {
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_code_\(UUID().uuidString).\(ext)")
            try! text.write(to: url, atomically: true, encoding: .utf8)
            wc.openFile(url: url, jumpLine: nil)
            return wc.currentEditor
        }
        func expectText(_ tv: AnzuTextView, _ want: String, _ what: String) {
            expect(tv.string == want, "\(what): \(tv.string.debugDescription)")
        }
        let anywhere = NSRange(location: NSNotFound, length: 0)

        let java = "class A {\r\n    void b() {\r\n    }\r\n}\r\n"
        var tv = open("java", java)
        tv.setSelectedRange(NSRange(location: (java as NSString).range(of: "b() {").location + 5, length: 0))
        tv.insertNewline(nil)
        tv.insertText("if (x) {", replacementRange: anywhere)
        tv.insertNewline(nil)
        tv.insertText("y();", replacementRange: anywhere)
        tv.insertNewline(nil)
        tv.insertText("}", replacementRange: anywhere)
        expectText(tv, "class A {\r\n    void b() {\r\n        if (x) {\r\n            y();\r\n        }\r\n    }\r\n}\r\n", "自動字下げ")
        while tv.undoManager?.canUndo == true { tv.undoManager?.undo() }
        expectText(tv, java, "自動字下げの取り消し")

        tv.setSelectedRange((java as NSString).range(of: "    void b() {\r\n    }\r\n"))
        wc.toggleCommentAction()
        expectText(tv, "class A {\r\n    // void b() {\r\n    // }\r\n}\r\n", "コメントの切替")
        wc.toggleCommentAction()
        expectText(tv, java, "コメントを外す")
        tv.undoManager?.undo()
        tv.undoManager?.undo()
        expectText(tv, java, "コメントの切替の取り消し")

        tv = open("txt", "  a {")
        tv.setSelectedRange(NSRange(location: 5, length: 0))
        tv.insertNewline(nil)
        expectText(tv, "  a {\n", "テキストは字下げしない")
        PreferencesManager.shared.autoIndentsNewline = false
        tv = open("jsx", "  <p>")
        tv.setSelectedRange(NSRange(location: 5, length: 0))
        tv.insertNewline(nil)
        expectText(tv, "  <p>\n", "自動字下げをオフにしたとき")
        PreferencesManager.shared.autoIndentsNewline = true
        for t in wc.tabs { t.markSaved() }
        log("  自動字下げとコメント: 確認済み")
    }

    /// 画面の見た目を後から目で確かめられるよう、小さな画像をログに残す (「SNAPSHOT 名前 base64」の 1 行)
    private func snapshot(_ window: NSWindow?, _ name: String) {
        settle(0.3)
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return }
        log("SNAPSHOT \(name) \(data.base64EncodedString())")
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view = view else { return nil }
        if let t = view as? NSTableView { return t }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    /// CSV の列の色が、編集や検索結果の強調と合っているか
    private func checkRainbow(_ wc: MainWindowController, _ expect: (Bool, String) -> Void) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_rainbow.csv")
        try! "a,\"b,c\",d\r\n1,2,3\r\n".write(to: url, atomically: true, encoding: .utf8)
        wc.openFile(url: url, jumpLine: nil)
        let tv = wc.currentEditor
        guard let lm = tv.layoutManager as? FixedLineLayoutManager, let palette = lm.rainbow?.palette else { expect(false, "CSV の色分けがない"); return }
        func column(at index: Int) -> Int? {
            var range = NSRange(location: 0, length: tv.textStorage!.length)
            let color = lm.layoutManager(lm, shouldUseTemporaryAttributes: [:], forDrawingToScreen: true, atCharacterIndex: index, effectiveRange: &range)?[.foregroundColor] as? NSColor
            expect(NSLocationInRange(index, range), "色の範囲 \(index) \(range)")
            return color.flatMap { palette.firstIndex(of: $0) }
        }
        func columns(_ text: String) -> [Int?] { (0..<(text as NSString).length).map { column(at: $0) } }
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        expect(columns("a,\"b,c\",d") == [0, 0, 1, 1, 1, 1, 1, 1, 2], "列の色: \(columns("a,\"b,c\",d"))")
        expect(column(at: 13) == 1, "2 行目の列の色")
        snapshot(wc.window, "csv")
        // 引用符を消すと、同じ行の後ろの列も変わる
        tv.insertText("", replacementRange: NSRange(location: 2, length: 1))
        expect(columns("a,b,") == [0, 0, 1, 1] && column(at: 4) == 2, "編集後の列の色")
        // 検索結果の色は列の色より優先する
        SearchState.shared.config.query = "2"
        SearchState.shared.config.matchMode = .normal
        tv.onFunctionKeyPressed?(5, [])
        expect(column(at: 12) == nil, "検索結果の色")
        SearchState.shared.config.query = ""
        tv.onFunctionKeyPressed?(5, [])
        wc.activeTab.markSaved()
        log("  CSV の列の色: 確認済み")
    }

    /// 列ごとに色が付く CSV も、普通のテキストと同じくらいの時間で開けるか
    private func checkOpenSpeed(_ wc: MainWindowController, _ expect: (Bool, String) -> Void) {
        for (content, ext, freshStart) in [("txt", "txt", true), ("csv", "csv", true), ("csv", "log", true), ("csv", "txt", true), ("txt", "csv", true), ("csv", "csv", false)] {
            if freshStart { wc.newTabAction() }
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_open_\(content)_\(freshStart).\(ext)")
            try! makeText(bytes: 1_000_000, ext: content).write(to: url, atomically: true, encoding: .utf8)
            let open = clock {
                wc.openFile(url: url, jumpLine: nil)
                wc.window?.displayIfNeeded()
                CATransaction.flush()
            }.1
            let tv = wc.currentEditor
            let recolor = clock { tv.onFunctionKeyPressed?(5, []) }.1
            let end = clock {
                tv.scrollRangeToVisible(NSRange(location: (tv.string as NSString).length, length: 0))
                wc.window?.displayIfNeeded()
                CATransaction.flush()
            }.1
            log(String(format: "  1MB の %@ を .%@ で開く (%@): %.0f ms / 色付けのやり直し %.0f ms / 末尾へ移動 %.0f ms", content, ext, freshStart ? "空のタブから" : "続けて", open, recolor, end))
        }
        // 一番時間のかかっている処理を調べる。計測の開始に時間がかかるので、その間タブの切り替えを繰り返す
        guard let csv = wc.tabs.firstIndex(where: { $0.title == "anzu_open_csv_true.csv" }) else { return }
        let report = NSTemporaryDirectory() + "anzu_sample.txt"
        let profile = Process()
        profile.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        profile.arguments = ["-n", "/usr/bin/sample", "\(ProcessInfo.processInfo.processIdentifier)", "10", "5", "-mayDie", "-file", report]
        guard (try? profile.run()) != nil else { return }
        let started = Date()
        while profile.isRunning && Date().timeIntervalSince(started) < 90 {
            for i in [csv - 1, csv] {
                wc.selectTab(at: i)
                wc.window?.displayIfNeeded()
                CATransaction.flush()
            }
        }
        var shown = 0
        for line in ((try? String(contentsOfFile: report, encoding: .utf8)) ?? "").components(separatedBy: "\n") {
            guard let r = line.range(of: "[0-9]+ ", options: .regularExpression), let count = Int(line[r].dropLast()), count >= 30, line.contains("+") else { continue }
            log("PROFILE " + line.prefix(260))
            shown += 1
            if shown > 600 || line.contains("NSEventThread") { break }
        }
    }

    private let sampleJava = """
    package sample;

    /** 注文を扱うサービス。
     *  複数行のコメント */
    @Service
    public class OrderService {
        private final String url = "https://example.com"; // 接続先

        @Override
        public List<Order> find(String id, int limit) {
            for (int i = 0; i < limit; i++) {
                if (id == null) { return null; }
            }
            return repository.find('a', id);
        }
    }

    """

    /// フォルダのファイル一覧
    private func checkSidebar(_ wc: MainWindowController, _ expect: (Bool, String) -> Void) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_folder_\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
        for name in ["README.md", "src/A.java"] { try! sampleJava.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        wc.openDroppedFileURLs([folder])
        settle(0.2)
        func sidebar(in view: NSView?) -> FolderSidebarView? {
            guard let view = view else { return nil }
            return view as? FolderSidebarView ?? view.subviews.lazy.compactMap { sidebar(in: $0) }.first
        }
        let bar = sidebar(in: wc.window?.contentView)
        let list = table(in: bar)
        expect(wc.sidebarVisible && bar?.isHidden == false, "一覧の表示")
        expect(list?.numberOfRows == 2, "一覧の行数: \(list?.numberOfRows ?? -1)")
        let editorLeft = wc.currentEditor.convert(NSPoint.zero, to: nil).x
        expect(editorLeft > (bar?.frame.maxX ?? 9999), "エディタが一覧に重なっている: \(editorLeft)")
        // 開いたファイルの場所まで一覧が開き、選ばれる
        wc.openFile(url: folder.appendingPathComponent("src/A.java"), jumpLine: nil)
        expect(list?.numberOfRows == 3 && list?.selectedRow == 1, "開いたファイルの選択: \(list?.numberOfRows ?? -1) \(list?.selectedRow ?? -1)")
        snapshot(wc.window, "sidebar")
        try! "y".write(to: folder.appendingPathComponent("src/B.java"), atomically: true, encoding: .utf8)
        bar?.refresh()
        expect(list?.numberOfRows == 4 && list?.selectedRow == 1, "増えたファイル: \(list?.numberOfRows ?? -1) \(list?.selectedRow ?? -1)")
        wc.toggleSidebarAction()
        expect(bar?.isHidden == true && wc.currentEditor.convert(NSPoint.zero, to: nil).x < editorLeft, "一覧を閉じた後の配置")
        log("  フォルダのファイル一覧: 確認済み")
    }

    /// 2 つのタブの比較
    private func checkComparison(_ wc: MainWindowController, _ expect: (Bool, String) -> Void) {
        for (name, text) in [("anzu_left.txt", "a\nb\nc\n"), ("anzu_right.txt", "a\nB\nc\nd\n")] {
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
            try! text.write(to: url, atomically: true, encoding: .utf8)
            wc.openFile(url: url, jumpLine: nil)
        }
        wc.compareFilesAction()
        settle(0.6)
        let win = DiffWindowController.comparison.window
        let rows = table(in: win?.contentView)
        expect(win?.title == "比較 — anzu_left.txt と anzu_right.txt", "比較の題名: \(win?.title ?? "")")
        // a / b→B / c / +d / 末尾の空行
        expect(rows?.numberOfRows == 5, "比較の行数: \(rows?.numberOfRows ?? -1)")
        func popups(in view: NSView?) -> [NSPopUpButton] { (view?.subviews ?? []).flatMap { ($0 as? NSPopUpButton).map { [$0] } ?? popups(in: $0) } }
        let names = popups(in: win?.contentView).map { $0.titleOfSelectedItem ?? "" }
        expect(names == ["anzu_left.txt", "anzu_right.txt"], "比べる相手の表示: \(names)")
        snapshot(win, "compare")
        // 右のタブを直すと、自動で同じになる
        wc.currentEditor.replaceAllPreservingUndo("a\nb\nc\n")
        settle(1.0)
        expect(rows?.numberOfRows == 0, "同じにした後の行数: \(rows?.numberOfRows ?? -1)")
        // 比べていたタブを閉じても落ちない
        for t in wc.tabs { t.markSaved() }
        wc.closeCurrentTabAction()
        settle(0.6)
        DiffWindowController.comparison.closeWindow()
        log("  2つのファイルの比較: 確認済み")
    }

    /// 変わった行だけを更新した結果が、全体を作り直した結果と同じかを確かめる
    func check() {
        guard let wc = AppDelegate.shared?.windowControllers.first else { log("no window"); exit(1) }
        PreferencesManager.shared.autoOpenCSVViewer = false
        var failures = 0
        func expect(_ ok: Bool, _ what: String) { if !ok { failures += 1; log("  NG: \(what)") } }
        // 毎回同じ編集になるよう、乱数は固定の種から作る
        var seed: UInt64 = 20261223
        func random() -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33)
        }
        let pieces = ["a", "あ", "\n", "\r\n", "\r", "\"", "(", ")", "「」", "<b>", "-->", "<!--", "// x", "/*", "*/", "`", "\"\"\"", "https://example.com/a", ",", "\t", "one\ntwo\r\nthree\n", "return", "😀", "[l](u)", "`c`"]
        for ext in ["txt", "csv", "swift", "java", "tsx", "html", "md"] {
            for size in [3_000, 70_000] {
                for query in ["", "return", "a.?\\n"] {
                    SearchState.shared.config.query = query
                    SearchState.shared.config.matchMode = query.contains("\\") ? .regex : .normal
                    SearchState.shared.config.highlightAll = true
                    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_check_\(size)_\(query.count).\(ext)")
                    let base = makeText(bytes: size, ext: ext == "csv" ? "csv" : "txt")
                    try! (ext == "html" ? "<p class=\"x\">\n" + base + "</p>\n" : base).write(to: url, atomically: true, encoding: .utf8)
                    wc.openFile(url: url, jumpLine: nil)
                    let tv = wc.currentEditor
                    let storage = tv.textStorage!
                    let name = "\(ext) \(size) [\(query)]"
                    for step in 0..<25 {
                        let len = storage.length
                        if step % 8 == 7 {
                            tv.undoManager?.undo()
                        } else {
                            let loc = step % 3 == 0 ? min(len, 40 + random() % 200) : random() % (len + 1)
                            let del = step % 4 == 0 ? min(len - loc, random() % 120) : 0
                            tv.setSelectedRange(NSRange(location: loc, length: 0))
                            tv.breakUndoCoalescing()
                            tv.insertText(pieces[random() % pieces.count], replacementRange: NSRange(location: loc, length: del))
                        }
                        let live = tv.string
                        var fresh = LineIndex()
                        fresh.update(text: live as NSString, editedRange: NSRange(location: 0, length: storage.length), delta: storage.length)
                        expect(fresh.starts == tv.textTracker.lineIndex.starts, "\(name) \(step): 行の索引")
                        expect(fresh.lineEnding == tv.textTracker.lineIndex.lineEnding, "\(name) \(step): 改行コード")
                        expect(LineEndingOption.detectIfAny(in: live) == fresh.lineEnding, "\(name) \(step): 改行コードの判定")
                        if step % 5 == 0 {
                            expect(wc.activeTab.text == live, "\(name) \(step): タブの本文")
                            expect(wc.activeTab.isDirty == (live != wc.activeTab.savedText), "\(name) \(step): 未保存の印")
                        }
                        if step % 6 == 5 {
                            settle(0.5)
                            let partial = NSAttributedString(attributedString: storage)
                            tv.onFunctionKeyPressed?(5, [])
                            var at = 0
                            var same = true
                            while same && at < partial.length {
                                var r1 = NSRange(), r2 = NSRange()
                                let a = partial.attributes(at: at, effectiveRange: &r1), b = storage.attributes(at: at, effectiveRange: &r2)
                                if !(a as NSDictionary).isEqual(to: b) {
                                    same = false
                                    let ctx = (live as NSString).substring(with: NSRange(location: max(0, at - 10), length: min(20, partial.length - max(0, at - 10))))
                                    expect(false, "\(name) \(step): 色付け at \(at) \(ctx.debugDescription) \(a.keys.count) \(b.keys.count)")
                                }
                                at = min(NSMaxRange(r1), NSMaxRange(r2))
                            }
                        }
                    }
                    let edited = tv.string
                    wc.newTabAction()
                    wc.selectTab(at: wc.tabs.count - 2)
                    expect(wc.currentEditor.string == edited, "\(name): タブを切り替えて戻った後の本文")
                    // 元に戻し切ると未保存の印が消える
                    while tv.undoManager?.canUndo == true { tv.undoManager?.undo() }
                    expect(tv.string == wc.activeTab.savedText && !wc.activeTab.isDirty, "\(name): すべて取り消した後")
                    for t in wc.tabs { t.markSaved() }
                }
            }
            log("  \(ext): 確認済み")
        }
        SearchState.shared.config.query = ""
        checkCodeEditing(wc, expect)
        checkComparison(wc, expect)
        checkSidebar(wc, expect)
        checkRainbow(wc, expect)
        checkOpenSpeed(wc, expect)
        log(failures == 0 ? "すべて一致" : "\(failures) 件の不一致")
        exit(failures == 0 ? 0 : 1)
    }
    #endif

    func run() {
        // 引数で渡すと AppKit がファイルとして開こうとするため、環境変数で受け取る
        let cases = (ProcessInfo.processInfo.environment["CASES"] ?? "").components(separatedBy: " ")
        #if CHECK
        if cases == ["check"] { check() }
        #endif
        guard let wc = AppDelegate.shared?.windowControllers.first else { log("no window"); exit(1) }
        PreferencesManager.shared.autoOpenCSVViewer = false
        settle(1)
        for c in cases {
            let parts = c.components(separatedBy: ":")
            guard parts.count == 2, let mb = Int(parts[0]) else { log("指定が正しくありません: \(c)"); exit(1) }
            let ext = parts[1]
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anzu_bench_\(mb).\(ext)")
            try! makeText(bytes: mb * 1_000_000, ext: ext).write(to: url, atomically: true, encoding: .utf8)
            log("== \(mb)MB .\(ext)")
            let open = clock { wc.openFile(url: url, jumpLine: nil); wc.window?.displayIfNeeded(); CATransaction.flush() }.1
            log(String(format: "  開く: %.0f ms", open))
            let tv = wc.currentEditor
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
                let reps = name == "末尾(初回)" ? 1 : 10
                var times: [Double] = []
                for i in 0..<reps {
                    times.append(keystroke(wc, i % 2 == 0 ? "a" : "あ"))
                    // 1 文字に数秒かかる版でも、計測が長くなりすぎないようにする
                    if times.reduce(0, +) > 6000 { break }
                    settle(0.02)
                }
                let sorted = times.sorted()
                log(String(format: "  %@: 1文字 中央値 %.1f ms / 最大 %.1f ms (移動 %.0f ms)", name, sorted[sorted.count / 2], sorted.last!, move))
            }
            tv.undoManager?.removeAllActions()
            wc.activeTab.markSaved()
        }
        exit(0)
    }
}

final class BenchDelegateHook {
    static func start() {
        // DispatchQueue.main から始めると、待っている間 (settle) にアプリ側の DispatchQueue.main の処理が動かない
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in TypingBenchmark().run() }
    }
}
BenchDelegateHook.start()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
