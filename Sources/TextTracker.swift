import Cocoa

/// 行の先頭位置と改行の種類を持ち、編集された行だけを調べ直して更新する索引。
struct LineIndex {
    enum Break: UInt8 { case none, lf, crlf, cr }

    /// 各行の先頭の位置 (UTF-16)。必ず 0 から始まる
    private(set) var starts: [Int] = [0]
    /// starts[i] の直前にある改行の種類 (先頭行は none)
    private var breaks: [Break] = [.none]
    private var lfCount = 0
    private var crlfCount = 0

    var lineCount: Int { starts.count }

    /// 本文に含まれる改行コード。LF も CRLF もなければ nil
    var lineEnding: LineEndingOption? {
        if lfCount > 0 && crlfCount > 0 { return .mixed }
        if crlfCount > 0 { return .crlf }
        return lfCount > 0 ? .lf : nil
    }

    func lineIndex(at offset: Int) -> Int {
        return max(0, firstLine(startingAfter: offset) - 1)
    }

    /// 先頭が offset より後ろにある最初の行 (なければ行数)
    private func firstLine(startingAfter offset: Int) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if starts[mid] <= offset { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// - Parameters:
    ///   - editedRange: 変更後の本文での範囲
    ///   - delta: 本文の長さの増減
    mutating func update(text: NSString, editedRange: NSRange, delta: Int) {
        let oldEnd = NSMaxRange(editedRange) - delta
        // 直前の文字が CR だと、編集によって CRLF になったり分かれたりするため、1 文字前の行から調べる
        let first = lineIndex(at: max(0, editedRange.location - 1))
        let next = firstLine(startingAfter: oldEnd)
        let scanStart = starts[first]
        let scanEnd = next < starts.count ? starts[next] + delta : text.length

        for b in breaks[(first + 1)..<max(first + 1, next)] { count(b, -1) }
        if next < starts.count { count(breaks[next], -1) }

        var newStarts: [Int] = []
        var newBreaks: [Break] = []
        var buffer = [unichar](repeating: 0, count: max(0, scanEnd - scanStart))
        text.getCharacters(&buffer, range: NSRange(location: scanStart, length: buffer.count))
        buffer.withUnsafeBufferPointer { chars in
            var i = 0
            while i < chars.count {
                let u = chars[i]
                i += 1
                guard u == 0x0A || u == 0x0D else { continue }
                var kind = Break.lf
                if u == 0x0D {
                    kind = .cr
                    if i < chars.count && chars[i] == 0x0A {
                        kind = .crlf
                        i += 1
                    }
                }
                newStarts.append(scanStart + i)
                newBreaks.append(kind)
            }
        }
        for b in newBreaks { count(b, 1) }

        // 範囲の最後の改行は starts[next] そのものなので、一緒に置き換える
        let replaceEnd = min(starts.count, max(first + 1, next + 1))
        if delta != 0 {
            for i in replaceEnd..<max(replaceEnd, starts.count) { starts[i] += delta }
        }
        starts.replaceSubrange((first + 1)..<replaceEnd, with: newStarts)
        breaks.replaceSubrange((first + 1)..<replaceEnd, with: newBreaks)
    }

    private mutating func count(_ kind: Break, _ n: Int) {
        if kind == .lf { lfCount += n } else if kind == .crlf { crlfCount += n }
    }
}

/// 本文を行ごとに取り出す。全行の文字列を作らず、必要な行だけを切り出す
struct DocumentLines {
    let text: NSString
    let starts: [Int]

    var count: Int { starts.count }

    subscript(line: Int) -> String {
        let start = starts[line]
        var end = line + 1 < starts.count ? starts[line + 1] : text.length
        if line + 1 < starts.count {
            end -= 1
            if end > start && text.character(at: end) == 0x0A && text.character(at: end - 1) == 0x0D { end -= 1 }
        }
        return text.substring(with: NSRange(location: start, length: end - start))
    }
}

/// 上下のエディタが共有する本文の変更を監視し、行の索引と「まだ色付けしていない範囲」を保つ。
final class TextTracker: NSObject, NSTextStorageDelegate {
    private(set) var lineIndex = LineIndex()
    private var pendingRange: NSRange?

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineIndex.update(text: textStorage.mutableString, editedRange: editedRange, delta: delta)
        SyntaxHighlighter.shiftCursorOverlays(textStorage: textStorage, editedRange: editedRange, delta: delta)

        guard let old = pendingRange else {
            pendingRange = editedRange
            return
        }
        let oldEditedEnd = NSMaxRange(editedRange) - delta
        let start = min(old.location, editedRange.location)
        let shiftedEnd = NSMaxRange(old) >= oldEditedEnd ? NSMaxRange(old) + delta : editedRange.location
        pendingRange = NSRange(location: start, length: max(shiftedEnd, NSMaxRange(editedRange)) - start)
    }

    /// 前回から後に変更された範囲を返し、記録を消す
    func takePendingRange() -> NSRange? {
        defer { pendingRange = nil }
        return pendingRange
    }
}
