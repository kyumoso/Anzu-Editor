import Cocoa

enum URLDetector {
    private static let urlRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(?:https?|ftp|file)://[A-Za-z0-9\\-._~:/?#\\[\\]@!$&'()*+,;=%]+|mailto:[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}",
        options: [.caseInsensitive]
    )

    /// v3.25.3: テキスト中のリンクを開く。file:// は「開く」と .app や .command が実行されてしまうため、
    /// Finder で場所を表示するだけにする (以前は1クリックでローカルのアプリやスクリプトを起動できた)。
    static func openSafely(_ url: URL) {
        if url.isFileURL || url.scheme?.lowercased() == "file" {
            let fileURL = URL(fileURLWithPath: url.path)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            } else {
                NSSound.beep()
            }
            return
        }
        NSWorkspace.shared.open(url)
    }

    static func makeOpeningURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let u = URL(string: trimmed), u.scheme != nil {
            return u
        }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let u = URL(string: encoded), u.scheme != nil {
            return u
        }
        return nil
    }

    private static func trimBalancedURLRange(in nsStr: NSString, rawRange: NSRange) -> (NSRange, String)? {
        var end = NSMaxRange(rawRange)
        let start = rawRange.location
        guard end > start else { return nil }

        var openParen = 0
        var closeParen = 0
        var openBracket = 0
        var closeBracket = 0
        for i in start..<end {
            let ch = nsStr.character(at: i)
            if ch == 0x0028 { openParen += 1 }
            else if ch == 0x0029 { closeParen += 1 }
            else if ch == 0x005B { openBracket += 1 }
            else if ch == 0x005D { closeBracket += 1 }
        }

        while end > start {
            let last = nsStr.character(at: end - 1)
            if last == 0x0029 && closeParen > openParen {
                closeParen -= 1
                end -= 1
            } else if last == 0x005D && closeBracket > openBracket {
                closeBracket -= 1
                end -= 1
            } else if last == 0x002E || last == 0x002C || last == 0x003B || last == 0x003A || last == 0x0021 || last == 0x003F || last == 0x0027 {
                end -= 1
            } else {
                break
            }
        }

        let finalLen = end - start
        guard finalLen >= 8 else { return nil }
        let finalRange = NSRange(location: start, length: finalLen)
        let sub = nsStr.substring(with: finalRange)
        if sub.hasSuffix("://") { return nil }
        return (finalRange, sub)
    }

    static func enumerateURLs(in text: String, range: NSRange, block: (NSRange, String) -> Void) {
        guard let rx = urlRegex else { return }
        let nsStr = text as NSString
        let safeLen = min(nsStr.length, NSMaxRange(range))
        guard range.location < safeLen else { return }
        let clamped = NSRange(location: range.location, length: safeLen - range.location)
        rx.enumerateMatches(in: text, options: [], range: clamped) { match, _, _ in
            guard let mr = match?.range, let (cleanRange, urlStr) = trimBalancedURLRange(in: nsStr, rawRange: mr) else { return }
            block(cleanRange, urlStr)
        }
    }

    static func firstURL(in text: String) -> URL? {
        let ns = text as NSString
        guard ns.length >= 8 else { return nil }
        var found: URL?
        enumerateURLs(in: text, range: NSRange(location: 0, length: min(ns.length, 4096))) { _, str in
            if found == nil {
                found = makeOpeningURL(from: str)
            }
        }
        return found
    }
}

/// CSV / TSV の列ごとの色分け。本文の属性は変えず、レイアウトマネージャーが描く直前に色を渡す
struct RainbowColumns {
    let delimiter: unichar
    let palette: [NSColor]
    /// 検索結果や対括弧など、別の色が付いている文字はその色を優先する
    let baseColor: NSColor

    private static let maxLineLength = 400_000

    init?(fileURL: URL?, enabled: Bool) {
        let ext = fileURL?.pathExtension.lowercased() ?? ""
        guard enabled || ext == "csv" || ext == "tsv" else { return nil }
        delimiter = ext == "tsv" ? 0x0009 : 0x002C
        let textSpec = PreferencesManager.shared.prefs.spec(for: .text)
        let isDark = (0.299 * textSpec.bg.r + 0.587 * textSpec.bg.g + 0.114 * textSpec.bg.b) < 0.45
        baseColor = textSpec.fg.nsColor
        palette = isDark ? [
            NSColor(srgbRed: 0.92, green: 0.92, blue: 0.95, alpha: 1.0),
            NSColor(srgbRed: 0.45, green: 0.78, blue: 1.00, alpha: 1.0),
            NSColor(srgbRed: 0.55, green: 0.90, blue: 0.58, alpha: 1.0),
            NSColor(srgbRed: 1.00, green: 0.75, blue: 0.40, alpha: 1.0),
            NSColor(srgbRed: 0.92, green: 0.58, blue: 0.95, alpha: 1.0),
            NSColor(srgbRed: 0.45, green: 0.92, blue: 0.88, alpha: 1.0)
        ] : [
            NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1.0),
            NSColor(srgbRed: 0.04, green: 0.36, blue: 0.76, alpha: 1.0),
            NSColor(srgbRed: 0.08, green: 0.50, blue: 0.20, alpha: 1.0),
            NSColor(srgbRed: 0.72, green: 0.30, blue: 0.04, alpha: 1.0),
            NSColor(srgbRed: 0.52, green: 0.12, blue: 0.66, alpha: 1.0),
            NSColor(srgbRed: 0.04, green: 0.48, blue: 0.52, alpha: 1.0)
        ]
    }

    /// line の各列の範囲。区切り文字は、その左の列に含める
    func columns(of line: NSRange, in text: NSString) -> [NSRange] {
        let length = min(line.length, Self.maxLineLength)
        var buffer = [unichar](repeating: 0, count: length)
        text.getCharacters(&buffer, range: NSRange(location: line.location, length: length))
        var result: [NSRange] = []
        var inQuotes = false
        var start = 0
        for (i, u) in buffer.enumerated() {
            if u == 0x0022 {
                inQuotes.toggle()
            } else if u == delimiter && !inQuotes {
                result.append(NSRange(location: line.location + start, length: i + 1 - start))
                start = i + 1
            }
        }
        result.append(NSRange(location: line.location + start, length: line.length - start))
        return result
    }
}

