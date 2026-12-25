import Cocoa

enum TextEncodingOption: String, CaseIterable, Codable {
    case autoDetect = "自動判別"
    case utf8 = "UTF-8"
    case utf8BOM = "UTF-8 (BOM付)"
    case shiftJIS = "SJIS (CP932)"
    case eucJP = "EUC-JP"
    case iso2022JP = "JIS (ISO-2022-JP)"
    case utf16LE = "UTF-16LE"
    case utf16BE = "UTF-16BE"

    static var concreteCases: [TextEncodingOption] {
        return [.utf8, .utf8BOM, .shiftJIS, .eucJP, .iso2022JP, .utf16LE, .utf16BE]
    }

    var nsEncoding: String.Encoding {
        switch self {
        case .autoDetect, .utf8, .utf8BOM:
            return .utf8
        case .shiftJIS:
            let cfEnc = CFStringConvertIANACharSetNameToEncoding("cp932" as CFString)
            if cfEnc != kCFStringEncodingInvalidId {
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
            }
            return .shiftJIS
        case .eucJP:
            return .japaneseEUC
        case .iso2022JP:
            return .iso2022JP
        case .utf16LE:
            return .utf16LittleEndian
        case .utf16BE:
            return .utf16BigEndian
        }
    }

    /// Strict lossless text decoding for Grep/Replace: returns nil when bytes do not match valid text encodings,
    /// preventing binary files (e.g. PDFs or Mach-O binaries after byte 8192) from producing U+FFFD garbage or corrupt writes.
    static func decodeStrictForGrep(data: Data, forced: TextEncodingOption = .autoDetect) -> (String, TextEncodingOption)? {
        if data.isEmpty { return ("", forced == .autoDetect ? .utf8 : forced) }
        if forced != .autoDetect {
            if forced == .utf8BOM, data.starts(with: [0xEF, 0xBB, 0xBF]) {
                if let s = String(data: Data(data.dropFirst(3)), encoding: .utf8) { return (s, .utf8BOM) }
            }
            if forced == .utf16LE {
                let body = data.starts(with: [0xFF, 0xFE]) ? Data(data.dropFirst(2)) : data
                if body.count % 2 == 0, let s = String(data: body, encoding: .utf16LittleEndian) { return (s, .utf16LE) }
                return nil
            }
            if forced == .utf16BE {
                let body = data.starts(with: [0xFE, 0xFF]) ? Data(data.dropFirst(2)) : data
                if body.count % 2 == 0, let s = String(data: body, encoding: .utf16BigEndian) { return (s, .utf16BE) }
                return nil
            }
            if let s = String(data: data, encoding: forced.nsEncoding) { return (s, forced) }
            return nil
        }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            if let str = String(data: Data(data.dropFirst(3)), encoding: .utf8) { return (str, .utf8BOM) }
        }
        if data.count >= 2 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xFE {
            if !(data.count >= 4 && data[data.startIndex + 2] == 0x00 && data[data.startIndex + 3] == 0x00) {
                let body = Data(data.dropFirst(2))
                if body.count % 2 == 0, let str = String(data: body, encoding: .utf16LittleEndian) { return (str, .utf16LE) }
            }
        }
        if data.count >= 2 && data[data.startIndex] == 0xFE && data[data.startIndex + 1] == 0xFF {
            let body = Data(data.dropFirst(2))
            if body.count % 2 == 0, let str = String(data: body, encoding: .utf16BigEndian) { return (str, .utf16BE) }
        }
        // v3.25.2: JIS (ISO-2022-JP) は 7bit なので UTF-8 としても読めてしまう。エスケープシーケンスがあれば先に JIS として判定する
        if TextEncodingOption.hasISO2022JPEscape(data), !data.contains(0),
           let str = String(data: data, encoding: .iso2022JP) {
            return (str, .iso2022JP)
        }
        if let str = String(data: data, encoding: .utf8) { return (str, .utf8) }
        let cp932 = TextEncodingOption.shiftJIS.nsEncoding
        if let str = String(data: data, encoding: cp932) { return (str, .shiftJIS) }
        if let str = String(data: data, encoding: .japaneseEUC) { return (str, .eucJP) }
        if let str = String(data: data, encoding: .iso2022JP) { return (str, .iso2022JP) }
        return nil
    }

    /// ESC $ @ / ESC $ B / ESC ( I (JIS の漢字・かなへの切り替え) を含むか
    static func hasISO2022JPEscape(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 3 else { return false }
        for i in 0..<(bytes.count - 2) where bytes[i] == 0x1B {
            let b1 = bytes[i + 1], b2 = bytes[i + 2]
            if b1 == 0x24 && (b2 == 0x40 || b2 == 0x42) { return true }   // ESC $ @ / ESC $ B
            if b1 == 0x28 && b2 == 0x49 { return true }                   // ESC ( I
        }
        return false
    }

    static func decode(data: Data, forced: TextEncodingOption = .autoDetect) -> (String, TextEncodingOption) {
        if let strict = decodeStrictForGrep(data: data, forced: forced) {
            return strict
        }
        return (String(decoding: data, as: UTF8.self), .utf8)
    }

    func encode(string: String) -> Data? {
        switch self {
        case .utf8BOM:
            guard let body = string.data(using: .utf8) else { return nil }
            var out = Data([0xEF, 0xBB, 0xBF])
            out.append(body)
            return out
        case .utf16LE:
            guard let body = string.data(using: .utf16LittleEndian) else { return nil }
            var out = Data([0xFF, 0xFE])
            out.append(body)
            return out
        case .utf16BE:
            guard let body = string.data(using: .utf16BigEndian) else { return nil }
            var out = Data([0xFE, 0xFF])
            out.append(body)
            return out
        case .autoDetect:
            return string.data(using: .utf8, allowLossyConversion: false)
        default:
            // v3.25.1: 表せない文字を「?」に置き換える lossy 変換はしない。nil を返して呼び出し側で警告する
            return string.data(using: self.nsEncoding, allowLossyConversion: false)
        }
    }

    static func hexInfoForCharacter(_ ch: Character) -> String {
        let s = String(ch)
        if s == "\r\n" { return "CRLF (0D 0A)" }
        guard let scalar = s.unicodeScalars.first else { return "-" }
        let uHex = String(format: "U+%04X", scalar.value)
        let cp932 = TextEncodingOption.shiftJIS.nsEncoding
        if let sjisData = s.data(using: cp932) {
            let bytes = sjisData.map { String(format: "%02X", $0) }.joined()
            return "\(uHex) [SJIS:\(bytes)]"
        }
        return uHex
    }
}

