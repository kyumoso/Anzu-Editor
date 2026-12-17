import Cocoa

// MARK: - High-Speed RFC 4180 CSV / TSV Parser & Serializer
enum CSVDelimiterOption: String, CaseIterable {
    case auto = "自動判別"
    case comma = "カンマ (,)"
    case tab = "タブ (TSV)"
    case semicolon = "セミコロン (;)"
    case pipe = "パイプ (|)"

    var explicitScalar: UInt16? {
        switch self {
        case .auto: return nil
        case .comma: return 0x002C     // ,
        case .tab: return 0x0009       // \t
        case .semicolon: return 0x003B // ;
        case .pipe: return 0x007C      // |
        }
    }

    static func shortLabel(for scalar: UInt16) -> String {
        switch scalar {
        case 0x0009: return "TSV"
        case 0x003B: return "セミコロン"
        case 0x007C: return "パイプ"
        default: return "CSV"
        }
    }
}

struct CSVParsedDocument {
    var rows: [[String]]
    var sourceLines: [Int] // 1-based line number in raw text for each parsed record
    var maxColumns: Int
    var delimiter: UInt16
}

enum CSVEngine {
    static func detectDelimiter(in text: String, fileExtension: String?) -> UInt16 {
        let ext = (fileExtension ?? "").lowercased()
        if ext == "tsv" { return 0x0009 }

        let candidates: [UInt16] = [0x002C, 0x0009, 0x003B, 0x007C]
        let ns = text as NSString
        let len = min(ns.length, 16_384)
        guard len > 0 else { return 0x002C }

        var sampleLines: [[UInt16]] = []
        var current: [UInt16] = []
        var inQuotes = false
        var idx = 0
        while idx < len && sampleLines.count < 25 {
            let u = ns.character(at: idx)
            if u == 0x0022 {
                if inQuotes && idx + 1 < len && ns.character(at: idx + 1) == 0x0022 {
                    idx += 2
                    continue
                }
                inQuotes.toggle()
                idx += 1
                continue
            }
            if !inQuotes && (u == 0x000A || u == 0x000D) {
                if !current.isEmpty {
                    sampleLines.append(current)
                    current.removeAll(keepingCapacity: true)
                }
                if u == 0x000D && idx + 1 < len && ns.character(at: idx + 1) == 0x000A {
                    idx += 2
                } else {
                    idx += 1
                }
                continue
            }
            current.append(u)
            idx += 1
        }
        if !current.isEmpty && sampleLines.count < 25 {
            sampleLines.append(current)
        }
        guard !sampleLines.isEmpty else { return ext == "tsv" ? 0x0009 : 0x002C }

        var bestScalar: UInt16 = (ext == "csv") ? 0x002C : 0x002C
        var bestScore: Double = -1.0

        for cand in candidates {
            var counts: [Int] = []
            counts.reserveCapacity(sampleLines.count)
            for line in sampleLines {
                var c = 0
                var q = false
                for ch in line {
                    if ch == 0x0022 { q.toggle() }
                    else if !q && ch == cand { c += 1 }
                }
                counts.append(c)
            }
            let totalHits = counts.reduce(0, +)
            guard totalHits > 0 else { continue }
            let nonZeroLines = counts.filter { $0 > 0 }.count
            guard nonZeroLines > 0 else { continue }

            let firstCount = counts[0]
            let consistentLines = counts.filter { $0 == firstCount && $0 > 0 }.count
            let consistencyRatio = Double(consistentLines) / Double(sampleLines.count)
            let avgCols = Double(totalHits) / Double(sampleLines.count)
            let extBonus: Double = (ext == "csv" && cand == 0x002C) ? 1.35 : 1.0
            let score = (consistencyRatio * 10.0 + min(avgCols, 20.0) * 0.6) * Double(nonZeroLines) * extBonus
            if score > bestScore {
                bestScore = score
                bestScalar = cand
            }
        }
        return bestScalar
    }

    static func parse(text: String, forcedDelimiter: UInt16?, fileExtension: String?) -> CSVParsedDocument {
        let delim = forcedDelimiter ?? detectDelimiter(in: text, fileExtension: fileExtension)
        let ns = text as NSString
        let len = ns.length
        if len == 0 {
            return CSVParsedDocument(rows: [[""]], sourceLines: [1], maxColumns: 1, delimiter: delim)
        }

        var rows: [[String]] = []
        var sourceLines: [Int] = []
        var currentRow: [String] = []
        var fieldUnits: [UInt16] = []
        fieldUnits.reserveCapacity(64)

        var inQuotes = false
        var currentLineNo = 1
        var rowStartLineNo = 1
        var maxCols = 1
        var idx = 0

        func flushField() {
            if fieldUnits.isEmpty {
                currentRow.append("")
            } else {
                currentRow.append(String(utf16CodeUnits: fieldUnits, count: fieldUnits.count))
                fieldUnits.removeAll(keepingCapacity: true)
            }
        }

        func flushRow() {
            flushField()
            if currentRow.count > maxCols { maxCols = currentRow.count }
            rows.append(currentRow)
            sourceLines.append(rowStartLineNo)
            currentRow.removeAll(keepingCapacity: true)
        }

        while idx < len {
            let u = ns.character(at: idx)
            if inQuotes {
                if u == 0x0022 {
                    if idx + 1 < len && ns.character(at: idx + 1) == 0x0022 {
                        fieldUnits.append(0x0022)
                        idx += 2
                        continue
                    } else {
                        inQuotes = false
                        idx += 1
                        continue
                    }
                } else if u == 0x000D {
                    // v3.25.3: クオート内の改行は CR / CRLF も元のまま保持する (以前は LF に変換していた)
                    if idx + 1 < len && ns.character(at: idx + 1) == 0x000A {
                        fieldUnits.append(0x000D)
                        fieldUnits.append(0x000A)
                        currentLineNo += 1
                        idx += 2
                        continue
                    } else {
                        fieldUnits.append(0x000D)
                        currentLineNo += 1
                        idx += 1
                        continue
                    }
                } else if u == 0x000A {
                    fieldUnits.append(0x000A)
                    currentLineNo += 1
                    idx += 1
                    continue
                } else {
                    fieldUnits.append(u)
                    idx += 1
                    continue
                }
            } else {
                if u == 0x0022 && fieldUnits.isEmpty {
                    inQuotes = true
                    idx += 1
                    continue
                } else if u == delim {
                    flushField()
                    idx += 1
                    continue
                } else if u == 0x000D {
                    flushRow()
                    if idx + 1 < len && ns.character(at: idx + 1) == 0x000A {
                        idx += 2
                    } else {
                        idx += 1
                    }
                    currentLineNo += 1
                    rowStartLineNo = currentLineNo
                    continue
                } else if u == 0x000A {
                    flushRow()
                    idx += 1
                    currentLineNo += 1
                    rowStartLineNo = currentLineNo
                    continue
                } else {
                    fieldUnits.append(u)
                    idx += 1
                    continue
                }
            }
        }

        // Flush final record only if non-empty or no trailing newline
        let endedWithNewline: Bool = {
            let last = ns.character(at: len - 1)
            return last == 0x000A || last == 0x000D
        }()
        if !endedWithNewline || !currentRow.isEmpty || !fieldUnits.isEmpty {
            flushRow()
        }

        if rows.isEmpty {
            rows = [[""]]
            sourceLines = [1]
            maxCols = 1
        }
        return CSVParsedDocument(rows: rows, sourceLines: sourceLines, maxColumns: max(1, maxCols), delimiter: delim)
    }

