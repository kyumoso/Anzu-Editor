import Cocoa
import CryptoKit
import WebKit

// MARK: - Reusable macOS 26 Native Liquid Glass Surface (with Flat Matte Fallback & ON/OFF Toggle)
final class AnzuGlassSurfaceView: FlippedView {
    enum SurfaceRole {
        case windowChrome      // Main tab/toolbar/status chrome
        case sidebar           // Left sidebar in Developer Utility
        case floatingPill      // Pill toolbar / hover badge / progress bar
        case card              // Dialog progress card / secondary panel
    }

    var role: SurfaceRole = .windowChrome
    var glassCornerRadius: CGFloat = 0 { didSet { refreshGlass() } }
    var customTintColor: NSColor? = nil { didSet { refreshGlass() } }
    var fallbackBackgroundColor: NSColor? = nil { didSet { refreshGlass() } }
    var borderStrokeColor: NSColor? = nil { didSet { needsDisplay = true } }
    var drawBottomSeparator: Bool = false { didSet { needsDisplay = true } }
    var drawTopSeparator: Bool = false { didSet { needsDisplay = true } }
    var drawRightSeparator: Bool = false { didSet { needsDisplay = true } }

    private var nativeGlassView: NSView?

    init(frame: NSRect = .zero, role: SurfaceRole = .windowChrome, cornerRadius: CGFloat = 0) {
        self.role = role
        self.glassCornerRadius = cornerRadius
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = (cornerRadius == 0)
        setupGlassLayerIfAvailable()
        refreshGlass()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupGlassLayerIfAvailable() {
        if #available(macOS 26.0, *) {
            let gv = NSGlassEffectView(frame: bounds)
            gv.autoresizingMask = [.width, .height]
            gv.cornerRadius = glassCornerRadius
            gv.style = (role == .floatingPill) ? .regular : .regular
            addSubview(gv, positioned: .below, relativeTo: subviews.first)
            nativeGlassView = gv
        }
    }

    func refreshGlass() {
        let enabled = PreferencesManager.shared.enableLiquidGlass
        let isDark = PreferencesManager.shared.isDarkUI

        if #available(macOS 26.0, *), let gv = nativeGlassView as? NSGlassEffectView {
            gv.isHidden = !enabled
            gv.cornerRadius = glassCornerRadius
            if let custom = customTintColor {
                gv.tintColor = custom
            } else {
                switch role {
                case .windowChrome:
                    gv.tintColor = isDark
                        ? NSColor(srgbRed: 0.10, green: 0.115, blue: 0.145, alpha: 0.42)
                        : NSColor(srgbRed: 0.96, green: 0.965, blue: 0.98, alpha: 0.48)
                case .sidebar:
                    gv.tintColor = isDark
                        ? NSColor(srgbRed: 0.11, green: 0.125, blue: 0.16, alpha: 0.36)
                        : NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 0.42)
                case .floatingPill:
                    gv.tintColor = isDark
                        ? NSColor(srgbRed: 0.14, green: 0.16, blue: 0.21, alpha: 0.50)
                        : NSColor(srgbRed: 0.98, green: 0.985, blue: 1.0, alpha: 0.62)
                case .card:
                    gv.tintColor = isDark
                        ? NSColor(srgbRed: 0.12, green: 0.135, blue: 0.17, alpha: 0.45)
                        : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.55)
                }
            }
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        nativeGlassView?.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        let enabled = PreferencesManager.shared.enableLiquidGlass
        let isDark = PreferencesManager.shared.isDarkUI

        if !enabled || nativeGlassView == nil {
            let bg: NSColor = fallbackBackgroundColor ?? {
                switch role {
                case .windowChrome:
                    return isDark ? NSColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: 1.0) : NSColor(calibratedWhite: 0.94, alpha: 1.0)
                case .sidebar:
                    return isDark ? NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0) : NSColor(calibratedWhite: 0.92, alpha: 1.0)
                case .floatingPill, .card:
                    return isDark ? NSColor(srgbRed: 0.17, green: 0.185, blue: 0.22, alpha: 1.0) : NSColor(calibratedWhite: 0.96, alpha: 1.0)
                }
            }()
            bg.setFill()
            if glassCornerRadius > 0 {
                NSBezierPath(roundedRect: bounds, xRadius: glassCornerRadius, yRadius: glassCornerRadius).fill()
            } else {
                bounds.fill()
            }
        }

        if let stroke = borderStrokeColor {
            stroke.setStroke()
            let r = bounds.insetBy(dx: 0.5, dy: 0.5)
            let p = glassCornerRadius > 0
                ? NSBezierPath(roundedRect: r, xRadius: glassCornerRadius, yRadius: glassCornerRadius)
                : NSBezierPath(rect: r)
            p.lineWidth = 1.0
            p.stroke()
        }

        let sepCol = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.11)
            : NSColor(calibratedWhite: 0.0, alpha: 0.12)
        if drawBottomSeparator {
            sepCol.setStroke()
            let l = NSBezierPath()
            l.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
            l.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
            l.stroke()
        }
        if drawTopSeparator {
            sepCol.setStroke()
            let l = NSBezierPath()
            l.move(to: NSPoint(x: 0, y: 0.5))
            l.line(to: NSPoint(x: bounds.width, y: 0.5))
            l.stroke()
        }
        if drawRightSeparator {
            sepCol.setStroke()
            let l = NSBezierPath()
            l.move(to: NSPoint(x: bounds.width - 0.5, y: 0))
            l.line(to: NSPoint(x: bounds.width - 0.5, y: bounds.height))
            l.stroke()
        }
    }
}

// MARK: - Offline Developer Utility Engine (Zero External Dependencies)
enum DevUtilOutcome<T> {
    case success(T)
    case failure(String)
    var value: T? {
        if case .success(let v) = self { return v }
        return nil
    }
}

