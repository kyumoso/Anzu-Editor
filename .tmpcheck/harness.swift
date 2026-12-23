setvbuf(stdout, nil, _IONBF, 0)
func all<T: NSView>(_ t: T.Type, _ v: NSView) -> [T] { (v as? T).map { [$0] } ?? [] + v.subviews.flatMap { all(t, $0) } }
var fails = 0
func check(_ n: String, _ ok: Bool, _ info: String = "") { print(ok ? "ok   \(n)" : "FAIL \(n)", info); if !ok { fails += 1 } }
func pump(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func shot(_ name: String, _ w: NSWindow) {
    let p = "/tmp/shot-\(name).png"
    let r = Process(); r.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); r.arguments = ["-x", "-o", "-l\(w.windowNumber)", p]
    try? r.run(); r.waitUntilExit()
    if !FileManager.default.fileExists(atPath: p) {
        let v = w.contentView!.superview!; let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p)); print("fallback", name)
    }
}
func runChecks() {
print("windows", delegate.windowControllers.count)
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let f = dir.appendingPathComponent("設定メモ.txt")
var src = (1...60).map { "\($0)行目: サーバー設定の説明 port=\(8000 + $0)" }
src[4] = "timeout = 30  # 秒"; src[30] = String(repeating: "とても長い行です。", count: 20) + "終わり"
try! src.joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
let wc = delegate.windowControllers[0]
wc.openFile(url: f, jumpLine: nil)
var e = src; e[4] = "timeout = 120  # 秒"; e[30] = String(repeating: "とても長い行です。", count: 20) + "おわり"
e.insert("# 追加した行 😀", at: 10); e.remove(at: 21); e[40] += "  "; e.insert("", at: 50)
wc.currentEditor.replaceAllPreservingUndo(e.joined(separator: "\n"))
wc.showUnsavedChangesAction(); pump(1)
let dw = DiffWindowController.shared.window!
let table = all(NSTableView.self, dw.contentView!)[0]
func labels() -> String { all(NSTextField.self, dw.contentView!).map(\.stringValue).filter { !$0.isEmpty }.joined(separator: " | ") }
let btn = { (t: String) in all(NSButton.self, dw.contentView!).first { $0.title == t }! }
print("labels:", labels(), "rows", table.numberOfRows)
check("差分あり", table.numberOfRows > 10)
shot("light", dw)
btn("次の変更").performClick(nil)
check("次の変更で移動", wc.currentEditor.currentCursorLineAndColumn().line == 5, "\(wc.currentEditor.currentCursorLineAndColumn())")
btn("次の変更").performClick(nil)
check("2 番目へ移動", wc.currentEditor.currentCursorLineAndColumn().line == 11, "\(wc.currentEditor.currentCursorLineAndColumn())")
btn("前の変更").performClick(nil); btn("前の変更").performClick(nil)
print("wrap to", wc.currentEditor.currentCursorLineAndColumn(), "sel", table.selectedRow)
let before = labels()
wc.currentEditor.setSelectedRange(NSRange(location: 0, length: 0)); wc.currentEditor.insertText("先頭に追加\n", replacementRange: NSRange(location: 0, length: 0)); pump(1)
check("編集で自動更新", labels() != before, labels())
btn("変更のない行も表示").performClick(nil); pump(1)
check("全行表示", table.numberOfRows >= 60, "\(table.numberOfRows)")
btn("変更のない行も表示").performClick(nil)
PreferencesManager.shared.toggleDarkMode(); pump(1); shot("dark", dw)
shot("main", wc.window!)
PreferencesManager.shared.toggleDarkMode(); pump(0.5)
wc.saveDocumentAction(); pump(1)
check("保存すると変更なし", labels().contains("変更なし") && table.numberOfRows == 0, labels()); shot("saved", dw)
let crlf = wc.currentEditor.string.replacingOccurrences(of: "\n", with: "\r\n")
wc.currentEditor.replaceAllPreservingUndo(crlf); pump(1)
check("改行コードだけ", labels().contains("LF → CRLF"), labels())
wc.currentEditor.undoManager?.undo(); pump(1)
wc.newTabAction(); pump(1); check("新規タブに追従", labels().contains("まだ編集していません"), labels())
wc.currentEditor.insertText("新しい文書", replacementRange: NSRange(location: 0, length: 0)); pump(1); check("未保存の文書", labels().contains("まだファイルに保存していません"), labels()); shot("new", dw)
wc.selectTab(at: 0); pump(1); check("タブ切替に追従", dw.title.contains("設定メモ"), dw.title + labels())
// 5MB
let bigText = (0..<90_000).map { "\($0): 大きなログの行 abcdefghijklmnopqrst" }.joined(separator: "\n")
let bf = dir.appendingPathComponent("big.txt"); try! bigText.write(to: bf, atomically: true, encoding: .utf8)
wc.openFile(url: bf, jumpLine: nil); pump(1)
wc.activeTab.text = bigText.replacingOccurrences(of: "9: ", with: "9：")
let t0 = Date(); var waited = 0.0
while table.numberOfRows == 0 && waited < 20 { pump(0.05); waited = Date().timeIntervalSince(t0) }
check("大きな文書 \(bigText.utf8.count) bytes", table.numberOfRows > 0 && waited < 5, "\(waited)s \(labels())")
wc.activeTab.markSaved(); pump(1)
for w in delegate.windowControllers { for t in w.tabs { t.markSaved() }; w.window?.close() }
pump(0.5); check("本体を閉じると差分も閉じる", !dw.isVisible)
print("fails", fails); exit(fails == 0 ? 0 : 1)
}
Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { _ in runChecks() }
app.run()