    static func serialize(rows: [[String]], delimiter: UInt16, lineEnding: String, preserveTrailingNewline: Bool) -> String {
        let delimStr = String(utf16CodeUnits: [delimiter], count: 1)
        let delimChar = delimStr.first ?? ","
        var serializedLines: [String] = []
        serializedLines.reserveCapacity(rows.count)

        for row in rows {
            var encodedFields: [String] = []
            encodedFields.reserveCapacity(row.count)
            for cell in row {
                let needsQuote = cell.contains(delimChar) || cell.contains("\"") || cell.contains("\n") || cell.contains("\r")
                if needsQuote {
                    let escaped = cell.replacingOccurrences(of: "\"", with: "\"\"")
                    encodedFields.append("\"\(escaped)\"")
                } else {
                    encodedFields.append(cell)
                }
            }
            serializedLines.append(encodedFields.joined(separator: delimStr))
        }

        let joined = serializedLines.joined(separator: lineEnding)
        if preserveTrailingNewline && !joined.isEmpty {
            return joined + lineEnding
        }
        return joined
    }

    static func parseNumericValue(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var cleaned = ""
        cleaned.reserveCapacity(trimmed.count)
        for ch in trimmed {
            if ch == "," || ch == "¥" || ch == "$" || ch == "€" || ch == "%" || ch == "円" {
                continue
            }
            cleaned.append(ch)
        }
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }
}

// MARK: - Custom TableView Supporting Instant Cell Editing, Copy & Zoom
private final class CSVGridTableView: NSTableView {
    var onCopyShortcut: (() -> Void)?
    var onDeleteRowShortcut: (() -> Void)?
    var onZoomStep: ((CGFloat) -> Void)?
    var onZoomReset: (() -> Void)?
    var onCommandClickCell: ((Int, Int) -> Bool)?
    var onContextMenuRequest: ((Int, Int) -> NSMenu?)?
    private var pinchAccum: CGFloat = 0.0

    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.clickCount == 1 && flags.contains(.command) && !flags.contains(.option) {
            let pt = convert(event.locationInWindow, from: nil)
            let r = row(at: pt)
            let c = column(at: pt)
            if r >= 0 && c >= 1 && onCommandClickCell?(r, c) == true {
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func magnify(with event: NSEvent) {
        pinchAccum += event.magnification
        if abs(pinchAccum) >= 0.06 {
            let step: CGFloat = pinchAccum > 0 ? 0.1 : -0.1
            pinchAccum = 0
            onZoomStep?(step)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) {
            let dy = event.scrollingDeltaY
            if abs(dy) > 0.5 {
                onZoomStep?(dy > 0 ? 0.1 : -0.1)
            }
            return
        }
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            if let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "c" {
                    onCopyShortcut?()
                    return
                } else if ch == "+" || ch == "=" || ch == ";" {
                    onZoomStep?(0.1)
                    return
                } else if ch == "-" {
                    onZoomStep?(-0.1)
                    return
                } else if ch == "0" {
                    onZoomReset?()
                    return
                }
            }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        let r = row(at: pt)
        let c = column(at: pt)
        if r >= 0 && !selectedRowIndexes.contains(r) {
            selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        }
        return onContextMenuRequest?(r, c)
    }
}

// MARK: - CSV / TSV Table Viewer & Editor Workspace
final class CSVTableWorkspaceView: FlippedView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextFieldDelegate {
    var onCommitSerializedText: ((String) -> Void)?
    var onRequestRawDocumentReparse: (() -> Void)?
    var onJumpToRawLineAndSwitch: ((Int) -> Void)?
    var onSwitchToTextMode: (() -> Void)?
    var onToggleRainbowColumns: ((Bool) -> Void)?
    var onSelectionStatusChanged: ((Int, Int, Int, String) -> Void)?
    var onZoomStep: ((CGFloat) -> Void)?
    var onZoomReset: (() -> Void)?

    // Controls in Top Bar
    private let headerBar = FlippedView()
    private let titleBadge = NSTextField(labelWithString: "CSV ビューアー")
    private let delimiterPopup = NSPopUpButton()
    private let freezeHeaderCheck = NSButton(checkboxWithTitle: "1行目を見出し固定", target: nil, action: nil)
    private let rainbowColCheck = NSButton(checkboxWithTitle: "列色分け", target: nil, action: nil)
    private let autoOpenCheck = NSButton(checkboxWithTitle: "CSV自動表示", target: nil, action: nil)
    private let filterField = NSSearchField()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let addRowBtn = NSButton(title: "+ 行", target: nil, action: nil)
    private let delRowBtn = NSButton(title: "− 行", target: nil, action: nil)
    private let addColBtn = NSButton(title: "+ 列", target: nil, action: nil)
    private let fitColBtn = NSButton(title: "列幅自動", target: nil, action: nil)
    private let textModeBtn = NSButton(title: "テキスト表示", target: nil, action: nil)

    // Grid Scroll & Table
    private let tableScroll = NSScrollView()
    private let tableView = CSVGridTableView()

    // Parsed Data Model
    private var allRows: [[String]] = [[""]]
    private var sourceLines: [Int] = [1]
    /// v3.25.3: 各行の元の列数。表示用に列数をそろえても、保存時は元の列数に戻すために使う
    private var originalRowWidths: [Int] = [1]
    private var maxColumnCount: Int = 1
    private var activeDelimiter: UInt16 = 0x002C
    private var delimiterChoice: CSVDelimiterOption = .auto
    private var currentFileExtension: String?
    private var currentLineEnding: String = "\r\n"
    private var hadTrailingNewline: Bool = false
    private var useFirstRowAsHeader: Bool = true
    private var rainbowColumnsEnabled: Bool = true
    private var fontSize: CGFloat = 13.0

    // Filter & Sort State
    private var filterQuery: String = ""
    private var sortColumnIndex: Int? = nil // 0-based data column index
    private var sortAscending: Bool = true
    private var visibleDataRowIndices: [Int] = [] // indices into `allRows`
    private var lastLoadedTextHash: Int = 0
    private var lastLoadedLength: Int = -1
    private var isInternalCommit: Bool = false
    private var contextClickedRow: Int = -1
    private var contextClickedCol: Int = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        headerBar.wantsLayer = true
        headerBar.layer?.masksToBounds = true
        addSubview(headerBar)

