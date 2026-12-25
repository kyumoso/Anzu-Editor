import Foundation

// v3.28.0: プログラムのソースの色分け・見出し・自動字下げ・コメント切替。
// 画面に依存しない処理だけをここに置き、Tests/CodeLanguageTests で確かめる。

enum CodeTokenKind {
    case keyword
    case string
    case comment
    case annotation // Java の @Override など
    case tag        // JSX の <Button など
}

struct OutlineItem {
    var lineNumber: Int
    var level: Int
    var title: String
}

struct CodeToken {
    let range: NSRange
    let kind: CodeTokenKind
}

/// 行コメントは prefix だけ、範囲コメントは prefix と suffix で囲む
struct CommentStyle: Equatable {
    let prefix: String
    var suffix: String?
}

struct CodeLanguage {
    fileprivate enum Family { case java, script, python, sql, shell, swift, json, css }

    fileprivate let family: Family
    fileprivate let keywords: Set<String>

    static func forExtension(_ ext: String) -> CodeLanguage? { byExtension[ext.lowercased()] }

    /// 行をまたぐ文字列やコメントがあり、1 行だけでは色が決まらない言語か
    var hasMultilineTokens: Bool { family != .json && family != .shell }

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let byExtension: [String: CodeLanguage] = {
        let java = CodeLanguage(family: .java, keywords: words("""
        abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally \
        float for goto if implements import instanceof int interface long native new package permits private protected public record \
        return sealed short static strictfp super switch synchronized this throw throws transient try var void volatile while yield \
        true false null
        """))
        let jsWords = """
        async await break case catch class const continue debugger default delete do else export extends finally for from function \
        get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield \
        true false null undefined
        """
        let js = CodeLanguage(family: .script, keywords: words(jsWords))
        let ts = CodeLanguage(family: .script, keywords: words(jsWords + """
         abstract any as asserts bigint boolean declare enum implements infer interface is keyof namespace never number object \
        private protected public readonly satisfies string symbol type unknown
        """))
        return [
            "java": java,
            "js": js, "jsx": js, "mjs": js, "cjs": js,
            "ts": ts, "tsx": ts, "mts": ts, "cts": ts,
            "py": CodeLanguage(family: .python, keywords: words("""
            and as assert async await break class continue def del elif else except finally for from global if import in is lambda \
            nonlocal not or pass raise return try while with yield True False None
            """)),
            "sql": CodeLanguage(family: .sql, keywords: words("""
            ADD ALL ALTER AND AS ASC BEGIN BETWEEN BY CASE CHECK COMMIT CONSTRAINT CREATE CROSS DEFAULT DELETE DESC DISTINCT DROP \
            ELSE END EXCEPT EXISTS FALSE FOREIGN FROM FULL GROUP HAVING IN INDEX INNER INSERT INTERSECT INTO IS JOIN KEY LEFT LIKE \
            LIMIT MERGE NOT NULL OFFSET ON OR ORDER OUTER OVER PARTITION PRIMARY REFERENCES RIGHT ROLLBACK SELECT SET TABLE THEN \
            TRUE TRUNCATE UNION UNIQUE UPDATE USING VALUES VIEW WHEN WHERE WITH
            """)),
            "sh": CodeLanguage(family: .shell, keywords: words("""
            case do done elif else esac exit export fi for function if in local readonly return then until while
            """)),
            "swift": CodeLanguage(family: .swift, keywords: words("""
            as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough \
            false fileprivate final for func guard if import in init inout internal is lazy let mutating nil open operator override \
            private protocol public repeat rethrows return self Self some any static struct subscript super switch throw throws \
            true try typealias unowned var weak where while
            """)),
            "json": CodeLanguage(family: .json, keywords: words("true false null")),
            "css": CodeLanguage(family: .css, keywords: [])
        ]
    }()

    // MARK: - 色分け

    /// text の先頭から順に読み、range にかかる部分を返す。先頭から読むのは、range の手前で始まった
    /// 範囲コメントや複数行の文字列を正しく扱うため
    func tokens(in text: NSString, range: NSRange) -> [CodeToken] {
        let end = min(text.length, NSMaxRange(range))
        guard end > range.location else { return [] }
        var buffer = [unichar](repeating: 0, count: end)
        text.getCharacters(&buffer, range: NSRange(location: 0, length: end))
        return buffer.withUnsafeBufferPointer { scan($0, from: range.location) }
    }