enum DevUtilityEngine {
    // MARK: JSON / XML / YAML
    static func formatJSON(_ input: String, pretty: Bool) -> DevUtilOutcome<String> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("入力が空です") }
        guard let data = trimmed.data(using: .utf8) else { return .failure("UTF-8 変換に失敗しました") }
        do {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            var opts: JSONSerialization.WritingOptions = [.sortedKeys]
            if pretty { opts.insert(.prettyPrinted) }
            if #available(macOS 10.15, *) { opts.insert(.withoutEscapingSlashes) }
            let out = try JSONSerialization.data(withJSONObject: obj, options: opts)
            return .success(String(decoding: out, as: UTF8.self))
        } catch {
            return .failure("JSON 構文エラー: \(error.localizedDescription)")
        }
    }

    static func formatXML(_ input: String, pretty: Bool) -> DevUtilOutcome<String> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("入力が空です") }
        do {
            let doc = try XMLDocument(xmlString: trimmed, options: [.nodePreserveWhitespace])
            let opts: XMLNode.Options = pretty ? [.nodePrettyPrint] : [.nodeCompactEmptyElement]
            let out = doc.xmlString(options: opts)
            return .success(out)
        } catch {
            return .failure("XML 構文エラー: \(error.localizedDescription)")
        }
    }

    static func jsonToYAML(_ input: String) -> DevUtilOutcome<String> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("入力が空です") }
        guard let data = trimmed.data(using: .utf8) else { return .failure("UTF-8 変換に失敗しました") }
        do {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            return .success(serializeYAML(obj, indent: 0))
        } catch {
            return .failure("JSON パースエラー: \(error.localizedDescription)")
        }
    }

    static func yamlToJSON(_ input: String, pretty: Bool = true) -> DevUtilOutcome<String> {
        switch parseSimpleYAML(input) {
        case .failure(let msg):
            return .failure(msg)
        case .success(let obj):
            do {
                var opts: JSONSerialization.WritingOptions = [.sortedKeys]
                if pretty { opts.insert(.prettyPrinted) }
                if #available(macOS 10.15, *) { opts.insert(.withoutEscapingSlashes) }
                let data = try JSONSerialization.data(withJSONObject: obj, options: opts)
                return .success(String(decoding: data, as: UTF8.self))
            } catch {
                return .failure("JSON 変換エラー: \(error.localizedDescription)")
            }
        }
    }

    static func formatYAML(_ input: String) -> DevUtilOutcome<String> {
        switch parseSimpleYAML(input) {
        case .failure(let msg): return .failure(msg)
        case .success(let obj): return .success(serializeYAML(obj, indent: 0))
        }
    }

    static func xmlToJSON(_ input: String) -> DevUtilOutcome<String> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("入力が空です") }
        do {
            let doc = try XMLDocument(xmlString: trimmed, options: [])
            guard let root = doc.rootElement() else { return .failure("ルート要素が見つかりません") }
            let dict: [String: Any] = [root.name ?? "root": xmlElementToObject(root)]
            var opts: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
            if #available(macOS 10.15, *) { opts.insert(.withoutEscapingSlashes) }
            let data = try JSONSerialization.data(withJSONObject: dict, options: opts)
            return .success(String(decoding: data, as: UTF8.self))
        } catch {
            return .failure("XML パースエラー: \(error.localizedDescription)")
        }
    }

    private static func xmlElementToObject(_ elem: XMLElement) -> Any {
        var result: [String: Any] = [:]
        if let attrs = elem.attributes {
            for a in attrs {
                if let name = a.name { result["@\(name)"] = a.stringValue ?? "" }
            }
        }
        let childElems = (elem.children ?? []).compactMap { $0 as? XMLElement }
        let textContent = (elem.children ?? [])
            .filter { $0.kind == .text }
            .compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        if childElems.isEmpty && result.isEmpty {
            return textContent
        }
        if !textContent.isEmpty {
            result["#text"] = textContent
        }
        for c in childElems {
            let key = c.name ?? "item"
            let val = xmlElementToObject(c)
            if let existing = result[key] {
                if var arr = existing as? [Any] {
                    arr.append(val)
                    result[key] = arr
                } else {
                    result[key] = [existing, val]
                }
            } else {
                result[key] = val
            }
        }
        return result
    }

    private static func serializeYAML(_ value: Any, indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        if value is NSNull { return "null" }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return "\(num)"
        }
        if let str = value as? String {
            return yamlQuotedIfNeeded(str)
        }
        if let arr = value as? [Any] {
            if arr.isEmpty { return "[]" }
            var lines: [String] = []
            for item in arr {
                if let dict = item as? [String: Any], !dict.isEmpty {
                    let sub = serializeYAML(dict, indent: indent + 1)
                    let subLines = sub.components(separatedBy: "\n")
                    if let first = subLines.first {
                        let trimmedFirst = first.dropFirst(min(first.count, (indent + 1) * 2))
                        lines.append("\(pad)- \(trimmedFirst)")
                        for rest in subLines.dropFirst() { lines.append(rest) }
                    }
                } else if let nestedArr = item as? [Any], !nestedArr.isEmpty {
                    lines.append("\(pad)-")
                    lines.append(serializeYAML(nestedArr, indent: indent + 1))
                } else {
                    lines.append("\(pad)- \(serializeYAML(item, indent: 0))")
                }
            }
            return lines.joined(separator: "\n")
        }
        if let dict = value as? [String: Any] {
            if dict.isEmpty { return "{}" }
            var lines: [String] = []
            for key in dict.keys.sorted() {
                let kStr = yamlQuotedIfNeeded(key)
                let v = dict[key]!
                if let subDict = v as? [String: Any], !subDict.isEmpty {
                    lines.append("\(pad)\(kStr):")
                    lines.append(serializeYAML(subDict, indent: indent + 1))
                } else if let subArr = v as? [Any], !subArr.isEmpty {
                    lines.append("\(pad)\(kStr):")
                    lines.append(serializeYAML(subArr, indent: indent + 1))
                } else {
                    lines.append("\(pad)\(kStr): \(serializeYAML(v, indent: 0))")
                }
            }
            return lines.joined(separator: "\n")
        }
        return "\(value)"
    }

    private static func yamlQuotedIfNeeded(_ s: String) -> String {
        if s.isEmpty { return "\"\"" }
        let lower = s.lowercased()
        let reserved = ["true", "false", "null", "~", "yes", "no", "on", "off"]
        let needsQuote = reserved.contains(lower)
            || s.contains("\n") || s.contains(": ") || s.contains("#")
            || s.hasPrefix(" ") || s.hasSuffix(" ")
            || s.hasPrefix("-") || s.hasPrefix("[") || s.hasPrefix("{") || s.hasPrefix("\"") || s.hasPrefix("'")
            || Double(s) != nil
        if needsQuote {
            let esc = s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "\"\(esc)\""
        }
        return s
    }

    private struct YAMLLine {
        let indent: Int
        let content: String
        let lineNo: Int
    }

    private static func parseSimpleYAML(_ raw: String) -> DevUtilOutcome<Any> {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
        var lines: [YAMLLine] = []
        for (i, line) in rawLines.enumerated() {
            if line.contains("\t") {
                let lead = line.prefix(while: { $0 == " " || $0 == "\t" })
                if lead.contains("\t") {
                    return .failure("YAML 構文エラー (\(i + 1)行目): インデントにタブ文字は使用できません")
                }
            }
            let stripped = stripYAMLComment(line)
            let trimmed = stripped.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" || trimmed == "..." { continue }
            let indent = stripped.prefix(while: { $0 == " " }).count
            lines.append(YAMLLine(indent: indent, content: trimmed, lineNo: i + 1))
        }
        guard !lines.isEmpty else { return .failure("YAML 入力が空です") }

        var idx = 0
        do {
            let val = try parseYAMLBlock(lines: lines, index: &idx, minIndent: lines[0].indent)
            return .success(val)
        } catch let err as NSError {
            return .failure(err.localizedDescription)
        }
    }

    private static func stripYAMLComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var prev: Character = " "
        var out = ""
        for ch in line {
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle && prev != "\\" { inDouble.toggle() }
            else if ch == "#" && !inSingle && !inDouble && (prev == " " || prev == "\t") { break }
            out.append(ch)
            prev = ch
        }
        return out
    }

    private static func parseYAMLBlock(lines: [YAMLLine], index: inout Int, minIndent: Int) throws -> Any {
        guard index < lines.count else { return NSNull() }
        let first = lines[index]
        if first.content == "-" || first.content.hasPrefix("- ") {
            var arr: [Any] = []
            let seqIndent = first.indent
            while index < lines.count && lines[index].indent == seqIndent && (lines[index].content == "-" || lines[index].content.hasPrefix("- ")) {
                let itemLine = lines[index]
                let rest = itemLine.content == "-" ? "" : String(itemLine.content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                index += 1
                if rest.isEmpty {
                    if index < lines.count && lines[index].indent > seqIndent {
                        arr.append(try parseYAMLBlock(lines: lines, index: &index, minIndent: lines[index].indent))
                    } else {
                        arr.append(NSNull())
                    }
                } else if let (k, vStr) = splitYAMLKeyValue(rest) {
                    var dict: [String: Any] = [:]
                    if vStr.isEmpty {
                        if index < lines.count && lines[index].indent > seqIndent {
                            dict[k] = try parseYAMLBlock(lines: lines, index: &index, minIndent: lines[index].indent)
                        } else {
                            dict[k] = NSNull()
                        }
                    } else {
                        dict[k] = parseYAMLScalar(vStr)
                    }
                    let nestedIndent = seqIndent + 2
                    while index < lines.count && lines[index].indent >= nestedIndent {
                        let sub = lines[index]
                        guard let (sk, sv) = splitYAMLKeyValue(sub.content) else { break }
                        index += 1
                        if sv.isEmpty {
                            if index < lines.count && lines[index].indent > sub.indent {
                                dict[sk] = try parseYAMLBlock(lines: lines, index: &index, minIndent: lines[index].indent)
                            } else {
                                dict[sk] = NSNull()
                            }
                        } else {
                            dict[sk] = parseYAMLScalar(sv)
                        }
                    }
                    arr.append(dict)
                } else {
                    arr.append(parseYAMLScalar(rest))
                }
            }
            return arr
        } else if splitYAMLKeyValue(first.content) != nil {
            var dict: [String: Any] = [:]
            let mapIndent = first.indent
            while index < lines.count && lines[index].indent == mapIndent {
                let cur = lines[index]
                guard let (k, vStr) = splitYAMLKeyValue(cur.content) else {
                    throw NSError(domain: "YAML", code: 1, userInfo: [NSLocalizedDescriptionKey: "YAML 構文エラー (\(cur.lineNo)行目): キー:値 形式ではありません -> \(cur.content)"])
                }
                index += 1
                if vStr.isEmpty {
                    if index < lines.count && lines[index].indent > mapIndent {
                        dict[k] = try parseYAMLBlock(lines: lines, index: &index, minIndent: lines[index].indent)
                    } else {
                        dict[k] = NSNull()
                    }
                } else {
                    dict[k] = parseYAMLScalar(vStr)
                }
            }
            return dict
        } else {
            index += 1
            return parseYAMLScalar(first.content)
        }
    }

    private static func splitYAMLKeyValue(_ content: String) -> (String, String)? {
        var inSingle = false
        var inDouble = false
        let chars = Array(content)
        for i in 0..<chars.count {
            let ch = chars[i]
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == ":" && !inSingle && !inDouble {
                if i == chars.count - 1 || chars[i + 1] == " " {
                    let keyRaw = String(chars[0..<i]).trimmingCharacters(in: .whitespaces)
                    let valRaw = (i + 1 < chars.count) ? String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces) : ""
                    let key = unquoteYAML(keyRaw)
                    if !key.isEmpty { return (key, valRaw) }
                }
            }
        }
        return nil
    }

    private static func unquoteYAML(_ s: String) -> String {
        if s.count >= 2 && ((s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'"))) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    private static func parseYAMLScalar(_ s: String) -> Any {
        if s == "[]" { return [Any]() }
        if s == "{}" { return [String: Any]() }
        if (s.hasPrefix("[") && s.hasSuffix("]")) || (s.hasPrefix("{") && s.hasSuffix("}")) {
            if let d = s.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) {
                return obj
            }
        }
        if s.count >= 2 && ((s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'"))) {
            return String(s.dropFirst().dropLast())
        }
        let lower = s.lowercased()
        if lower == "null" || lower == "~" { return NSNull() }
        if lower == "true" { return true }
        if lower == "false" { return false }
        if let i = Int(s) { return i }
        if let d = Double(s) { return d }
        return s
    }

    // MARK: Regex Tester
    struct RegexMatchRow {
        let matchIndex: Int
        let lineNumber: Int
        let groupLabel: String
        let value: String
        let range: NSRange
    }

    struct RegexTestResult {
        let error: String?
        let matchRanges: [NSRange]
        let rows: [RegexMatchRow]
        let replacedPreview: String
        let matchCount: Int
    }

    static func testRegex(pattern: String, text: String, replacement: String, caseInsensitive: Bool, multiline: Bool, dotMatchesNewlines: Bool) -> RegexTestResult {
        guard !pattern.isEmpty else {
            return RegexTestResult(error: nil, matchRanges: [], rows: [], replacedPreview: text, matchCount: 0)
        }
        var opts: NSRegularExpression.Options = []
        if caseInsensitive { opts.insert(.caseInsensitive) }
        if multiline { opts.insert(.anchorsMatchLines) }
        if dotMatchesNewlines { opts.insert(.dotMatchesLineSeparators) }

        let rx: NSRegularExpression
        do {
            rx = try NSRegularExpression(pattern: pattern, options: opts)
        } catch {
            return RegexTestResult(error: "正規表現エラー: \(error.localizedDescription)", matchRanges: [], rows: [], replacedPreview: text, matchCount: 0)
        }

        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let matches = rx.matches(in: text, options: [], range: fullRange)

        var rows: [RegexMatchRow] = []
        var ranges: [NSRange] = []
        for (mIdx, m) in matches.prefix(500).enumerated() {
            ranges.append(m.range)
            let prefix = ns.substring(to: min(m.range.location, ns.length))
            let lineNo = prefix.unicodeScalars.reduce(1) { $1.value == 0x0A ? $0 + 1 : $0 }
            for g in 0..<m.numberOfRanges {
                let gr = m.range(at: g)
                let val = (gr.location != NSNotFound && NSMaxRange(gr) <= ns.length) ? ns.substring(with: gr) : "(未一致)"
                rows.append(RegexMatchRow(matchIndex: mIdx + 1, lineNumber: lineNo, groupLabel: "$\(g)", value: val, range: gr))
            }
        }

        let replaced = rx.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: replacement)
        return RegexTestResult(error: nil, matchRanges: ranges, rows: rows, replacedPreview: replaced, matchCount: matches.count)
    }

    // MARK: Date & Timestamp
    struct DateConversionBundle {
        let unixSec: String
        let unixMillis: String
        let jstSlash: String
        let jstISO: String
        let utcISO: String
        let rfc2822: String
        let relativeText: String
    }

    static func formatDateBundle(_ date: Date) -> DateConversionBundle {
        let sec = Int64(date.timeIntervalSince1970.rounded())
        let ms = Int64((date.timeIntervalSince1970 * 1000.0).rounded())

        let jstTZ = TimeZone(identifier: "Asia/Tokyo") ?? TimeZone(secondsFromGMT: 9 * 3600)!
        let utcTZ = TimeZone(secondsFromGMT: 0)!

        func fmt(_ format: String, tz: TimeZone, locale: String = "en_US_POSIX") -> String {
            let df = DateFormatter()
            df.locale = Locale(identifier: locale)
            df.timeZone = tz
            df.dateFormat = format
            return df.string(from: date)
        }

        let diff = date.timeIntervalSinceNow
        let absDiff = abs(diff)
        let relStr: String
        if absDiff < 5 {
            relStr = "現在とほぼ同時刻"
        } else if absDiff < 60 {
            relStr = "\(Int(absDiff))秒" + (diff < 0 ? "前" : "後")
        } else if absDiff < 3600 {
            relStr = "\(Int(absDiff / 60))分" + (diff < 0 ? "前" : "後")
        } else if absDiff < 86400 {
            relStr = String(format: "%.1f時間", absDiff / 3600) + (diff < 0 ? "前" : "後")
        } else {
            relStr = String(format: "%.1f日", absDiff / 86400) + (diff < 0 ? "前" : "後")
        }

        return DateConversionBundle(
            unixSec: "\(sec)",
            unixMillis: "\(ms)",
            jstSlash: fmt("yyyy/MM/dd HH:mm:ss", tz: jstTZ),
            jstISO: fmt("yyyy-MM-dd'T'HH:mm:ss+09:00", tz: jstTZ),
            utcISO: fmt("yyyy-MM-dd'T'HH:mm:ss'Z'", tz: utcTZ),
            rfc2822: fmt("EEE, dd MMM yyyy HH:mm:ss Z", tz: jstTZ),
            relativeText: relStr
        )
    }

    static func parseFlexibleDate(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let num = Double(s) {
            if abs(num) > 10_000_000_000 {
                return Date(timeIntervalSince1970: num / 1000.0)
            }
            return Date(timeIntervalSince1970: num)
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }

        let jstTZ = TimeZone(identifier: "Asia/Tokyo") ?? TimeZone(secondsFromGMT: 9 * 3600)!
        let patterns = [
            "yyyy/MM/dd HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy/MM/dd HH:mm",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd",
            "yyyy-MM-dd",
            "EEE, dd MMM yyyy HH:mm:ss Z"
        ]
        for pat in patterns {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = jstTZ
            df.dateFormat = pat
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    // MARK: Encode / JWT / Hash / HEX
    static func htmlEncode(_ s: String) -> String {
        return s
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func htmlDecode(_ s: String) -> String {
        return s
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func unicodeEscape(_ s: String) -> String {
        var out = ""
        for u in s.utf16 {
            if u < 0x20 || u >= 0x7F {
                out += String(format: "\\u%04X", u)
            } else {
                out.append(Character(UnicodeScalar(u)!))
            }
        }
        return out
    }

    static func unicodeUnescape(_ s: String) -> String {
        let ns = s as NSString
        guard let rx = try? NSRegularExpression(pattern: "\\\\u([0-9A-Fa-f]{4})") else { return s }
        let matches = rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var out = s
        for m in matches.reversed() {
            let hex = ns.substring(with: m.range(at: 1))
            if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                let r = Range(m.range, in: out)!
                out.replaceSubrange(r, with: String(scalar))
            }
        }
        return out
    }

    static func decodeJWT(_ raw: String) -> DevUtilOutcome<String> {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return .failure("JWT 形式 (header.payload.signature) ではありません") }

        func b64urlDecode(_ part: Substring) -> Data? {
            var s = String(part).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let rem = s.count % 4
            if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
            return Data(base64Encoded: s)
        }

        guard let hData = b64urlDecode(parts[0]), let pData = b64urlDecode(parts[1]) else {
            return .failure("Base64URL のデコードに失敗しました")
        }
        let hStr = formatJSON(String(decoding: hData, as: UTF8.self), pretty: true).value ?? String(decoding: hData, as: UTF8.self)
        let pStr = formatJSON(String(decoding: pData, as: UTF8.self), pretty: true).value ?? String(decoding: pData, as: UTF8.self)

        var notes: [String] = []
        if let pObj = (try? JSONSerialization.jsonObject(with: pData)) as? [String: Any] {
            for key in ["iat", "nbf", "exp"] {
                if let ts = pObj[key] as? Double {
                    let b = formatDateBundle(Date(timeIntervalSince1970: ts))
                    notes.append("  \(key): \(b.jstSlash) JST (\(b.relativeText))")
                }
            }
        }

        var out = "=== HEADER ===\n\(hStr)\n\n=== PAYLOAD ===\n\(pStr)"
        if !notes.isEmpty {
            out += "\n\n=== クレーム日時 (JST) ===\n" + notes.joined(separator: "\n")
        }
        if parts.count >= 3 {
            out += "\n\n=== SIGNATURE (Base64URL) ===\n\(parts[2])"
        }
        return .success(out)
    }

    static func computeHashesAndHex(_ s: String) -> String {
        let utf8Data = Data(s.utf8)
        let sha256 = SHA256.hash(data: utf8Data).map { String(format: "%02x", $0) }.joined()
        let sha512 = SHA512.hash(data: utf8Data).map { String(format: "%02x", $0) }.joined()
        let sha1 = Insecure.SHA1.hash(data: utf8Data).map { String(format: "%02x", $0) }.joined()
        let md5 = Insecure.MD5.hash(data: utf8Data).map { String(format: "%02x", $0) }.joined()

        let utf8Hex = utf8Data.prefix(256).map { String(format: "%02X", $0) }.joined(separator: " ")
        let sjisData = s.data(using: TextEncodingOption.shiftJIS.nsEncoding)
        let sjisHex = sjisData.map { $0.prefix(256).map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "(SJIS変換不可の文字あり)"
        let eucData = s.data(using: .japaneseEUC)
        let eucHex = eucData.map { $0.prefix(256).map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "(EUC-JP変換不可の文字あり)"

        return """
        === ハッシュ値 (UTF-8 バイト列) ===
        文字数: \(s.count) 文字 / UTF-8: \(utf8Data.count) bytes / SJIS: \(sjisData?.count ?? 0) bytes

        SHA-256: \(sha256)
        MD5    : \(md5)
        SHA-1  : \(sha1)
        SHA-512: \(sha512)

        === 文字コード HEX ダンプ (先頭256バイト) ===
        [UTF-8]
        \(utf8Hex)

        [SJIS / CP932]
        \(sjisHex)

        [EUC-JP]
        \(eucHex)
        """
    }
}

// MARK: - Sidebar Item View (Flat Apricot-Glass Pill Selection)
private final class DevUtilSidebarItemView: FlippedView {
    let toolIndex: Int
    let titleText: String
    let symbolName: String
    var isSelected: Bool = false { didSet { syncSelectionGlass(); needsDisplay = true; updateTextTint() } }
    var onSelect: ((Int) -> Void)?

    private let selectionGlass = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 10)
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(toolIndex: Int, title: String, symbol: String) {
        self.toolIndex = toolIndex
        self.titleText = title
        self.symbolName = symbol
        super.init(frame: .zero)
        wantsLayer = true

        selectionGlass.customTintColor = NSColor(srgbRed: 0.88, green: 0.43, blue: 0.16, alpha: 0.72)
        selectionGlass.fallbackBackgroundColor = NSColor(srgbRed: 0.851, green: 0.420, blue: 0.153, alpha: 0.94)
        selectionGlass.isHidden = true
        addSubview(selectionGlass)

        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            iconView.image = img
            iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        }
        addSubview(iconView)

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        updateTextTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func syncSelectionGlass() {
        selectionGlass.isHidden = !isSelected
        selectionGlass.refreshGlass()
    }

    private func updateTextTint() {
        let isDark = PreferencesManager.shared.isDarkUI
        if isSelected {
            label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            label.textColor = .white
            iconView.contentTintColor = .white
        } else {
            label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            label.textColor = isDark ? NSColor(calibratedWhite: 0.88, alpha: 1.0) : NSColor(calibratedWhite: 0.16, alpha: 1.0)
            iconView.contentTintColor = isDark ? NSColor(calibratedWhite: 0.78, alpha: 1.0) : NSColor(calibratedWhite: 0.30, alpha: 1.0)
        }
    }

    override func layout() {
        super.layout()
        selectionGlass.frame = bounds.insetBy(dx: 1, dy: 0)
        selectionGlass.glassCornerRadius = bounds.height * 0.45
        iconView.frame = NSRect(x: 11, y: floor((bounds.height - 16) * 0.5), width: 16, height: 16)
        label.frame = NSRect(x: 33, y: floor((bounds.height - 16) * 0.5), width: max(40, bounds.width - 40), height: 17)
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(toolIndex)
    }

    override func draw(_ dirtyRect: NSRect) {
        syncSelectionGlass()
        updateTextTint()
    }
}

// MARK: - Optically Centered Liquid Glass Status Pill Badge
private final class DevUtilStatusPillView: FlippedView {
    var text: String = "待機中" { didSet { needsDisplay = true } }
    var pillColor: NSColor = NSColor(calibratedWhite: 0.5, alpha: 0.16) { didSet { syncGlass(); needsDisplay = true } }
    var textColor: NSColor = .labelColor { didSet { needsDisplay = true } }
    private let glassBg = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 12)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(glassBg)
        syncGlass()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func syncGlass() {
        glassBg.customTintColor = pillColor.withAlphaComponent(0.68)
        glassBg.fallbackBackgroundColor = pillColor
        glassBg.refreshGlass()
    }

    func preferredWidth() -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)]
        let w = (text as NSString).size(withAttributes: attrs).width
        return max(96, min(200, ceil(w) + 28))
    }

    override func layout() {
        super.layout()
        glassBg.frame = bounds
        glassBg.glassCornerRadius = bounds.height * 0.5
    }

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: textColor
        ]
        let sz = (text as NSString).size(withAttributes: attrs)
        let drawRect = NSRect(
            x: floor((bounds.width - sz.width) * 0.5),
            y: floor((bounds.height - sz.height) * 0.5),
            width: ceil(sz.width),
            height: ceil(sz.height)
        )
        (text as NSString).draw(in: drawRect, withAttributes: attrs)
    }
}