        titleBadge.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        headerBar.addSubview(titleBadge)

        CSVDelimiterOption.allCases.forEach { delimiterPopup.addItem(withTitle: $0.rawValue) }
        delimiterPopup.controlSize = .small
        delimiterPopup.font = NSFont.systemFont(ofSize: 11)
        delimiterPopup.target = self
        delimiterPopup.action = #selector(delimiterPopupChanged)
        headerBar.addSubview(delimiterPopup)

        freezeHeaderCheck.controlSize = .small
        freezeHeaderCheck.font = NSFont.systemFont(ofSize: 11)
        freezeHeaderCheck.state = .on
        freezeHeaderCheck.target = self
        freezeHeaderCheck.action = #selector(freezeHeaderToggled)
        headerBar.addSubview(freezeHeaderCheck)

        rainbowColCheck.controlSize = .small
        rainbowColCheck.font = NSFont.systemFont(ofSize: 11)
        rainbowColCheck.state = .on
        rainbowColCheck.target = self
        rainbowColCheck.action = #selector(rainbowColToggled)
        headerBar.addSubview(rainbowColCheck)

        autoOpenCheck.controlSize = .small
        autoOpenCheck.font = NSFont.systemFont(ofSize: 11)
        autoOpenCheck.state = PreferencesManager.shared.autoOpenCSVViewer ? .on : .off
        autoOpenCheck.toolTip = ".csv / .tsv ファイルを開いた時に自動でテーブルビューを表示します"
        autoOpenCheck.target = self
        autoOpenCheck.action = #selector(autoOpenToggled)
        headerBar.addSubview(autoOpenCheck)

        filterField.controlSize = .small
        filterField.font = NSFont.systemFont(ofSize: 11)
        filterField.placeholderString = "行を絞り込み (例: 東京 / 列名:値)"
        filterField.sendsSearchStringImmediately = true
        filterField.delegate = self
        filterField.target = self
        filterField.action = #selector(filterFieldChanged)
        headerBar.addSubview(filterField)

        summaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        summaryLabel.alignment = .right
        summaryLabel.lineBreakMode = .byTruncatingHead
        headerBar.addSubview(summaryLabel)

        let actionButtons: [(NSButton, Selector, String)] = [
            (addRowBtn, #selector(addRowAction), "選択行の下に新しい行を追加"),
            (delRowBtn, #selector(deleteSelectedRowsAction), "選択中の行を削除"),
            (addColBtn, #selector(addColumnAction), "末尾に新しい列を追加"),
            (fitColBtn, #selector(autoFitColumnsAction), "全カラム幅を内容に合わせて自動調整"),
            (textModeBtn, #selector(switchToTextModeClicked), "通常のテキストエディタ表示へ切替 (⌃⌘G)")
        ]
        for (btn, sel, tip) in actionButtons {
            btn.bezelStyle = .recessed
            btn.controlSize = .small
            btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            btn.toolTip = tip
            btn.target = self
            btn.action = sel
            headerBar.addSubview(btn)
        }

        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnSelection = false
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.rowHeight = 23
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleTableDoubleClick)

        tableView.onCopyShortcut = { [weak self] in self?.copySelectedRowsAsTSV() }
        tableView.onZoomStep = { [weak self] step in self?.onZoomStep?(step) }
        tableView.onZoomReset = { [weak self] in self?.onZoomReset?() }
        tableView.onCommandClickCell = { [weak self] row, col in self?.openCellURLIfPresent(visibleRow: row, tableCol: col) ?? false }
        tableView.onContextMenuRequest = { [weak self] row, col in self?.buildContextMenu(row: row, col: col) }

        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.borderType = .noBorder
        tableScroll.drawsBackground = true
        addSubview(tableScroll)
    }

    override func layout() {
        super.layout()
        let W = bounds.width
        let H = bounds.height
        guard W > 40 && H > 40 else { return }

        let barH: CGFloat = 32
        headerBar.frame = NSRect(x: 0, y: 0, width: W, height: barH)
        tableScroll.frame = NSRect(x: 0, y: barH, width: W, height: max(20, H - barH))

        let btnY: CGFloat = 6
        let btnH: CGFloat = 20
        var rightX = W - 8

        let textBtnW: CGFloat = 86
        textModeBtn.frame = NSRect(x: max(8, rightX - textBtnW), y: btnY, width: textBtnW, height: btnH)
        rightX -= (textBtnW + 4)

        let fitBtnW: CGFloat = 66
        fitColBtn.frame = NSRect(x: max(8, rightX - fitBtnW), y: btnY, width: fitBtnW, height: btnH)
        rightX -= (fitBtnW + 4)

        let colBtnW: CGFloat = 42
        addColBtn.frame = NSRect(x: max(8, rightX - colBtnW), y: btnY, width: colBtnW, height: btnH)
        rightX -= (colBtnW + 3)

        let delBtnW: CGFloat = 42
        delRowBtn.frame = NSRect(x: max(8, rightX - delBtnW), y: btnY, width: delBtnW, height: btnH)
        rightX -= (delBtnW + 3)

        let addBtnW: CGFloat = 42
        addRowBtn.frame = NSRect(x: max(8, rightX - addBtnW), y: btnY, width: addBtnW, height: btnH)
        rightX -= (addBtnW + 8)

        let summaryW: CGFloat = min(168, max(90, floor(W * 0.14)))
        if rightX - summaryW > 360 {
            summaryLabel.isHidden = false
            summaryLabel.frame = NSRect(x: rightX - summaryW, y: 8, width: summaryW, height: 16)
            rightX -= (summaryW + 8)
        } else {
            summaryLabel.isHidden = true
        }

        var leftX: CGFloat = 10
        titleBadge.sizeToFit()
        let badgeW = ceil(titleBadge.frame.width) + 2
        titleBadge.frame = NSRect(x: leftX, y: 8, width: badgeW, height: 16)
        leftX += badgeW + 8

        let delimW: CGFloat = 108
        delimiterPopup.frame = NSRect(x: leftX, y: 5, width: delimW, height: 22)
        leftX += delimW + 8

        freezeHeaderCheck.sizeToFit()
        let fhW = ceil(freezeHeaderCheck.frame.width) + 4
        if leftX + fhW < rightX - 110 {
            freezeHeaderCheck.isHidden = false
            freezeHeaderCheck.frame = NSRect(x: leftX, y: 7, width: fhW, height: 18)
            leftX += fhW + 8
        } else {
            freezeHeaderCheck.isHidden = true
        }

        rainbowColCheck.sizeToFit()
        let rcW = ceil(rainbowColCheck.frame.width) + 4
        if leftX + rcW < rightX - 120 {
            rainbowColCheck.isHidden = false
            rainbowColCheck.frame = NSRect(x: leftX, y: 7, width: rcW, height: 18)
            leftX += rcW + 8
        } else {
            rainbowColCheck.isHidden = true
        }

        autoOpenCheck.sizeToFit()
        let aoW = ceil(autoOpenCheck.frame.width) + 4
        if leftX + aoW < rightX - 150 {
            autoOpenCheck.isHidden = false
            autoOpenCheck.frame = NSRect(x: leftX, y: 7, width: aoW, height: 18)
            leftX += aoW + 8
        } else {
            autoOpenCheck.isHidden = true
        }

        let filterW = min(260, max(96, rightX - leftX))
        filterField.isHidden = filterW < 80
        filterField.frame = NSRect(x: leftX, y: 5, width: max(80, filterW), height: 22)
    }

    // MARK: - Public Sync & Theme Methods
    func applyThemeAndFont(fontSize: CGFloat, rainbowCSV: Bool) {
        self.fontSize = fontSize
        self.rainbowColumnsEnabled = rainbowCSV
        rainbowColCheck.state = rainbowCSV ? .on : .off
        autoOpenCheck.state = PreferencesManager.shared.autoOpenCSVViewer ? .on : .off

        let isDark = PreferencesManager.shared.isDarkUI
        let prefs = PreferencesManager.shared.prefs
        let editorBg = prefs.spec(for: .text).bg.nsColor

        headerBar.layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 0.135, green: 0.146, blue: 0.178, alpha: 1.0)
            : NSColor(calibratedWhite: 0.935, alpha: 1.0)).cgColor

        titleBadge.textColor = isDark
            ? NSColor(srgbRed: 0.46, green: 0.86, blue: 0.68, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.46, blue: 0.30, alpha: 1.0)
        summaryLabel.textColor = isDark
            ? NSColor(calibratedWhite: 0.78, alpha: 1.0)
            : NSColor(calibratedWhite: 0.30, alpha: 1.0)

        tableScroll.backgroundColor = editorBg
        tableView.backgroundColor = editorBg
        tableView.gridColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.10)
            : NSColor(calibratedWhite: 0.0, alpha: 0.10)

        let nextRowH = max(21.0, ceil(fontSize * 1.72))
        if abs(tableView.rowHeight - nextRowH) > 0.4 {
            tableView.rowHeight = nextRowH
        }
        tableView.reloadData()
        needsDisplay = true
    }