    private func scan(_ s: UnsafeBufferPointer<unichar>, from visibleStart: Int) -> [CodeToken] {
        let n = s.count
        var out: [CodeToken] = []
        var i = 0
        // 直前の、空白でない文字。JavaScript の「/」が割り算か正規表現かの判断に使う
        var lastSignificant: unichar = 0

        func at(_ p: Int) -> unichar { p >= 0 && p < n ? s[p] : 0 }
        func emit(_ start: Int, _ end: Int, _ kind: CodeTokenKind) {
            if end > visibleStart && end > start { out.append(CodeToken(range: NSRange(location: start, length: end - start), kind: kind)) }
        }
        func lineEnd(_ p: Int) -> Int {
            var q = p
            while q < n && !Self.isNewline(s[q]) { q += 1 }
            return q
        }
        /// 行内で閉じる文字列の終わり (閉じていなければ nil)
        func closing(_ quote: unichar, from p: Int, escapes: Bool) -> Int? {
            var q = p
            while q < n && !Self.isNewline(s[q]) {
                if escapes && s[q] == 0x5C { q += 2; continue }
                if s[q] == quote { return q + 1 }
                q += 1
            }
            return nil
        }

        while i < n {
            let c = s[i]
            if c == 0x20 || c == 0x09 || Self.isNewline(c) { i += 1; continue }

            // コメント
            let next = at(i + 1)
            var isLineComment = false
            switch family {
            case .java, .swift, .json:
                isLineComment = c == 0x2F && next == 0x2F
            case .script:
                // JSX の本文に書いた URL (https://...) はコメントではない
                isLineComment = c == 0x2F && next == 0x2F && at(i - 1) != 0x3A
            case .python:
                isLineComment = c == 0x23
            case .shell:
                isLineComment = c == 0x23 && (i == 0 || at(i - 1) == 0x20 || at(i - 1) == 0x09 || at(i - 1) == 0x3B || Self.isNewline(at(i - 1)))
            case .sql:
                isLineComment = c == 0x2D && next == 0x2D
            case .css:
                break
            }
            if isLineComment {
                let e = lineEnd(i)
                emit(i, e, .comment)
                i = e
                continue
            }
            if c == 0x2F && next == 0x2A && family != .python && family != .shell {
                var e = i + 2
                while e < n && !(s[e] == 0x2A && at(e + 1) == 0x2F) { e += 1 }
                e = min(n, e + 2)
                emit(i, e, .comment)
                i = e
                continue
            }

            // 文字列
            if c == 0x22 || c == 0x27 || c == 0x60 {
                let previousIsWord = Self.isWord(at(i - 1))
                var e: Int?
                let tripled = next == c && at(i + 2) == c
                if tripled && ((c == 0x22 && (family == .java || family == .swift)) || (c != 0x60 && family == .python)) {
                    var q = i + 3
                    while q < n && !(s[q] == c && at(q + 1) == c && at(q + 2) == c) { q += s[q] == 0x5C ? 2 : 1 }
                    e = min(n, q + 3)
                } else if c == 0x60 {
                    if family == .script {
                        var q = i + 1
                        while q < n && s[q] != 0x60 { q += s[q] == 0x5C ? 2 : 1 }
                        e = min(n, q + 1)
                    }
                } else if c == 0x27 {
                    // JSX の本文の「Don't」のような語の途中の記号は、文字列の始まりではない
                    let usable = !(family == .swift || family == .json || (family == .script && previousIsWord))
                    if usable { e = closing(c, from: i + 1, escapes: family != .sql && family != .shell) }
                } else {
                    e = closing(c, from: i + 1, escapes: family != .sql)
                }
                if let e = e {
                    let stop = min(e, n)
                    emit(i, stop, .string)
                    i = stop
                } else {
                    i += 1
                }
                lastSignificant = c
                continue
            }

            if family == .script {
                // 正規表現リテラル。中の引用符や // を、文字列やコメントと取り違えないために読む
                if c == 0x2F && next != 0x3E && Self.canPrecedeRegex(lastSignificant) {
                    var q = i + 1
                    var inClass = false
                    var found = false
                    while q < n && !Self.isNewline(s[q]) {
                        if s[q] == 0x5C { q += 2; continue }
                        if s[q] == 0x5B { inClass = true } else if s[q] == 0x5D { inClass = false }
                        else if s[q] == 0x2F && !inClass { found = true; break }
                        q += 1
                    }
                    if found {
                        q += 1
                        while q < n && Self.isWord(s[q]) { q += 1 }
                        emit(i, q, .string)
                        i = q
                        lastSignificant = 0x2F
                        continue
                    }
                }
                // JSX のタグ。Array<string> のような型引数は、直前が名前なのでタグにしない
                if c == 0x3C && (next == 0x2F || (!Self.isWord(at(i - 1)) && at(i - 1) != 0x29 && at(i - 1) != 0x5D)) {
                    var q = i + 1
                    if at(q) == 0x2F { q += 1 }
                    if Self.isWord(at(q)) && !Self.isDigit(at(q)) {
                        while q < n && (Self.isWord(s[q]) || s[q] == 0x2E || s[q] == 0x2D) { q += 1 }
                        emit(i, q, .tag)
                        lastSignificant = 0x61
                        i = q
                        continue
                    }
                    if at(q) == 0x3E {
                        emit(i, q + 1, .tag)
                        lastSignificant = 0x3E
                        i = q + 1
                        continue
                    }
                }
            }

            if c == 0x40 && (family == .java || family == .script || family == .python || family == .swift) && !Self.isWord(at(i - 1)) {
                var q = i + 1
                while q < n && (Self.isWord(s[q]) || (s[q] == 0x2E && Self.isWord(at(q + 1)))) { q += 1 }
                if q > i + 1 { emit(i, q, .annotation) }
                lastSignificant = c
                i = max(q, i + 1)
                continue
            }

            if Self.isWord(c) {
                var q = i + 1
                while q < n && Self.isWord(s[q]) { q += 1 }
                // 「props.default」のようなメンバー名は予約語ではない (「...」の後ろは除く)
                let isMember = at(i - 1) == 0x2E && at(i - 2) != 0x2E
                if q > visibleStart && q - i <= 16 && !isMember {
                    let word = String(decoding: s[i..<q], as: UTF16.self)
                    if keywords.contains(family == .sql ? word.uppercased() : word) {
                        emit(i, q, .keyword)
                        // return /x/ のように、予約語の後ろの「/」は割り算ではない
                        lastSignificant = ["return", "typeof", "case", "of", "in"].contains(word) ? 0x28 : 0x61
                        i = q
                        continue
                    }
                }
                lastSignificant = 0x61
                i = q
                continue
            }
            lastSignificant = c
            i += 1
        }
        return out
    }

