import Cocoa

// 印刷と PDF 書き出しの共通処理。
// 画面の配色 (ダークテーマなど) は使わず、白い紙に黒い文字で出力する。
// エディタ本体には依存しない (Tests/PrintTests から単体でビルドするため)。

/// 本文を紙の幅で折り返してページに割り付け、1 ページずつ描く
final class TextPrintLayout {
    struct Settings: Equatable {
        var fontName: String
        var fontSize: CGFloat = 10
        var tabWidth: Int
        var showLineNumbers: Bool
        /// 余白を除いた、1 ページに描ける大きさ
        var pageSize: NSSize
    }

    /// 紙の上の 1 行。長い行は折り返して複数の Row になり、行番号は先頭の Row だけに付く
    struct Row {
        let range: NSRange
        let lineNumber: Int?
    }

    let settings: Settings
    private(set) var rows: [Row] = []
    private let source: NSString
    private let title: String
    private let textAttributes: [NSAttributedString.Key: Any]
    private let labelAttributes: [NSAttributedString.Key: Any]
    private let ascent: CGFloat
    private let rowHeight: CGFloat
    private let gutterWidth: CGFloat
    private let lineNumberRightX: CGFloat
    private let rowsPerPage: Int
    private static let headerHeight: CGFloat = 22

    var pageCount: Int { max(1, (rows.count + rowsPerPage - 1) / rowsPerPage) }

    init(text: String, title: String, settings: Settings) {
        self.settings = settings
        self.title = title
        source = text as NSString

        let baseFont = NSFont(name: settings.fontName, size: settings.fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: settings.fontSize, weight: .regular)
        // 等幅フォントにない漢字を、OS の言語設定にかかわらず日本語の字形で出す。
        // 言語属性 (kCTLanguageAttributeName) でも指定できるが、大きなファイルで数倍遅くなる
        let japanese = NSFontDescriptor(name: "HiraginoSans-W3", size: settings.fontSize)
        let font = NSFont(descriptor: baseFont.fontDescriptor.addingAttributes([.cascadeList: [japanese]]),
                          size: settings.fontSize) ?? baseFont
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        textAttributes = [
            .font: font,
            Self.colorKey: NSColor.black.cgColor,
            Self.paragraphKey: Self.paragraphStyle(tabInterval: CGFloat(max(1, settings.tabWidth)) * digitWidth)
        ]
        labelAttributes = [.font: font, Self.colorKey: CGColor(gray: 0.45, alpha: 1)]
        ascent = font.ascender
        rowHeight = ceil((font.ascender - font.descender) * 1.15)
        rowsPerPage = max(1, Int((settings.pageSize.height - Self.headerHeight) / rowHeight))

        let lines = Self.lineRanges(in: text)
        lineNumberRightX = CGFloat(String(lines.count).count) * digitWidth
        gutterWidth = settings.showLineNumbers ? lineNumberRightX + digitWidth * 2 : 0
        let width = max(digitWidth * 2, settings.pageSize.width - gutterWidth)
        rows.reserveCapacity(lines.count)
        for (index, line) in lines.enumerated() {
            autoreleasepool { appendRows(of: line, lineNumber: index + 1, width: width) }
        }
    }