enum LineEndingOption: String, CaseIterable, Codable {
    case crlf = "CRLF"
    case lf = "LF"
    case mixed = "混在(CRLF/LF)"

    static func detect(in text: String) -> LineEndingOption {
        return detectIfAny(in: text) ?? .lf
    }

    /// v3.25.3: UTF-8 のバイト列を1回だけ走査して改行コードを判定する (改行がなければ nil)。
    /// 以前はキー入力のたびに文字列の置換と複数回の全文検索をしていて、大きなファイルで入力が重くなっていた。
    static func detectIfAny(in text: String) -> LineEndingOption? {
        var hasCRLF = false
        var hasLF = false
        var prevWasCR = false
        for byte in text.utf8 {
            if byte == 0x0A {
                if prevWasCR { hasCRLF = true } else { hasLF = true }
                if hasCRLF && hasLF { return .mixed }
            }
            prevWasCR = (byte == 0x0D)
        }
        if hasCRLF { return .crlf }
        if hasLF { return .lf }
        return nil
    }
}

struct RGBAColor: Codable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.r = Double(c.redComponent)
        self.g = Double(c.greenComponent)
        self.b = Double(c.blueComponent)
        self.a = Double(c.alphaComponent)
    }

    init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    var nsColor: NSColor {
        return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }
}

enum ColorElementKey: String, CaseIterable, Codable {
    case text = "基本テキスト / 背景"
    case ruler = "ルーラー (目盛り)"
    case lineNumber = "行番号エリア"
    case cursorLine = "カーソル行アンダーライン/背景"
    case cursorVert = "カーソル位置縦線"
    case columnGuide = "指定桁縦線 (80桁等)"
    case fullSpace = "全角空白 (□)"
    case halfSpace = "半角空白 (･)"
    case tabMark = "TAB記号 (→)"
    case newlineMark = "改行記号 (↵ / ↓)"
    case eofMark = "EOF記号 ([EOF])"
    case searchHit = "検索結果ハイライト"
    case bracketMatch = "対括弧の強調"
    case bookmarkLine = "ブックマーク(検索マーク)行"
}

struct ColorItemSpec: Codable {
    var key: ColorElementKey
    var visible: Bool
    var bold: Bool
    var fg: RGBAColor
    var bg: RGBAColor
}

enum ThemePreset: String, CaseIterable, Codable {
    case sakuraClassic = "サクラ標準 (クリーム)"
    case anzuWarm = "アンズ淡色"
    case crispWhite = "ホワイト標準"
    case csvMint = "CSVミント"
    case sakuraDark = "サクラダーク (夜桜)"
    case darkConsole = "ダークコンソール"

    var isDarkPreset: Bool {
        return self == .sakuraDark || self == .darkConsole
    }