    private static func isNewline(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D }
    private static func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
    private static func isWord(_ c: unichar) -> Bool {
        (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || isDigit(c) || c == 0x5F || c == 0x24
            || (c >= 0x80 && !(0x2000...0x206F).contains(c) && !(0x3000...0x3004).contains(c) && !(0x3008...0x3020).contains(c)
                && !(0xFF00...0xFF0F).contains(c) && !(0xFF1A...0xFF20).contains(c))
    }
    private static func canPrecedeRegex(_ c: unichar) -> Bool {
        // 先頭、または ( , = : [ ! & | ? { ; の後ろ
        [0, 0x28, 0x2C, 0x3D, 0x3A, 0x5B, 0x21, 0x26, 0x7C, 0x3F, 0x7B, 0x3B].contains(c)
    }

    // MARK: - 見出し

    /// クラス・メソッド・関数・コンポーネントの一覧。対象外の言語なら nil
    func outline(of text: String) -> [OutlineItem]? {
        guard family == .java || family == .script else { return nil }
        let ns = text as NSString
        // コメントと文字列の中身を空白にして、宣言や括弧と取り違えないようにする
        var masked = [unichar](repeating: 0, count: ns.length)
        ns.getCharacters(&masked, range: NSRange(location: 0, length: ns.length))
        for t in tokens(in: ns, range: NSRange(location: 0, length: ns.length)) where t.kind == .comment || t.kind == .string {
            for p in t.range.location..<NSMaxRange(t.range) where !Self.isNewline(masked[p]) { masked[p] = 0x20 }
        }

        var items: [OutlineItem] = []
        var braces: [String?] = [] // 開いている { ごとに、型の本体ならその名前
        var parenDepth = 0
        var pendingType: String?
        var lineNumber = 0
        var lineStart = 0
        while lineStart < masked.count {
            var end = lineStart
            while end < masked.count && !Self.isNewline(masked[end]) { end += 1 }
            lineNumber += 1
            let line = String(decoding: masked[lineStart..<end], as: UTF16.self)

            if parenDepth == 0, let found = declaration(in: line, enclosingType: braces.last ?? nil) {
                let raw = ns.substring(with: NSRange(location: lineStart, length: end - lineStart)).trimmingCharacters(in: .whitespaces)
                var title = String(raw.prefix(120))
                if title.hasSuffix("{") { title = String(title.dropLast()).trimmingCharacters(in: .whitespaces) }
                items.append(OutlineItem(lineNumber: lineNumber, level: min(5, braces.count), title: title))
                if let type = found.typeName { pendingType = type }
            }
            for p in lineStart..<end {
                switch masked[p] {
                case 0x7B:
                    braces.append(parenDepth == 0 ? pendingType : nil)
                    if parenDepth == 0 { pendingType = nil }
                case 0x7D: if !braces.isEmpty { braces.removeLast() }
                case 0x28: parenDepth += 1
                case 0x29: parenDepth = max(0, parenDepth - 1)
                case 0x3B: if parenDepth == 0 { pendingType = nil }
                default: break
                }
            }
            // useEffect(() => { のように括弧の中で本体が始まるときも、中の関数は拾う
            if family == .script && end > lineStart && line.trimmingCharacters(in: .whitespaces).hasSuffix("{") { parenDepth = 0 }
            if end < masked.count && masked[end] == 0x0D && end + 1 < masked.count && masked[end + 1] == 0x0A { end += 1 }
            lineStart = end + 1
        }
        return items
    }

    private func declaration(in line: String, enclosingType: String?) -> (typeName: String?, isType: Bool)? {
        func capture(_ pattern: String) -> String? {
            guard let rx = Self.regex(pattern) else { return nil }
            let ns = line as NSString
            guard let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1,
                  m.range(at: 1).location != NSNotFound else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
        let annotations = "^\\s*(?:@[\\w.]+(?:\\([^)]*\\))?\\s+)*"
        if family == .java {
            let modifiers = annotations + "(?:(?:public|protected|private|static|final|abstract|sealed|non-sealed|synchronized|native|default|strictfp)\\s+)*"
            if let name = capture(modifiers + "(?:class|interface|enum|record|@interface)\\s+([\\w$]+)") { return (name, true) }
            guard let type = enclosingType else { return nil }
            if capture(modifiers + "(" + NSRegularExpression.escapedPattern(for: type) + ")\\s*\\(") != nil { return (nil, false) }
            if capture("^\\s*(return|throw|new|else|if|for|while|switch|try|catch|assert|yield)\\b") != nil { return nil }
            if capture(modifiers + "(?:<[^(=]*>\\s*)?[\\w$.]+(?:<[^(=]*>)?(?:\\[\\])*\\s+([\\w$]+)\\s*\\(") != nil { return (nil, false) }
            return nil
        }
        let export = annotations + "(?:export\\s+)?(?:default\\s+)?(?:declare\\s+)?"
        if let name = capture(export + "(?:abstract\\s+)?class\\s+([\\w$]+)") { return (name, true) }
        if capture(export + "(?:async\\s+)?function\\s*\\*?\\s*([\\w$]+)") != nil { return (nil, false) }
        if capture(export + "(?:const\\s+)?(?:interface|enum|namespace)\\s+([\\w$]+)\\s*(?:<|\\{|extends|$)") != nil { return (nil, true) }
        if capture(export + "type\\s+([\\w$]+)\\s*(?:<[^=]*>)?\\s*=") != nil { return (nil, true) }
        let binding = export + "(?:const|let|var)\\s+([\\w$]+)\\s*(?::.*?)?=(?![>=])\\s*"
        if capture(binding + "(?:[\\w$.]+(?:<.*>)?\\(\\s*)?(?:async\\s*)?function\\b") != nil
            || capture(binding + "(?:[\\w$.]+(?:<.*>)?\\(\\s*)?(?:async\\s*)?(?:<[^>]*>\\s*)?(?:\\([^()]*(?:\\([^()]*\\)[^()]*)*\\)\\s*(?::[^=]*)?|[\\w$]+\\s*)=>") != nil
            || capture(binding + "(?:async\\s*)?\\((?:\\s*\\{)?\\s*$") != nil {
            // map や filter に渡した関数は、名前の付いた関数ではない
            if capture("=\\s*(?:await\\s+)?[\\w$]+(?:\\.[\\w$]+)*\\.(map|filter|find|some|every|reduce|sort|then|forEach|flatMap|findIndex)\\(") != nil { return nil }
            return (nil, false)
        }
        if enclosingType != nil, capture("^\\s*(if|for|while|switch|catch|return|function|new|super|await)\\b") == nil,
           capture("^\\s*(?:(?:public|protected|private|static|async|get|set|override|readonly|abstract)\\s+)*\\*?\\s*([\\w$#]+)\\s*(?:<[^(]*>)?\\([^=]*(?:\\{|,|\\()\\s*$") != nil {
            return (nil, false)
        }
        return nil
    }

    private static var regexCache: [String: NSRegularExpression] = [:]
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        if let hit = regexCache[pattern] { return hit }
        if regexCache.count > 200 { regexCache.removeAll() }
        let rx = try? NSRegularExpression(pattern: pattern)
        regexCache[pattern] = rx
        return rx
    }
}

// MARK: - 自動字下げ

enum AutoIndent {
    private static let bracketExtensions: Set<String> = ["html", "htm", "xml"]

