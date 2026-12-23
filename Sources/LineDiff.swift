import Foundation

// 行単位の差分計算。画面には依存しない (Tests/LineDiffTests で単体テストする)。

/// 差分の 1 か所。old の行範囲を new の行範囲に置き換えると、変更後の内容になる (行番号は 0 始まり)
struct LineChange: Equatable {
    var old: Range<Int>
    var new: Range<Int>
}

/// 左右に並べて表示するときの 1 行
struct DiffRow: Equatable {
    enum Kind { case same, modified, removed, added, fold }
    var kind: Kind
    var old: Int?
    var new: Int?
    /// 折りたたんだ行数 (kind が fold のとき)
    var foldedCount: Int = 0
    /// 何番目の変更か (変更のない行は nil)
    var changeIndex: Int?
    /// この行を選んだときに移動する、変更後の行 (0 始まり)
    var jumpLine: Int
}

enum LineDiff {
    /// CRLF と LF を区別せずに行へ分ける。末尾が改行なら、最後に空の行が付く (エディタの行番号と同じ数え方)
    static func splitLines(_ text: String) -> [String] {
        var native = text
        native.makeContiguousUTF8()
        var parts = native.utf8.split(separator: 0x0A, omittingEmptySubsequences: false)
        for i in 0..<(parts.count - 1) where parts[i].last == 0x0D {
            parts[i] = parts[i].dropLast()
        }
        return parts.map { String(Substring($0)) }
    }

    static func changes(old: [String], new: [String]) -> [LineChange] {
        // 行の比較を速くするため、同じ内容の行に同じ番号を振る
        var ids: [String: Int32] = [:]
        ids.reserveCapacity(old.count)
        func intern(_ line: String) -> Int32 {
            if let id = ids[line] { return id }
            let id = Int32(ids.count)
            ids[line] = id
            return id
        }
        var solver = Solver(old: old.map(intern), new: new.map(intern))
        solver.solve(0..<old.count, 0..<new.count)
        return solver.collectChanges()
    }

    /// 表示用の行に並べる。context を渡すと、変更箇所の前後その行数だけを残して折りたたむ
    static func rows(changes: [LineChange], old: [String], new: [String], context: Int?) -> [DiffRow] {
        var rows: [DiffRow] = []

        func appendSame(newRange: Range<Int>, oldStart: Int, isFirst: Bool, isLast: Bool) {
            func appendLines(_ range: Range<Int>) {
                for n in range {
                    rows.append(DiffRow(kind: .same, old: oldStart + (n - newRange.lowerBound), new: n, jumpLine: n))
                }
            }
            guard let context = context else { return appendLines(newRange) }
            let head = isFirst ? 0 : context
            let tail = isLast ? 0 : context
            let hidden = newRange.count - head - tail
            // 1 行だけなら、折りたたみの行を出すより中身を見せる
            guard hidden > 1 else { return appendLines(newRange) }
            appendLines(newRange.prefix(head))
            let foldStart = newRange.lowerBound + head
            rows.append(DiffRow(kind: .fold, foldedCount: hidden, jumpLine: foldStart))
            appendLines(newRange.suffix(tail))
        }

        var oldPos = 0
        var newPos = 0
        for (index, change) in changes.enumerated() {
            appendSame(newRange: newPos..<change.new.lowerBound, oldStart: oldPos, isFirst: index == 0, isLast: false)
            for (o, n) in alignLines(change, old: old, new: new) {
                let kind: DiffRow.Kind = o == nil ? .added : (n == nil ? .removed : .modified)
                // 削除された行は、削除された位置の次の行へ移動する
                let jump = n ?? min(change.new.lowerBound, max(0, new.count - 1))
                rows.append(DiffRow(kind: kind, old: o, new: n, changeIndex: index, jumpLine: jump))
            }
            oldPos = change.old.upperBound
            newPos = change.new.upperBound
        }
        appendSame(newRange: newPos..<new.count, oldStart: oldPos, isFirst: changes.isEmpty, isLast: true)
        return rows
    }

