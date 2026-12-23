// Grep の「前後の行を表示」のテスト。本体の Sources (起動処理を除く) と一緒にコンパイルして実行する (build.yml を参照)。
import Cocoa

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    print(ok ? "ok   \(name)" : "FAIL \(name)\n\(detail())")
    if !ok { failures += 1 }
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent("anzu-grep-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

/// 1 つのファイルを Grep し、最後の集計行を除いた結果を返す
func grep(_ query: String, context: Int, style: GrepOutputStyle = .matchingLines, file: String) -> (usedRust: Bool, output: String) {
    var cfg = SearchConfiguration()
    cfg.query = query
    cfg.matchMode = .regex
    cfg.caseSensitive = true
    cfg.grepFolderPath = root.path
    cfg.grepFileMask = "*." + (file as NSString).pathExtension
    cfg.grepOutputStyle = style
    cfg.grepContextLines = context

    var out = ""
    var done = false
    SearchEngine.runGrepStreaming(config: cfg, doReplace: false, token: GrepJobToken()) { chunk, snap in
        out += chunk
        if !snap.isRunning { done = true }
    }
    let limit = Date().addingTimeInterval(20)
    while !done && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    check("\(file): 完了", done)
    let body = out.components(separatedBy: "\n").dropLast(2).joined(separator: "\n")
        // エンジンごとに違う表記 (一時フォルダの /private と、Shift-JIS の呼び名) はそろえて比べる
        .replacingOccurrences(of: "/private/var/", with: "/var/")
        .replacingOccurrences(of: "[\(TextEncodingOption.shiftJIS.rawValue)]", with: "[Shift-JIS]")
    return (SearchEngine.shouldUseRustEngine(config: cfg, doReplace: false), body)
}

func write(_ name: String, _ text: String, _ enc: TextEncodingOption = .utf8) -> String {
    let url = root.appendingPathComponent(name)
    try! enc.encode(string: text)!.write(to: url)
    return url.standardizedFileURL.path
}

// MARK: 2 つのエンジンの出力が同じこと。先読み (?=) を付けた同じ意味の検索は Swift エンジンで動く

let long = String(repeating: "あ", count: 700)
let files: [(String, String, TextEncodingOption)] = [
    ("lf.t1", "hit\n2\n3\n4\n5 hit hit\n6\n7\nhit\n\n10\n11\n12\n13\n14 hit\n", .utf8),
    ("crlf.t2", "1\r\n2\r\nx hit\r\n4\r\n", .utf8),
    ("noeol.t3", "1\n2\n日本語 hit", .utf8),
    ("sjis.t4", "前の行\n日本語 hit\n後の行\n", .shiftJIS),
    ("bom.t5", "a\nhit\nb\n", .utf8BOM),
    ("breaks.t6", "a\rb\u{2028}c\u{2029}d\u{85}e\nhit\n", .utf8),
    ("long.t7", long + "\n" + long + "hit" + long + "\n" + long + "\n", .utf8),
]
for (name, text, enc) in files {
    let path = write(name, text, enc)
    for context in [0, 1, 3] {
        let r = grep("hit", context: context, file: name)
        let s = grep("hit(?=)", context: context, file: name)
        check("\(name) 前後\(context)行: Rust と Swift を使い分けた", r.usedRust && !s.usedRust)
        check("\(name) 前後\(context)行: 出力が一致", r.output == s.output && r.output.contains(path), "--- Rust\n\(r.output)\n--- Swift\n\(s.output)")
    }
}

let lf = root.appendingPathComponent("lf.t1").standardizedFileURL.path
let expected = """
\(lf)(1,1)  [UTF-8]
      1:  hit
      2-  2

\(lf)(5,3)  [UTF-8]
      4-  4
      5:  5 hit hit
      6-  6
      7-  7
      8:  hit
      9-  

\(lf)(14,4)  [UTF-8]
     13-  13
     14:  14 hit

"""
let grouped = grep("hit", context: 1, file: "lf.t1").output
check("前後1行のブロック", grouped.trimmingCharacters(in: .newlines) == expected.trimmingCharacters(in: .newlines), grouped)

for style in [GrepOutputStyle.matchedPartsOnly, .fileNamesOnly] {
    check("\(style): 前後の行は付かない", grep("hit", context: 3, style: style, file: "lf.t1").output == grep("hit", context: 0, style: style, file: "lf.t1").output)
}

// MARK: ジャンプ先

func targets(_ text: String, lineContaining needle: String, isGrepResult: Bool = true) -> [String] {
    let ns = text as NSString
    return SearchEngine.grepJumpTargets(in: ns, at: ns.range(of: needle).location, isGrepResult: isGrepResult).map { "\($0.path):\($0.line)" }
}
let sample = """
  前後の行   1 行ずつ表示

/tmp/資料 (1).txt(2,1)  [UTF-8]
      1-  before
      2:  /etc/hosts(9,9)  [UTF-8]: trap
      3-  after

/tmp/b.txt(7,1)  [UTF-8]
      7:  other
/tmp/c.txt(4,2)  [UTF-8]: plain
/tmp/d.swift:12: compiler
"""
check("見出し", targets(sample, lineContaining: "資料") == ["/tmp/資料 (1).txt:2"])
check("一致より前の行", targets(sample, lineContaining: "before") == ["/tmp/資料 (1).txt:1"])
check("パスに似た本文", targets(sample, lineContaining: "trap") == ["/tmp/資料 (1).txt:2"])
check("一致より後の行", targets(sample, lineContaining: "after") == ["/tmp/資料 (1).txt:3"])
check("次のブロック", targets(sample, lineContaining: "other") == ["/tmp/b.txt:7"])
check("前後の行なしの結果", targets(sample, lineContaining: "plain") == ["/tmp/c.txt:4"])
check("パス:行: の形", targets(sample, lineContaining: "compiler") == ["/tmp/d.swift:12"])
check("関係ない行", targets(sample, lineContaining: "ずつ").isEmpty)
check("Grep 結果以外のタブでは番号付きの行を無視", targets(sample, lineContaining: "after", isGrepResult: false).isEmpty)
check("末尾・空文字列", SearchEngine.grepJumpTargets(in: "", at: 0, isGrepResult: true).isEmpty
    && SearchEngine.grepJumpTargets(in: "/a(3,1)  [UTF-8]", at: 99, isGrepResult: true).first?.line == 3)

try? FileManager.default.removeItem(at: root)
print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