    static func defaultColorSpecs(for preset: ThemePreset) -> [ColorItemSpec] {
        switch preset {
        case .sakuraDark:
            return [
                ColorItemSpec(key: .text, visible: true, bold: false, fg: RGBAColor(r: 0.93, g: 0.93, b: 0.95), bg: RGBAColor(r: 0.118, g: 0.125, b: 0.149)),
                ColorItemSpec(key: .ruler, visible: true, bold: false, fg: RGBAColor(r: 0.72, g: 0.74, b: 0.79), bg: RGBAColor(r: 0.165, g: 0.176, b: 0.208)),
                ColorItemSpec(key: .lineNumber, visible: true, bold: false, fg: RGBAColor(r: 0.48, g: 0.70, b: 0.92), bg: RGBAColor(r: 0.141, g: 0.150, b: 0.180)),
                ColorItemSpec(key: .cursorLine, visible: true, bold: false, fg: RGBAColor(r: 0.35, g: 0.68, b: 1.00), bg: RGBAColor(r: 0.185, g: 0.200, b: 0.245, a: 0.88)),
                ColorItemSpec(key: .cursorVert, visible: true, bold: false, fg: RGBAColor(r: 0.96, g: 0.58, b: 0.28, a: 0.48), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .columnGuide, visible: true, bold: false, fg: RGBAColor(r: 0.72, g: 0.36, b: 0.38, a: 0.45), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .fullSpace, visible: true, bold: false, fg: RGBAColor(r: 0.50, g: 0.56, b: 0.66, a: 0.82), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .halfSpace, visible: true, bold: false, fg: RGBAColor(r: 0.44, g: 0.50, b: 0.60, a: 0.78), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .tabMark, visible: true, bold: false, fg: RGBAColor(r: 0.48, g: 0.58, b: 0.68, a: 0.82), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .newlineMark, visible: true, bold: true, fg: RGBAColor(r: 0.94, g: 0.44, b: 0.74, a: 0.90), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .eofMark, visible: true, bold: true, fg: RGBAColor(r: 0.42, g: 0.90, b: 0.94), bg: RGBAColor(r: 0.16, g: 0.30, b: 0.36)),
                ColorItemSpec(key: .searchHit, visible: true, bold: false, fg: RGBAColor(r: 0.06, g: 0.06, b: 0.08), bg: RGBAColor(r: 1.0, g: 0.88, b: 0.24, a: 0.92)),
                ColorItemSpec(key: .bracketMatch, visible: true, bold: true, fg: RGBAColor(r: 1.0, g: 0.42, b: 0.42), bg: RGBAColor(r: 0.44, g: 0.18, b: 0.20, a: 0.80)),
                ColorItemSpec(key: .bookmarkLine, visible: true, bold: false, fg: RGBAColor(r: 0.35, g: 0.72, b: 1.0), bg: RGBAColor(r: 0.16, g: 0.32, b: 0.50, a: 0.72))
            ]
        case .darkConsole:
            return [
                ColorItemSpec(key: .text, visible: true, bold: false, fg: RGBAColor(r: 0.90, g: 0.92, b: 0.95), bg: RGBAColor(r: 0.12, g: 0.13, b: 0.16)),
                ColorItemSpec(key: .ruler, visible: true, bold: false, fg: RGBAColor(r: 0.65, g: 0.68, b: 0.72), bg: RGBAColor(r: 0.17, g: 0.18, b: 0.21)),
                ColorItemSpec(key: .lineNumber, visible: true, bold: false, fg: RGBAColor(r: 0.55, g: 0.60, b: 0.68), bg: RGBAColor(r: 0.15, g: 0.16, b: 0.19)),
                ColorItemSpec(key: .cursorLine, visible: true, bold: false, fg: RGBAColor(r: 0.30, g: 0.60, b: 0.95), bg: RGBAColor(r: 0.19, g: 0.21, b: 0.27, a: 0.85)),
                ColorItemSpec(key: .cursorVert, visible: true, bold: false, fg: RGBAColor(r: 0.95, g: 0.55, b: 0.25, a: 0.45), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .columnGuide, visible: true, bold: false, fg: RGBAColor(r: 0.65, g: 0.30, b: 0.30, a: 0.45), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .fullSpace, visible: true, bold: false, fg: RGBAColor(r: 0.48, g: 0.56, b: 0.66, a: 0.80), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .halfSpace, visible: true, bold: false, fg: RGBAColor(r: 0.42, g: 0.50, b: 0.60, a: 0.75), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .tabMark, visible: true, bold: false, fg: RGBAColor(r: 0.45, g: 0.55, b: 0.65, a: 0.80), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .newlineMark, visible: true, bold: true, fg: RGBAColor(r: 0.40, g: 0.70, b: 0.95, a: 0.85), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .eofMark, visible: true, bold: true, fg: RGBAColor(r: 0.35, g: 0.85, b: 0.85), bg: RGBAColor(r: 0.18, g: 0.30, b: 0.35)),
                ColorItemSpec(key: .searchHit, visible: true, bold: false, fg: RGBAColor(r: 0.05, g: 0.05, b: 0.05), bg: RGBAColor(r: 1.0, g: 0.90, b: 0.25, a: 0.92)),
                ColorItemSpec(key: .bracketMatch, visible: true, bold: true, fg: RGBAColor(r: 1.0, g: 0.35, b: 0.35), bg: RGBAColor(r: 0.40, g: 0.18, b: 0.18, a: 0.75)),
                ColorItemSpec(key: .bookmarkLine, visible: true, bold: false, fg: RGBAColor(r: 0.25, g: 0.65, b: 0.95), bg: RGBAColor(r: 0.16, g: 0.32, b: 0.48, a: 0.70))
            ]
        default:
            let mainBg: RGBAColor
            switch preset {
            case .sakuraClassic: mainBg = RGBAColor(r: 0.996, g: 0.992, b: 0.935) // Sakura classic ivory-cream
            case .anzuWarm:      mainBg = RGBAColor(r: 0.998, g: 0.976, b: 0.948)
            case .crispWhite:    mainBg = RGBAColor(r: 1.0, g: 1.0, b: 1.0)
            case .csvMint:       mainBg = RGBAColor(r: 0.956, g: 0.988, b: 0.962)
            case .sakuraDark:    mainBg = RGBAColor(r: 0.118, g: 0.125, b: 0.149)
            case .darkConsole:   mainBg = RGBAColor(r: 0.12, g: 0.13, b: 0.16)
            }
            return [
                ColorItemSpec(key: .text, visible: true, bold: false, fg: RGBAColor(r: 0.08, g: 0.08, b: 0.10), bg: mainBg),
                ColorItemSpec(key: .ruler, visible: true, bold: false, fg: RGBAColor(r: 0.18, g: 0.18, b: 0.20), bg: RGBAColor(r: 0.92, g: 0.91, b: 0.88)),
                ColorItemSpec(key: .lineNumber, visible: true, bold: false, fg: RGBAColor(r: 0.12, g: 0.42, b: 0.68), bg: RGBAColor(r: 0.95, g: 0.94, b: 0.90)),
                ColorItemSpec(key: .cursorLine, visible: true, bold: false, fg: RGBAColor(r: 0.0, g: 0.48, b: 0.85), bg: RGBAColor(r: 0.94, g: 0.94, b: 0.84, a: 0.80)),
                ColorItemSpec(key: .cursorVert, visible: true, bold: false, fg: RGBAColor(r: 0.85, g: 0.42, b: 0.18, a: 0.42), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .columnGuide, visible: true, bold: false, fg: RGBAColor(r: 0.82, g: 0.50, b: 0.50, a: 0.45), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .fullSpace, visible: true, bold: false, fg: RGBAColor(r: 0.68, g: 0.62, b: 0.56, a: 0.85), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .halfSpace, visible: true, bold: false, fg: RGBAColor(r: 0.65, g: 0.65, b: 0.68, a: 0.80), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .tabMark, visible: true, bold: false, fg: RGBAColor(r: 0.52, g: 0.58, b: 0.66, a: 0.85), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)),
                ColorItemSpec(key: .newlineMark, visible: true, bold: true, fg: RGBAColor(r: 0.78, g: 0.16, b: 0.52, a: 0.85), bg: RGBAColor(r: 0, g: 0, b: 0, a: 0)), // Authentic Sakura magenta/blue newline!
                ColorItemSpec(key: .eofMark, visible: true, bold: true, fg: RGBAColor(r: 0.05, g: 0.52, b: 0.58), bg: RGBAColor(r: 0.84, g: 0.96, b: 0.98)), // Classic Sakura cyan [EOF]
                ColorItemSpec(key: .searchHit, visible: true, bold: false, fg: RGBAColor(r: 0.0, g: 0.0, b: 0.0), bg: RGBAColor(r: 1.0, g: 0.92, b: 0.20, a: 0.92)),
                ColorItemSpec(key: .bracketMatch, visible: true, bold: true, fg: RGBAColor(r: 0.88, g: 0.08, b: 0.08), bg: RGBAColor(r: 1.0, g: 0.86, b: 0.82, a: 0.85)),
                ColorItemSpec(key: .bookmarkLine, visible: true, bold: false, fg: RGBAColor(r: 0.08, g: 0.45, b: 0.80), bg: RGBAColor(r: 0.82, g: 0.93, b: 1.0, a: 0.75))
            ]
        }
    }
}