    /// 変更された 1 行の中で、違っている部分 (UTF-16 の範囲)。前後の共通部分を除いた残りを返す
    static func inlineChange(old: String, new: String) -> (old: NSRange, new: NSRange) {
        let a = old as NSString
        let b = new as NSString
        let (prefix, suffix) = commonAffixes(Array(old.utf16), Array(new.utf16))
        func range(in s: NSString) -> NSRange {
            let raw = NSRange(location: prefix, length: s.length - prefix - suffix)
            // 絵文字や結合文字の途中で切れないように広げる
            return raw.length > 0 ? s.rangeOfComposedCharacterSequences(for: raw) : raw
        }
        return (range(in: a), range(in: b))
    }

    private static func commonAffixes(_ a: [UInt16], _ b: [UInt16]) -> (prefix: Int, suffix: Int) {
        let limit = min(a.count, b.count)
        var prefix = 0
        while prefix < limit && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return (prefix, suffix)
    }

    /// 1 か所の変更の中で、左右の行を対応付ける。行数が違うときは、似ている行どうしが並ぶ組み合わせを選ぶ
    private static func alignLines(_ change: LineChange, old: [String], new: [String]) -> [(Int?, Int?)] {
        let m = change.old.count
        let n = change.new.count
        let oldAt = { (i: Int) in change.old.lowerBound + i }
        let newAt = { (j: Int) in change.new.lowerBound + j }
        if m == n || m == 0 || n == 0 || m * n > 400 {
            return (0..<max(m, n)).map { ($0 < m ? oldAt($0) : nil, $0 < n ? newAt($0) : nil) }
        }

        // 長い行は先頭だけで比べる
        let oldChars = change.old.map { Array(old[$0].utf16.prefix(500)) }
        let newChars = change.new.map { Array(new[$0].utf16.prefix(500)) }
        func similarity(_ i: Int, _ j: Int) -> Double {
            let (prefix, suffix) = commonAffixes(oldChars[i], newChars[j])
            return Double(prefix + suffix) / Double(max(1, oldChars[i].count, newChars[j].count))
        }
        // best[i][j]: old の i 行目以降と new の j 行目以降を対応付けたときの、似ている度合いの合計の最大値
        var best = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: m + 1)
        var pairScore = best
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                pairScore[i][j] = similarity(i, j)
                best[i][j] = max(best[i + 1][j], best[i][j + 1], best[i + 1][j + 1] + pairScore[i][j])
            }
        }
        var result: [(Int?, Int?)] = []
        var i = 0
        var j = 0
        while i < m && j < n {
            if pairScore[i][j] > 0 && best[i][j] == best[i + 1][j + 1] + pairScore[i][j] {
                result.append((oldAt(i), newAt(j)))
                i += 1
                j += 1
            } else if best[i][j] == best[i + 1][j] {
                result.append((oldAt(i), nil))
                i += 1
            } else {
                result.append((nil, newAt(j)))
                j += 1
            }
        }
        while i < m { result.append((oldAt(i), nil)); i += 1 }
        while j < n { result.append((nil, newAt(j))); j += 1 }
        return result
    }

    // MARK: - 差分の計算

    /// 通常は Myers 法で最小の差分を求める。違いが多すぎて時間がかかるときは、
    /// 両方に 1 回だけ現れる行を目印にして区間を分け、それぞれを計算する (patience diff)
    private struct Solver {
        let old: [Int32]
        let new: [Int32]
        var oldChanged: [Bool]
        var newChanged: [Bool]
        static let maxEditDistance = 1000

        init(old: [Int32], new: [Int32]) {
            self.old = old
            self.new = new
            oldChanged = [Bool](repeating: false, count: old.count)
            newChanged = [Bool](repeating: false, count: new.count)
        }

        mutating func solve(_ oldRange: Range<Int>, _ newRange: Range<Int>) {
            var a0 = oldRange.lowerBound, a1 = oldRange.upperBound
            var b0 = newRange.lowerBound, b1 = newRange.upperBound
            while a0 < a1 && b0 < b1 && old[a0] == new[b0] { a0 += 1; b0 += 1 }
            while a0 < a1 && b0 < b1 && old[a1 - 1] == new[b1 - 1] { a1 -= 1; b1 -= 1 }
            if a0 == a1 || b0 == b1 {
                markChanged(a0..<a1, b0..<b1)
                return
            }
            if solveByMyers(a0..<a1, b0..<b1) { return }

            let anchors = uniqueCommonLines(a0..<a1, b0..<b1)
            if anchors.isEmpty {
                markChanged(a0..<a1, b0..<b1)
                return
            }
            for (a, b) in anchors {
                solve(a0..<a, b0..<b)
                a0 = a + 1
                b0 = b + 1
            }
            solve(a0..<a1, b0..<b1)
        }

        private mutating func markChanged(_ oldRange: Range<Int>, _ newRange: Range<Int>) {
            for i in oldRange { oldChanged[i] = true }
            for j in newRange { newChanged[j] = true }
        }

        /// 違いが maxEditDistance 行を超えたら、何も記録せずに false を返す
        private mutating func solveByMyers(_ oldRange: Range<Int>, _ newRange: Range<Int>) -> Bool {
            let n = oldRange.count, m = newRange.count
            let a0 = oldRange.lowerBound, b0 = newRange.lowerBound
            guard abs(n - m) <= Self.maxEditDistance else { return false }
            let limit = min(n + m, Self.maxEditDistance)
            let offset = limit + 1
            var v = [Int32](repeating: 0, count: 2 * limit + 3)
            var trace: [[Int32]] = []   // trace[d]: d 回目の処理を始める前の v[-d...d]
            var found = false

            search: for d in 0...limit {
                trace.append(Array(v[(offset - d)...(offset + d)]))
                for k in stride(from: -d, through: d, by: 2) {
                    var x: Int
                    if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                        x = Int(v[offset + k + 1])
                    } else {
                        x = Int(v[offset + k - 1]) + 1
                    }
                    var y = x - k
                    while x < n && y < m && y >= 0 && old[a0 + x] == new[b0 + y] { x += 1; y += 1 }
                    v[offset + k] = Int32(x)
                    if x >= n && y >= m {
                        found = true
                        break search
                    }
                }
            }
            guard found else { return false }

            var x = n
            var y = m
            for d in stride(from: trace.count - 1, to: 0, by: -1) {
                let prev = trace[d]
                let k = x - y
                let down = k == -d || (k != d && prev[d + k - 1] < prev[d + k + 1])
                let prevK = down ? k + 1 : k - 1
                let prevX = Int(prev[d + prevK])
                let prevY = prevX - prevK
                if down { newChanged[b0 + prevY] = true } else { oldChanged[a0 + prevX] = true }
                x = prevX
                y = prevY
            }
            return true
        }

        /// 両方の区間に 1 回ずつ現れる行のうち、順序が入れ替わっていない最長の並び
        private func uniqueCommonLines(_ oldRange: Range<Int>, _ newRange: Range<Int>) -> [(Int, Int)] {
            func uniquePositions(_ lines: [Int32], _ range: Range<Int>) -> [Int32: Int] {
                var positions: [Int32: Int] = [:]
                for i in range { positions[lines[i]] = positions[lines[i]] == nil ? i : -1 }
                return positions
            }
            let oldPositions = uniquePositions(old, oldRange)
            let newPositions = uniquePositions(new, newRange)
            var pairs: [(Int, Int)] = []
            for i in oldRange where oldPositions[old[i]] == i {
                if let j = newPositions[old[i]], j >= 0 { pairs.append((i, j)) }
            }

            var tails: [Int] = []      // 長さ l + 1 の並びの、末尾の pairs 番号
            var previous = [Int](repeating: -1, count: pairs.count)
            for p in pairs.indices {
                var lo = 0, hi = tails.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if pairs[tails[mid]].1 < pairs[p].1 { lo = mid + 1 } else { hi = mid }
                }
                if lo > 0 { previous[p] = tails[lo - 1] }
                if lo == tails.count { tails.append(p) } else { tails[lo] = p }
            }
            var result: [(Int, Int)] = []
            var p = tails.last ?? -1
            while p >= 0 {
                result.append(pairs[p])
                p = previous[p]
            }
            return result.reversed()
        }

        func collectChanges() -> [LineChange] {
            var result: [LineChange] = []
            var i = 0
            var j = 0
            while i < old.count || j < new.count {
                let i0 = i, j0 = j
                while i < old.count && oldChanged[i] { i += 1 }
                while j < new.count && newChanged[j] { j += 1 }
                if i > i0 || j > j0 {
                    result.append(LineChange(old: i0..<i, new: j0..<j))
                } else {
                    i += 1
                    j += 1
                }
            }
            return result
        }
    }
}