enum SyntaxHighlighter {
    static let autoURLAttributeKey = NSAttributedString.Key("AnzuAutoDetectedURL")
    private static let bracketPairs: [(open: unichar, close: unichar)] = [
        (0x0028, 0x0029), // ( )
        (0x007B, 0x007D), // { }
        (0x005B, 0x005D), // [ ]
        (0x003C, 0x003E), // < >
        (0x300C, 0x300D), // 「 」
        (0x300E, 0x300F), // 『 』
        (0x3010, 0x3011), // 【 】
        (0xFF08, 0xFF09)  // （ ）
    ]

    private struct MultiBgBackup {
        let range: NSRange
        let prevBg: NSColor?
    }

    private struct BracketBackup {
        let range: NSRange
        let prevFg: NSColor?
        let prevBg: NSColor?
        let prevFont: NSFont?
    }

    private struct DynamicOverlayState {
        var lastSelectedRange: NSRange = NSRange(location: NSNotFound, length: 0)
        var lastLength: Int = -1
        var multiEntries: [MultiBgBackup] = []
        var bracketEntries: [BracketBackup] = []
    }

    private static var regexCache: [String: NSRegularExpression] = [:]
    private static var overlayStates: [ObjectIdentifier: DynamicOverlayState] = [:]
    private static let maxSyntaxHighlightUTF16Length = 400_000

    private static func cachedRegex(_ pattern: String, anchorsMatchLines: Bool = false) -> NSRegularExpression? {
        let key = anchorsMatchLines ? "1:\(pattern)" : "0:\(pattern)"
        if let hit = regexCache[key] { return hit }
        var opts: NSRegularExpression.Options = []
        if anchorsMatchLines { opts.insert(.anchorsMatchLines) }
        guard let rx = try? NSRegularExpression(pattern: pattern, options: opts) else { return nil }
        if regexCache.count > 64 { regexCache.removeAll(keepingCapacity: true) }
        regexCache[key] = rx
        return rx
    }

    /// 入力のたびに全体を色付けし直しても負担にならない長さ
    private static let smallDocumentUTF16Length = 50_000

    /// 色付けの結果がその行だけで決まるなら true。
    /// HTML のタグや Markdown のリンク、ソースの範囲コメント、正規表現での検索は行をまたぐことがあるため、全体を見る必要がある
    private static func isLineLocal(fileURL: URL?, rainbowCSV: Bool) -> Bool {
        let cfg = SearchState.shared.config
        if PreferencesManager.shared.prefs.spec(for: .searchHit).visible && cfg.highlightAll && !cfg.query.isEmpty {
            let query = SearchEngine.effectiveQuery(for: cfg)
            if cfg.matchMode == .regex || query.contains(where: { $0.isNewline }) { return false }
        }
        if rainbowCSV { return true }
        let ext = fileURL?.pathExtension.lowercased() ?? ""
        if let language = CodeLanguage.forExtension(ext) { return !language.hasMultilineTokens }
        return !["md", "markdown", "html", "htm", "xml"].contains(ext)
    }

    /// 編集された行だけを色付けする。行をまたぐ色付けが古いまま残る可能性があるときは false を返すので、
    /// 呼び出し側は入力が落ち着いてから highlight で全体をそろえる
    static func highlightEdited(textStorage: NSTextStorage, editedRange: NSRange, fileURL: URL?, rainbowCSV: Bool, selectedRange: NSRange, fontSizeOverride: CGFloat? = nil) -> Bool {
        let lineLocal = isLineLocal(fileURL: fileURL, rainbowCSV: rainbowCSV)
        if !lineLocal && textStorage.length <= smallDocumentUTF16Length {
            highlight(textStorage: textStorage, fileURL: fileURL, rainbowCSV: rainbowCSV, selectedRange: selectedRange, fontSizeOverride: fontSizeOverride)
            return true
        }
        let text = textStorage.mutableString
        // 改行を入れると、その後ろに残った部分も別の行になる。前後 1 文字を含めて、両側の行も対象にする
        let start = max(0, min(editedRange.location, text.length) - 1)
        let end = min(text.length, NSMaxRange(editedRange) + 1)
        let lines = text.lineRange(for: NSRange(location: start, length: end - start))
        removeCursorOverlays(textStorage: textStorage)
        highlight(lines: lines, of: textStorage, fileURL: fileURL, rainbowCSV: rainbowCSV, fontSizeOverride: fontSizeOverride)
        updateCursorOverlays(textStorage: textStorage, selectedRange: selectedRange, fontSizeOverride: fontSizeOverride)
        return lineLocal
    }