struct ExtensionProfile: Codable {
    var profileName: String
    var extensions: [String]
    var theme: ThemePreset
    var wrapLines: Bool
    var tabWidth: Int
    var autoOpenPreview: Bool
    var rainbowCSV: Bool
}

struct AppPreferences: Codable {
    var fontName: String = "Menlo"
    var fontSize: CGFloat = 13.0
    var activePreset: ThemePreset = .sakuraClassic
    var colorSpecs: [ColorItemSpec] = ThemePreset.defaultColorSpecs(for: .sakuraClassic)
    var guideColumnNumber: Int = 80
    var showFunctionKeyBar: Bool = true
    var showToolbarLabels: Bool = false
    var drawCursorUnderline: Bool = true
    var autoHighlightSelectedWord: Bool = true
    var enableExtensionProfiles: Bool = true
    var createBackupOnSave: Bool = false
    var emphasisKeywords: String = "ERROR,WARN,TODO,FIXME,重要,社外秘"
    var grepExcludeDirs: String = ".git,node_modules,build,.Trash"
    var profiles: [ExtensionProfile] = AppPreferences.defaultProfiles()

    var searchHistory: [String] = []
    var replaceHistory: [String] = []
    var grepFolderHistory: [String] = []
    var grepMaskHistory: [String] = ["*.txt;*.md;*.csv;*.html;*.json;*.log;*.swift", "*.csv;*.tsv", "*.txt;*.log", "*.*"]