    func focusFilterBar() {
        window?.makeFirstResponder(filterField)
    }

    func loadDocument(text: String, fileURL: URL?, lineEnding: LineEndingOption, rainbowCSV: Bool, fontSize: CGFloat, forceReload: Bool = false) {
        self.currentFileExtension = fileURL?.pathExtension
        self.currentLineEnding = (lineEnding == .lf) ? "\n" : "\r\n"
        self.hadTrailingNewline = text.hasSuffix("\n") || text.hasSuffix("\r")
        self.rainbowColumnsEnabled = rainbowCSV
        self.fontSize = fontSize

        let h = text.hashValue
        if !forceReload && h == lastLoadedTextHash && text.utf16.count == lastLoadedLength {
            applyThemeAndFont(fontSize: fontSize, rainbowCSV: rainbowCSV)
            return
        }
        lastLoadedTextHash = h
        lastLoadedLength = text.utf16.count

        let parsed = CSVEngine.parse(
            text: text,
            forcedDelimiter: delimiterChoice.explicitScalar,
            fileExtension: currentFileExtension
        )
        allRows = parsed.rows
        originalRowWidths = parsed.rows.map { $0.count }
        sourceLines = parsed.sourceLines
        maxColumnCount = max(1, parsed.maxColumns)
        activeDelimiter = parsed.delimiter
        normalizeRowWidths()

        titleBadge.stringValue = "CSV ビューアー [\(CSVDelimiterOption.shortLabel(for: activeDelimiter))]"
        rebuildColumnsAndReload(autoFitWidths: true)
        applyThemeAndFont(fontSize: fontSize, rainbowCSV: rainbowCSV)
        needsLayout = true
    }

    private func normalizeRowWidths() {
        var widest = max(1, maxColumnCount)
        for r in allRows where r.count > widest { widest = r.count }
        maxColumnCount = widest
        for i in 0..<allRows.count where allRows[i].count < widest {
            allRows[i].append(contentsOf: Array(repeating: "", count: widest - allRows[i].count))
        }
        while sourceLines.count < allRows.count {
            sourceLines.append((sourceLines.last ?? 0) + 1)
        }
        while originalRowWidths.count < allRows.count {
            originalRowWidths.append(widest)
        }
    }

    // MARK: - Column Construction, Filtering & Sorting
    private func headerTitle(forDataColumn col: Int) -> String {
        let baseTitle: String
        if useFirstRowAsHeader, let first = allRows.first, col < first.count {
            let trimmed = first[col].trimmingCharacters(in: .whitespacesAndNewlines)
            baseTitle = trimmed.isEmpty ? "Col \(col + 1)" : trimmed.replacingOccurrences(of: "\n", with: " ")
        } else {
            baseTitle = "Col \(col + 1)"
        }
        if sortColumnIndex == col {
            return baseTitle + (sortAscending ? " ▲" : " ▼")
        }
        return baseTitle
    }