    /// 改行コード (CRLF / CR / LF) を除いた各行の範囲。行の数え方は画面の行番号と同じ
    private static func lineRanges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        var ranges: [NSRange] = []
        var start = 0
        var index = 0
        while index < units.count {
            let unit = units[index]
            guard unit == 0x0D || unit == 0x0A else { index += 1; continue }
            ranges.append(NSRange(location: start, length: index - start))
            index += (unit == 0x0D && index + 1 < units.count && units[index + 1] == 0x0A) ? 2 : 1
            start = index
        }
        // 改行で終わるファイルの最後の空行は、空白のページを増やすだけなので出力しない
        if start < units.count || ranges.isEmpty {
            ranges.append(NSRange(location: start, length: units.count - start))
        }
        return ranges
    }

    private func appendRows(of line: NSRange, lineNumber: Int, width: CGFloat) {
        guard line.length > 0 else {
            rows.append(Row(range: line, lineNumber: lineNumber))
            return
        }
        // 1 行が数 MB あるファイル (圧縮した JSON など) でも遅くならないよう、区切りながら折り返す
        let chunkLength = 4096
        let end = NSMaxRange(line)
        var position = line.location
        while position < end {
            let chunk = NSRange(location: position, length: min(chunkLength, end - position))
            let reachesEnd = NSMaxRange(chunk) == end
            let typesetter = CTTypesetterCreateWithAttributedString(
                NSAttributedString(string: source.substring(with: chunk), attributes: textAttributes))
            var offset = 0
            while offset < chunk.length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(width)))
                let next = min(chunk.length, offset + count)
                // 区切りの末尾に届いた行は続きがあるかもしれないので、次の区切りでやり直す
                if next == chunk.length && !reachesEnd && offset > 0 { break }
                rows.append(Row(range: NSRange(location: chunk.location + offset, length: next - offset),
                                lineNumber: chunk.location + offset == line.location ? lineNumber : nil))
                offset = next
            }
            position += offset
        }
    }

    /// 左下を原点として 1 ページ分を描く (page は 0 から)
    func draw(page: Int, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity

        drawHeader(page: page, in: context)
        let first = page * rowsPerPage
        let top = settings.pageSize.height - Self.headerHeight
        for index in first..<max(first, min(rows.count, first + rowsPerPage)) {
            let row = rows[index]
            let baseline = top - CGFloat(index - first) * rowHeight - ascent
            if settings.showLineNumbers, let number = row.lineNumber {
                let label = CTLineCreateWithAttributedString(NSAttributedString(string: String(number), attributes: labelAttributes))
                let labelWidth = CTLineGetTypographicBounds(label, nil, nil, nil)
                context.textPosition = CGPoint(x: lineNumberRightX - CGFloat(labelWidth), y: baseline)
                CTLineDraw(label, context)
            }
            guard row.range.length > 0 else { continue }
            let text = NSAttributedString(string: source.substring(with: row.range), attributes: textAttributes)
            context.textPosition = CGPoint(x: gutterWidth, y: baseline)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
    }

    /// 左にファイル名、右に「ページ / 総ページ数」
    private func drawHeader(page: Int, in context: CGContext) {
        let width = settings.pageSize.width
        let baseline = settings.pageSize.height - ascent
        let number = CTLineCreateWithAttributedString(
            NSAttributedString(string: "\(page + 1) / \(pageCount)", attributes: labelAttributes))
        let numberWidth = CGFloat(CTLineGetTypographicBounds(number, nil, nil, nil))
        context.textPosition = CGPoint(x: width - numberWidth, y: baseline)
        CTLineDraw(number, context)

        let name = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: labelAttributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: labelAttributes))
        if let fitted = CTLineCreateTruncatedLine(name, Double(width - numberWidth - 16), .middle, ellipsis) {
            context.textPosition = CGPoint(x: 0, y: baseline)
            CTLineDraw(fitted, context)
        }

        let ruleY = settings.pageSize.height - Self.headerHeight + 6
        context.setStrokeColor(gray: 0.75, alpha: 1)
        context.setLineWidth(0.5)
        context.strokeLineSegments(between: [CGPoint(x: 0, y: ruleY), CGPoint(x: width, y: ruleY)])
    }

    private static let colorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    private static let paragraphKey = NSAttributedString.Key(kCTParagraphStyleAttributeName as String)

    private static func paragraphStyle(tabInterval: CGFloat) -> CTParagraphStyle {
        var interval = tabInterval
        var stops = [] as CFArray
        return withUnsafePointer(to: &interval) { intervalPointer in
            withUnsafePointer(to: &stops) { stopsPointer in
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(spec: .defaultTabInterval, valueSize: MemoryLayout<CGFloat>.size, value: intervalPointer),
                    CTParagraphStyleSetting(spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: stopsPointer)
                ], 2)
            }
        }
    }
}

/// 印刷・書き出しの対象。用紙と行番号の設定からページ割り付けを作る
final class PrintDocument {
    let title: String
    private let text: String
    private let fontName: String
    private let tabWidth: Int
    private var cached: TextPrintLayout?

    init(text: String, title: String, fontName: String, tabWidth: Int) {
        self.text = text
        self.title = title
        self.fontName = fontName
        self.tabWidth = tabWidth
    }