    static func defaultProfiles() -> [ExtensionProfile] {
        return [
            ExtensionProfile(profileName: "標準テキスト", extensions: ["txt", "text"], theme: .sakuraClassic, wrapLines: true, tabWidth: 4, autoOpenPreview: false, rainbowCSV: false),
            ExtensionProfile(profileName: "Markdown", extensions: ["md", "markdown"], theme: .anzuWarm, wrapLines: true, tabWidth: 2, autoOpenPreview: true, rainbowCSV: false),
            ExtensionProfile(profileName: "HTML / Web", extensions: ["html", "htm", "css", "xml"], theme: .crispWhite, wrapLines: false, tabWidth: 2, autoOpenPreview: true, rainbowCSV: false),
            ExtensionProfile(profileName: "CSV / TSV固定長", extensions: ["csv", "tsv"], theme: .csvMint, wrapLines: false, tabWidth: 8, autoOpenPreview: false, rainbowCSV: true),
            ExtensionProfile(profileName: "ソース / ログ", extensions: ["json", "js", "ts", "py", "sql", "sh", "swift", "log"], theme: .darkConsole, wrapLines: false, tabWidth: 4, autoOpenPreview: false, rainbowCSV: false)
        ]
    }

    func spec(for key: ColorElementKey) -> ColorItemSpec {
        if let found = colorSpecs.first(where: { $0.key == key }) { return found }
        return ThemePreset.defaultColorSpecs(for: activePreset).first(where: { $0.key == key })!
    }

    func profile(for fileURL: URL?) -> ExtensionProfile? {
        guard enableExtensionProfiles, let ext = fileURL?.pathExtension.lowercased(), !ext.isEmpty else { return nil }
        return profiles.first(where: { $0.extensions.contains(ext) })
    }
}

