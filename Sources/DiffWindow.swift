import Cocoa

// MARK: - 保存前との差分ウィンドウ (⌃⌘S)
/// 最後に保存した内容と、編集中の内容を左右に並べて表示する。
/// 開いている間は、手前のエディタウィンドウで選んでいるタブに合わせて自動で更新する。
final class DiffWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = DiffWindowController()

    private struct Input {
        var savedText: String
        var currentText: String
        var showAllLines: Bool
    }

    private struct Result {
        var old: [String] = []
        var new: [String] = []
        var rows: [DiffRow] = []
        /// 各変更の先頭の行番号 (rows の添字)
        var changeStarts: [Int] = []
        var oldEnding: LineEndingOption?
        var newEnding: LineEndingOption?
    }

    private enum Column: String, CaseIterable {
        case oldNumber, oldText, newNumber, newText
        var isNumber: Bool { self == .oldNumber || self == .newNumber }
        var isOld: Bool { self == .oldNumber || self == .oldText }
    }

    private static let contextLines = 3
    private static let barHeight: CGFloat = 40

    private let glassBg = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let showAllCheckbox = NSButton(checkboxWithTitle: "変更のない行も表示", target: nil, action: nil)
    private let previousButton = NSButton(title: "前の変更", target: nil, action: nil)
    private let nextButton = NSButton(title: "次の変更", target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private weak var shownTab: DocumentTab?
    private var result = Result()
    private var font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private let queue = DispatchQueue(label: "jp.anzueditor.diff", qos: .userInitiated)
    private var pendingRefresh: DispatchWorkItem?
    /// 計算中に内容が変わったとき、古い結果を捨てるための番号
    private var generation = 0

    private init() {
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "保存前との差分"
        win.minSize = NSSize(width: 640, height: 260)
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        win.center()
        setupViews(in: win)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(tabContentChanged(_:)), name: .anzuDocumentTabContentChanged, object: nil)
        center.addObserver(self, selector: #selector(activeTabChanged), name: .anzuActiveTabChanged, object: nil)
        center.addObserver(self, selector: #selector(syncAppearance), name: .anzuPreferencesChanged, object: nil)
        syncAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews(in win: NSWindow) {
        let root = FlippedView(frame: win.contentView!.bounds)
        glassBg.frame = root.bounds
        glassBg.autoresizingMask = [.width, .height]
        root.addSubview(glassBg)

        summaryLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        showAllCheckbox.target = self
        showAllCheckbox.action = #selector(refreshNow)
        previousButton.target = self
        previousButton.action = #selector(previousChangeAction)
        previousButton.toolTip = "前の変更へ移動 (⌘↑)"
        previousButton.keyEquivalent = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        previousButton.keyEquivalentModifierMask = .command
        nextButton.target = self
        nextButton.action = #selector(nextChangeAction)
        nextButton.toolTip = "次の変更へ移動 (⌘↓)"
        nextButton.keyEquivalent = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        nextButton.keyEquivalentModifierMask = .command
        for button in [previousButton, nextButton] { button.bezelStyle = .rounded }

        let bar = NSStackView(views: [summaryLabel, NSView(), showAllCheckbox, previousButton, nextButton])
        bar.orientation = .horizontal
        bar.distribution = .fill
        bar.translatesAutoresizingMaskIntoConstraints = true   // ほかの部品と同じく frame で配置する
        bar.spacing = 10
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        bar.frame = NSRect(x: 0, y: 0, width: root.bounds.width, height: Self.barHeight)
        bar.autoresizingMask = [.width]
        root.addSubview(bar)

        for column in Column.allCases {
            let tc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tc.title = column.isNumber ? "行" : (column.isOld ? "最後に保存した内容" : "編集中の内容")
            tc.isEditable = false
            tc.resizingMask = column.isNumber ? [] : .autoresizingMask
            tc.minWidth = column.isNumber ? 40 : 120
            tc.width = column.isNumber ? 48 : 400
            tableView.addTableColumn(tc)
        }
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.style = .plain
        tableView.intercellSpacing = .zero
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = false
        tableView.allowsEmptySelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.frame = NSRect(x: 0, y: Self.barHeight, width: root.bounds.width, height: root.bounds.height - Self.barHeight)
        scrollView.autoresizingMask = [.width, .height]
        root.addSubview(scrollView)

        messageLabel.alignment = .center
        messageLabel.font = NSFont.systemFont(ofSize: 13)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.frame = NSRect(x: 40, y: root.bounds.height * 0.5 - 20, width: root.bounds.width - 80, height: 60)
        messageLabel.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        root.addSubview(messageLabel)

        win.contentView = root
    }

    @objc private func syncAppearance() {
        let manager = PreferencesManager.shared
        let glassOn = manager.enableLiquidGlass
        window?.appearance = NSAppearance(named: manager.isDarkUI ? .darkAqua : .aqua)
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : NSColor.windowBackgroundColor
        glassBg.refreshGlass()
        let size = max(9, min(32, manager.prefs.fontSize))
        font = NSFont(name: manager.prefs.fontName, size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        tableView.rowHeight = ceil(NSLayoutManager().defaultLineHeight(for: font)) + 5
        tableView.backgroundColor = manager.prefs.spec(for: .text).bg.nsColor
        tableView.reloadData()
    }

    // MARK: - 開く・閉じる

    func present() {
        syncAppearance()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        refreshNow()
    }

    /// エディタのウィンドウがなくなったときに呼ぶ (差分だけが残ってアプリが終了しなくなるのを防ぐ)
    func closeWindow() {
        window?.close()
    }

    @objc func closeCurrentTabAction() {
        window?.performClose(nil)
    }

    func windowWillClose(_ notification: Notification) {
        pendingRefresh?.cancel()
        generation += 1
        shownTab = nil
        show(Result())
    }

    // MARK: - 更新

    private var isShowing: Bool { window?.isVisible == true || window?.isMiniaturized == true }

    @objc private func activeTabChanged() {
        guard isShowing else { return }
        refreshNow()
    }

    @objc private func tabContentChanged(_ notification: Notification) {
        guard isShowing, let tab = shownTab, notification.object as? DocumentTab === tab else { return }
        // 入力のたびに計算しないよう、手が止まるのを少し待つ
        pendingRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refreshNow() }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    @objc private func refreshNow() {
        pendingRefresh?.cancel()
        generation += 1
        guard let controller = AppDelegate.shared?.activeMainWindowController, !controller.tabs.isEmpty else { return }
        let tab = controller.activeTab
        if shownTab !== tab {
            shownTab = tab
            show(Result())
            tableView.scroll(.zero)
        }
        window?.title = "保存前との差分 — \(tab.title)"

        let input = Input(savedText: tab.savedText, currentText: tab.text, showAllLines: showAllCheckbox.state == .on)
        let requested = generation
        queue.async { [weak self] in
            let computed = Self.compute(input)
            DispatchQueue.main.async {
                guard let self = self, self.generation == requested else { return }
                self.show(computed)
                self.updateLabels()
            }
        }
    }

    private static func compute(_ input: Input) -> Result {
        let old = LineDiff.splitLines(input.savedText)
        let new = LineDiff.splitLines(input.currentText)
        let changes = LineDiff.changes(old: old, new: new)
        var result = Result(old: old, new: new)
        result.oldEnding = LineEndingOption.detectIfAny(in: input.savedText)
        result.newEnding = LineEndingOption.detectIfAny(in: input.currentText)
        guard !changes.isEmpty else { return result }
        result.rows = LineDiff.rows(changes: changes, old: old, new: new, context: input.showAllLines ? nil : contextLines)
        for (row, item) in result.rows.enumerated() where item.changeIndex == result.changeStarts.count {
            result.changeStarts.append(row)
        }
        return result
    }

    private func show(_ newResult: Result) {
        result = newResult
        let digits = "\(max(result.old.count, result.new.count, 100))" as NSString
        let numberWidth = ceil(digits.size(withAttributes: [.font: font]).width) + 14
        for column in tableView.tableColumns where Column(rawValue: column.identifier.rawValue)?.isNumber == true {
            column.minWidth = numberWidth
            column.width = numberWidth
        }
        tableView.sizeToFit()
        tableView.reloadData()
        previousButton.isEnabled = !result.changeStarts.isEmpty
        nextButton.isEnabled = !result.changeStarts.isEmpty
        if result.rows.isEmpty {
            summaryLabel.stringValue = ""
            messageLabel.stringValue = ""
        }
    }

    private func updateLabels() {
        guard let tab = shownTab else { return }
        // 片方に改行がないとき (新しい文書など) は、改行コードが変わったとは言わない
        var endingNote: String?
        if let before = result.oldEnding, let after = result.newEnding, before != after {
            endingNote = "改行コード: \(before.rawValue) → \(after.rawValue)"
        }

        if result.rows.isEmpty {
            if let note = endingNote {
                summaryLabel.stringValue = note
                messageLabel.stringValue = "文字の違いはありません。改行コードだけが変わっています。"
            } else if tab.isDirty {
                summaryLabel.stringValue = "改行コードの変更あり"
                messageLabel.stringValue = "文字の違いはありません。一部の行の改行コードだけが変わっています。"
            } else {
                summaryLabel.stringValue = "変更なし"
                messageLabel.stringValue = tab.fileURL == nil ? "まだ編集していません。" : "最後に保存した内容との違いはありません。"
            }
            return
        }
        func count(_ kind: DiffRow.Kind) -> Int { result.rows.reduce(0) { $1.kind == kind ? $0 + 1 : $0 } }
        let parts = [
            "\(result.changeStarts.count) か所の違い",
            "変更 \(count(.modified)) 行・追加 \(count(.added)) 行・削除 \(count(.removed)) 行",
            endingNote,
            tab.fileURL == nil ? "まだファイルに保存していません" : nil
        ]
        summaryLabel.stringValue = parts.compactMap { $0 }.joined(separator: "   ")
        messageLabel.stringValue = ""
    }

    // MARK: - 移動

    @objc private func previousChangeAction() { moveToChange(forward: false) }
    @objc private func nextChangeAction() { moveToChange(forward: true) }

    /// 選択中の行を基準に、前後の変更へ移動する。端まで来たら反対側の端に戻る
    private func moveToChange(forward: Bool) {
        let starts = result.changeStarts
        guard let first = starts.first, let last = starts.last else { return }
        let current = tableView.selectedRow
        let target: Int
        if forward {
            target = starts.first { $0 > current } ?? first
        } else {
            target = current < 0 ? last : (starts.last { $0 < current } ?? last)
        }
        tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        // 変更の前後も見えるように、少し余裕を持ってスクロールする
        tableView.scrollRowToVisible(min(result.rows.count - 1, target + Self.contextLines))
        tableView.scrollRowToVisible(max(0, target - Self.contextLines))
        jumpInEditor(toRow: target)
    }

    @objc private func rowClicked() {
        jumpInEditor(toRow: tableView.clickedRow)
    }

    private func jumpInEditor(toRow row: Int) {
        guard result.rows.indices.contains(row),
              let controller = AppDelegate.shared?.activeMainWindowController,
              !controller.tabs.isEmpty, controller.activeTab === shownTab else { return }
        controller.jumpToLineNumber(result.rows[row].jumpLine + 1)
    }

    // MARK: - 表

    func numberOfRows(in tableView: NSTableView) -> Int { result.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, let column = Column(rawValue: id.rawValue), result.rows.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? DiffCellView ?? {
            let v = DiffCellView()
            v.identifier = id
            return v
        }()
        configure(cell, column: column, item: result.rows[row])
        return cell
    }

    private func configure(_ cell: DiffCellView, column: Column, item: DiffRow) {
        let prefs = PreferencesManager.shared.prefs
        let dark = PreferencesManager.shared.isDarkUI
        let index = column.isOld ? item.old : item.new
        let accent = column.isOld ? DiffColors.removed(dark: dark) : DiffColors.added(dark: dark)

        switch item.kind {
        case .same: cell.fill = nil
        case .fold: cell.fill = NSColor.gray.withAlphaComponent(dark ? 0.22 : 0.14)
        // 相手側にしかない行は、空白だと分かるように薄い灰色にする
        case .modified, .added, .removed: cell.fill = index == nil ? NSColor.gray.withAlphaComponent(0.10) : accent.withAlphaComponent(0.16)
        }

        if column.isNumber {
            cell.set(text: NSAttributedString(string: index.map { "\($0 + 1)" } ?? "", attributes: [
                .font: font, .foregroundColor: prefs.spec(for: .lineNumber).fg.nsColor
            ]), alignment: .right)
            return
        }
        if item.kind == .fold {
            cell.set(text: NSAttributedString(string: "⋯ 同じ内容 \(item.foldedCount) 行", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor
            ]), alignment: .left)
            return
        }
        guard let index = index else {
            cell.set(text: NSAttributedString(), alignment: .left)
            return
        }

        let line = column.isOld ? result.old[index] : result.new[index]
        var highlight = NSRange(location: 0, length: 0)
        if item.kind == .modified, let o = item.old, let n = item.new {
            let change = LineDiff.inlineChange(old: result.old[o], new: result.new[n])
            highlight = column.isOld ? change.old : change.new
        } else if item.kind != .same, line.allSatisfy(\.isWhitespace) {
            highlight = NSRange(location: 0, length: (line as NSString).length)
        }
        cell.set(text: DiffLineText.attributed(
            line: line, highlight: highlight, font: font,
            color: prefs.spec(for: .text).fg.nsColor, highlightColor: accent.withAlphaComponent(0.42)
        ), alignment: .left)
        cell.toolTip = String(line.prefix(1000))
        cell.setAccessibilityLabel(Self.accessibilityPrefix(item.kind) + line.prefix(1000))
    }

    private static func accessibilityPrefix(_ kind: DiffRow.Kind) -> String {
        switch kind {
        case .modified: return "変更: "
        case .added: return "追加: "
        case .removed: return "削除: "
        case .same, .fold: return ""
        }
    }
}

private enum DiffColors {
    static func removed(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 1.0, green: 0.42, blue: 0.40, alpha: 1) : NSColor(srgbRed: 0.88, green: 0.18, blue: 0.16, alpha: 1)
    }
    static func added(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.36, green: 0.84, blue: 0.48, alpha: 1) : NSColor(srgbRed: 0.10, green: 0.62, blue: 0.26, alpha: 1)
    }
}