// MARK: - macOS 26 Liquid Glass Developer Utility Window (Non-Floating Normal Window)
enum DevUtilityToolKind: Int, CaseIterable {
    case formatters = 0
    case regex = 1
    case dateTime = 2
    case encodeHash = 3

    var title: String {
        switch self {
        case .formatters: return "JSON / YAML / XML"
        case .regex: return "正規表現テスター"
        case .dateTime: return "日時・タイムスタンプ"
        case .encodeHash: return "エンコード・JWT・HEX"
        }
    }

    var symbol: String {
        switch self {
        case .formatters: return "curlybraces"
        case .regex: return "text.magnifyingglass"
        case .dateTime: return "clock"
        case .encodeHash: return "number.square"
        }
    }
}

final class DevUtilityWindowController: NSWindowController, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = DevUtilityWindowController()

    private let rootView = FlippedView()
    private let sidebarGlass = AnzuGlassSurfaceView(role: .sidebar, cornerRadius: 0)
    private let sidebarTitleLabel = NSTextField(labelWithString: "Anzu 開発ユーティリティ")
    private var sidebarItems: [DevUtilSidebarItemView] = []

    private let mainAreaBg = FlippedView()
    private let headerBar = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let statusBadge = DevUtilStatusPillView()

    private let pillToolbarGlass = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 13)
    private let contentContainer = FlippedView()

    private var activeTool: DevUtilityToolKind = .formatters

    // Tool 0: JSON / YAML / XML
    private let fmtView = FlippedView()
    private let fmtFormatPopup = NSPopUpButton()
    private let fmtInScroll = NSScrollView()
    private let fmtInText = NSTextView()
    private let fmtOutScroll = NSScrollView()
    private let fmtOutText = NSTextView()
    private let fmtInHeader = NSTextField(labelWithString: "入力 (Raw)")
    private let fmtOutHeader = NSTextField(labelWithString: "整形 / 変換結果")

    // Tool 1: Regex Tester
    private let rxView = FlippedView()
    private let rxPatternField = NSTextField()
    private let rxReplaceField = NSTextField()
    private let rxCaseChk = NSButton(checkboxWithTitle: "大小無視 (i)", target: nil, action: nil)
    private let rxMultiChk = NSButton(checkboxWithTitle: "複数行 (m)", target: nil, action: nil)
    private let rxDotChk = NSButton(checkboxWithTitle: "改行も.一致 (s)", target: nil, action: nil)
    private let rxTestScroll = NSScrollView()
    private let rxTestText = NSTextView()
    private let rxGroupScroll = NSScrollView()
    private let rxGroupTable = NSTableView()
    private let rxRepOutScroll = NSScrollView()
    private let rxRepOutText = NSTextView()
    private var rxRows: [DevUtilityEngine.RegexMatchRow] = []

    // Tool 2: Date & Timestamp
    private let dtView = FlippedView()
    private let dtInputField = NSTextField()
    private var dtValueFields: [NSTextField] = []
    private let dtRelativeLabel = NSTextField(labelWithString: "")

    // Tool 3: Encode / JWT / Hash / HEX
    private let encView = FlippedView()
    private let encModePopup = NSPopUpButton()
    private let encInScroll = NSScrollView()
    private let encInText = NSTextView()
    private let encOutScroll = NSScrollView()
    private let encOutText = NSTextView()

    // Pill bar buttons per tool
    private var pillButtons: [NSButton] = []

    private init() {
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 610),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "開発ユーティリティ — Anzu Editor"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 760, height: 480)
        win.level = .normal
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)

        buildUI()
        applyTheme()
        selectTool(.formatters)
        applyDateNow()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .anzuPreferencesChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var activeWC: MainWindowController? { AppDelegate.shared?.activeMainWindowController }

    @objc func closeCurrentTabAction() {
        window?.performClose(nil)
    }

    func present(tool: DevUtilityToolKind? = nil, initialInput: String? = nil) {
        applyTheme()
        if let t = tool { selectTool(t) }
        if let txt = initialInput, !txt.isEmpty {
            loadInputIntoActiveTool(txt)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func loadInputIntoActiveTool(_ txt: String) {
        switch activeTool {
        case .formatters:
            fmtInText.string = txt
            runFormatPretty()
        case .regex:
            rxTestText.string = txt
            runRegexTest()
        case .dateTime:
            dtInputField.stringValue = txt.trimmingCharacters(in: .whitespacesAndNewlines)
            runDateConvert()
        case .encodeHash:
            encInText.string = txt
            runEncodeTransform()
        }
    }

    private func currentOutputText() -> String {
        switch activeTool {
        case .formatters: return fmtOutText.string
        case .regex: return rxRepOutText.string
        case .dateTime:
            return dtValueFields.map { $0.stringValue }.joined(separator: "\n")
        case .encodeHash: return encOutText.string
        }
    }

    private func configureCodeTextView(_ tv: NSTextView, scroll: NSScrollView, editable: Bool) {
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = editable
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = self

        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true
    }

    private func buildUI() {
        rootView.wantsLayer = true
        window?.contentView = rootView

        // Left Liquid Glass Sidebar
        sidebarGlass.drawRightSeparator = true
        sidebarTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        sidebarTitleLabel.textColor = .secondaryLabelColor
        sidebarGlass.addSubview(sidebarTitleLabel)

        for kind in DevUtilityToolKind.allCases {
            let item = DevUtilSidebarItemView(toolIndex: kind.rawValue, title: kind.title, symbol: kind.symbol)
            item.onSelect = { [weak self] idx in
                if let k = DevUtilityToolKind(rawValue: idx) {
                    self?.selectTool(k)
                }
            }
            sidebarGlass.addSubview(item)
            sidebarItems.append(item)
        }
        rootView.addSubview(sidebarGlass)

        // Right Main Area (Matte High-Contrast Surface)
        mainAreaBg.wantsLayer = true
        rootView.addSubview(mainAreaBg)

        headerBar.drawBottomSeparator = true
        headerTitleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        headerBar.addSubview(headerTitleLabel)

        headerBar.addSubview(statusBadge)
        mainAreaBg.addSubview(headerBar)

        mainAreaBg.addSubview(pillToolbarGlass)
        mainAreaBg.addSubview(contentContainer)

        buildFormattersView()
        buildRegexView()
        buildDateTimeView()
        buildEncodeHashView()

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResizeNote), name: NSWindow.didResizeNotification, object: window)
        layoutAll()
    }

    private func buildFormattersView() {
        fmtFormatPopup.addItems(withTitles: ["JSON", "YAML", "XML"])
        fmtFormatPopup.controlSize = .small
        fmtFormatPopup.font = NSFont.systemFont(ofSize: 11.5)

        fmtInHeader.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        fmtInHeader.textColor = .secondaryLabelColor
        fmtOutHeader.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        fmtOutHeader.textColor = .secondaryLabelColor

        configureCodeTextView(fmtInText, scroll: fmtInScroll, editable: true)
        configureCodeTextView(fmtOutText, scroll: fmtOutScroll, editable: false)
        fmtInText.string = "{\"name\":\"Anzu Editor\",\"version\":\"3.25\",\"features\":[\"Liquid Glass\",\"JSON/YAML/XML\",\"Regex\",\"Timestamp\"]}"

        [fmtInHeader, fmtOutHeader, fmtInScroll, fmtOutScroll].forEach { fmtView.addSubview($0) }
        contentContainer.addSubview(fmtView)
    }

    private func buildRegexView() {
        rxPatternField.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        rxPatternField.placeholderString = "正規表現パターン (例: (\\d{4})-(\\d{2})-(\\d{2})\\s+(ERROR|WARN))"
        rxPatternField.stringValue = "(\\d{4})-(\\d{2})-(\\d{2})\\s+(ERROR|WARN)"
        rxPatternField.target = self
        rxPatternField.action = #selector(runRegexTest)

        rxReplaceField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        rxReplaceField.placeholderString = "置換テンプレート (例: [$4] $1/$2/$3)"
        rxReplaceField.stringValue = "[$4] $1/$2/$3"
        rxReplaceField.target = self
        rxReplaceField.action = #selector(runRegexTest)

        rxCaseChk.state = .off; rxCaseChk.target = self; rxCaseChk.action = #selector(runRegexTest)
        rxMultiChk.state = .on; rxMultiChk.target = self; rxMultiChk.action = #selector(runRegexTest)
        rxDotChk.state = .off; rxDotChk.target = self; rxDotChk.action = #selector(runRegexTest)

        configureCodeTextView(rxTestText, scroll: rxTestScroll, editable: true)
        rxTestText.string = "2026-12-02 ERROR [server] Connection timeout\n2026-12-02 WARN  [client] Retry attempt 1\n2026-12-02 INFO  [worker] Job completed"

        let c1 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("No")); c1.title = "#"; c1.width = 36
        let c2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Line")); c2.title = "行"; c2.width = 36
        let c3 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Grp")); c3.title = "組"; c3.width = 36
        let c4 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Val")); c4.title = "一致テキスト"; c4.width = 160
        [c1, c2, c3, c4].forEach { rxGroupTable.addTableColumn($0) }
        rxGroupTable.rowHeight = 20
        rxGroupTable.dataSource = self
        rxGroupTable.delegate = self
        rxGroupScroll.documentView = rxGroupTable
        rxGroupScroll.hasVerticalScroller = true
        rxGroupScroll.borderType = .bezelBorder

        configureCodeTextView(rxRepOutText, scroll: rxRepOutScroll, editable: false)

        [rxPatternField, rxReplaceField, rxCaseChk, rxMultiChk, rxDotChk, rxTestScroll, rxGroupScroll, rxRepOutScroll].forEach { rxView.addSubview($0) }
        contentContainer.addSubview(rxView)
    }

    private let dtRowTitles = [
        "Unix Timestamp (秒)",
        "Unix Timestamp (ミリ秒)",
        "JST (yyyy/MM/dd HH:mm:ss)",
        "JST ISO 8601",
        "UTC ISO 8601",
        "RFC 2822"
    ]

    private func buildDateTimeView() {
        dtInputField.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
        dtInputField.placeholderString = "Unix秒 / ミリ秒 / 2026-12-02 14:00:00 / ISO 8601 を入力して Enter"
        dtInputField.target = self
        dtInputField.action = #selector(runDateConvert)
        dtView.addSubview(dtInputField)

        dtRelativeLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        dtRelativeLabel.textColor = NSColor(srgbRed: 0.851, green: 0.420, blue: 0.153, alpha: 1.0)
        dtView.addSubview(dtRelativeLabel)

        dtValueFields.removeAll()
        for (i, title) in dtRowTitles.enumerated() {
            let lbl = NSTextField(labelWithString: title)
            lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            lbl.tag = 500 + i
            dtView.addSubview(lbl)

            let tf = NSTextField()
            tf.isEditable = false
            tf.isSelectable = true
            tf.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            tf.tag = 600 + i
            dtView.addSubview(tf)
            dtValueFields.append(tf)

            let copyBtn = NSButton(title: "コピー", target: self, action: #selector(copyDateRow(_:)))
            copyBtn.bezelStyle = .rounded
            copyBtn.controlSize = .small
            copyBtn.tag = i
            dtView.addSubview(copyBtn)
        }
        contentContainer.addSubview(dtView)
    }

    private func buildEncodeHashView() {
        encModePopup.addItems(withTitles: [
            "URL エンコード",
            "URL デコード",
            "Base64 エンコード (UTF-8)",
            "Base64 デコード (UTF-8)",
            "Base64 エンコード (SJIS)",
            "Base64 デコード (SJIS)",
            "HTML エンティティ変換",
            "HTML エンティティ復元",
            "Unicode エスケープ (\\uXXXX)",
            "Unicode アンエスケープ",
            "JWT デコード (オフライン)",
            "ハッシュ (SHA-256/MD5) & HEXダンプ"
        ])
        encModePopup.controlSize = .small
        encModePopup.font = NSFont.systemFont(ofSize: 11.5)
        encModePopup.target = self
        encModePopup.action = #selector(runEncodeTransform)

        configureCodeTextView(encInText, scroll: encInScroll, editable: true)
        configureCodeTextView(encOutText, scroll: encOutScroll, editable: false)
        encInText.string = "Anzu Editor 日本語テスト 2026"

        [encInScroll, encOutScroll].forEach { encView.addSubview($0) }
        contentContainer.addSubview(encView)
    }

    private func rebuildPillToolbar() {
        pillToolbarGlass.subviews.forEach { if $0 !== pillToolbarGlass.subviews.first || !($0.className.contains("Glass")) { $0.removeFromSuperview() } }
        pillButtons.removeAll()

        func addPillBtn(_ title: String, action: Selector, accent: Bool = false) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = NSFont.systemFont(ofSize: 11.5, weight: accent ? .semibold : .medium)
            if accent {
                b.contentTintColor = NSColor(srgbRed: 0.90, green: 0.45, blue: 0.16, alpha: 1.0)
            }
            pillToolbarGlass.addSubview(b)
            pillButtons.append(b)
            return b
        }

        switch activeTool {
        case .formatters:
            pillToolbarGlass.addSubview(fmtFormatPopup)
            _ = addPillBtn("整形", action: #selector(runFormatPretty), accent: true)
            _ = addPillBtn("圧縮", action: #selector(runFormatMinify))
            _ = addPillBtn("YAMLへ", action: #selector(runConvertToYAML))
            _ = addPillBtn("JSONへ", action: #selector(runConvertToJSON))
            _ = addPillBtn("選択を取込", action: #selector(importSelectionAction))
            _ = addPillBtn("貼付", action: #selector(importClipboardAction))
            _ = addPillBtn("コピー", action: #selector(copyOutputAction))
            _ = addPillBtn("新規タブへ", action: #selector(sendOutputToNewTabAction))
        case .regex:
            _ = addPillBtn("再テスト", action: #selector(runRegexTest), accent: true)
            _ = addPillBtn("選択を取込", action: #selector(importSelectionAction))
            _ = addPillBtn("貼付", action: #selector(importClipboardAction))
            _ = addPillBtn("置換結果をコピー", action: #selector(copyOutputAction))
            _ = addPillBtn("新規タブへ", action: #selector(sendOutputToNewTabAction))
        case .dateTime:
            _ = addPillBtn("現在時刻", action: #selector(applyDateNow), accent: true)
            _ = addPillBtn("変換", action: #selector(runDateConvert))
            _ = addPillBtn("クリップボードから変換", action: #selector(importClipboardAction))
        case .encodeHash:
            pillToolbarGlass.addSubview(encModePopup)
            _ = addPillBtn("変換実行", action: #selector(runEncodeTransform), accent: true)
            _ = addPillBtn("選択を取込", action: #selector(importSelectionAction))
            _ = addPillBtn("貼付", action: #selector(importClipboardAction))
            _ = addPillBtn("コピー", action: #selector(copyOutputAction))
            _ = addPillBtn("新規タブへ", action: #selector(sendOutputToNewTabAction))
        }
        layoutAll()
    }

    func selectTool(_ tool: DevUtilityToolKind) {
        activeTool = tool
        headerTitleLabel.stringValue = tool.title
        for item in sidebarItems {
            item.isSelected = (item.toolIndex == tool.rawValue)
        }
        fmtView.isHidden = (tool != .formatters)
        rxView.isHidden = (tool != .regex)
        dtView.isHidden = (tool != .dateTime)
        encView.isHidden = (tool != .encodeHash)

        rebuildPillToolbar()
        switch tool {
        case .formatters: runFormatPretty()
        case .regex: runRegexTest()
        case .dateTime: runDateConvert()
        case .encodeHash: runEncodeTransform()
        }
    }

    private func setStatus(_ text: String, isError: Bool = false, isSuccess: Bool = false) {
        statusBadge.text = text
        if isError {
            statusBadge.pillColor = NSColor(srgbRed: 0.78, green: 0.22, blue: 0.24, alpha: 0.92)
            statusBadge.textColor = .white
        } else if isSuccess {
            statusBadge.pillColor = NSColor(srgbRed: 0.08, green: 0.48, blue: 0.42, alpha: 0.92)
            statusBadge.textColor = .white
        } else {
            let isDark = PreferencesManager.shared.isDarkUI
            statusBadge.pillColor = isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.12) : NSColor(calibratedWhite: 0.0, alpha: 0.08)
            statusBadge.textColor = .labelColor
        }
        layoutStatusBadge()
    }

    private func layoutStatusBadge() {
        let mainW = mainAreaBg.bounds.width
        guard mainW > 120 else { return }
        let bw = statusBadge.preferredWidth()
        let bh: CGFloat = 24
        let hdrH: CGFloat = 46
        statusBadge.frame = NSRect(x: mainW - bw - 16, y: floor((hdrH - bh) * 0.5), width: bw, height: bh)
    }

    @objc private func applyTheme() {
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : NSColor.windowBackgroundColor

        sidebarGlass.refreshGlass()
        headerBar.refreshGlass()
        pillToolbarGlass.refreshGlass()

        let matteBg = isDark
            ? NSColor(srgbRed: 0.115, green: 0.122, blue: 0.145, alpha: 0.98)
            : NSColor(srgbRed: 0.985, green: 0.988, blue: 0.992, alpha: 0.99)
        mainAreaBg.layer?.backgroundColor = matteBg.cgColor

        let editorBg = isDark
            ? NSColor(srgbRed: 0.095, green: 0.102, blue: 0.122, alpha: 1.0)
            : NSColor.white
        let editorFg = isDark
            ? NSColor(calibratedWhite: 0.92, alpha: 1.0)
            : NSColor(calibratedWhite: 0.10, alpha: 1.0)

        for (tv, sc) in [(fmtInText, fmtInScroll), (fmtOutText, fmtOutScroll), (rxTestText, rxTestScroll), (rxRepOutText, rxRepOutScroll), (encInText, encInScroll), (encOutText, encOutScroll)] {
            tv.backgroundColor = editorBg
            tv.textColor = editorFg
            tv.insertionPointColor = isDark ? .orange : .black
            sc.backgroundColor = editorBg
        }
        sidebarItems.forEach { $0.needsDisplay = true }
    }

    @objc private func windowDidResizeNote() {
        layoutAll()
    }

    private func layoutAll() {
        guard let win = window else { return }
        let W = win.contentView?.bounds.width ?? 960
        let H = win.contentView?.bounds.height ?? 610
        guard W > 200 && H > 200 else { return }
        rootView.frame = NSRect(x: 0, y: 0, width: W, height: H)

        let hdrH: CGFloat = 46
        let btns: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for bType in btns {
            if let b = win.standardWindowButton(bType), let superV = b.superview {
                var f = b.frame
                f.origin.y = superV.bounds.height - hdrH + floor((hdrH - f.height) * 0.5)
                b.frame = f
            }
        }

        let sideW: CGFloat = 216
        sidebarGlass.frame = NSRect(x: 0, y: 0, width: sideW, height: H)
        sidebarTitleLabel.frame = NSRect(x: 16, y: hdrH + 10, width: sideW - 26, height: 18)
        for (i, item) in sidebarItems.enumerated() {
            item.frame = NSRect(x: 10, y: hdrH + 34 + CGFloat(i) * 38, width: sideW - 20, height: 32)
        }

        let mainW = max(200, W - sideW)
        mainAreaBg.frame = NSRect(x: sideW, y: 0, width: mainW, height: H)

        headerBar.frame = NSRect(x: 0, y: 0, width: mainW, height: hdrH)
        headerTitleLabel.frame = NSRect(x: 16, y: floor((hdrH - 19) * 0.5), width: max(120, mainW - 230), height: 19)
        layoutStatusBadge()

        let pillY: CGFloat = hdrH + 10
        let pillH: CGFloat = 40
        pillToolbarGlass.frame = NSRect(x: 14, y: pillY, width: mainW - 28, height: pillH)

        // Layout controls optically centered inside floating pill bar
        let ctrlH: CGFloat = 24
        let ctrlY: CGFloat = floor((pillH - ctrlH) * 0.5)
        var px: CGFloat = 10
        if activeTool == .formatters {
            fmtFormatPopup.frame = NSRect(x: px, y: ctrlY, width: 78, height: ctrlH)
            px += 86
        } else if activeTool == .encodeHash {
            encModePopup.frame = NSRect(x: px, y: ctrlY, width: 224, height: ctrlH)
            px += 232
        }
        for b in pillButtons {
            b.sizeToFit()
            let bw = max(50, ceil(b.frame.width) + 8)
            b.frame = NSRect(x: px, y: ctrlY, width: bw, height: ctrlH)
            px += bw + 6
        }

        let bodyY = pillY + pillH + 10
        let bodyH = max(120, H - bodyY - 12)
        contentContainer.frame = NSRect(x: 14, y: bodyY, width: mainW - 28, height: bodyH)
        let cw = contentContainer.bounds.width
        let ch = contentContainer.bounds.height

        // Formatters layout
        fmtView.frame = NSRect(x: 0, y: 0, width: cw, height: ch)
        let halfW = floor((cw - 10) * 0.5)
        fmtInHeader.frame = NSRect(x: 2, y: 0, width: halfW, height: 18)
        fmtOutHeader.frame = NSRect(x: halfW + 12, y: 0, width: halfW, height: 18)
        fmtInScroll.frame = NSRect(x: 0, y: 20, width: halfW, height: max(60, ch - 20))
        fmtOutScroll.frame = NSRect(x: halfW + 10, y: 20, width: cw - halfW - 10, height: max(60, ch - 20))

        // Regex layout
        rxView.frame = NSRect(x: 0, y: 0, width: cw, height: ch)
        rxPatternField.frame = NSRect(x: 0, y: 0, width: cw - 290, height: 26)
        rxCaseChk.frame = NSRect(x: cw - 280, y: 3, width: 88, height: 20)
        rxMultiChk.frame = NSRect(x: cw - 190, y: 3, width: 82, height: 20)
        rxDotChk.frame = NSRect(x: cw - 106, y: 3, width: 106, height: 20)
        rxReplaceField.frame = NSRect(x: 0, y: 32, width: cw, height: 24)
        let rxBodyY: CGFloat = 64
        let rxBodyH = max(80, ch - rxBodyY)
        let rxLeftW = floor(cw * 0.54)
        let rxRightW = cw - rxLeftW - 10
        let rxTopRightH = floor(rxBodyH * 0.55)
        rxTestScroll.frame = NSRect(x: 0, y: rxBodyY, width: rxLeftW, height: rxBodyH)
        rxGroupScroll.frame = NSRect(x: rxLeftW + 10, y: rxBodyY, width: rxRightW, height: rxTopRightH)
        rxRepOutScroll.frame = NSRect(x: rxLeftW + 10, y: rxBodyY + rxTopRightH + 8, width: rxRightW, height: max(40, rxBodyH - rxTopRightH - 8))

        // Date/Time layout
        dtView.frame = NSRect(x: 0, y: 0, width: cw, height: ch)
        dtInputField.frame = NSRect(x: 0, y: 4, width: cw - 150, height: 28)
        dtRelativeLabel.frame = NSRect(x: cw - 140, y: 9, width: 140, height: 20)
        for v in dtView.subviews {
            if v.tag >= 500 && v.tag < 600 {
                let i = v.tag - 500
                v.frame = NSRect(x: 2, y: 52 + CGFloat(i) * 44, width: 185, height: 22)
            } else if v.tag >= 600 && v.tag < 700 {
                let i = v.tag - 600
                v.frame = NSRect(x: 192, y: 49 + CGFloat(i) * 44, width: max(120, cw - 270), height: 26)
            } else if let btn = v as? NSButton {
                let i = btn.tag
                btn.frame = NSRect(x: cw - 70, y: 50 + CGFloat(i) * 44, width: 68, height: 24)
            }
        }

        // Encode/Hash layout
        encView.frame = NSRect(x: 0, y: 0, width: cw, height: ch)
        let encTopH = floor((ch - 10) * 0.42)
        encInScroll.frame = NSRect(x: 0, y: 0, width: cw, height: encTopH)
        encOutScroll.frame = NSRect(x: 0, y: encTopH + 10, width: cw, height: max(60, ch - encTopH - 10))
    }

    // MARK: Actions
    @objc private func runFormatPretty() {
        let fmt = fmtFormatPopup.indexOfSelectedItem
        let res: DevUtilOutcome<String>
        switch fmt {
        case 0: res = DevUtilityEngine.formatJSON(fmtInText.string, pretty: true)
        case 1: res = DevUtilityEngine.formatYAML(fmtInText.string)
        default: res = DevUtilityEngine.formatXML(fmtInText.string, pretty: true)
        }
        applyFormatResult(res, okLabel: ["Valid JSON", "Valid YAML", "Valid XML"][min(2, max(0, fmt))])
    }

    @objc private func runFormatMinify() {
        let fmt = fmtFormatPopup.indexOfSelectedItem
        let res: DevUtilOutcome<String>
        switch fmt {
        case 0: res = DevUtilityEngine.formatJSON(fmtInText.string, pretty: false)
        case 1: res = DevUtilityEngine.yamlToJSON(fmtInText.string, pretty: false)
        default: res = DevUtilityEngine.formatXML(fmtInText.string, pretty: false)
        }
        applyFormatResult(res, okLabel: "圧縮完了")
    }

    @objc private func runConvertToYAML() {
        let fmt = fmtFormatPopup.indexOfSelectedItem
        let res: DevUtilOutcome<String>
        if fmt == 2 {
            switch DevUtilityEngine.xmlToJSON(fmtInText.string) {
            case .success(let j): res = DevUtilityEngine.jsonToYAML(j)
            case .failure(let e): res = .failure(e)
            }
        } else if fmt == 1 {
            res = DevUtilityEngine.formatYAML(fmtInText.string)
        } else {
            res = DevUtilityEngine.jsonToYAML(fmtInText.string)
        }
        applyFormatResult(res, okLabel: "YAML 変換OK")
    }

    @objc private func runConvertToJSON() {
        let fmt = fmtFormatPopup.indexOfSelectedItem
        let res: DevUtilOutcome<String>
        if fmt == 1 {
            res = DevUtilityEngine.yamlToJSON(fmtInText.string, pretty: true)
        } else if fmt == 2 {
            res = DevUtilityEngine.xmlToJSON(fmtInText.string)
        } else {
            res = DevUtilityEngine.formatJSON(fmtInText.string, pretty: true)
        }
        applyFormatResult(res, okLabel: "JSON 変換OK")
    }

    private func applyFormatResult(_ res: DevUtilOutcome<String>, okLabel: String) {
        switch res {
        case .success(let out):
            fmtOutText.string = out
            setStatus(okLabel, isSuccess: true)
        case .failure(let msg):
            fmtOutText.string = msg
            setStatus("構文エラー", isError: true)
        }
    }

    @objc private func runRegexTest() {
        let res = DevUtilityEngine.testRegex(
            pattern: rxPatternField.stringValue,
            text: rxTestText.string,
            replacement: rxReplaceField.stringValue,
            caseInsensitive: rxCaseChk.state == .on,
            multiline: rxMultiChk.state == .on,
            dotMatchesNewlines: rxDotChk.state == .on
        )
        rxRows = res.rows
        rxGroupTable.reloadData()
        rxRepOutText.string = res.replacedPreview

        if let storage = rxTestText.textStorage {
            let full = NSRange(location: 0, length: storage.length)
            storage.removeAttribute(.backgroundColor, range: full)
            let isDark = PreferencesManager.shared.isDarkUI
            let hl1 = isDark ? NSColor(srgbRed: 0.85, green: 0.44, blue: 0.16, alpha: 0.45) : NSColor(srgbRed: 1.0, green: 0.78, blue: 0.42, alpha: 0.65)
            let hl2 = isDark ? NSColor(srgbRed: 0.14, green: 0.56, blue: 0.62, alpha: 0.45) : NSColor(srgbRed: 0.52, green: 0.86, blue: 0.90, alpha: 0.65)
            for (i, r) in res.matchRanges.enumerated() where NSMaxRange(r) <= storage.length {
                storage.addAttribute(.backgroundColor, value: (i % 2 == 0) ? hl1 : hl2, range: r)
            }
        }

        if let err = res.error {
            setStatus("構文エラー", isError: true)
            rxRepOutText.string = err
        } else {
            setStatus("\(res.matchCount) 件一致", isSuccess: res.matchCount > 0)
        }
    }

    @objc private func applyDateNow() {
        let now = Date()
        dtInputField.stringValue = "\(Int64(now.timeIntervalSince1970.rounded()))"
        populateDateFields(now)
    }

    @objc private func runDateConvert() {
        if let d = DevUtilityEngine.parseFlexibleDate(dtInputField.stringValue) {
            populateDateFields(d)
        } else {
            setStatus("日時を解釈できません", isError: true)
            dtRelativeLabel.stringValue = ""
        }
    }

    private func populateDateFields(_ date: Date) {
        let b = DevUtilityEngine.formatDateBundle(date)
        let vals = [b.unixSec, b.unixMillis, b.jstSlash, b.jstISO, b.utcISO, b.rfc2822]
        for (i, v) in vals.enumerated() where i < dtValueFields.count {
            dtValueFields[i].stringValue = v
        }
        dtRelativeLabel.stringValue = b.relativeText
        setStatus("変換OK", isSuccess: true)
    }

    @objc private func copyDateRow(_ sender: NSButton) {
        let i = sender.tag
        guard i >= 0 && i < dtValueFields.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(dtValueFields[i].stringValue, forType: .string)
        setStatus("コピーしました", isSuccess: true)
    }

    @objc private func runEncodeTransform() {
        let src = encInText.string
        switch encModePopup.indexOfSelectedItem {
        case 0: encOutText.string = TextTransformTools.urlEncode(src); setStatus("URLエンコード完了", isSuccess: true)
        case 1: encOutText.string = TextTransformTools.urlDecode(src); setStatus("URLデコード完了", isSuccess: true)
        case 2: encOutText.string = TextTransformTools.base64Encode(src); setStatus("Base64完了", isSuccess: true)
        case 3:
            if let d = TextTransformTools.base64Decode(src) { encOutText.string = d; setStatus("Base64復元完了", isSuccess: true) }
            else { encOutText.string = "UTF-8 Base64 としてデコードできませんでした"; setStatus("デコード失敗", isError: true) }
        case 4:
            if let data = src.data(using: TextEncodingOption.shiftJIS.nsEncoding) {
                encOutText.string = data.base64EncodedString(); setStatus("SJIS Base64完了", isSuccess: true)
            } else { encOutText.string = "SJIS に変換できない文字が含まれています"; setStatus("変換失敗", isError: true) }
        case 5:
            let cleaned = src.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]),
               let decoded = String(data: data, encoding: TextEncodingOption.shiftJIS.nsEncoding) {
                encOutText.string = decoded; setStatus("SJIS Base64復元完了", isSuccess: true)
            } else { encOutText.string = "SJIS Base64 としてデコードできませんでした"; setStatus("デコード失敗", isError: true) }
        case 6: encOutText.string = DevUtilityEngine.htmlEncode(src); setStatus("HTML変換完了", isSuccess: true)
        case 7: encOutText.string = DevUtilityEngine.htmlDecode(src); setStatus("HTML復元完了", isSuccess: true)
        case 8: encOutText.string = DevUtilityEngine.unicodeEscape(src); setStatus("Unicode変換完了", isSuccess: true)
        case 9: encOutText.string = DevUtilityEngine.unicodeUnescape(src); setStatus("Unicode復元完了", isSuccess: true)
        case 10:
            switch DevUtilityEngine.decodeJWT(src) {
            case .success(let out): encOutText.string = out; setStatus("JWT デコード完了", isSuccess: true)
            case .failure(let err): encOutText.string = err; setStatus("JWT エラー", isError: true)
            }
        default:
            encOutText.string = DevUtilityEngine.computeHashesAndHex(src)
            setStatus("ハッシュ & HEX完了", isSuccess: true)
        }
    }

    @objc private func importSelectionAction() {
        guard let wc = activeWC else { NSSound.beep(); return }
        let ed = wc.currentEditor
        let sel = ed.selectedRange()
        let txt = sel.length > 0 ? (ed.string as NSString).substring(with: sel) : ed.string
        guard !txt.isEmpty else { NSSound.beep(); return }
        loadInputIntoActiveTool(txt)
    }

    @objc private func importClipboardAction() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else {
            NSSound.beep()
            setStatus("クリップボードが空です", isError: true)
            return
        }
        loadInputIntoActiveTool(str)
    }

    @objc private func copyOutputAction() {
        let out = currentOutputText()
        guard !out.isEmpty else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
        setStatus("結果をコピーしました", isSuccess: true)
    }

    @objc private func sendOutputToNewTabAction() {
        let out = currentOutputText()
        guard !out.isEmpty else { NSSound.beep(); return }
        if AppDelegate.shared?.windowControllers.isEmpty == true {
            AppDelegate.shared?.createWindow(with: DocumentTab(title: "ユーティリティ出力", text: out))
        } else {
            activeWC?.openGrepReportTab(title: "ユーティリティ出力", content: out)
        }
    }

    // Live updates while typing
    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView else { return }
        if tv === rxTestText { runRegexTest() }
        else if tv === encInText { runEncodeTransform() }
    }

    // MARK: Regex Group Table DataSource
    func numberOfRows(in tableView: NSTableView) -> Int { rxRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rxRows[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        let str: String
        switch id {
        case "No": str = "\(item.matchIndex)"
        case "Line": str = "\(item.lineNumber)"
        case "Grp": str = item.groupLabel
        default: str = item.value
        }
        let tf = NSTextField(labelWithString: str)
        tf.font = NSFont.monospacedSystemFont(ofSize: 11, weight: id == "Grp" ? .semibold : .regular)
        tf.lineBreakMode = .byTruncatingTail
        return tf
    }
}

// MARK: - In-App Help Guide Window (Non-Floating Normal Window with Liquid Glass Header)
final class AnzuHelpWindowController: NSWindowController {
    static let shared = AnzuHelpWindowController()

    private let rootView = FlippedView()
    private let headerGlass = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private let titleLabel = NSTextField(labelWithString: "Anzu Editor 操作ガイド (ヘルプ)")
    private let openBrowserBtn = NSButton(title: "ブラウザで開く", target: nil, action: nil)
    private let webView = WKWebView(frame: .zero)
    private var loadedOnce = false

    private init() {
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Anzu Editor 操作ガイド (ヘルプ)"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 720, height: 480)
        win.level = .normal
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)

        buildUI()
        applyTheme()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .anzuPreferencesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(layoutAll), name: NSWindow.didResizeNotification, object: win)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc func closeCurrentTabAction() {
        window?.performClose(nil)
    }

    private func buildUI() {
        rootView.wantsLayer = true
        window?.contentView = rootView

        headerGlass.drawBottomSeparator = true
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        headerGlass.addSubview(titleLabel)

        openBrowserBtn.bezelStyle = .rounded
        openBrowserBtn.controlSize = .small
        openBrowserBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        openBrowserBtn.target = self
        openBrowserBtn.action = #selector(openInBrowserAction)
        headerGlass.addSubview(openBrowserBtn)

        rootView.addSubview(headerGlass)
        rootView.addSubview(webView)
        layoutAll()
    }

    private func resolveHelpFileURL() -> URL? {
        if let resURL = Bundle.main.url(forResource: "AnzuEditor_Help", withExtension: "html") {
            return resURL
        }
        let fallback = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("AnzuEditor_Help.html")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }

    func present(anchor: String? = nil) {
        applyTheme()
        if let url = resolveHelpFileURL() {
            if !loadedOnce {
                webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                loadedOnce = true
            }
            if let anc = anchor, !anc.isEmpty {
                let js = "document.getElementById('\(anc)')?.scrollIntoView({behavior:'smooth'});"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.webView.evaluateJavaScript(js, completionHandler: nil)
                }
            }
        } else {
            webView.loadHTMLString("<html><body style='font-family:-apple-system;padding:24px;'><h2>ヘルプファイルが見つかりません</h2><p>build_anzu.command を実行して再ビルドしてください。</p></body></html>", baseURL: nil)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openInBrowserAction() {
        if let url = resolveHelpFileURL() {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func applyTheme() {
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : NSColor.windowBackgroundColor
        headerGlass.refreshGlass()
    }

    @objc private func layoutAll() {
        guard let win = window else { return }
        let W = win.contentView?.bounds.width ?? 1060
        let H = win.contentView?.bounds.height ?? 700
        guard W > 200 && H > 200 else { return }
        rootView.frame = NSRect(x: 0, y: 0, width: W, height: H)

        let hdrH: CGFloat = 44
        for bType in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let b = win.standardWindowButton(bType), let superV = b.superview {
                var f = b.frame
                f.origin.y = superV.bounds.height - hdrH + floor((hdrH - f.height) * 0.5)
                b.frame = f
            }
        }
        headerGlass.frame = NSRect(x: 0, y: 0, width: W, height: hdrH)
        titleLabel.frame = NSRect(x: 84, y: floor((hdrH - 18) * 0.5), width: max(120, W - 230), height: 18)
        openBrowserBtn.frame = NSRect(x: W - 122, y: floor((hdrH - 24) * 0.5), width: 108, height: 24)
        webView.frame = NSRect(x: 0, y: hdrH, width: W, height: max(100, H - hdrH))
    }
}