final class PreferencesManager {
    static let shared = PreferencesManager()
    private let storageKey = "AnzuEditorPrefs_v3"
    var prefs: AppPreferences {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
            self.prefs = decoded
        } else {
            self.prefs = AppPreferences()
        }
        if !UserDefaults.standard.bool(forKey: "AnzuToolbarIconOnlyMigrated_v317") {
            UserDefaults.standard.set(true, forKey: "AnzuToolbarIconOnlyMigrated_v317")
            if self.prefs.showToolbarLabels {
                self.prefs.showToolbarLabels = false
                if let data = try? JSONEncoder().encode(self.prefs) {
                    UserDefaults.standard.set(data, forKey: storageKey)
                }
            }
        }
    }

    var defaultLineEnding: LineEndingOption {
        get {
            if let raw = UserDefaults.standard.string(forKey: "AnzuDefaultLineEnding_v39"),
               let opt = LineEndingOption(rawValue: raw), opt != .mixed {
                return opt
            }
            return .crlf
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "AnzuDefaultLineEnding_v39")
            NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
        }
    }

    var defaultEncoding: TextEncodingOption {
        get {
            if let raw = UserDefaults.standard.string(forKey: "AnzuDefaultEncoding_v39"),
               let opt = TextEncodingOption(rawValue: raw), opt != .autoDetect {
                return opt
            }
            return .utf8
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "AnzuDefaultEncoding_v39")
            NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
        }
    }

    var autoOpenCSVViewer: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuAutoOpenCSVViewer_v318") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuAutoOpenCSVViewer_v318")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuAutoOpenCSVViewer_v318")
        }
    }

    var autoIndentsNewline: Bool {
        get { UserDefaults.standard.object(forKey: "AnzuAutoIndentsNewline_v328") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "AnzuAutoIndentsNewline_v328") }
    }

    /// フォルダのファイル一覧。最後に使ったフォルダと幅を、次の起動や新しいウィンドウでも使う
    var sidebarVisible: Bool {
        get { UserDefaults.standard.bool(forKey: "AnzuSidebarVisible_v328") }
        set { UserDefaults.standard.set(newValue, forKey: "AnzuSidebarVisible_v328") }
    }
    var sidebarFolder: URL? {
        get { UserDefaults.standard.string(forKey: "AnzuSidebarFolder_v328").map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { UserDefaults.standard.set(newValue?.path, forKey: "AnzuSidebarFolder_v328") }
    }
    var sidebarWidth: CGFloat {
        get { UserDefaults.standard.object(forKey: "AnzuSidebarWidth_v328") as? CGFloat ?? 220 }
        set { UserDefaults.standard.set(Double(newValue), forKey: "AnzuSidebarWidth_v328") }
    }

    var autoLinkURLs: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuAutoLinkURLs_v319") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuAutoLinkURLs_v319")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuAutoLinkURLs_v319")
            NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
        }
    }

    var singleClickOpensURL: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuSingleClickOpensURL_v319") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuSingleClickOpensURL_v319")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuSingleClickOpensURL_v319")
            NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
        }
    }

    var grepSkipBinary: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuGrepSkipBinary_v323") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuGrepSkipBinary_v323")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuGrepSkipBinary_v323")
        }
    }

    var grepContextLines: Int {
        get { return max(0, UserDefaults.standard.integer(forKey: "AnzuGrepContextLines")) }
        set { UserDefaults.standard.set(newValue, forKey: "AnzuGrepContextLines") }
    }

    var enableLiquidGlass: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuEnableLiquidGlass_v325") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuEnableLiquidGlass_v325")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuEnableLiquidGlass_v325")
            NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
        }
    }

    var enableMenuBarResident: Bool {
        get {
            if UserDefaults.standard.object(forKey: "AnzuEnableMenuBarResident_v325") == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: "AnzuEnableMenuBarResident_v325")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AnzuEnableMenuBarResident_v325")
            NotificationCenter.default.post(name: .anzuMenuBarModeChanged, object: nil)
        }
    }

    var isDarkUI: Bool {
        let bg = prefs.spec(for: .text).bg
        let lum = 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b
        return lum < 0.45
    }

    func syncAppAppearance() {
        let targetName: NSAppearance.Name = isDarkUI ? .darkAqua : .aqua
        if NSApp?.appearance?.name != targetName {
            NSApp?.appearance = NSAppearance(named: targetName)
        }
    }

    func toggleDarkMode() {
        if isDarkUI {
            UserDefaults.standard.set(prefs.activePreset.rawValue, forKey: "AnzuLastDarkTheme_v314")
            let raw = UserDefaults.standard.string(forKey: "AnzuLastLightTheme_v314") ?? ""
            let nextLight = ThemePreset(rawValue: raw).flatMap { !$0.isDarkPreset ? $0 : nil } ?? .sakuraClassic
            applyPreset(nextLight)
        } else {
            UserDefaults.standard.set(prefs.activePreset.rawValue, forKey: "AnzuLastLightTheme_v314")
            let raw = UserDefaults.standard.string(forKey: "AnzuLastDarkTheme_v314") ?? ""
            let nextDark = ThemePreset(rawValue: raw).flatMap { $0.isDarkPreset ? $0 : nil } ?? .sakuraDark
            applyPreset(nextDark)
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(prefs) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        syncAppAppearance()
        NotificationCenter.default.post(name: .anzuPreferencesChanged, object: nil)
    }

    func applyPreset(_ preset: ThemePreset) {
        if preset.isDarkPreset {
            UserDefaults.standard.set(preset.rawValue, forKey: "AnzuLastDarkTheme_v314")
        } else {
            UserDefaults.standard.set(preset.rawValue, forKey: "AnzuLastLightTheme_v314")
        }
        var updated = prefs
        updated.activePreset = preset
        updated.colorSpecs = ThemePreset.defaultColorSpecs(for: preset)
        prefs = updated
    }

    func updateColorSpec(_ updated: ColorItemSpec) {
        if let idx = prefs.colorSpecs.firstIndex(where: { $0.key == updated.key }) {
            prefs.colorSpecs[idx] = updated
        } else {
            prefs.colorSpecs.append(updated)
        }
    }

    func pushHistory(_ value: String, into keyPath: WritableKeyPath<AppPreferences, [String]>, maxCount: Int = 20) {
        let trimmed = value.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return }
        var arr = prefs[keyPath: keyPath]
        arr.removeAll { $0 == trimmed }
        arr.insert(trimmed, at: 0)
        if arr.count > maxCount { arr = Array(arr.prefix(maxCount)) }
        prefs[keyPath: keyPath] = arr
    }

    func exportJSON(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(prefs).write(to: url)
    }

    func importJSON(from url: URL) throws {
        let data = try Data(contentsOf: url)
        prefs = try JSONDecoder().decode(AppPreferences.self, from: data)
    }

    // MARK: - Recent Files History (v3.17)
    private let recentFilesKey = "AnzuRecentFiles_v317"

    var recentFilePaths: [String] {
        get {
            return UserDefaults.standard.stringArray(forKey: recentFilesKey) ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: recentFilesKey)
            NotificationCenter.default.post(name: .anzuRecentFilesChanged, object: nil)
        }
    }

    func pushRecentFile(_ url: URL, maxCount: Int = 20) {
        let path = url.standardizedFileURL.path
        guard !path.isEmpty else { return }
        var list = recentFilePaths
        list.removeAll { $0 == path }
        list.insert(path, at: 0)
        if list.count > maxCount {
            list = Array(list.prefix(maxCount))
        }
        recentFilePaths = list
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func removeRecentFile(path: String) {
        var list = recentFilePaths
        list.removeAll { $0 == path }
        recentFilePaths = list
    }

    func clearRecentFiles() {
        recentFilePaths = []
        NSDocumentController.shared.clearRecentDocuments(nil)
    }
}

