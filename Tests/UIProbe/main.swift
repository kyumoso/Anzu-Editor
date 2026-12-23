import Cocoa
func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func find<T: NSView>(_ t: T.Type, _ v: NSView) -> [T] { (v as? T).map { [$0] } ?? [] + v.subviews.flatMap { find(t, $0) } }
func shot(_ name: String, _ w: NSWindow) {
    w.displayIfNeeded()
    let v = w.contentView!
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let b = Array(rep.representation(using: .png, properties: [:])!.base64EncodedString())
    for i in stride(from: 0, to: b.count, by: 3000) { print("SHOT \(name) \(String(b[i..<min(b.count, i+3000)]))") }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
PreferencesManager.shared.grepContextLines = 2
let dir = URL(fileURLWithPath: "/tmp/probe"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
try! "import java.util.List;\n\npublic class OrderService {\n    // 注文を合計する\n    int total(List<Order> orders) {\n        int sum = 0;\n        for (Order o : orders) {\n            sum += o.price();\n        }\n        return sum;\n    }\n}\n".write(to: dir.appendingPathComponent("OrderService.java"), atomically: true, encoding: .utf8)
try! "# メモ\n\n合計の計算は price を使う。\n税は別に足す。\n".write(to: dir.appendingPathComponent("memo.md"), atomically: true, encoding: .utf8)
let wc = MainWindowController(initialTab: nil)
wc.showWindow(nil); pump(1)
let dlg = SearchCenterWindowController.shared
dlg.present(tab: .grep, initialQuery: "price", currentFolder: "/tmp/probe"); pump(1)
shot("dialog", dlg.window!)
let popups = find(NSPopUpButton.self, dlg.window!.contentView!)
let ctx = popups.first { $0.itemTitles.first == "なし" }!
print("CTX selected=\(ctx.titleOfSelectedItem ?? "") enabled=\(ctx.isEnabled)")
dlg.window!.orderOut(nil)
var cfg = SearchState.shared.config
cfg.grepFileMask = "*.java;*.md"
wc.startStreamingGrep(config: cfg, doReplace: false); pump(2)
let tv = find(AnzuTextView.self, wc.window!.contentView!).first!
print("RESULT-BEGIN\n\(tv.string)\nRESULT-END")
shot("result", wc.window!)
let r = (tv.string as NSString).range(of: "return sum")
print("HAS-CONTEXT \(r.location != NSNotFound)")
tv.setSelectedRange((tv.string as NSString).range(of: "for (Order"))
tv.onDoubleClickLine?(); pump(1)
let ns = tv.string as NSString
let loc = tv.selectedRange().location
print("JUMPED line=\(ns.substring(to: loc).components(separatedBy: "\n").count) text=\(ns.substring(with: ns.lineRange(for: NSRange(location: loc, length: 0)))) isJava=\(tv.string.hasPrefix("import java"))")
exit(0)