    private func recomputeVisibleRows() {
        let startIdx = (useFirstRowAsHeader && allRows.count > 1) ? 1 : 0
        if startIdx >= allRows.count {
            visibleDataRowIndices = []
            updateSummaryLabel()
            return
        }

        var indices = Array(startIdx..<allRows.count)
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            // Support `列名:キーワード` or `#2:キーワード` as well as global row search
            var targetCol: Int? = nil
            var needle = q
            if let colonRange = q.range(of: ":") {
                let lhs = String(q[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rhs = String(q[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !rhs.isEmpty {
                    if lhs.hasPrefix("#"), let num = Int(lhs.dropFirst()), num >= 1 && num <= maxColumnCount {
                        targetCol = num - 1
                        needle = rhs
                    } else if useFirstRowAsHeader, let first = allRows.first,
                              let matchedCol = first.firstIndex(where: { $0.localizedCaseInsensitiveContains(lhs) }) {
                        targetCol = matchedCol
                        needle = rhs
                    }
                }
            }

            indices = indices.filter { rIdx in
                let row = allRows[rIdx]
                if let c = targetCol, c < row.count {
                    return row[c].localizedCaseInsensitiveContains(needle)
                }
                return row.contains { $0.localizedCaseInsensitiveContains(needle) }
            }
        }

        if let sCol = sortColumnIndex, sCol >= 0 && sCol < maxColumnCount {
            let asc = sortAscending
            indices.sort { a, b in
                let va = sCol < allRows[a].count ? allRows[a][sCol] : ""
                let vb = sCol < allRows[b].count ? allRows[b][sCol] : ""
                let aEmpty = va.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let bEmpty = vb.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if aEmpty && bEmpty { return a < b }
                if aEmpty { return false } // Always keep empty cells at bottom
                if bEmpty { return true }

                if let na = CSVEngine.parseNumericValue(va), let nb = CSVEngine.parseNumericValue(vb) {
                    if na != nb { return asc ? (na < nb) : (na > nb) }
                }
                let cmp = va.localizedStandardCompare(vb)
                if cmp == .orderedSame { return a < b }
                return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            }
        }

        visibleDataRowIndices = indices
        updateSummaryLabel()
    }

    private func updateSummaryLabel() {
        let totalDataRows = (useFirstRowAsHeader && allRows.count > 1) ? (allRows.count - 1) : allRows.count
        if filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            summaryLabel.stringValue = "\(totalDataRows) 行 × \(maxColumnCount) 列"
        } else {
            summaryLabel.stringValue = "絞込 \(visibleDataRowIndices.count)/\(totalDataRows) 行 × \(maxColumnCount) 列"
        }
    }

    private func rebuildColumnsAndReload(autoFitWidths: Bool) {
        var prevWidths: [String: CGFloat] = [:]
        if !autoFitWidths {
            for col in tableView.tableColumns {
                prevWidths[col.identifier.rawValue] = col.width
            }
        }

        while let last = tableView.tableColumns.last {
            tableView.removeTableColumn(last)
        }

        let rowNumCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("__rownum__"))
        rowNumCol.title = "#"
        rowNumCol.minWidth = 44
        rowNumCol.maxWidth = 96
        let digits = max(3, String(allRows.count).count)
        rowNumCol.width = CGFloat(digits) * 9.0 + 20.0
        rowNumCol.isEditable = false
        tableView.addTableColumn(rowNumCol)

        let fontName = PreferencesManager.shared.prefs.fontName
        let measureFont = NSFont(name: fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let headerFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let sampleLimit = min(allRows.count, 200)

        for c in 0..<maxColumnCount {
            let ident = "col_\(c)"
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ident))
            let titleStr = headerTitle(forDataColumn: c)
            col.title = titleStr
            col.minWidth = 54
            col.maxWidth = 1200
            col.isEditable = true

            if let existingW = prevWidths[ident], !autoFitWidths {
                col.width = existingW
            } else {
                var w = ceil((titleStr as NSString).size(withAttributes: [.font: headerFont]).width) + 28.0
                for r in 0..<sampleLimit {
                    if c < allRows[r].count {
                        let cellText = allRows[r][c].replacingOccurrences(of: "\n", with: " ")
                        let snippet = cellText.count > 80 ? String(cellText.prefix(80)) : cellText
                        let cw = ceil((snippet as NSString).size(withAttributes: [.font: measureFont]).width) + 22.0
                        if cw > w { w = cw }
                    }
                }
                col.width = min(380.0, max(72.0, w))
            }
            tableView.addTableColumn(col)
        }

        recomputeVisibleRows()
        tableView.reloadData()
    }

    private func refreshColumnHeadersOnly() {
        for c in 0..<maxColumnCount {
            let ident = NSUserInterfaceItemIdentifier("col_\(c)")
            if let col = tableView.tableColumn(withIdentifier: ident) {
                col.title = headerTitle(forDataColumn: c)
            }
        }
        tableView.headerView?.needsDisplay = true
    }

    // MARK: - NSTableViewDataSource & Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        return visibleDataRowIndices.count
    }