extension Notification.Name {
    static let anzuPreferencesChanged = Notification.Name("anzuPreferencesChanged")
    static let anzuSearchHighlightChanged = Notification.Name("anzuSearchHighlightChanged")
    static let anzuRecentFilesChanged = Notification.Name("anzuRecentFilesChanged")
    static let anzuMenuBarModeChanged = Notification.Name("anzuMenuBarModeChanged")
    /// タブの本文か、保存済みの内容が変わった (object は DocumentTab)
    static let anzuDocumentTabContentChanged = Notification.Name("anzuDocumentTabContentChanged")
    /// 手前のエディタウィンドウか、そこで選んでいるタブが変わった
    static let anzuActiveTabChanged = Notification.Name("anzuActiveTabChanged")
}

final class DocumentTab {
    let id = UUID()
    var title: String
    var fileURL: URL?
    /// 本文。画面で編集中のタブでは、大きなファイルで 1 文字ごとに全文を写さずに済むよう、読まれたときに画面側から取り出す
    var text: String {
        get {
            if let storage = editingStorage {
                storedText = String(storage.mutableString)
                editingStorage = nil
            }
            return storedText
        }
        set {
            editingStorage = nil
            storedText = newValue
            cachedLineCount = DocumentTab.countLines(in: newValue)
            contentRevision &+= 1
        }
    }
    private var storedText: String
    /// storedText より新しい本文を持つ画面側のバッファ (storedText が最新なら nil)
    private var editingStorage: NSTextStorage?
    private(set) var cachedLineCount: Int
    var savedText: String {
        didSet {
            savedLength = (savedText as NSString).length
            contentRevision &+= 1
        }
    }
    private var savedLength: Int
    /// v3.27.0: text か savedText が変わるたびに増える番号。自動保存で変更の有無を調べるのに使う
    private(set) var contentRevision = 0 {
        didSet { NotificationCenter.default.post(name: .anzuDocumentTabContentChanged, object: self) }
    }
    private var dirtyCache: (revision: Int, isDirty: Bool)?
    var savedLinesSnapshot: [String]
    var bookmarkedLines: Set<Int> = [] // 1-based line numbers
    var encoding: TextEncodingOption
    var lineEnding: LineEndingOption
    var wrapLines: Bool
    var activeTheme: ThemePreset
    var activeProfileName: String
    var rainbowCSV: Bool
    var isGrepResult: Bool
    var lastKnownModDate: Date?
    var isTailFollowEnabled: Bool = false
    var lastTailFileSize: UInt64 = 0
    /// v3.25.1: tail -f で大きなファイルの末尾だけを読み込んでいるとき true。上書き保存を禁止するために使う
    var isPartialContent: Bool = false
    /// v3.25.4: タブごとの取り消し履歴。以前は全タブで 1 つを共有していたため、
    /// タブを切り替えてから ⌘Z を押すと別のタブの本文に取り消しが適用されていた
    let undoManager = UndoManager()
    /// v3.25.4: タブを切り替えても戻ったときに同じ位置から続けられるよう、カーソルとスクロール位置を覚えておく
    var savedSelection: NSRange?
    var savedScrollOrigin: NSPoint?
    /// v3.25.4: 利用者が文字コードを指定して開き直したとき true。外部更新の再読み込みでもその文字コードを使う
    var encodingChosenByUser: Bool = false
    /// v3.25.4: ファイルが外部で削除・移動されたことを通知済みなら true (同じ通知を繰り返さない)
    var missingOnDiskNotified: Bool = false

    /// v3.27.0: 自動保存が数秒ごとに調べるため、本文が変わったときだけ全文を比べる
    var isDirty: Bool {
        if let cache = dirtyCache, cache.revision == contentRevision { return cache.isDirty }
        // 長さが違えば中身を比べるまでもない (入力中はほとんどこちらで決まる)
        let dirty = (editingStorage.map { $0.length != savedLength } ?? false) || text != savedText
        dirtyCache = (contentRevision, dirty)
        return dirty
    }