    /// 印刷パネルのプレビューで設定を変えるたびに呼ばれるので、同じ設定なら作り直さない
    func layout(for info: NSPrintInfo, showLineNumbers: Bool) -> TextPrintLayout {
        let scale = max(0.1, info.scalingFactor)
        let settings = TextPrintLayout.Settings(
            fontName: fontName,
            tabWidth: tabWidth,
            showLineNumbers: showLineNumbers,
            pageSize: NSSize(width: (info.paperSize.width - info.leftMargin - info.rightMargin) / scale,
                             height: (info.paperSize.height - info.topMargin - info.bottomMargin) / scale))
        if let cached = cached, cached.settings == settings { return cached }
        let layout = TextPrintLayout(text: text, title: title, settings: settings)
        cached = layout
        return layout
    }

    /// 「ページ設定」の用紙・向き・拡大率を引き継ぎ、余白だけを決める
    static func makePrintInfo() -> NSPrintInfo {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.leftMargin = 36
        info.rightMargin = 36
        info.topMargin = 36
        info.bottomMargin = 36
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    func pdfData(info: NSPrintInfo, showLineNumbers: Bool) -> Data? {
        let layout = self.layout(for: info, showLineNumbers: showLineNumbers)
        let data = NSMutableData()
        var paper = CGRect(origin: .zero, size: info.paperSize)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &paper,
                                      [kCGPDFContextTitle: title] as CFDictionary) else { return nil }
        for page in 0..<layout.pageCount {
            autoreleasepool {
                context.beginPDFPage(nil)
                context.translateBy(x: info.leftMargin, y: info.bottomMargin)
                context.scaleBy(x: info.scalingFactor, y: info.scalingFactor)
                layout.draw(page: page, in: context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    func makePrintOperation(info: NSPrintInfo) -> NSPrintOperation {
        let options = PrintOptionsController()
        let operation = NSPrintOperation(view: TextPrintView(document: self, options: options), printInfo: info)
        operation.jobTitle = title
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling])
        operation.printPanel.addAccessoryController(options)
        return operation
    }
}

/// 全ページを縦に並べた、印刷専用のビュー
private final class TextPrintView: NSView {
    private let document: PrintDocument
    private let options: PrintOptionsController
    private var layout: TextPrintLayout?

    init(document: PrintDocument, options: PrintOptionsController) {
        self.document = document
        self.options = options
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let info = NSPrintOperation.current?.printInfo ?? NSPrintInfo.shared
        let layout = document.layout(for: info, showLineNumbers: options.showLineNumbers)
        self.layout = layout
        setFrameSize(NSSize(width: layout.settings.pageSize.width,
                            height: layout.settings.pageSize.height * CGFloat(layout.pageCount)))
        range.pointee = NSRange(location: 1, length: layout.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        guard let layout = layout else { return .zero }
        let size = layout.settings.pageSize
        return NSRect(x: 0, y: size.height * CGFloat(layout.pageCount - page), width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout = layout, let context = NSGraphicsContext.current?.cgContext else { return }
        for page in 0..<layout.pageCount {
            let rect = rectForPage(page + 1)
            // 隣のページと辺が接しているだけのときは描かない
            guard rect.insetBy(dx: 0, dy: 1).intersects(dirtyRect) else { continue }
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            layout.draw(page: page, in: context)
            context.restoreGState()
        }
    }
}

/// 印刷パネルと PDF の保存パネルに出す「行番号を付ける」のチェックボックス。選択は次回も引き継ぐ
final class PrintOptionsController: NSViewController, NSPrintPanelAccessorizing {
    private static let lineNumbersKey = "AnzuPrintLineNumbers"

    @objc dynamic var showLineNumbers: Bool = UserDefaults.standard.object(forKey: lineNumbersKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showLineNumbers, forKey: Self.lineNumbersKey) }
    }

    override func loadView() {
        title = "Anzu Editor"
        let checkbox = NSButton(checkboxWithTitle: "行番号を付ける", target: self, action: #selector(toggled(_:)))
        checkbox.state = showLineNumbers ? .on : .off
        checkbox.sizeToFit()
        checkbox.setFrameOrigin(NSPoint(x: 20, y: 12))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: checkbox.frame.width + 40, height: checkbox.frame.height + 24))
        container.addSubview(checkbox)
        view = container
    }

    @objc private func toggled(_ sender: NSButton) { showLineNumbers = sender.state == .on }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        [[.itemName: "行番号", .itemDescription: showLineNumbers ? "付ける" : "付けない"]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> { ["showLineNumbers"] }
}