    /// 自動字下げをする拡張子か。文章やログ、CSV では字下げを変えない
    static func isEnabled(forExtension ext: String) -> Bool {
        CodeLanguage.forExtension(ext) != nil || bracketExtensions.contains(ext.lowercased())
    }

    /// 改行の後ろに入れる文字。caretOffset は、挿入した文字の先頭から数えたカーソルの位置
    static func newline(before: String, after: String, newline: String, unit: String, ext: String) -> (text: String, caretOffset: Int) {
        let indent = String(before.prefix(while: { $0 == " " || $0 == "\t" }))
        let head = before.trimmingCharacters(in: .whitespaces)
        let tail = after.trimmingCharacters(in: .whitespaces)
        // 行頭の空白の中で改行したときは、残りの空白と二重にならないようにそのまま改行する
        if head.isEmpty && !tail.isEmpty { return (newline, (newline as NSString).length) }

        var opens = false
        var closesNext = false
        if let last = head.last, let close: Character = ["{": "}", "(": ")", "[": "]"][last] {
            opens = true
            closesNext = tail.first == close
        } else if ext == "py" && head.hasSuffix(":") {
            opens = true
        } else if ["js", "jsx", "tsx", "html", "htm", "xml"].contains(ext), let tag = openTagName(atEndOf: head) {
            opens = true
            closesNext = tail.hasPrefix("</\(tag)")
        }
        let first = newline + indent + (opens ? unit : "")
        return (closesNext ? first + newline + indent : first, (first as NSString).length)
    }

