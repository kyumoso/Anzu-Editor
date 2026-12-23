import Foundation

// LineDiff.swift の単体テスト。
//   swiftc -O Sources/LineDiff.swift Tests/LineDiffTests/main.swift -o /tmp/line_diff_tests && /tmp/line_diff_tests

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

func diff(_ old: String, _ new: String) -> [LineChange] {
    LineDiff.changes(old: LineDiff.splitLines(old), new: LineDiff.splitLines(new))
}

func rows(_ old: String, _ new: String, context: Int? = nil) -> [DiffRow] {
    let o = LineDiff.splitLines(old), n = LineDiff.splitLines(new)
    return LineDiff.rows(changes: LineDiff.changes(old: o, new: n), old: o, new: n, context: context)
}

/// 差分を old に当てると new になり、変更のない部分は左右で一致しているか
func isValid(_ changes: [LineChange], _ old: [String], _ new: [String]) -> Bool {
    var rebuilt: [String] = []
    var pos = 0
    for c in changes {
        guard c.old.lowerBound >= pos, !(c.old.isEmpty && c.new.isEmpty) else { return false }
        rebuilt += old[pos..<c.old.lowerBound]
        guard rebuilt.count == c.new.lowerBound else { return false }
        rebuilt += new[c.new]
        pos = c.old.upperBound
    }
    return rebuilt + old[pos...] == new
}

// 行の分割
check("改行コードを区別しない", LineDiff.splitLines("a\r\nb\nc\r\n") == ["a", "b", "c", ""])
check("空の文書は 1 行", LineDiff.splitLines("") == [""])
check("途中の CR は残す", LineDiff.splitLines("a\rb\n") == ["a\rb", ""])

// 差分
check("同じ内容", diff("a\nb", "a\nb").isEmpty)
check("改行コードだけの違い", diff("a\nb\n", "a\r\nb\r\n").isEmpty)
check("1 行の変更", diff("a\nb\nc", "a\nB\nc") == [LineChange(old: 1..<2, new: 1..<2)])
check("途中に追加", diff("a\nb", "a\nx\nb") == [LineChange(old: 1..<1, new: 1..<2)])
check("途中を削除", diff("a\nx\nb", "a\nb") == [LineChange(old: 1..<2, new: 1..<1)])
check("末尾に改行を追加", diff("a", "a\n") == [LineChange(old: 1..<1, new: 1..<2)])
check("離れた 2 か所", diff("a\nb\nc\nd\ne", "A\nb\nc\nd\nE").count == 2)

// 表示用の行
let twenty = (1...20).map { "行\($0)" }
var edited = twenty
edited[9] = "行10を変更"
let folded = rows(twenty.joined(separator: "\n"), edited.joined(separator: "\n"), context: 3)
check("前後 3 行を残して折りたたむ", folded.map(\.kind) == [.fold, .same, .same, .same, .modified, .same, .same, .same, .fold])
check("折りたたんだ行数", folded.first?.foldedCount == 6 && folded.last?.foldedCount == 7)
check("折りたたまない", rows(twenty.joined(separator: "\n"), edited.joined(separator: "\n")).count == 20)
check("変更がなければ全体を 1 つに折りたたむ", rows("a\nb\nc", "a\nb\nc", context: 3).map(\.kind) == [.fold])

let aligned = rows("前\nname = 1\n後", "前\n// 追加\nname = 2\n後")
check("行数が違っても似ている行を並べる", aligned.map(\.kind) == [.same, .added, .modified, .same])
check("並べた行の番号", aligned[2].old == 1 && aligned[2].new == 2)

let removedAtEnd = rows("a\nb", "a")
check("末尾の削除は最後の行へ移動", removedAtEnd.last?.kind == .removed && removedAtEnd.last?.jumpLine == 0)

// 行の中の違い
let inline = LineDiff.inlineChange(old: "let a = 1;", new: "let a = 25;")
check("行の中の違い", inline.old == NSRange(location: 8, length: 1) && inline.new == NSRange(location: 8, length: 2))
let emoji = LineDiff.inlineChange(old: "x😀y", new: "x😁y")
check("絵文字の途中で切らない", emoji.old == NSRange(location: 1, length: 2) && emoji.new == NSRange(location: 1, length: 2))
let repeated = LineDiff.inlineChange(old: "aa", new: "aaa")
check("同じ文字の追加", repeated.old.length == 0 && repeated.new.length == 1)

// 乱数で作った文書で、差分を当てると必ず変更後の内容になるか
var generator = SystemRandomNumberGenerator()
var allValid = true
var allRowsComplete = true
for _ in 0..<3000 {
    let old = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...6, using: &generator)) }
    let new = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...6, using: &generator)) }
    let changes = LineDiff.changes(old: old, new: new)
    if !isValid(changes, old, new) { allValid = false }
    let shown = LineDiff.rows(changes: changes, old: old, new: new, context: nil)
    if shown.compactMap(\.old) != Array(old.indices) || shown.compactMap(\.new) != Array(new.indices) { allRowsComplete = false }
}
check("乱数の文書 3000 組", allValid)
check("すべての行が 1 回ずつ順番に表示される", allRowsComplete)

// 大きな文書
func timed(_ name: String, limit: Double, _ old: [String], _ new: [String]) {
    let start = Date()
    let changes = LineDiff.changes(old: old, new: new)
    let seconds = Date().timeIntervalSince(start)
    check("\(name): \(changes.count) か所、\(String(format: "%.2f", seconds)) 秒", isValid(changes, old, new) && seconds < limit)
}
let big = (0..<100_000).map { "\($0): ログの行 \($0 % 977)" }
var fewEdits = big
for i in stride(from: 50, to: big.count, by: 1000) { fewEdits[i] += " 変更" }
timed("10 万行で 100 か所の変更", limit: 5, big, fewEdits)
var manyEdits = big
for i in stride(from: 0, to: big.count, by: 3) { manyEdits[i] += " 変更" }
timed("10 万行の 3 分の 1 を変更", limit: 5, big, manyEdits)
timed("10 万行を逆順に並べ替え", limit: 5, big, big.reversed())
let duplicated = big.map { String($0.count % 5) }
timed("同じ行だらけの 10 万行", limit: 5, duplicated, duplicated.map { $0 == "3" ? "x" : $0 })

print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