    private func rainbowColor(forColumn col: Int, isDark: Bool) -> NSColor {
        let lightPalette: [NSColor] = [
            NSColor(srgbRed: 0.08, green: 0.34, blue: 0.70, alpha: 1.0),
            NSColor(srgbRed: 0.10, green: 0.48, blue: 0.26, alpha: 1.0),
            NSColor(srgbRed: 0.64, green: 0.28, blue: 0.06, alpha: 1.0),
            NSColor(srgbRed: 0.48, green: 0.16, blue: 0.62, alpha: 1.0),
            NSColor(srgbRed: 0.06, green: 0.46, blue: 0.54, alpha: 1.0),
            NSColor(srgbRed: 0.66, green: 0.14, blue: 0.32, alpha: 1.0),
            NSColor(srgbRed: 0.36, green: 0.42, blue: 0.08, alpha: 1.0)
        ]
        let darkPalette: [NSColor] = [
            NSColor(srgbRed: 0.48, green: 0.78, blue: 1.00, alpha: 1.0),
            NSColor(srgbRed: 0.48, green: 0.90, blue: 0.64, alpha: 1.0),
            NSColor(srgbRed: 1.00, green: 0.74, blue: 0.42, alpha: 1.0),
            NSColor(srgbRed: 0.84, green: 0.62, blue: 1.00, alpha: 1.0),
            NSColor(srgbRed: 0.44, green: 0.90, blue: 0.94, alpha: 1.0),
            NSColor(srgbRed: 1.00, green: 0.58, blue: 0.74, alpha: 1.0),
            NSColor(srgbRed: 0.84, green: 0.90, blue: 0.48, alpha: 1.0)
        ]
        let pal = isDark ? darkPalette : lightPalette
        return pal[col % pal.count]
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("CSVRowView")
        let rv = (tableView.makeView(withIdentifier: id, owner: nil) as? CSVZebraRowView) ?? CSVZebraRowView()
        rv.identifier = id
        rv.isEvenRow = (row % 2 == 1)
        return rv
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn = tableColumn, row >= 0 && row < visibleDataRowIndices.count else { return nil }
        let actualRowIdx = visibleDataRowIndices[row]
        let isDark = PreferencesManager.shared.isDarkUI
        let prefs = PreferencesManager.shared.prefs

        if tableColumn.identifier.rawValue == "__rownum__" {
            let id = NSUserInterfaceItemIdentifier("RowNumCell")
            let cell: CSVPaddedCellView
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? CSVPaddedCellView {
                cell = reused
            } else {
                cell = CSVPaddedCellView()
                cell.identifier = id
                cell.textFieldRef.isEditable = false
                cell.textFieldRef.isSelectable = false
                cell.textFieldRef.alignment = .right
            }
            let displayRecordNo = (useFirstRowAsHeader && allRows.count > 1) ? actualRowIdx : (actualRowIdx + 1)
            let numPt = max(9.5, fontSize * 0.86)
            cell.textFieldRef.font = NSFont.monospacedDigitSystemFont(ofSize: numPt, weight: .regular)
            cell.textFieldRef.textColor = prefs.spec(for: .lineNumber).fg.nsColor
            cell.textFieldRef.stringValue = "\(displayRecordNo)"
            cell.isRowNumberCell = true
            cell.needsLayout = true
            return cell
        }

        guard let colIndex = Int(tableColumn.identifier.rawValue.replacingOccurrences(of: "col_", with: "")) else {
            return nil
        }

        let id = NSUserInterfaceItemIdentifier("DataCell")
        let cell: CSVPaddedCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? CSVPaddedCellView {
            cell = reused
        } else {
            cell = CSVPaddedCellView()
            cell.identifier = id
            cell.textFieldRef.isEditable = true
            cell.textFieldRef.isSelectable = true
            cell.textFieldRef.delegate = self
        }

        let rawVal = (actualRowIdx < allRows.count && colIndex < allRows[actualRowIdx].count) ? allRows[actualRowIdx][colIndex] : ""
        let singleLineDisplay = rawVal.replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\r", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
        let cellFont = NSFont(name: prefs.fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        cell.textFieldRef.font = cellFont
        cell.dataRowIndex = actualRowIdx
        cell.dataColIndex = colIndex
        cell.isRowNumberCell = false

        // Right-align clean numeric values for quick spreadsheet readability
        let isNumeric = (CSVEngine.parseNumericValue(rawVal) != nil && !rawVal.hasPrefix("0")) || rawVal == "0"
        cell.textFieldRef.alignment = isNumeric ? .right : .left

        let baseCol = rainbowColumnsEnabled
            ? rainbowColor(forColumn: colIndex, isDark: isDark)
            : prefs.spec(for: .text).fg.nsColor

        let detectedURL = PreferencesManager.shared.autoLinkURLs ? URLDetector.firstURL(in: rawVal) : nil
        cell.detectedURL = detectedURL

        if let u = detectedURL {
            let linkCol = isDark
                ? NSColor(srgbRed: 0.38, green: 0.75, blue: 1.00, alpha: 1.0)
                : NSColor(srgbRed: 0.03, green: 0.40, blue: 0.85, alpha: 1.0)
            let attr = NSMutableAttributedString(string: singleLineDisplay, attributes: [
                .font: cellFont,
                .foregroundColor: baseCol
            ])
            URLDetector.enumerateURLs(in: singleLineDisplay, range: NSRange(location: 0, length: (singleLineDisplay as NSString).length)) { r, _ in
                attr.addAttributes([
                    .foregroundColor: linkCol,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: linkCol.withAlphaComponent(0.82)
                ], range: r)
            }
            cell.textFieldRef.attributedStringValue = attr
            cell.textFieldRef.toolTip = "\(u.absoluteString) (右端ボタン または ⌘+クリックで開く)"
        } else {
            cell.textFieldRef.textColor = baseCol
            cell.textFieldRef.stringValue = singleLineDisplay
            cell.textFieldRef.toolTip = rawVal.count > 36 || rawVal.contains("\n") ? rawVal : nil
        }
        cell.needsLayout = true
        return cell
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard tableColumn.identifier.rawValue != "__rownum__",
              let colIdx = Int(tableColumn.identifier.rawValue.replacingOccurrences(of: "col_", with: "")) else {
            return
        }
        if sortColumnIndex == colIdx {
            if sortAscending {
                sortAscending = false
            } else {
                sortColumnIndex = nil
                sortAscending = true
            }
        } else {
            sortColumnIndex = colIdx
            sortAscending = true
        }
        refreshColumnHeadersOnly()
        recomputeVisibleRows()
        tableView.reloadData()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let selRow = tableView.selectedRow
        guard selRow >= 0 && selRow < visibleDataRowIndices.count else { return }
        let actualRow = visibleDataRowIndices[selRow]
        let srcLine = actualRow < sourceLines.count ? sourceLines[actualRow] : (actualRow + 1)
        let selCount = tableView.selectedRowIndexes.count
        let info = "CSV行:\(actualRow + 1)/\(allRows.count) (\(maxColumnCount)列)"
        onSelectionStatusChanged?(srcLine, 1, selCount, info)
    }

    // MARK: - In-Place Cell Editing Commit
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField, tf !== filterField,
              let cell = tf.superview as? CSVPaddedCellView,
              !cell.isRowNumberCell else { return }

        let rIdx = cell.dataRowIndex
        let cIdx = cell.dataColIndex
        guard rIdx >= 0 && rIdx < allRows.count && cIdx >= 0 && cIdx < maxColumnCount else { return }

        // セル内改行は、元のセルが CRLF を使っていれば CRLF で戻す
        let original = allRows[rIdx][cIdx]
        let cellNewline = original.contains("\r\n") ? "\r\n" : "\n"
        let originalDisplay = original.replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\r", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
        guard tf.stringValue != originalDisplay else { return }
        let edited = tf.stringValue.replacingOccurrences(of: " ↵ ", with: cellNewline)
        if original != edited {
            allRows[rIdx][cIdx] = edited
            if rIdx < originalRowWidths.count && cIdx >= originalRowWidths[rIdx] {
                originalRowWidths[rIdx] = cIdx + 1
            }
            commitChangesToDocument()
        }
    }

    /// v3.25.3: 表示用にそろえた列を、保存時は元の列数に戻す (元の列数より後ろが空のときだけ削る)
    private func rowsForSerialization() -> [[String]] {
        return allRows.enumerated().map { (i, row) in
            let original = i < originalRowWidths.count ? originalRowWidths[i] : row.count
            var keep = row.count
            while keep > max(1, original) && row[keep - 1].isEmpty { keep -= 1 }
            return Array(row.prefix(keep))
        }
    }

    private func commitChangesToDocument() {
        let serialized = CSVEngine.serialize(
            rows: rowsForSerialization(),
            delimiter: activeDelimiter,
            lineEnding: currentLineEnding,
            preserveTrailingNewline: hadTrailingNewline
        )
        lastLoadedTextHash = serialized.hashValue
        lastLoadedLength = serialized.utf16.count
        onCommitSerializedText?(serialized)
    }

    // MARK: - Actions & Row/Column Operations
    @objc private func delimiterPopupChanged() {
        guard let title = delimiterPopup.selectedItem?.title,
              let opt = CSVDelimiterOption(rawValue: title) else { return }
        delimiterChoice = opt
        lastLoadedLength = -1
        if let req = onRequestRawDocumentReparse {
            req()
        } else {
            let serialized = CSVEngine.serialize(
                rows: rowsForSerialization(),
                delimiter: activeDelimiter,
                lineEnding: currentLineEnding,
                preserveTrailingNewline: hadTrailingNewline
            )
            loadDocument(
                text: serialized,
                fileURL: currentFileExtension.map { URL(fileURLWithPath: "dummy.\($0)") },
                lineEnding: currentLineEnding == "\n" ? .lf : .crlf,
                rainbowCSV: rainbowColumnsEnabled,
                fontSize: fontSize,
                forceReload: true
            )
        }
    }

    func reparseRawTextWithSelectedDelimiter(_ rawText: String, fileURL: URL?, lineEnding: LineEndingOption) {
        lastLoadedLength = -1
        loadDocument(
            text: rawText,
            fileURL: fileURL,
            lineEnding: lineEnding,
            rainbowCSV: rainbowColumnsEnabled,
            fontSize: fontSize,
            forceReload: true
        )
    }

    @objc private func freezeHeaderToggled() {
        useFirstRowAsHeader = (freezeHeaderCheck.state == .on)
        refreshColumnHeadersOnly()
        recomputeVisibleRows()
        tableView.reloadData()
    }