    /// Full syntax + emphasis + search-hit pass (tab switch, theme/zoom, search change, and multi-line syntax after typing pauses).
    /// isFreshText: 本文を入れ替えた直後で、残しておきたいレイアウトがないとき true
    static func highlight(textStorage: NSTextStorage, fileURL: URL?, rainbowCSV: Bool, selectedRange: NSRange, fontSizeOverride: CGFloat? = nil, isFreshText: Bool = false) {
        removeCursorOverlays(textStorage: textStorage)
        highlight(lines: NSRange(location: 0, length: textStorage.length), of: textStorage, fileURL: fileURL, rainbowCSV: rainbowCSV, fontSizeOverride: fontSizeOverride, isFreshText: isFreshText)
        updateCursorOverlays(textStorage: textStorage, selectedRange: selectedRange, fontSizeOverride: fontSizeOverride)
    }

    /// highlightEdited が false を返したあとに、行をまたぐ色付けをそろえる
    static func highlightMultiline(textStorage: NSTextStorage, fileURL: URL?, rainbowCSV: Bool, selectedRange: NSRange, fontSizeOverride: CGFloat? = nil) {
        // 色付けは先頭の一定範囲だけなので、全体を見る必要があるのは検索結果の強調があるときだけ
        let hasSearchHits = SearchState.shared.config.highlightAll && !SearchState.shared.config.query.isEmpty
        let length = hasSearchHits ? textStorage.length : min(textStorage.length, maxSyntaxHighlightUTF16Length)
        let lines = textStorage.mutableString.lineRange(for: NSRange(location: 0, length: length))
        removeCursorOverlays(textStorage: textStorage)
        highlight(lines: lines, of: textStorage, fileURL: fileURL, rainbowCSV: rainbowCSV, fontSizeOverride: fontSizeOverride)
        updateCursorOverlays(textStorage: textStorage, selectedRange: selectedRange, fontSizeOverride: fontSizeOverride)
    }

    /// lines (行の境界にそろえた範囲) の属性を作り直す
    private static func highlight(lines: NSRange, of liveStorage: NSTextStorage, fileURL: URL?, rainbowCSV: Bool, fontSizeOverride: CGFloat?, isFreshText: Bool = false) {
        guard lines.length > 0 else { return }
        let fullText = liveStorage.mutableString.substring(with: lines)
        let nsStr = fullText as NSString
        let fullRange = NSRange(location: 0, length: nsStr.length)

        let prefs = PreferencesManager.shared.prefs
        let textSpec = prefs.spec(for: .text)
        let isDark = (0.299 * textSpec.bg.r + 0.587 * textSpec.bg.g + 0.114 * textSpec.bg.b) < 0.45

        let targetSize = fontSizeOverride ?? prefs.fontSize
        let font = NSFont(name: prefs.fontName, size: targetSize) ?? NSFont.monospacedSystemFont(ofSize: targetSize, weight: .regular)
        let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)

        let tabW = prefs.profile(for: fileURL)?.tabWidth ?? 4
        let unitW = max(("0" as NSString).size(withAttributes: [.font: font]).width, 4.5)
        let paraStyle = NSMutableParagraphStyle()
        paraStyle.tabStops = []
        paraStyle.defaultTabInterval = CGFloat(max(2, tabW)) * unitW