    /// 行の終わりが開始タグならその名前。「/>」や「=>」、閉じる必要のない HTML のタグは除く
    private static func openTagName(atEndOf line: String) -> String? {
        guard line.hasSuffix(">"), !line.hasSuffix("/>"), !line.hasSuffix("=>"), let lt = line.lastIndex(of: "<") else { return nil }
        let before = line[..<lt].last
        if let b = before, b.isLetter || b.isNumber || b == "_" { // 型引数 (Array<string>)。本文の続きのタグとは見分けない
            return nil
        }
        let body = line[line.index(after: lt)...].dropLast()
        let name = String(body.prefix(while: { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" }))
        if name.isEmpty { return body.isEmpty ? "" : nil } // <> は React のフラグメント
        let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
        return void.contains(name.lowercased()) ? nil : name
    }

    /// その文書で使われている字下げの幅。手がかりがなければ Tab キーと同じタブ文字
    static func unit(in text: NSString) -> String {
        var pos = 0
        var smallest = 0
        var checked = 0
        let limit = min(text.length, 40_000)
        while pos < limit && checked < 400 {
            let line = text.lineRange(for: NSRange(location: pos, length: 0))
            var p = pos
            let first = text.character(at: p)
            if first == 0x09 { return "\t" }
            while p < NSMaxRange(line) && text.character(at: p) == 0x20 { p += 1 }
            let width = p - pos
            // 「 * 」のような範囲コメントの行は、字下げの幅の手がかりにならない
            if width >= 2 && p < NSMaxRange(line) && ![0x2A, 0x0A, 0x0D].contains(text.character(at: p)) {
                smallest = smallest == 0 ? width : min(smallest, width)
            }
            checked += 1
            pos = NSMaxRange(line)
        }
        return smallest == 0 ? "\t" : String(repeating: " ", count: min(8, smallest))
    }

    /// 空白だけの行で閉じ括弧を打ったときの、対応する開き括弧の行の字下げ。見つからなければ nil
    static func closingIndent(for close: String, in text: NSString, at location: Int) -> String? {
        guard let open: String = ["}": "{", ")": "(", "]": "["][close] else { return nil }
        let o = (open as NSString).character(at: 0), c = (close as NSString).character(at: 0)
        var depth = 1
        var p = location - 1
        let limit = max(0, location - 50_000)
        while p >= limit {
            let u = text.character(at: p)
            if u == c { depth += 1 } else if u == o {
                depth -= 1
                if depth == 0 {
                    let line = text.substring(with: text.lineRange(for: NSRange(location: p, length: 0)))
                    return String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                }
            }
            p -= 1
        }
        return nil
    }
}

// MARK: - コメントの切替

enum CommentToggle {
    static func style(forExtension ext: String, firstLine: String) -> CommentStyle? {
        let block = CommentStyle(prefix: "<!--", suffix: "-->")
        switch ext.lowercased() {
        case "java", "swift", "ts", "mts", "cts", "mjs", "cjs":
            return CommentStyle(prefix: "//")
        case "js", "jsx", "tsx":
            // JSX のタグの行は // ではコメントにならない
            let t = firstLine.trimmingCharacters(in: .whitespaces)
            let isTag = t.range(of: "^(<[A-Za-z/>]|\\{/\\*)", options: .regularExpression) != nil
            return isTag ? CommentStyle(prefix: "{/*", suffix: "*/}") : CommentStyle(prefix: "//")
        case "py", "sh", "yml", "yaml", "properties", "toml", "conf":
            return CommentStyle(prefix: "#")
        case "sql":
            return CommentStyle(prefix: "--")
        case "css":
            return CommentStyle(prefix: "/*", suffix: "*/")
        case "html", "htm", "xml", "md", "markdown":
            return block
        default:
            return nil
        }
    }

    /// すべての行がコメントなら外し、そうでなければ付ける。空の行は変えない
    static func toggle(_ lines: [String], style: CommentStyle) -> [String] {
        func split(_ line: String) -> (indent: String, body: String) {
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            return (indent, String(line.dropFirst(indent.count)))
        }
        func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
        func isCommented(_ line: String) -> Bool {
            let body = line.trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix(style.prefix) else { return false }
            guard let suffix = style.suffix else { return true }
            return body.hasSuffix(suffix) && body.count >= style.prefix.count + suffix.count
        }
        let targets = lines.filter { !isBlank($0) }
        guard !targets.isEmpty else { return lines }

        if targets.allSatisfy(isCommented) {
            return lines.map { line in
                if isBlank(line) { return line }
                let (indent, whole) = split(line)
                var body = String(whole.dropFirst(style.prefix.count))
                if body.hasPrefix(" ") { body.removeFirst() }
                if let suffix = style.suffix {
                    while body.last == " " || body.last == "\t" { body.removeLast() }
                    body.removeLast(suffix.count)
                    if body.hasSuffix(" ") { body.removeLast() }
                }
                return indent + body
            }
        }
        // 一番浅い行の字下げにそろえて付けると、外したときに元の字下げへ戻る
        let shallowest = targets.map { split($0).indent }.min(by: { $0.count < $1.count }) ?? ""
        return lines.map { line in
            if isBlank(line) { return line }
            if let suffix = style.suffix {
                // すでに閉じ記号を含む行を囲むと、途中でコメントが終わってしまう
                if line.contains(suffix) || (suffix == "*/}" && line.contains("*/")) { return line }
                let (indent, body) = split(line)
                return "\(indent)\(style.prefix) \(body) \(suffix)"
            }
            let indent = line.hasPrefix(shallowest) ? shallowest : split(line).indent
            return "\(indent)\(style.prefix) \(line.dropFirst(indent.count))"
        }
    }
}
