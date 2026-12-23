import Cocoa
import PDFKit

// PrintSupport.swift の動作確認。PDF を実際に作り、ページ数と文字の位置を PDFKit で読み戻して確かめる。
//   swiftc Sources/PrintSupport.swift Tests/PrintTests/main.swift -o /tmp/print_tests
//   /tmp/print_tests <見本 PDF の出力先>

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    print(ok ? "ok   \(name)" : "FAIL \(name) \(detail())")
    if !ok { failures += 1 }
}

let info = PrintDocument.makePrintInfo()
info.paperSize = NSSize(width: 595, height: 842)
info.scalingFactor = 1

func document(_ text: String, tabWidth: Int = 4) -> PrintDocument {
    PrintDocument(text: text, title: "見本.txt", fontName: "Menlo", tabWidth: tabWidth)
}

func pdf(_ text: String, lineNumbers: Bool = true, info: NSPrintInfo = info) -> PDFDocument {
    PDFDocument(data: document(text).pdfData(info: info, showLineNumbers: lineNumbers)!)!
}

/// 文字列が描かれた位置
func bounds(_ needle: String, in doc: PDFDocument) -> NSRect? {
    guard let found = doc.findString(needle, withOptions: []).first, let page = found.pages.first else { return nil }
    return found.bounds(for: page)
}

func numbers(_ text: String) -> [Int?] {
    document(text).layout(for: info, showLineNumbers: true).rows.map { $0.lineNumber }
}

// 行の数え方
check("改行コードの混在", numbers("a\r\nb\rc\nd") == [1, 2, 3, 4])
check("途中の空行は残し、末尾の改行では行を増やさない", numbers("a\n\nb\n") == [1, 2, 3])
check("空のファイルでも 1 ページ", pdf("").pageCount == 1)

// 折り返し
func coversWholeLine(_ text: String) -> Bool {
    let rows = document(text).layout(for: info, showLineNumbers: true).rows
    var next = 0
    for row in rows {
        guard row.range.location == next, row.range.length > 0 else { return false }
        next = NSMaxRange(row.range)
    }
    return next == (text as NSString).length && rows.dropFirst().allSatisfy { $0.lineNumber == nil }
}
let longWord = String(repeating: "x", count: 10_000)
let longJapanese = String(repeating: "日本語の長い行👩‍👩‍👧と、", count: 1_500)
check("区切りのない長い行を欠けなく折り返す", coversWholeLine(longWord))
check("日本語と絵文字の長い行を欠けなく折り返す", coversWholeLine(longJapanese))
let wrapped = document(longWord).layout(for: info, showLineNumbers: true).rows
check("折り返しは紙の幅いっぱいを使う", wrapped.dropLast().allSatisfy { (70...90).contains($0.range.length) }, "\(wrapped.prefix(3))")

// 紙からはみ出さない
let edge = pdf(String(repeating: "word ", count: 100) + "\n" + longWord + "\n" + String(repeating: "\tタブ", count: 100))
let overflow = (0..<edge.pageCount).contains { index in
    let page = edge.page(at: index)!
    let text = page.string! as NSString
    return (0..<text.length).contains {
        let unit = text.character(at: $0)
        return unit > 0x20 && page.characterBounds(at: $0).maxX > 595 - 36 + 1
    }
}
check("右の余白にはみ出さない", !overflow)

// タブ位置
let tabs = pdf("a\tTAB1\nabcd\tTAB2\n1234TAB3\n12345678TAB4", lineNumbers: false)
if let t1 = bounds("TAB1", in: tabs), let t2 = bounds("TAB2", in: tabs),
   let t3 = bounds("TAB3", in: tabs), let t4 = bounds("TAB4", in: tabs) {
    check("タブは 4 桁ごと", abs(t1.minX - t3.minX) < 1 && abs(t2.minX - t4.minX) < 1, "\(t1) \(t2) \(t3) \(t4)")
} else {
    check("タブの後ろの文字が PDF にある", false)
}

// 字形
let kanji = document("直す 骨 ABC").pdfData(info: info, showLineNumbers: true)!
check("漢字は日本語フォントで出力する", kanji.range(of: Data("Hiragino".utf8)) != nil && kanji.range(of: Data("PingFang".utf8)) == nil)

// ページ割り
let many = (1...500).map { "行 \($0) です" }.joined(separator: "\n")
let manyPDF = pdf(many)
check("複数ページになる", manyPDF.pageCount > 5, "\(manyPDF.pageCount)")
check("最初と最後の行が含まれる",
      manyPDF.page(at: 0)!.string!.contains("行 1 です") && manyPDF.page(at: manyPDF.pageCount - 1)!.string!.contains("行 500 です"))
check("ヘッダーにファイル名とページ番号", manyPDF.page(at: 1)!.string!.contains("見本.txt")
      && manyPDF.page(at: 1)!.string!.contains("2 / \(manyPDF.pageCount)"))
let half = info.copy() as! NSPrintInfo
half.scalingFactor = 0.5
check("縮小すると 1 ページに多く入る", pdf(many, info: half).pageCount * 2 <= manyPDF.pageCount + 1)

// 印刷の経路 (プリンタを使わず PDF に保存させる) でも同じページになる
let printed = FileManager.default.temporaryDirectory.appendingPathComponent("anzu-print-\(UUID().uuidString).pdf")
let saveInfo = info.copy() as! NSPrintInfo
saveInfo.jobDisposition = .save
saveInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = printed
let savedChoice = UserDefaults.standard.object(forKey: "AnzuPrintLineNumbers")
UserDefaults.standard.set(true, forKey: "AnzuPrintLineNumbers")
let operation = document(many).makePrintOperation(info: saveInfo)
operation.showsPrintPanel = false
operation.showsProgressPanel = false
check("印刷処理が成功する", operation.run())
UserDefaults.standard.set(savedChoice, forKey: "AnzuPrintLineNumbers")
if let doc = PDFDocument(url: printed) {
    check("印刷でも同じページ数", doc.pageCount == manyPDF.pageCount, "\(doc.pageCount)")
    let same = (0..<min(doc.pageCount, manyPDF.pageCount)).allSatisfy { doc.page(at: $0)!.string == manyPDF.page(at: $0)!.string }
    check("印刷でも各ページの内容が同じ", same)
    if let a = bounds("行 1 です", in: doc), let b = bounds("行 1 です", in: manyPDF) {
        check("印刷でも同じ位置", abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1, "\(a) \(b)")
    }
} else {
    check("印刷結果の PDF を開ける", false)
}
try? FileManager.default.removeItem(at: printed)

// 大きなファイル
let big = String(repeating: "2026-12-23 12:00:00 INFO サーバーの処理が完了しました status=200\n", count: 60_000)
let started = Date()
let bigData = document(big).pdfData(info: info, showLineNumbers: true)!
print(String(format: "     %.1f MB → %.1f 秒", Double(big.utf8.count) / 1e6, Date().timeIntervalSince(started)))
check("数 MB のファイルも書き出せる", PDFDocument(data: bigData)!.pageCount > 800)

// 目で確かめるための見本
let sample = """
// 印刷の見本 ABC abc 0123456789
func hello(name: String) {
\tprint("こんにちは、\\(name) さん 🎉")
\t\treturn\t// タブのあとのコメント
}

\(String(repeating: "長い行は紙の幅で折り返し、行番号は最初の段だけに付きます。", count: 5))
\(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 4))
""" + "\n" + (1...80).map { "\($0) 行目" }.joined(separator: "\n")
try document(sample).pdfData(info: info, showLineNumbers: true)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