        // v3.25.4: 色付けは作業用のバッファで行い、最後に変わった部分だけを画面側へ反映する。
        // 以前は 1 文字入力するたびに全文の属性を上書きしていたため、文書全体のレイアウトがやり直しになっていた
        let textStorage = NSMutableAttributedString(string: fullText)
        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: font,
            .foregroundColor: textSpec.fg.nsColor,
            .paragraphStyle: paraStyle
        ], range: fullRange)

        let syntaxRange = NSRange(location: 0, length: max(0, min(fullRange.length, maxSyntaxHighlightUTF16Length - lines.location)))
        let ext = fileURL?.pathExtension.lowercased() ?? ""

        // 1. CSV / TSV Rainbow Column Mode
        if rainbowCSV || ext == "csv" || ext == "tsv" {
            // v3.28.0: 列の色は RainbowColumns が、画面に出る行だけ描くときに決める。
            // 以前は全部の列に色の属性を付けていたため、開くだけで長い時間がかかっていた
        } else if ext == "md" || ext == "markdown" {
            applyRegex("^#{1,6}\\s+.*$", to: textStorage, in: syntaxRange, color: isDark ? .systemOrange : NSColor(srgbRed: 0.76, green: 0.26, blue: 0.06, alpha: 1.0), font: boldFont, anchorsMatchLines: true)
            applyRegex("`[^`\\n]+`", to: textStorage, in: syntaxRange, color: isDark ? .systemTeal : NSColor(srgbRed: 0.06, green: 0.44, blue: 0.50, alpha: 1.0), font: nil)
            applyRegex("\\*\\*[^*\\n]+\\*\\*", to: textStorage, in: syntaxRange, color: textSpec.fg.nsColor, font: boldFont)
            applyRegex("\\[[^\\]]+\\]\\([^\\)]+\\)", to: textStorage, in: syntaxRange, color: .systemBlue, font: nil)
        } else if ext == "html" || ext == "htm" || ext == "xml" {
            applyRegex("</?[a-zA-Z0-9:-]+[^>]*>", to: textStorage, in: syntaxRange, color: isDark ? NSColor(srgbRed: 0.45, green: 0.75, blue: 1.0, alpha: 1.0) : NSColor(srgbRed: 0.05, green: 0.35, blue: 0.75, alpha: 1.0), font: nil)
            applyRegex("\"[^\"]*\"", to: textStorage, in: syntaxRange, color: isDark ? NSColor(srgbRed: 0.62, green: 0.88, blue: 0.55, alpha: 1.0) : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.18, alpha: 1.0), font: nil)
            applyRegex("<!--[\\s\\S]*?-->", to: textStorage, in: syntaxRange, color: .systemGray, font: nil)
        } else if let language = CodeLanguage.forExtension(ext) {
            // v3.28.0: 文字列とコメントを順に読み分ける (以前は「i--」の後ろもコメントの色になっていた)
            let target = NSRange(location: lines.location, length: syntaxRange.length)
            let keywordColor = isDark ? NSColor(srgbRed: 0.95, green: 0.55, blue: 0.78, alpha: 1.0) : NSColor(srgbRed: 0.60, green: 0.08, blue: 0.48, alpha: 1.0)
            for token in language.tokens(in: liveStorage.mutableString, range: target) {
                let r = NSIntersectionRange(token.range, target)
                guard r.length > 0 else { continue }
                let color: NSColor
                switch token.kind {
                case .keyword: color = keywordColor
                case .string: color = isDark ? NSColor(srgbRed: 0.62, green: 0.88, blue: 0.55, alpha: 1.0) : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.18, alpha: 1.0)
                case .comment: color = .systemGray
                case .annotation: color = isDark ? NSColor(srgbRed: 0.90, green: 0.80, blue: 0.45, alpha: 1.0) : NSColor(srgbRed: 0.52, green: 0.40, blue: 0.02, alpha: 1.0)
                case .tag: color = isDark ? NSColor(srgbRed: 0.45, green: 0.75, blue: 1.0, alpha: 1.0) : NSColor(srgbRed: 0.05, green: 0.35, blue: 0.75, alpha: 1.0)
                }
                let local = NSRange(location: r.location - lines.location, length: r.length)
                textStorage.addAttribute(.foregroundColor, value: color, range: local)
                if token.kind == .keyword { textStorage.addAttribute(.font, value: boldFont, range: local) }
            }
        } else if ext == "log" {
            applyRegex("\\b(func|let|var|if|else|for|while|return|import|class|struct|SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|JOIN|AND|OR|true|false|null|None|def)\\b", to: textStorage, in: syntaxRange, color: isDark ? NSColor(srgbRed: 0.95, green: 0.55, blue: 0.78, alpha: 1.0) : NSColor(srgbRed: 0.60, green: 0.08, blue: 0.48, alpha: 1.0), font: boldFont)
            applyRegex("\"[^\"\\n]*\"|'[^'\\n]*'", to: textStorage, in: syntaxRange, color: isDark ? NSColor(srgbRed: 0.62, green: 0.88, blue: 0.55, alpha: 1.0) : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.18, alpha: 1.0), font: nil)
            applyRegex("//.*$|#.*$|--.*$", to: textStorage, in: syntaxRange, color: .systemGray, font: nil, anchorsMatchLines: true)
        }

        // 2. Sakura Emphasis Keywords
        let kwList = prefs.emphasisKeywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !kwList.isEmpty {
            let escaped = kwList.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            applyRegex("(\(escaped))", to: textStorage, in: syntaxRange, color: isDark ? NSColor(srgbRed: 1.0, green: 0.46, blue: 0.46, alpha: 1.0) : NSColor(srgbRed: 0.84, green: 0.12, blue: 0.12, alpha: 1.0), font: boldFont)
        }

        // 2.5 Automatic Clickable URL Highlight
        if PreferencesManager.shared.autoLinkURLs {
            let linkCol = isDark
                ? NSColor(srgbRed: 0.38, green: 0.75, blue: 1.00, alpha: 1.0)
                : NSColor(srgbRed: 0.03, green: 0.40, blue: 0.85, alpha: 1.0)
            URLDetector.enumerateURLs(in: fullText, range: syntaxRange) { urlRange, urlStr in
                textStorage.addAttributes([
                    .foregroundColor: linkCol,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: linkCol.withAlphaComponent(0.82),
                    Self.autoURLAttributeKey: urlStr
                ], range: urlRange)
            }
        }

        // 3. Search Hits Highlight
        let searchSpec = prefs.spec(for: .searchHit)
        let searchCfg = SearchState.shared.config
        if searchSpec.visible && searchCfg.highlightAll && !searchCfg.query.isEmpty {
            let matches = SearchEngine.allMatches(in: fullText, config: searchCfg)
            for r in matches {
                textStorage.addAttributes([
                    .backgroundColor: searchSpec.bg.nsColor,
                    .foregroundColor: searchSpec.fg.nsColor
                ], range: r)
            }
        }
        textStorage.endEditing()
        if isFreshText {
            // v3.28.0: 比べる相手がないので、そのまま渡す。代替フォントへの補正は、画面側が必要になった部分だけ行う。
            // 補正した後の属性を渡すと、日本語と英数字が細かく混ざる CSV では数万回の書き換えになっていた
            liveStorage.beginEditing()
            textStorage.enumerateAttributes(in: fullRange) { attrs, range, _ in
                liveStorage.setAttributes(attrs, range: NSRange(location: lines.location + range.location, length: range.length))
            }
            liveStorage.endEditing()
            return
        }
        // 画面側は全角文字などのフォントを AppKit が代替フォントに補正しているので、同じ補正をかけてから比べる
        textStorage.fixAttributes(in: fullRange)
        applyChangedAttributes(from: textStorage, to: liveStorage, at: lines.location)
    }

    /// v3.25.4: 属性が変わった範囲だけを書き換える (変わっていない部分のレイアウトを保つため)
    private static func applyChangedAttributes(from desired: NSAttributedString, to live: NSTextStorage, at offset: Int) {
        let length = min(desired.length, live.length - offset)
        var changes: [(range: NSRange, attrs: [NSAttributedString.Key: Any])] = []
        var pos = 0
        while pos < length {
            var wantRange = NSRange()
            var haveRange = NSRange()
            // 辞書を Swift の型に変換すると時間がかかるので、違っていたときだけ取り出す
            var wantCF = CFRange(), haveCF = CFRange()
            let wantAttrs = CFAttributedStringGetAttributes(desired, pos, &wantCF)
            let haveAttrs = CFAttributedStringGetAttributes(live, offset + pos, &haveCF)
            wantRange = NSRange(location: wantCF.location, length: wantCF.length)
            haveRange = NSRange(location: haveCF.location - offset, length: haveCF.length)
            let end = min(NSMaxRange(wantRange), NSMaxRange(haveRange), length)
            if wantAttrs !== haveAttrs && !CFEqual(wantAttrs, haveAttrs) {
                let want = desired.attributes(at: pos, effectiveRange: nil)
                if let last = changes.last, NSMaxRange(last.range) == pos, (last.attrs as NSDictionary).isEqual(to: want) {
                    changes[changes.count - 1].range.length += end - pos
                } else {
                    changes.append((NSRange(location: pos, length: end - pos), want))
                }
            }
            pos = end
        }
        guard !changes.isEmpty else { return }
        live.beginEditing()
        for change in changes {
            live.setAttributes(change.attrs, range: NSRange(location: offset + change.range.location, length: change.range.length))
        }
        live.endEditing()
    }

    /// Lightweight differential pass for cursor movement & selection changes (no regex or full-document attribute reset!).
    static func updateCursorOverlays(textStorage: NSTextStorage, selectedRange: NSRange, fontSizeOverride: CGFloat? = nil) {
        let nsStr = textStorage.mutableString as NSString
        let docLen = nsStr.length
        let storageID = ObjectIdentifier(textStorage)
        guard docLen > 0 else {
            overlayStates.removeValue(forKey: storageID)
            return
        }

        let oldState = overlayStates[storageID] ?? DynamicOverlayState()
        if oldState.lastLength == docLen && oldState.lastSelectedRange == selectedRange {
            return
        }

        let prefs = PreferencesManager.shared.prefs
        let wantMulti = prefs.autoHighlightSelectedWord && selectedRange.length >= 2 && selectedRange.length <= 60 && NSMaxRange(selectedRange) <= docLen
        let brSpec = prefs.spec(for: .bracketMatch)
        let newBrackets = brSpec.visible ? findMatchingBracketRanges(in: nsStr, cursorLoc: selectedRange.location) : nil

        let hadOldOverlays = (oldState.lastLength == docLen) && (!oldState.multiEntries.isEmpty || !oldState.bracketEntries.isEmpty)
        if !hadOldOverlays && !wantMulti && newBrackets == nil {
            var clean = DynamicOverlayState()
            clean.lastSelectedRange = selectedRange
            clean.lastLength = docLen
            overlayStates[storageID] = clean
            return
        }

        let textSpec = prefs.spec(for: .text)
        let isDark = (0.299 * textSpec.bg.r + 0.587 * textSpec.bg.g + 0.114 * textSpec.bg.b) < 0.45
        let targetSize = fontSizeOverride ?? prefs.fontSize
        let font = NSFont(name: prefs.fontName, size: targetSize) ?? NSFont.monospacedSystemFont(ofSize: targetSize, weight: .regular)
        let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)

        textStorage.beginEditing()
        if oldState.lastLength == docLen { restore(oldState, in: textStorage) }
        let nextState = applyDynamicOverlaysInEditingSession(
            textStorage: textStorage,
            nsStr: nsStr,
            prefs: prefs,
            isDark: isDark,
            font: font,
            boldFont: boldFont,
            selectedRange: selectedRange,
            brackets: newBrackets
        )
        overlayStates[storageID] = nextState
        textStorage.endEditing()
    }

    /// 対括弧や選択語の強調を外して、元の属性に戻す
    private static func removeCursorOverlays(textStorage: NSTextStorage) {
        guard let state = overlayStates.removeValue(forKey: ObjectIdentifier(textStorage)),
              state.lastLength == textStorage.length,
              !state.multiEntries.isEmpty || !state.bracketEntries.isEmpty else { return }
        textStorage.beginEditing()
        restore(state, in: textStorage)
        textStorage.endEditing()
    }

    private static func restore(_ state: DynamicOverlayState, in textStorage: NSTextStorage) {
        // Restore brackets in reverse order first, then multi-word backgrounds
        for b in state.bracketEntries.reversed() {
            if let fg = b.prevFg { textStorage.addAttribute(.foregroundColor, value: fg, range: b.range) }
            else { textStorage.removeAttribute(.foregroundColor, range: b.range) }

            if let bg = b.prevBg { textStorage.addAttribute(.backgroundColor, value: bg, range: b.range) }
            else { textStorage.removeAttribute(.backgroundColor, range: b.range) }

            if let f = b.prevFont { textStorage.addAttribute(.font, value: f, range: b.range) }
        }
        for m in state.multiEntries {
            if let bg = m.prevBg { textStorage.addAttribute(.backgroundColor, value: bg, range: m.range) }
            else { textStorage.removeAttribute(.backgroundColor, range: m.range) }
        }
    }

    /// 本文の編集に合わせて、強調している位置をずらす。編集された部分にかかる強調は、行の色付けで消えるので忘れてよい
    static func shiftCursorOverlays(textStorage: NSTextStorage, editedRange: NSRange, delta: Int) {
        let id = ObjectIdentifier(textStorage)
        guard var state = overlayStates[id] else { return }
        let oldEnd = NSMaxRange(editedRange) - delta
        func shifted(_ r: NSRange) -> NSRange? {
            if NSMaxRange(r) <= editedRange.location { return r }
            return r.location >= oldEnd ? NSRange(location: r.location + delta, length: r.length) : nil
        }
        state.multiEntries = state.multiEntries.compactMap { e in
            shifted(e.range).map { MultiBgBackup(range: $0, prevBg: e.prevBg) }
        }
        state.bracketEntries = state.bracketEntries.compactMap { e in
            shifted(e.range).map { BracketBackup(range: $0, prevFg: e.prevFg, prevBg: e.prevBg, prevFont: e.prevFont) }
        }
        state.lastLength += delta
        state.lastSelectedRange = NSRange(location: NSNotFound, length: 0)
        overlayStates[id] = state
    }

    private static func applyDynamicOverlaysInEditingSession(
        textStorage: NSMutableAttributedString,
        nsStr: NSString,
        prefs: AppPreferences,
        isDark: Bool,
        font: NSFont,
        boldFont: NSFont,
        selectedRange: NSRange,
        brackets: (NSRange, NSRange)?
    ) -> DynamicOverlayState {
        var state = DynamicOverlayState()
        state.lastSelectedRange = selectedRange
        state.lastLength = nsStr.length

        // Auto Multi-Highlight of Selected Word
        if prefs.autoHighlightSelectedWord,
           selectedRange.length >= 2,
           selectedRange.length <= 60,
           NSMaxRange(selectedRange) <= nsStr.length {
            let word = nsStr.substring(with: selectedRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if word.count >= 2 && !word.contains("\n") && !word.contains("\r") {
                var loc = 0
                var matchCap = 0
                let scanLimit = min(nsStr.length, maxSyntaxHighlightUTF16Length)
                let multiBg = isDark
                    ? NSColor(srgbRed: 0.16, green: 0.44, blue: 0.36, alpha: 0.75)
                    : NSColor(srgbRed: 0.68, green: 0.95, blue: 0.72, alpha: 0.65)
                while loc < scanLimit && matchCap < 400 {
                    let found = nsStr.range(of: word, options: [], range: NSRange(location: loc, length: scanLimit - loc))
                    if found.location == NSNotFound { break }
                    if found != selectedRange {
                        let prevBg = textStorage.attribute(.backgroundColor, at: found.location, effectiveRange: nil) as? NSColor
                        state.multiEntries.append(MultiBgBackup(range: found, prevBg: prevBg))
                        textStorage.addAttribute(.backgroundColor, value: multiBg, range: found)
                        matchCap += 1
                    }
                    loc = NSMaxRange(found)
                }
            }
        }

        // Matching Bracket Highlight
        let brSpec = prefs.spec(for: .bracketMatch)
        if brSpec.visible {
            if let (r1, r2) = brackets {
                let targetFont = brSpec.bold ? boldFont : font
                for r in [r1, r2] where NSMaxRange(r) <= nsStr.length {
                    let prevFg = textStorage.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor
                    let prevBg = textStorage.attribute(.backgroundColor, at: r.location, effectiveRange: nil) as? NSColor
                    let prevFont = textStorage.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont
                    state.bracketEntries.append(BracketBackup(range: r, prevFg: prevFg, prevBg: prevBg, prevFont: prevFont))
                    textStorage.addAttributes([
                        .foregroundColor: brSpec.fg.nsColor,
                        .backgroundColor: brSpec.bg.nsColor,
                        .font: targetFont
                    ], range: r)
                }
            }
        }

        return state
    }

    /// Zero-allocation UTF-16 code-unit bracket matching scan.
    private static func findMatchingBracketRanges(in nsStr: NSString, cursorLoc: Int) -> (NSRange, NSRange)? {
        let len = nsStr.length
        guard len >= 2 else { return nil }
        let p0 = cursorLoc
        let p1 = cursorLoc - 1

        for pos in [p0, p1] where pos >= 0 && pos < len {
            let u = nsStr.character(at: pos)
            if let pair = bracketPairs.first(where: { $0.open == u }) {
                var depth = 1
                var scan = pos + 1
                let maxScan = min(len, pos + 20_000)
                while scan < maxScan {
                    let c = nsStr.character(at: scan)
                    if c == pair.open { depth += 1 }
                    else if c == pair.close {
                        depth -= 1
                        if depth == 0 {
                            return (NSRange(location: pos, length: 1), NSRange(location: scan, length: 1))
                        }
                    }
                    scan += 1
                }
            } else if let pair = bracketPairs.first(where: { $0.close == u }) {
                var depth = 1
                var scan = pos - 1
                let minScan = max(0, pos - 20_000)
                while scan >= minScan {
                    let c = nsStr.character(at: scan)
                    if c == pair.close { depth += 1 }
                    else if c == pair.open {
                        depth -= 1
                        if depth == 0 {
                            return (NSRange(location: scan, length: 1), NSRange(location: pos, length: 1))
                        }
                    }
                    scan -= 1
                }
            }
        }
        return nil
    }

    private static func applyRegex(_ pattern: String, to storage: NSMutableAttributedString, in range: NSRange, color: NSColor, font: NSFont?, anchorsMatchLines: Bool = false) {
        guard let rx = cachedRegex(pattern, anchorsMatchLines: anchorsMatchLines) else { return }
        rx.enumerateMatches(in: storage.string, options: [], range: range) { match, _, _ in
            guard let r = match?.range else { return }
            storage.addAttribute(.foregroundColor, value: color, range: r)
            if let f = font { storage.addAttribute(.font, value: f, range: r) }
        }
    }
}