    /// 画面で本文が編集されたことを記録する。全文を取り出すのは text が読まれたとき
    func noteEdited(in storage: NSTextStorage, lineCount: Int) {
        editingStorage = storage
        cachedLineCount = lineCount
        contentRevision &+= 1
    }

    /// 画面側のバッファを別のタブに使う前に、編集後の本文を取り込む
    func detachFromEditor() { _ = text }

    /// v3.25.4: タブを別のウィンドウへ移すときに呼ぶ。取り消し履歴の各操作は元のウィンドウのテキストビューに
    /// 結び付いているため、残したまま移すと、移動先での ⌘Z が元のウィンドウの別ファイルを書き換えてしまう
    func discardUndoHistoryForWindowMove() {
        undoManager.removeAllActions()
    }

    private static func countLines(in s: String) -> Int {
        var count = 1
        for byte in s.utf8 where byte == 0x0A { count &+= 1 }
        return count
    }

    init(title: String = "(無題1)", fileURL: URL? = nil, text: String = "", encoding: TextEncodingOption = PreferencesManager.shared.defaultEncoding, lineEnding: LineEndingOption = PreferencesManager.shared.defaultLineEnding, isGrepResult: Bool = false) {
        self.title = title
        self.fileURL = fileURL
        self.storedText = text
        self.cachedLineCount = DocumentTab.countLines(in: text)
        self.savedText = text
        self.savedLength = (text as NSString).length
        self.savedLinesSnapshot = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        self.encoding = encoding == .autoDetect ? .utf8 : encoding
        self.lineEnding = lineEnding
        self.isGrepResult = isGrepResult
        if let u = fileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: u.path) {
            if let mod = attrs[.modificationDate] as? Date {
                self.lastKnownModDate = mod
            }
            if let sz = attrs[.size] as? NSNumber {
                self.lastTailFileSize = sz.uint64Value
            }
        }

        let prefs = PreferencesManager.shared.prefs
        if let prof = prefs.profile(for: fileURL) {
            self.wrapLines = prof.wrapLines
            self.activeTheme = prof.theme
            self.activeProfileName = prof.profileName
            self.rainbowCSV = prof.rainbowCSV
        } else {
            self.wrapLines = true
            self.activeTheme = prefs.activePreset
            self.activeProfileName = isGrepResult ? "Grep結果" : "標準"
            self.rainbowCSV = false
        }
    }

    /// v3.27.0: 変更の比較元になる「最後に保存した内容」を差し替える
    func setSavedBaseline(_ saved: String) {
        savedText = saved
        savedLinesSnapshot = saved.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }

    func markSaved() {
        setSavedBaseline(text)
        if let u = fileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: u.path) {
            if let mod = attrs[.modificationDate] as? Date {
                lastKnownModDate = mod
            }
            if let sz = attrs[.size] as? NSNumber {
                lastTailFileSize = sz.uint64Value
            }
        }
    }
}

enum EastAsianWidth {
    static func columnWidth(of scalar: UnicodeScalar) -> Int {
        let v = scalar.value
        if v == 0x09 { return 4 }
        if v < 0x7F { return 1 }
        if v >= 0xFF61 && v <= 0xFF9F { return 1 }
        if (v >= 0x1100 && v <= 0x11FF) ||
           (v >= 0x2E80 && v <= 0x9FFF) ||
           (v >= 0xAC00 && v <= 0xD7AF) ||
           (v >= 0xF900 && v <= 0xFAFF) ||
           (v >= 0xFE10 && v <= 0xFE6F) ||
           (v >= 0xFF01 && v <= 0xFF60) ||
           (v >= 0xFFE0 && v <= 0xFFE6) ||
           (v >= 0x20000 && v <= 0x3FFFF) ||
           v == 0x3000 {
            return 2
        }
        return 1
    }

    static func visualColumn(in line: String, upToCharOffset charOffset: Int) -> Int {
        var col = 0
        var idx = 0
        for ch in line {
            if idx >= charOffset { break }
            col += ch.unicodeScalars.first.map { columnWidth(of: $0) } ?? 1
            idx += 1
        }
        return col
    }

    static func sliceByVisualColumns(line: String, startCol: Int, endCol: Int) -> (prefix: String, middle: String, suffix: String, actualStartCol: Int) {
        var currentCol = 0
        var prefix = ""
        var middle = ""
        var suffix = ""
        var actualStart = startCol
        var started = false

        for ch in line {
            if ch == "\r" || ch == "\n" || ch == "\r\n" {
                suffix.append(ch)
                continue
            }
            let w = ch.unicodeScalars.first.map { columnWidth(of: $0) } ?? 1
            if currentCol + w <= startCol {
                prefix.append(ch)
            } else if currentCol < endCol {
                if !started {
                    actualStart = currentCol
                    started = true
                }
                middle.append(ch)
            } else {
                suffix.append(ch)
            }
            currentCol += w
        }
        if !started { actualStart = currentCol }
        return (prefix, middle, suffix, actualStart)
    }
}