private enum DiffLineText {
    /// 1 行の表示に使う最大の文字数。これより長い行を描いても画面に収まらない
    private static let maxLength = 1000
    /// 違いがこれより右にあるときは、画面の外に隠れないように手前を「…」で省く
    private static let maxLeading = 40
    private static let keptLeading = 15

    static func attributed(line: String, highlight: NSRange, font: NSFont, color: NSColor, highlightColor: NSColor) -> NSAttributedString {
        let ns = line as NSString
        var start = 0
        if highlight.location > maxLeading {
            start = highlight.location - keptLeading
            start = ns.rangeOfComposedCharacterSequence(at: start).location
        }
        var end = min(ns.length, start + maxLength)
        if end < ns.length { end = max(start, ns.rangeOfComposedCharacterSequence(at: end).location) }
        let shown = NSRange(location: start, length: end - start)
        let marked = NSIntersectionRange(highlight, shown)

        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let text = NSMutableAttributedString(string: ns.substring(with: shown), attributes: base)
        if marked.length > 0 {
            let local = NSRange(location: marked.location - start, length: marked.length)
            // 空白だけの違いも見えるように、違っている部分の空白を記号で表す (どれも 1 文字なので位置は変わらない)
            let visible = ns.substring(with: marked)
                .replacingOccurrences(of: " ", with: "･")
                .replacingOccurrences(of: "\t", with: "→")
                .replacingOccurrences(of: "\u{3000}", with: "□")
            text.replaceCharacters(in: local, with: visible)
            text.addAttribute(.backgroundColor, value: highlightColor, range: local)
        }
        if start > 0 {
            text.insert(NSAttributedString(string: "…", attributes: base), at: 0)
        }
        return text
    }
}

/// 背景色と 1 行の文字だけを描く軽いセル
private final class DiffCellView: NSView {
    var fill: NSColor? { didSet { needsDisplay = true } }
    private var text = NSAttributedString()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(text newText: NSAttributedString, alignment: NSTextAlignment) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let styled = NSMutableAttributedString(attributedString: newText)
        styled.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: styled.length))
        text = styled
        toolTip = nil
        setAccessibilityLabel(newText.string)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fill = fill {
            fill.setFill()
            bounds.fill(using: .sourceOver)
        }
        guard text.length > 0 else { return }
        let height = ceil(text.size().height)
        text.draw(with: NSRect(x: 5, y: floor((bounds.height - height) * 0.5), width: max(0, bounds.width - 10), height: height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