enum PreviewRenderer {
    private static let inlineCodeRx = try? NSRegularExpression(pattern: "`([^`]+)`")
    private static let inlineBoldRx = try? NSRegularExpression(pattern: "\\*\\*([^*]+)\\*\\*")
    private static let inlineLinkRx = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\(([^\\)]+)\\)")

    static func renderHTML(for text: String, fileURL: URL?, mobileWidth: Bool) -> String {
        let isDark = PreferencesManager.shared.isDarkUI
        let ext = fileURL?.pathExtension.lowercased() ?? ""
        let pageBg = isDark ? (mobileWidth ? "#111318" : "#181A20") : (mobileWidth ? "#f4f4f6" : "#ffffff")
        let cardBg = isDark ? "#181A20" : "#ffffff"
        let borderCol = isDark ? "#343946" : "#d0d7de"
        let fgCol = isDark ? "#e6edf3" : "#1f2328"
        let h1Col = isDark ? "#ff9e5e" : "#b84a0e"
        let hBorder = isDark ? "#2d323e" : "#e5e7eb"
        let codeBg = isDark ? "#262a34" : "#f3f4f6"
        let quoteBg = isDark ? "#20242d" : "#fffaf5"
        let quoteFg = isDark ? "#9ca3af" : "#57606a"
        let thBg = isDark ? "#232731" : "#fdf3e7"
        let linkCol = isDark ? "#58a6ff" : "#0969da"

        let containerStyle = mobileWidth
            ? "max-width: 390px; margin: 16px auto; border: 1px solid \(borderCol); border-radius: 12px; box-shadow: 0 6px 20px rgba(0,0,0,0.22); background: \(cardBg);"
            : "max-width: 920px; margin: 0 auto; background: \(cardBg);"

        if ext == "html" || ext == "htm" {
            if mobileWidth {
                return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body style=\"background:\(pageBg);color:\(fgCol);margin:0;padding:12px;\"><div style=\"\(containerStyle) padding:12px;overflow:auto;\">\(text)</div></body></html>"
            }
            return text
        }

        let bodyHTML = markdownToHTML(text)
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font-family: -apple-system, "Hiragino Sans", sans-serif; line-height: 1.7; color: \(fgCol); background: \(pageBg); margin: 0; padding: 18px; }
        .wrap { \(containerStyle) padding: 18px 26px; }
        h1, h2, h3 { border-bottom: 1px solid \(hBorder); padding-bottom: 0.28em; }
        h1 { color: \(h1Col); }
        a { color: \(linkCol); }
        code { background: \(codeBg); padding: 2px 6px; border-radius: 4px; font-family: Menlo, monospace; font-size: 0.9em; }
        pre { background: #13151a; color: #f8f8f2; padding: 12px; border-radius: 6px; overflow-x: auto; border: 1px solid \(hBorder); }
        pre code { background: transparent; color: inherit; padding: 0; }
        blockquote { margin: 0; padding: 4px 14px; color: \(quoteFg); border-left: 4px solid #d97228; background: \(quoteBg); }
        table { border-collapse: collapse; width: 100%; margin: 12px 0; }
        th, td { border: 1px solid \(borderCol); padding: 7px 10px; text-align: left; }
        th { background: \(thBg); }
        hr { border: none; border-top: 1px solid \(hBorder); }
        </style></head><body><div class="wrap">\(bodyHTML)</div></body></html>
        """
    }

    private static func escapeHTML(_ s: String) -> String {
        // v3.25.3: 「"」「'」もエスケープする。以前はリンクの URL に「"」を含めると属性を書き換えられ、
        // プレビュー内でスクリプトを実行できた (例: [x](a" onmouseover="...))
        return s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static let htmlTagSplitRx = try? NSRegularExpression(pattern: "<[^>]+>")

    private static func linkifyBareURLsOutsideTags(_ html: String) -> String {
        guard PreferencesManager.shared.autoLinkURLs, let tagRx = htmlTagSplitRx else { return html }
        let ns = html as NSString
        let fullLen = ns.length
        guard fullLen >= 8 else { return html }

        var out = ""
        var cursor = 0
        var insideAnchor = false
        var insideCode = false

        func processPlainChunk(_ chunk: String) -> String {
            if insideAnchor || insideCode { return chunk }
            let cns = chunk as NSString
            var res = ""
            var pos = 0
            URLDetector.enumerateURLs(in: chunk, range: NSRange(location: 0, length: cns.length)) { r, urlStr in
                if r.location > pos {
                    res += cns.substring(with: NSRange(location: pos, length: r.location - pos))
                }
                let href = urlStr.replacingOccurrences(of: "&amp;", with: "&")
                res += "<a href=\"\(href)\">\(urlStr)</a>"
                pos = NSMaxRange(r)
            }
            if pos < cns.length {
                res += cns.substring(from: pos)
            }
            return res
        }

        tagRx.enumerateMatches(in: html, options: [], range: NSRange(location: 0, length: fullLen)) { m, _, _ in
            guard let mr = m?.range else { return }
            if mr.location > cursor {
                out += processPlainChunk(ns.substring(with: NSRange(location: cursor, length: mr.location - cursor)))
            }
            let tag = ns.substring(with: mr)
            let lower = tag.lowercased()
            if lower.hasPrefix("<a ") || lower == "<a>" { insideAnchor = true }
            else if lower.hasPrefix("</a") { insideAnchor = false }
            else if lower.hasPrefix("<code") { insideCode = true }
            else if lower.hasPrefix("</code") { insideCode = false }
            out += tag
            cursor = NSMaxRange(mr)
        }
        if cursor < fullLen {
            out += processPlainChunk(ns.substring(from: cursor))
        }
        return out
    }

    private static func inlineMD(_ raw: String) -> String {
        var s = escapeHTML(raw)
        if let rx = inlineCodeRx {
            s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<code>$1</code>")
        }
        if let rx = inlineBoldRx {
            s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "<strong>$1</strong>")
        }
        if let rx = inlineLinkRx {
            // v3.25.3: javascript: / data: / vbscript: などのリンクは無効化する (プレビューでのスクリプト実行を防ぐ)
            let ns = s as NSString
            var out = ""
            var cursor = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let label = ns.substring(with: m.range(at: 1))
                let href = ns.substring(with: m.range(at: 2))
                if isSafeLinkHref(href) {
                    out += "<a href=\"\(href)\">\(label)</a>"
                } else {
                    out += label
                }
                cursor = NSMaxRange(m.range)
            }
            out += ns.substring(from: cursor)
            s = out
        }
        return linkifyBareURLsOutsideTags(s)
    }

    /// スキームなし (相対パス・#アンカー) か、http / https / mailto / ftp のリンクだけを許可する
    static func isSafeLinkHref(_ escapedHref: String) -> Bool {
        let decoded = escapedHref.replacingOccurrences(of: "&amp;", with: "&")
        let compact = decoded.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0.value >= 0x20 }
        let lower = String(String.UnicodeScalarView(compact)).lowercased()
        guard let colon = lower.firstIndex(of: ":") else { return true }
        let scheme = lower[..<colon]
        // 「:」より前に / ? # があれば、スキームではなく相対パスの一部
        if scheme.contains(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { return true }
        return ["http", "https", "mailto", "ftp"].contains(String(scheme))
    }

    static func markdownToHTML(_ md: String) -> String {
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var html: [String] = []
        html.reserveCapacity(lines.count)
        var inCode = false, inList = false, inTable = false

        for line in lines {
            if line.hasPrefix("```") {
                if inCode { html.append("</code></pre>"); inCode = false }
                else {
                    if inList { html.append("</ul>"); inList = false }
                    if inTable { html.append("</table>"); inTable = false }
                    html.append("<pre><code>"); inCode = true
                }
                continue
            }
            if inCode { html.append(escapeHTML(line) + "\n"); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                if inList { html.append("</ul>"); inList = false }
                if inTable { html.append("</table>"); inTable = false }
                continue
            }
            if t == "---" || t == "***" { html.append("<hr>"); continue }
            if t.hasPrefix("|") && t.hasSuffix("|") {
                let cells = t.dropFirst().dropLast().components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy({ $0 == "-" || $0 == ":" }) && !$0.isEmpty }) { continue }
                if !inTable {
                    html.append("<table>"); inTable = true
                    html.append("<tr>" + cells.map { "<th>\(inlineMD($0))</th>" }.joined() + "</tr>")
                } else {
                    html.append("<tr>" + cells.map { "<td>\(inlineMD($0))</td>" }.joined() + "</tr>")
                }
                continue
            } else if inTable { html.append("</table>"); inTable = false }

            if line.hasPrefix("### ") { html.append("<h3>\(inlineMD(String(line.dropFirst(4))))</h3>") }
            else if line.hasPrefix("## ") { html.append("<h2>\(inlineMD(String(line.dropFirst(3))))</h2>") }
            else if line.hasPrefix("# ") { html.append("<h1>\(inlineMD(String(line.dropFirst(2))))</h1>") }
            else if line.hasPrefix("> ") { html.append("<blockquote>\(inlineMD(String(line.dropFirst(2))))</blockquote>") }
            else if t.hasPrefix("- ") || t.hasPrefix("* ") {
                if !inList { html.append("<ul>"); inList = true }
                html.append("<li>\(inlineMD(String(t.dropFirst(2))))</li>")
            } else {
                if inList { html.append("</ul>"); inList = false }
                html.append("<p>\(inlineMD(line))</p>")
            }
        }
        if inCode { html.append("</code></pre>") }
        if inList { html.append("</ul>") }
        if inTable { html.append("</table>") }
        return html.joined(separator: "\n")
    }
}