    @objc private func rainbowColToggled() {
        rainbowColumnsEnabled = (rainbowColCheck.state == .on)
        onToggleRainbowColumns?(rainbowColumnsEnabled)
        tableView.reloadData()
    }

    @objc private func autoOpenToggled() {
        PreferencesManager.shared.autoOpenCSVViewer = (autoOpenCheck.state == .on)
    }

    @objc private func filterFieldChanged() {
        filterQuery = filterField.stringValue
        recomputeVisibleRows()
        tableView.reloadData()
    }

    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as? NSSearchField) === filterField {
            filterFieldChanged()
        }
    }

    @objc private func addRowAction() {
        let emptyRow = Array(repeating: "", count: maxColumnCount)
        let sel = tableView.selectedRow
        let insertIdx: Int
        if sel >= 0 && sel < visibleDataRowIndices.count {
            insertIdx = min(allRows.count, visibleDataRowIndices[sel] + 1)
        } else {
            insertIdx = allRows.count
        }
        allRows.insert(emptyRow, at: insertIdx)
        originalRowWidths.insert(maxColumnCount, at: min(insertIdx, originalRowWidths.count))
        sourceLines.insert((insertIdx > 0 && insertIdx - 1 < sourceLines.count) ? sourceLines[insertIdx - 1] + 1 : 1, at: insertIdx)
        recomputeVisibleRows()
        tableView.reloadData()
        if let visIdx = visibleDataRowIndices.firstIndex(of: insertIdx) {
            tableView.selectRowIndexes(IndexSet(integer: visIdx), byExtendingSelection: false)
            tableView.scrollRowToVisible(visIdx)
        }
        commitChangesToDocument()
    }

    @objc private func deleteSelectedRowsAction() {
        let selIndexes = tableView.selectedRowIndexes
        guard !selIndexes.isEmpty else { NSSound.beep(); return }
        let targetActualRows = selIndexes.compactMap { $0 < visibleDataRowIndices.count ? visibleDataRowIndices[$0] : nil }
        guard !targetActualRows.isEmpty else { return }

        for rIdx in targetActualRows.sorted(by: >) {
            if allRows.count > 1 {
                allRows.remove(at: rIdx)
                if rIdx < sourceLines.count { sourceLines.remove(at: rIdx) }
                if rIdx < originalRowWidths.count { originalRowWidths.remove(at: rIdx) }
            } else {
                allRows[0] = Array(repeating: "", count: maxColumnCount)
            }
        }
        recomputeVisibleRows()
        tableView.reloadData()
        commitChangesToDocument()
    }

    @objc private func addColumnAction() {
        maxColumnCount += 1
        // 明示的に列を追加したときは、全行がその列を持つ
        originalRowWidths = Array(repeating: maxColumnCount, count: allRows.count)
        for i in 0..<allRows.count {
            if useFirstRowAsHeader && i == 0 {
                allRows[i].append("Col \(maxColumnCount)")
            } else {
                allRows[i].append("")
            }
        }
        rebuildColumnsAndReload(autoFitWidths: false)
        if let newCol = tableView.tableColumns.last {
            newCol.width = 110
            tableView.scrollColumnToVisible(tableView.tableColumns.count - 1)
        }
        commitChangesToDocument()
    }

    @objc private func autoFitColumnsAction() {
        rebuildColumnsAndReload(autoFitWidths: true)
    }

    @objc private func switchToTextModeClicked() {
        let sel = tableView.selectedRow
        if sel >= 0 && sel < visibleDataRowIndices.count {
            let actualRow = visibleDataRowIndices[sel]
            let line = actualRow < sourceLines.count ? sourceLines[actualRow] : (actualRow + 1)
            onJumpToRawLineAndSwitch?(line)
        } else {
            onSwitchToTextMode?()
        }
    }

    @objc private func handleTableDoubleClick() {
        let r = tableView.clickedRow
        let c = tableView.clickedColumn
        guard r >= 0 && r < visibleDataRowIndices.count else { return }
        if c == 0 {
            // Double-clicked `#` row number column -> Jump straight to that line in Text Mode
            let actualRow = visibleDataRowIndices[r]
            let line = actualRow < sourceLines.count ? sourceLines[actualRow] : (actualRow + 1)
            onJumpToRawLineAndSwitch?(line)
            return
        }
        if c >= 1 && c < tableView.tableColumns.count {
            tableView.editColumn(c, row: r, with: nil, select: true)
        }
    }

    // MARK: - Context Menu & Copy Helpers
    private func buildContextMenu(row: Int, col: Int) -> NSMenu? {
        contextClickedRow = row
        contextClickedCol = col
        let m = NSMenu()
        if row >= 0 && row < visibleDataRowIndices.count {
            if col >= 1 {
                let actualRow = visibleDataRowIndices[row]
                let dCol = col - 1
                if actualRow < allRows.count && dCol < allRows[actualRow].count,
                   let url = URLDetector.firstURL(in: allRows[actualRow][dCol]) {
                    let disp = url.absoluteString
                    let shortURL = disp.count > 38 ? String(disp.prefix(35)) + "..." : disp
                    let openURLItem = NSMenuItem(title: "URLを開く (\(shortURL))", action: #selector(ctxOpenClickedCellURL), keyEquivalent: "")
                    openURLItem.target = self
                    m.addItem(openURLItem)
                    m.addItem(.separator())
                }
                let editItem = NSMenuItem(title: "このセルを編集", action: #selector(ctxEditCell), keyEquivalent: "")
                editItem.target = self
                m.addItem(editItem)

                let copyCell = NSMenuItem(title: "このセルの値をコピー", action: #selector(ctxCopyClickedCell), keyEquivalent: "")
                copyCell.target = self
                m.addItem(copyCell)
                m.addItem(.separator())
            }
            let copyTSV = NSMenuItem(title: "選択行をTSVコピー (Excel / Numbers 貼付用)", action: #selector(copySelectedRowsAsTSV), keyEquivalent: "")
            copyTSV.target = self
            m.addItem(copyTSV)

            let copyCSV = NSMenuItem(title: "選択行をCSVコピー", action: #selector(copySelectedRowsAsCSV), keyEquivalent: "")
            copyCSV.target = self
            m.addItem(copyCSV)

            m.addItem(.separator())
            let insRow = NSMenuItem(title: "下に新しい行を追加", action: #selector(addRowAction), keyEquivalent: "")
            insRow.target = self
            m.addItem(insRow)

            let delRow = NSMenuItem(title: "選択行を削除", action: #selector(deleteSelectedRowsAction), keyEquivalent: "")
            delRow.target = self
            m.addItem(delRow)

            m.addItem(.separator())
            let jumpTxt = NSMenuItem(title: "この行をテキストエディタで表示", action: #selector(ctxJumpRowToText), keyEquivalent: "")
            jumpTxt.target = self
            m.addItem(jumpTxt)
        } else {
            let addR = NSMenuItem(title: "末尾に行を追加", action: #selector(addRowAction), keyEquivalent: "")
            addR.target = self
            m.addItem(addR)

            let addC = NSMenuItem(title: "末尾に列を追加", action: #selector(addColumnAction), keyEquivalent: "")
            addC.target = self
            m.addItem(addC)
        }
        return m
    }

    private func openCellURLIfPresent(visibleRow: Int, tableCol: Int) -> Bool {
        guard visibleRow >= 0 && visibleRow < visibleDataRowIndices.count, tableCol >= 1 else { return false }
        let actualRow = visibleDataRowIndices[visibleRow]
        let dCol = tableCol - 1
        guard actualRow < allRows.count && dCol < allRows[actualRow].count,
              let url = URLDetector.firstURL(in: allRows[actualRow][dCol]) else { return false }
        NSWorkspace.shared.open(url)
        return true
    }

    @objc private func ctxOpenClickedCellURL() {
        _ = openCellURLIfPresent(visibleRow: contextClickedRow, tableCol: contextClickedCol)
    }

    @objc private func ctxEditCell() {
        guard contextClickedRow >= 0, contextClickedCol >= 1 else { return }
        tableView.editColumn(contextClickedCol, row: contextClickedRow, with: nil, select: true)
    }

    @objc private func ctxCopyClickedCell() {
        guard contextClickedRow >= 0 && contextClickedRow < visibleDataRowIndices.count,
              contextClickedCol >= 1 else { return }
        let actualRow = visibleDataRowIndices[contextClickedRow]
        let dCol = contextClickedCol - 1
        guard actualRow < allRows.count && dCol < allRows[actualRow].count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(allRows[actualRow][dCol], forType: .string)
    }

    @objc private func copySelectedRowsAsTSV() {
        let rowsToCopy = selectedActualRows()
        guard !rowsToCopy.isEmpty else { NSSound.beep(); return }
        let out = CSVEngine.serialize(rows: rowsToCopy, delimiter: 0x0009, lineEnding: "\n", preserveTrailingNewline: false)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
    }

    @objc private func copySelectedRowsAsCSV() {
        let rowsToCopy = selectedActualRows()
        guard !rowsToCopy.isEmpty else { NSSound.beep(); return }
        let out = CSVEngine.serialize(rows: rowsToCopy, delimiter: 0x002C, lineEnding: "\n", preserveTrailingNewline: false)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
    }

    @objc private func ctxJumpRowToText() {
        guard contextClickedRow >= 0 && contextClickedRow < visibleDataRowIndices.count else { return }
        let actualRow = visibleDataRowIndices[contextClickedRow]
        let line = actualRow < sourceLines.count ? sourceLines[actualRow] : (actualRow + 1)
        onJumpToRawLineAndSwitch?(line)
    }

    private func selectedActualRows() -> [[String]] {
        var result: [[String]] = []
        for idx in tableView.selectedRowIndexes where idx < visibleDataRowIndices.count {
            let actual = visibleDataRowIndices[idx]
            if actual < allRows.count {
                result.append(allRows[actual])
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let sep = isDark
            ? NSColor(srgbRed: 0.25, green: 0.27, blue: 0.33, alpha: 1.0)
            : NSColor(calibratedWhite: 0.78, alpha: 1.0)
        sep.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 0, y: 31.5))
        line.line(to: NSPoint(x: bounds.width, y: 31.5))
        line.stroke()
    }
}

// MARK: - Zebra Row View & Padded Cell View
private final class CSVZebraRowView: NSTableRowView {
    var isEvenRow: Bool = false

    override func drawBackground(in dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let baseBg = PreferencesManager.shared.prefs.spec(for: .text).bg.nsColor
        if isEvenRow {
            let stripe = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.035)
                : NSColor(calibratedWhite: 0.0, alpha: 0.028)
            baseBg.setFill()
            dirtyRect.fill()
            stripe.setFill()
            dirtyRect.fill(using: .sourceOver)
        } else {
            baseBg.setFill()
            dirtyRect.fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let isDark = PreferencesManager.shared.isDarkUI
        let selFill = isDark
            ? NSColor(srgbRed: 0.20, green: 0.46, blue: 0.82, alpha: 0.42)
            : NSColor(srgbRed: 0.16, green: 0.50, blue: 0.92, alpha: 0.22)
        selFill.setFill()
        bounds.fill(using: .sourceOver)
    }
}

private final class CSVPaddedCellView: NSTableCellView {
    let textFieldRef = NSTextField()
    private let openLinkBtn = NSButton()
    var isRowNumberCell: Bool = false
    var dataRowIndex: Int = 0
    var dataColIndex: Int = 0
    var detectedURL: URL? {
        didSet {
            openLinkBtn.isHidden = (detectedURL == nil || isRowNumberCell)
            if let u = detectedURL {
                openLinkBtn.toolTip = "URLを開く: \(u.absoluteString)"
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        textFieldRef.drawsBackground = false
        textFieldRef.isBordered = false
        textFieldRef.focusRingType = .none
        textFieldRef.lineBreakMode = .byTruncatingTail
        textFieldRef.cell?.usesSingleLineMode = true
        textFieldRef.cell?.wraps = false
        textFieldRef.cell?.isScrollable = true
        addSubview(textFieldRef)
        self.textField = textFieldRef

        openLinkBtn.isBordered = false
        openLinkBtn.bezelStyle = .inline
        if let img = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: "URLを開く") {
            openLinkBtn.image = img
            openLinkBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        } else {
            openLinkBtn.title = "↗"
        }
        openLinkBtn.contentTintColor = .linkColor
        openLinkBtn.target = self
        openLinkBtn.action = #selector(openLinkBtnClicked)
        openLinkBtn.isHidden = true
        addSubview(openLinkBtn)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func openLinkBtnClicked() {
        guard let u = detectedURL else { return }
        NSWorkspace.shared.open(u)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let tfH: CGFloat = min(h, max(16.0, ceil((textFieldRef.font?.pointSize ?? 13.0) * 1.32)))
        let y = floor((h - tfH) * 0.5)
        let padX: CGFloat = isRowNumberCell ? 6.0 : 7.0
        if !openLinkBtn.isHidden {
            let btnSz: CGFloat = 18.0
            openLinkBtn.frame = NSRect(x: max(padX, bounds.width - btnSz - 4.0), y: floor((h - btnSz) * 0.5), width: btnSz, height: btnSz)
            textFieldRef.frame = NSRect(x: padX, y: y, width: max(10, bounds.width - padX - btnSz - 8.0), height: tfH)
        } else {
            textFieldRef.frame = NSRect(x: padX, y: y, width: max(10, bounds.width - padX * 2), height: tfH)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isRowNumberCell {
            let spec = PreferencesManager.shared.prefs.spec(for: .lineNumber)
            spec.bg.nsColor.setFill()
            bounds.fill()
        } else {
            super.draw(dirtyRect)
        }
    }
}
