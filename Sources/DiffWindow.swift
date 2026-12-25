import Cocoa

// MARK: - 差分ウィンドウ
/// shared (⌃⌘S): 最後に保存した内容と、編集中の内容を左右に並べて表示する。
/// 開いている間は、手前のエディタウィンドウで選んでいるタブに合わせて自動で更新する。
/// comparison: 選んだ 2 つのタブやファイルを左右に並べて表示する (v3.28.0)。
final class DiffWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    static let shared = DiffWindowController(comparesTwoFiles: false)
    static let comparison = DiffWindowController(comparesTwoFiles: true)

    /// 比べる相手。タブなら編集中の内容、ファイルならディスク上の内容を使う
    private enum Source {
        case tab(WeakTab)
        case file(URL)

        var tab: DocumentTab? {
            if case .tab(let box) = self { return box.tab }
            return nil
        }
        var title: String? {
            switch self {
            case .tab(let box): return box.tab?.title
            case .file(let url): return url.lastPathComponent
            }
        }
    }

    private final class WeakTab {
        weak var tab: DocumentTab?
        init(_ tab: DocumentTab) { self.tab = tab }
    }

    private enum Text {
        case text(String)
        case file(URL)

        func load() -> String? {
            switch self {
            case .text(let s): return s
            case .file(let url): return (try? Data(contentsOf: url)).map { TextEncodingOption.decode(data: $0).0 }
            }
        }
    }

    private struct Input {
        var old: Text
        var new: Text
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
        /// 改行コードも含めて同じか
        var isIdentical = false
        var unreadable: String?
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

    private let comparesTwoFiles: Bool
    private var leftSource: Source?
    private var rightSource: Source?
    private let leftPopup = NSPopUpButton()
    private let rightPopup = NSPopUpButton()
    private let swapButton = NSButton(title: "⇄", target: nil, action: nil)

    private weak var shownTab: DocumentTab?
    private var result = Result()
    private var font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private let queue = DispatchQueue(label: "jp.anzueditor.diff", qos: .userInitiated)
    private var pendingRefresh: DispatchWorkItem?
    /// 計算中に内容が変わったとき、古い結果を捨てるための番号
    private var generation = 0

    private init(comparesTwoFiles: Bool) {
        self.comparesTwoFiles = comparesTwoFiles
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = comparesTwoFiles ? "2つのファイルを比較" : "保存前との差分"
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

        let sourceBarHeight: CGFloat = comparesTwoFiles ? 34 : 0
        if comparesTwoFiles {
            for (popup, label) in [(leftPopup, "左側で比べるファイル"), (rightPopup, "右側で比べるファイル")] {
                popup.menu?.autoenablesItems = false
                popup.menu?.delegate = self
                popup.setAccessibilityLabel(label)
                popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
                popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            swapButton.bezelStyle = .rounded
            swapButton.toolTip = "左右を入れ替える"
            swapButton.setAccessibilityLabel("左右を入れ替える")
            swapButton.target = self
            swapButton.action = #selector(swapSources)
            let sources = NSStackView(views: [leftPopup, swapButton, rightPopup])
            sources.orientation = .horizontal
            sources.distribution = .fill
            sources.translatesAutoresizingMaskIntoConstraints = true
            sources.spacing = 10
            sources.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
            sources.frame = NSRect(x: 0, y: Self.barHeight, width: root.bounds.width, height: sourceBarHeight)
            sources.autoresizingMask = [.width]
            root.addSubview(sources)
            leftPopup.widthAnchor.constraint(equalTo: rightPopup.widthAnchor).isActive = true
        }

        for column in Column.allCases {
            let tc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tc.title = column.isNumber ? "行" : (column.isOld ? (comparesTwoFiles ? "左" : "最後に保存した内容") : (comparesTwoFiles ? "右" : "編集中の内容"))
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
        scrollView.frame = NSRect(x: 0, y: Self.barHeight + sourceBarHeight, width: root.bounds.width, height: root.bounds.height - Self.barHeight - sourceBarHeight)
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

    /// 2 つのタブを比べる。left を省くと、手前のウィンドウにある別のタブを選んでおく
    func present(comparing left: DocumentTab?, with right: DocumentTab) {
        let other = left ?? AppDelegate.shared?.activeMainWindowController?.tabs.last { $0 !== right && !$0.isGrepResult }
        leftSource = other.map { .tab(WeakTab($0)) }
        rightSource = .tab(WeakTab(right))
        tableView.scroll(.zero)
        present()
    }

    func present(comparingFile url: URL, with right: DocumentTab) {
        present(comparing: nil, with: right)
        leftSource = .file(url)
        refreshNow()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // ディスク上のファイルは、ほかのアプリで変わっているかもしれない
        guard comparesTwoFiles, isShowing else { return }
        for case .file? in [leftSource, rightSource] { refreshNow(); return }
    }

    // MARK: - 比べる相手の選択

    private func updatePopups() {
        for (popup, source) in [(leftPopup, leftSource), (rightPopup, rightSource)] {
            popup.select(fill(popup.menu!, selected: source))
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let isLeft = menu === leftPopup.menu
        (isLeft ? leftPopup : rightPopup).select(fill(menu, selected: isLeft ? leftSource : rightSource))
    }

    /// メニューを作り直し、選ばれている項目を返す (項目のチェックは NSPopUpButton が付け直すので、目印には使えない)
    private func fill(_ menu: NSMenu, selected: Source?) -> NSMenuItem? {
        menu.removeAllItems()
        var chosen: NSMenuItem?
        func add(_ title: String, _ source: Source?, tip: String?) {
            let item = NSMenuItem(title: title, action: #selector(sourceChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = source
            item.toolTip = tip
            menu.addItem(item)
        }
        if selected?.title == nil {
            add("(ファイルを選んでください)", nil, tip: nil)
            chosen = menu.items[0]
            chosen?.isEnabled = false
        }
        if case .file(let url)? = selected {
            add(url.lastPathComponent, selected, tip: url.path)
            chosen = menu.items[0]
            menu.addItem(.separator())
        }
        for controller in AppDelegate.shared?.windowControllers ?? [] {
            for tab in controller.tabs {
                add(tab.title, .tab(WeakTab(tab)), tip: tab.fileURL?.path)
                if tab === selected?.tab { chosen = menu.items.last }
            }
        }
        menu.addItem(.separator())
        let choose = NSMenuItem(title: "ファイルを選ぶ...", action: #selector(chooseFile(_:)), keyEquivalent: "")
        choose.target = self
        menu.addItem(choose)
        return chosen
    }

    private func set(_ source: Source, forMenu menu: NSMenu?) {
        if menu === leftPopup.menu { leftSource = source } else { rightSource = source }
        refreshNow()
    }

    @objc private func sourceChosen(_ sender: NSMenuItem) {
        guard let source = sender.representedObject as? Source else { return }
        set(source, forMenu: sender.menu)
    }

    @objc private func chooseFile(_ sender: NSMenuItem) {
        let menu = sender.menu
        let panel = NSOpenPanel()
        panel.message = "比べるファイルを選んでください"
        if panel.runModal() == .OK, let url = panel.url {
            set(.file(url), forMenu: menu)
        } else {
            updatePopups()
        }
    }

    @objc private func swapSources() {
        swap(&leftSource, &rightSource)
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
        leftSource = nil
        rightSource = nil
        show(Result())
    }

    // MARK: - 更新

    private var isShowing: Bool { window?.isVisible == true || window?.isMiniaturized == true }

    @objc private func activeTabChanged() {
        guard isShowing else { return }
        if comparesTwoFiles {
            // 行をクリックしてタブを切り替えただけなら、計算し直さない
            updatePopups()
            if leftSource != nil && leftSource?.title == nil || rightSource != nil && rightSource?.title == nil { refreshNow() }
            return
        }
        refreshNow()
    }

    @objc private func tabContentChanged(_ notification: Notification) {
        guard isShowing, let changed = notification.object as? DocumentTab,
              [shownTab, leftSource?.tab, rightSource?.tab].contains(where: { $0 === changed }) else { return }
        // 入力のたびに計算しないよう、手が止まるのを少し待つ
        pendingRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refreshNow() }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    @objc private func refreshNow() {
        pendingRefresh?.cancel()
        generation += 1
        if comparesTwoFiles {
            refreshComparison()
            return
        }
        guard let controller = AppDelegate.shared?.activeMainWindowController, !controller.tabs.isEmpty else { return }
        let tab = controller.activeTab
        if shownTab !== tab {
            shownTab = tab
            show(Result())
            tableView.scroll(.zero)
        }
        window?.title = "保存前との差分 — \(tab.title)"

        start(Input(old: .text(tab.savedText), new: .text(tab.text), showAllLines: showAllCheckbox.state == .on))
    }

    private func refreshComparison() {
        // 閉じたタブは比べる相手から外す
        if leftSource?.title == nil { leftSource = nil }
        if rightSource?.title == nil { rightSource = nil }
        updatePopups()
        guard let left = leftSource, let right = rightSource else {
            window?.title = "2つのファイルを比較"
            show(Result())
            messageLabel.stringValue = "左右で比べるファイルを、上のメニューから選んでください。"
            return
        }
        window?.title = "比較 — \(left.title ?? "") と \(right.title ?? "")"
        func text(_ source: Source) -> Text {
            switch source {
            case .tab(let box): return .text(box.tab?.text ?? "")
            case .file(let url): return .file(url)
            }
        }
        start(Input(old: text(left), new: text(right), showAllLines: showAllCheckbox.state == .on))
    }

    private func start(_ input: Input) {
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
        var result = Result()
        guard let oldText = input.old.load(), let newText = input.new.load() else {
            for case .file(let url) in [input.old, input.new] where Text.file(url).load() == nil {
                result.unreadable = url.lastPathComponent
            }
            return result
        }
        let old = LineDiff.splitLines(oldText)
        let new = LineDiff.splitLines(newText)
        let changes = LineDiff.changes(old: old, new: new)
        result.old = old
        result.new = new
        result.isIdentical = oldText == newText
        result.oldEnding = LineEndingOption.detectIfAny(in: oldText)
        result.newEnding = LineEndingOption.detectIfAny(in: newText)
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
        if let name = result.unreadable {
            messageLabel.stringValue = "「\(name)」を読み込めませんでした。ファイルが移動されたか、読み取り権限がありません。"
            return
        }
        let tab = shownTab
        guard comparesTwoFiles || tab != nil else { return }
        // 片方に改行がないとき (新しい文書など) は、改行コードが変わったとは言わない
        var endingNote: String?
        if let before = result.oldEnding, let after = result.newEnding, before != after {
            endingNote = "改行コード: \(before.rawValue) → \(after.rawValue)"
        }

        if result.rows.isEmpty {
            if let note = endingNote {
                summaryLabel.stringValue = note
                messageLabel.stringValue = "文字の違いはありません。改行コードだけが\(comparesTwoFiles ? "違います" : "変わっています")。"
            } else if comparesTwoFiles {
                summaryLabel.stringValue = result.isIdentical ? "同じ内容" : "改行コードの違いあり"
                messageLabel.stringValue = result.isIdentical ? "2つの内容は同じです。" : "文字の違いはありません。一部の行の改行コードだけが違います。"
            } else if tab?.isDirty == true {
                summaryLabel.stringValue = "改行コードの変更あり"
                messageLabel.stringValue = "文字の違いはありません。一部の行の改行コードだけが変わっています。"
            } else {
                summaryLabel.stringValue = "変更なし"
                messageLabel.stringValue = tab?.fileURL == nil ? "まだ編集していません。" : "最後に保存した内容との違いはありません。"
            }
            return
        }
        func count(_ kind: DiffRow.Kind) -> Int { result.rows.reduce(0) { $1.kind == kind ? $0 + 1 : $0 } }
        let parts = [
            "\(result.changeStarts.count) か所の違い",
            "変更 \(count(.modified)) 行・追加 \(count(.added)) 行・削除 \(count(.removed)) 行",
            endingNote,
            !comparesTwoFiles && tab?.fileURL == nil ? "まだファイルに保存していません" : nil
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
        if comparesTwoFiles {
            // クリックした側のタブへ移動する
            let column = tableView.tableColumns.indices.contains(tableView.clickedColumn) ? Column(rawValue: tableView.tableColumns[tableView.clickedColumn].identifier.rawValue) : nil
            jumpInComparedTab(toRow: tableView.clickedRow, prefersLeft: column?.isOld == true)
            return
        }
        jumpInEditor(toRow: tableView.clickedRow)
    }

    private func jumpInComparedTab(toRow row: Int, prefersLeft: Bool) {
        guard result.rows.indices.contains(row) else { return }
        let item = result.rows[row]
        let side = prefersLeft ? leftSource : rightSource
        guard let tab = side?.tab, let line = prefersLeft ? item.old : item.new ?? item.jumpLine,
              let controller = AppDelegate.shared?.windowControllers.first(where: { $0.tabs.contains { $0 === tab } }),
              let index = controller.tabs.firstIndex(where: { $0 === tab }) else { return }
        if controller.activeTabIndex != index { controller.selectTab(at: index) }
        controller.jumpToLineNumber(line + 1)
    }

    private func jumpInEditor(toRow row: Int) {
        if comparesTwoFiles {
            jumpInComparedTab(toRow: row, prefersLeft: false)
            return
        }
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
