import Cocoa
import WebKit
import UniformTypeIdentifiers

final class RootWorkspaceView: NSView {
    override var isFlipped: Bool { true }
    var onLayoutNeeded: (() -> Void)?
    var onDropFileURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        onLayoutNeeded?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onDropFileURLs?(urls)
            return true
        }
        return false
    }
}

final class MainWindowController: NSWindowController, NSTextViewDelegate, NSWindowDelegate, WKNavigationDelegate, NSMenuItemValidation {
    private(set) var tabs: [DocumentTab] = []
    private(set) var activeTabIndex: Int = 0

    private let rootView = RootWorkspaceView()
    private let topChromeGlass = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private let bottomChromeGlass = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private let tabBar = ModernTabBarView()
    private let toolbarStrip = SakuraToolbarStripView()
    private let darkToggleBtn = SakuraToolButton()
    private let hoverBadgeView = ToolbarHoverBadgeView()
    private weak var hoverAnchorView: NSView?
    private let cornerBox = NSBox()
    private let rulerView = ColumnRulerView()

    // Shared TextStorage + Primary (Top) & Split (Bottom) Editor Views
    private var sharedTextStorage: NSTextStorage!
    private let textTracker = TextTracker()
    /// 大きなファイルで、行をまたぐ色付けとプレビューを入力が落ち着くまで待つためのタイマー
    private var deferredRefreshTimer: Timer?
    private let gutterView = LineNumberGutterView()
    private let editorScroll = NSScrollView()
    private var textView: AnzuTextView!

    private let splitDividerView = SplitDividerBarView()
    private let splitGutterView = LineNumberGutterView()
    private let splitEditorScroll = NSScrollView()
    private var splitTextView: AnzuTextView!

    private var splitEditorVisible: Bool = false
    private var splitRatio: CGFloat = 0.52
    private var splitOpenTabIDs: Set<UUID> = []
    private var isBottomSplitFocused: Bool = false

    var currentEditor: AnzuTextView {
        return (splitEditorVisible && isBottomSplitFocused) ? splitTextView : textView
    }

    // Live Preview
    private let previewDivider = NSBox()
    private let previewContainer = FlippedView()
    private let previewHeader = FlippedView()
    private let previewTitleLabel = NSTextField(labelWithString: "リアルタイムプレビュー (Markdown / HTML)")
    private let viewportSeg = NSSegmentedControl(labels: ["PC幅", "モバイル幅"], trackingMode: .selectOne, target: nil, action: nil)
    private let closePreviewBtn = NSButton(title: "プレビューを閉じる", target: nil, action: nil)
    private var webView: WKWebView?

    private func ensureWebView() -> WKWebView {
        if let existing = webView { return existing }
        let wv = WKWebView(frame: .zero)
        wv.navigationDelegate = self
        if #available(macOS 11.0, *) {
            wv.pageZoom = zoomScale
        }
        previewContainer.addSubview(wv)
        webView = wv
        let pW = previewContainer.bounds.width
        let pH = previewContainer.bounds.height
        if pW > 10 && pH > 28 {
            wv.frame = NSRect(x: 0, y: 28, width: pW, height: max(20, pH - 28))
        }
        return wv
    }

    private var previewMobileMode: Bool = false
    private var previewVisible: Bool = false
    private var previewOpenTabIDs: Set<UUID> = []
    private var previewInitializedTabIDs: Set<UUID> = []

    // フォルダのファイル一覧 (v3.28.0)
    private var folderSidebar: FolderSidebarView?
    private let sidebarDivider = SidebarDividerView()
    private(set) var sidebarVisible = false

    // Native CSV / TSV Table Viewer (Lazy-Instantiated)
    private var csvTableView: CSVTableWorkspaceView?
    private var csvTableVisible: Bool = false
    private var csvOpenTabIDs: Set<UUID> = []
    private var csvInitializedTabIDs: Set<UUID> = []

    private func ensureCSVTableView() -> CSVTableWorkspaceView {
        if let existing = csvTableView { return existing }
        let v = CSVTableWorkspaceView(frame: .zero)
        v.onCommitSerializedText = { [weak self] newText in
            guard let self = self, !self.tabs.isEmpty else { return }
            self.currentEditor.replaceAllPreservingUndo(newText)
        }
        v.onRequestRawDocumentReparse = { [weak self] in
            guard let self = self, !self.tabs.isEmpty else { return }
            v.reparseRawTextWithSelectedDelimiter(
                self.activeTab.text,
                fileURL: self.activeTab.fileURL,
                lineEnding: self.activeTab.lineEnding
            )
        }
        v.onJumpToRawLineAndSwitch = { [weak self] targetLine in
            guard let self = self, !self.tabs.isEmpty else { return }
            self.csvTableVisible = false
            self.csvOpenTabIDs.remove(self.activeTab.id)
            self.layoutAllSubviews()
            self.updateToolbarToggleHighlights()
            self.window?.makeFirstResponder(self.currentEditor)
            self.jumpToLineNumber(targetLine)
            self.currentEditor.notifyCursor()
        }
        v.onSwitchToTextMode = { [weak self] in
            self?.toggleCSVTableViewAction()
        }
        v.onToggleRainbowColumns = { [weak self] enabled in
            guard let self = self, !self.tabs.isEmpty else { return }
            self.activeTab.rainbowCSV = enabled
            self.refreshHighlightingOnly()
        }
        v.onSelectionStatusChanged = { [weak self] line, col, selCount, info in
            self?.updateStatusBar(line: line, col: col, selCount: selCount, hexInfo: info)
        }
        v.onZoomStep = { [weak self] delta in
            self?.adjustZoom(by: delta)
        }
        v.onZoomReset = { [weak self] in
            self?.zoomResetAction()
        }
        rootView.addSubview(v, positioned: .below, relativeTo: fnKeyBar)
        csvTableView = v
        return v
    }

    // Live Streaming Grep State
    private struct TabGrepSession {
        var config: SearchConfiguration
        var doReplace: Bool
        var token: GrepJobToken?
        var snapshot: GrepProgressSnapshot
        var barDismissed: Bool = false
        var lastTabTitleUpdate: CFAbsoluteTime = 0
    }
    private var grepSessions: [UUID: TabGrepSession] = [:]
    private let grepProgressBar = GrepLiveProgressBarView()

    // Log Tail-Follow (tail -f) State
    private var tailTimer: Timer?
    private var tailWatchSources: [UUID: DispatchSourceFileSystemObject] = [:]

    // Bottom Bars
    private let fnKeyBar = SakuraFunctionKeyBarView()
    private let statusBar = FlippedView()
    private let statusPosLabel = NSTextField(labelWithString: "")
    private let statusHexLabel = NSTextField(labelWithString: "")
    private let statusProfileLabel = NSTextField(labelWithString: "")
    private var zoomScale: CGFloat = 1.0
    private let zoomOutBtn = NSButton(title: "−", target: nil, action: nil)
    private let zoomResetBtn = NSButton(title: "100%", target: nil, action: nil)
    private let zoomInBtn = NSButton(title: "＋", target: nil, action: nil)
    private let encodingPopup = NSPopUpButton()
    private let lineEndingPopup = NSPopUpButton()

    init(initialTab: DocumentTab? = nil) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Anzu Editor"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.tabbingMode = .disallowed
        win.backgroundColor = NSColor.windowBackgroundColor
        win.center()
        super.init(window: win)
        win.delegate = self

        setupTextSystem()
        setupViews()
        rebuildToolbarButtons()

        NotificationCenter.default.addObserver(self, selector: #selector(onPrefsChanged), name: .anzuPreferencesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onSearchHighlightChanged), name: .anzuSearchHighlightChanged, object: nil)

        if let provided = initialTab {
            provided.discardUndoHistoryForWindowMove()
            tabs.append(provided)
            if provided.isTailFollowEnabled {
                startTailMonitoring(for: provided)
            }
        } else {
            let first = DocumentTab(
                title: "(無題1)",
                fileURL: nil,
                text: "",
                encoding: PreferencesManager.shared.defaultEncoding,
                lineEnding: PreferencesManager.shared.defaultLineEnding
            )
            first.markSaved()
            tabs.append(first)
        }
        selectTab(at: 0)
        if PreferencesManager.shared.sidebarVisible, let folder = PreferencesManager.shared.sidebarFolder { showSidebar(folder: folder) }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isCheckingExternalChanges = false

    func windowDidBecomeKey(_ notification: Notification) {
        AppDelegate.shared?.activeMainWindowController = self
        NotificationCenter.default.post(name: .anzuActiveTabChanged, object: nil)
        // v3.27.0: ダイアログを閉じた瞬間にここへ来ると、続けて出す確認ダイアログがすぐに閉じて
        // 「現在の内容を維持」を選んだことになる。前のダイアログが終わってから (通常モードに戻ってから) 確認する
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            guard let self = self, self.window?.isKeyWindow == true else { return }
            self.checkExternalFileModifications()
        }
        if sidebarVisible { folderSidebar?.refresh() }
    }

    func windowDidResignKey(_ notification: Notification) {
        hideToolbarHoverBadge()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return confirmSaveAllDirtyTabsBeforeClosing()
    }

    func windowWillClose(_ notification: Notification) {
        cancelAllGrepSessions()
        stopAllTailMonitoring()
        if let all = AppDelegate.shared?.windowControllers, all.count == 1, all[0] === self {
            SessionController.shared.lastWindowWillClose(self)
        }
        AppDelegate.shared?.removeWindowController(self)
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        return window.screen?.visibleFrame ?? newFrame
    }

    private func showToolbarHoverBadge(tip: String?, for anchorView: NSView?) {
        guard let tip = tip, !tip.isEmpty, let anchor = anchorView, anchor.window != nil, !anchor.isHiddenOrHasHiddenAncestor else {
            hideToolbarHoverBadge()
            return
        }
        hoverAnchorView = anchor
        positionHoverBadge(tip: tip, for: anchor)
        hoverBadgeView.isHidden = false
    }

    private func positionHoverBadge(tip: String, for anchor: NSView) {
        let sz = hoverBadgeView.setTip(tip)
        let anchorRectInRoot = rootView.convert(anchor.bounds, from: anchor)
        let W = rootView.bounds.width
        let centerX = anchorRectInRoot.midX
        let clampedX = max(6.0, min(max(6.0, W - sz.width - 6.0), floor(centerX - sz.width * 0.5)))
        let posY = anchorRectInRoot.maxY + 2.0
        hoverBadgeView.frame = NSRect(x: clampedX, y: posY, width: sz.width, height: sz.height)
        hoverBadgeView.arrowLocalX = centerX - clampedX
    }

    private func hideToolbarHoverBadge() {
        hoverAnchorView = nil
        hoverBadgeView.isHidden = true
    }

    private func rebuildToolbarButtons() {
        hideToolbarHoverBadge()
        let showLabels = PreferencesManager.shared.prefs.showToolbarLabels
        let groups: [[SakuraToolButtonSpec]] = [
            [
                SakuraToolButtonSpec(id: "new", title: "新規", symbol: "doc.badge.plus", tooltip: "新規タブ (⌘T)", action: #selector(newTabAction)),
                SakuraToolButtonSpec(id: "open", title: "開く", symbol: "folder", tooltip: "ファイルを開く (⌘O)", action: #selector(openDocumentAction)),
                SakuraToolButtonSpec(id: "save", title: "保存", symbol: "square.and.arrow.down", tooltip: "上書き保存 (⌘S)", action: #selector(saveDocumentAction))
            ],
            [
                SakuraToolButtonSpec(id: "find", title: "検索", symbol: "magnifyingglass", tooltip: "検索ダイアログ (⌘F)", action: #selector(openFindPanelAction)),
                SakuraToolButtonSpec(id: "prev", title: "前", symbol: "chevron.up", tooltip: "上検索 (⇧F3)", action: #selector(findPrevShortcutAction)),
                SakuraToolButtonSpec(id: "next", title: "次", symbol: "chevron.down", tooltip: "下検索 (F3)", action: #selector(findNextShortcutAction)),
                SakuraToolButtonSpec(id: "replace", title: "置換", symbol: "arrow.left.arrow.right.square", tooltip: "置換ダイアログ (⌘R)", action: #selector(openReplacePanelAction)),
                SakuraToolButtonSpec(id: "mark", title: "マーク", symbol: "bookmark", tooltip: "現在行のブックマーク切替 (⌘M)", action: #selector(toggleCurrentLineBookmarkAction)),
                SakuraToolButtonSpec(id: "grep", title: "Grep", symbol: "doc.text.magnifyingglass", tooltip: "Grep検索・一括置換 (⌘G)", action: #selector(openGrepPanelAction))
            ],
            [
                SakuraToolButtonSpec(id: "sidebar", title: "一覧", symbol: "sidebar.left", tooltip: "フォルダのファイル一覧 (⇧⌘E)", action: #selector(toggleSidebarAction)),
                SakuraToolButtonSpec(id: "outline", title: "見出し", symbol: "list.bullet.indent", tooltip: "アウトライン解析 (F1 / ⌘L)", action: #selector(openOutlineAction)),
                SakuraToolButtonSpec(id: "box", title: "矩形", symbol: "rectangle.dashed", tooltip: "矩形(箱型)選択モード (⌘B)", action: #selector(toggleBoxModeAction)),
                SakuraToolButtonSpec(id: "wrap", title: "折返", symbol: "arrow.turn.down.left", tooltip: "行の折り返し切替", action: #selector(toggleWrapAction)),
                SakuraToolButtonSpec(id: "split", title: "2分割", symbol: "rectangle.split.1x2", tooltip: "同一ファイルの上下2分割表示切替 (⌘\\)", action: #selector(toggleSplitEditorAction)),
                SakuraToolButtonSpec(id: "diff", title: "差分", symbol: "plus.forwardslash.minus", tooltip: "保存前との差分を表示 (⌃⌘S)", action: #selector(showUnsavedChangesAction)),
                SakuraToolButtonSpec(id: "tail", title: "Tail", symbol: "arrow.down.to.line.compact", tooltip: "ログ追従 tail -f モード切替 (⌃⌘T)", action: #selector(toggleTailFollowAction)),
                SakuraToolButtonSpec(id: "csvGrid", title: "CSV表", symbol: "tablecells", tooltip: "CSV / TSV ビューアー切替 (⌃⌘G)", action: #selector(toggleCSVTableViewAction)),
                SakuraToolButtonSpec(id: "preview", title: "プレビュー", symbol: "sidebar.right", tooltip: "MD/HTML リアルタイムプレビュー切替 (F4 / ⌘P)", action: #selector(togglePreviewAction)),
                SakuraToolButtonSpec(id: "devutil", title: "開発", symbol: "wrench.and.screwdriver", tooltip: "開発ユーティリティ (⌥⌘U)", action: #selector(openDevUtilityAction))
            ]
        ]
        let isDark = PreferencesManager.shared.isDarkUI
        darkToggleBtn.showLabelMode = showLabels
        darkToggleBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        darkToggleBtn.title = showLabels ? (isDark ? "ライト" : "ダーク") : ""
        darkToggleBtn.imagePosition = showLabels ? .imageLeading : .imageOnly
        let dmSym = isDark ? "sun.max.fill" : "moon.stars.fill"
        if let img = NSImage(systemSymbolName: dmSym, accessibilityDescription: "ダークモード切替") {
            darkToggleBtn.image = img
            darkToggleBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: showLabels ? 11.5 : 13.0, weight: .medium)
        }
        darkToggleBtn.customAccentTint = isDark ? NSColor(srgbRed: 1.0, green: 0.76, blue: 0.28, alpha: 1.0) : nil
        darkToggleBtn.tipText = isDark ? "ライトモードへ切替 (⇧⌘D)" : "ダークモードへ切替 (⇧⌘D)"
        darkToggleBtn.toolTip = nil
        darkToggleBtn.target = self
        darkToggleBtn.action = #selector(toggleDarkModeAction)
        darkToggleBtn.refreshAppearanceTint()
        toolbarStrip.darkToggleBtnRef = darkToggleBtn

        let prefsSpec = SakuraToolButtonSpec(id: "prefs", title: "設定", symbol: "gearshape", tooltip: "共通設定・カラー設定・タイプ別設定 (⌘,)", action: #selector(openPreferencesAction))
        toolbarStrip.configure(target: self, groups: groups, rightSpec: prefsSpec, showLabels: showLabels)
        updateToolbarToggleHighlights()
    }

    private func updateToolbarToggleHighlights() {
        toolbarStrip.setActiveState(id: "box", active: textView != nil ? currentEditor.boxModeEnabled : false)
        toolbarStrip.setActiveState(id: "wrap", active: tabs.isEmpty ? false : activeTab.wrapLines)
        toolbarStrip.setActiveState(id: "split", active: splitEditorVisible && !csvTableVisible)
        toolbarStrip.setActiveState(id: "tail", active: tabs.isEmpty ? false : activeTab.isTailFollowEnabled)
        toolbarStrip.setActiveState(id: "csvGrid", active: csvTableVisible)
        toolbarStrip.setActiveState(id: "sidebar", active: sidebarVisible)
        toolbarStrip.setActiveState(id: "preview", active: previewVisible)
    }

    private func configureEditorInstance(_ tv: AnzuTextView, isBottomPane: Bool) {
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.autoresizingMask = [.width]
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isEditable = true
        tv.isSelectable = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.delegate = self
        tv.textTracker = textTracker

        tv.onBecameFocused = { [weak self] in
            guard let self = self else { return }
            self.isBottomSplitFocused = isBottomPane && self.splitEditorVisible
            let activeScroll = self.isBottomSplitFocused ? self.splitEditorScroll : self.editorScroll
            self.rulerView.horizontalOffset = activeScroll.contentView.bounds.origin.x
            self.updateToolbarToggleHighlights()
        }

        tv.onCursorMoved = { [weak self, weak tv] line, col, sel, hexInfo, pixelX in
            guard let self = self, let tv = tv else { return }
            let isActivePane = (isBottomPane && self.splitEditorVisible && self.isBottomSplitFocused) || (!isBottomPane && (!self.splitEditorVisible || !self.isBottomSplitFocused))
            self.gutterView.needsDisplay = true
            self.splitGutterView.needsDisplay = true
            guard isActivePane || self.window?.firstResponder === tv else { return }
            self.rulerView.cursorColumn = col
            self.rulerView.cursorPixelX = pixelX
            self.refreshCursorHighlightingOnly()
            self.updateStatusBar(line: line, col: col + 1, selCount: sel, hexInfo: hexInfo)
        }

        tv.onDoubleClickLine = { [weak self, weak tv] in
            guard let tv = tv else { return }
            self?.handleGrepJumpIfApplicable(in: tv)
        }
        tv.onTextModified = { [weak self] in
            self?.syncEditorToActiveTab()
        }
        tv.onFunctionKeyPressed = { [weak self] fnNum, flags in
            self?.executeFunctionKey(fnNum, shift: flags.contains(.shift))
        }
        tv.onZoomStep = { [weak self] delta in
            self?.adjustZoom(by: delta)
        }
        tv.onZoomReset = { [weak self] in
            self?.zoomResetAction()
        }
        tv.onDropFileURLs = { [weak self] urls in
            self?.openDroppedFileURLs(urls)
        }
        tv.onContextAction = { [weak self] act in
            self?.handleEditorContextAction(act)
        }
    }

    private func setupTextSystem() {
        sharedTextStorage = NSTextStorage()

        sharedTextStorage.delegate = textTracker

        // Top (Primary) Layout Manager & Container
        let topLM = FixedLineLayoutManager()
        sharedTextStorage.addLayoutManager(topLM)
        let topContainer = NSTextContainer(containerSize: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        topContainer.lineFragmentPadding = 2.0
        topContainer.widthTracksTextView = true
        topLM.addTextContainer(topContainer)

        textView = AnzuTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: topContainer)
        configureEditorInstance(textView, isBottomPane: false)

        gutterView.textView = textView
        gutterView.onToggleBookmarkAtLine = { [weak self] lineNo in
            self?.toggleBookmark(atLine: lineNo)
        }

        editorScroll.documentView = textView
        editorScroll.drawsBackground = true
        editorScroll.borderType = .noBorder
        editorScroll.hasVerticalScroller = true
        editorScroll.hasHorizontalScroller = true
        editorScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(editorDidScroll), name: NSView.boundsDidChangeNotification, object: editorScroll.contentView)

        // Bottom (Split) Layout Manager & Container sharing exact same NSTextStorage!
        let botLM = FixedLineLayoutManager()
        sharedTextStorage.addLayoutManager(botLM)
        let botContainer = NSTextContainer(containerSize: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        botContainer.lineFragmentPadding = 2.0
        botContainer.widthTracksTextView = true
        botLM.addTextContainer(botContainer)

        splitTextView = AnzuTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 300), textContainer: botContainer)
        configureEditorInstance(splitTextView, isBottomPane: true)

        splitGutterView.textView = splitTextView
        splitGutterView.onToggleBookmarkAtLine = { [weak self] lineNo in
            self?.toggleBookmark(atLine: lineNo)
        }

        splitEditorScroll.documentView = splitTextView
        splitEditorScroll.drawsBackground = true
        splitEditorScroll.borderType = .noBorder
        splitEditorScroll.hasVerticalScroller = true
        splitEditorScroll.hasHorizontalScroller = true
        splitEditorScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(splitEditorDidScroll), name: NSView.boundsDidChangeNotification, object: splitEditorScroll.contentView)

        splitDividerView.onDragDeltaY = { [weak self] dy in
            guard let self = self, self.splitEditorVisible else { return }
            let panesH = max(120, self.editorScroll.frame.height + self.splitEditorScroll.frame.height)
            let nextRatio = max(0.18, min(0.82, self.splitRatio + (dy / panesH)))
            if nextRatio != self.splitRatio {
                self.splitRatio = nextRatio
                self.layoutAllSubviews()
            }
        }
        splitDividerView.onDoubleClickReset = { [weak self] in
            guard let self = self else { return }
            self.splitRatio = 0.5
            self.layoutAllSubviews()
        }
    }

    private func setupViews() {
        rootView.onLayoutNeeded = { [weak self] in
            self?.layoutAllSubviews()
        }
        window?.contentView = rootView

        tabBar.onSelectTab = { [weak self] idx in self?.selectTab(at: idx) }
        tabBar.onCloseTab = { [weak self] idx in self?.closeTab(at: idx) }
        tabBar.onNewTab = { [weak self] in self?.newTabAction() }
        tabBar.onDetachTab = { [weak self] idx in self?.detachTabToNewWindow(at: idx, atScreenPoint: nil) }
        tabBar.onDetachTabAtScreenPoint = { [weak self] idx, pt in self?.detachTabToNewWindow(at: idx, atScreenPoint: pt) }
        tabBar.onTryDockTabToOtherWindow = { [weak self] idx, pt in self?.tryDockTabToAnotherWindow(at: idx, screenPoint: pt) ?? false }
        tabBar.onMoveTab = { [weak self] fromIdx, toIdx in self?.moveTab(from: fromIdx, to: toIdx) }
        tabBar.onDropFileURLs = { [weak self] urls in self?.openDroppedFileURLs(urls) }
        rootView.onDropFileURLs = { [weak self] urls in self?.openDroppedFileURLs(urls) }
        tabBar.onCloseOtherTabs = { [weak self] idx in self?.closeOtherTabs(keeping: idx) }
        tabBar.onCompareTab = { [weak self] idx in
            guard let self = self, self.tabs.indices.contains(idx), idx != self.activeTabIndex else { return }
            DiffWindowController.comparison.present(comparing: self.tabs[idx], with: self.activeTab)
        }
        tabBar.onCopyFullPathTab = { [weak self] idx in self?.copyFullPathForTab(at: idx) }
        tabBar.onRevealInFinderTab = { [weak self] idx in self?.revealTabInFinder(at: idx) }
        tabBar.onOpenInTerminalTab = { [weak self] idx in self?.openTabFolderInTerminal(at: idx) }
        tabBar.onHoverTip = { [weak self] tip, anchorView in self?.showToolbarHoverBadge(tip: tip, for: anchorView) }
        toolbarStrip.onHoverTip = { [weak self] tip, anchorView in self?.showToolbarHoverBadge(tip: tip, for: anchorView) }
        hoverBadgeView.isHidden = true

        fnKeyBar.onFunctionKey = { [weak self] fnNum in
            self?.executeFunctionKey(fnNum, shift: NSEvent.modifierFlags.contains(.shift))
        }

        cornerBox.boxType = .custom
        cornerBox.borderWidth = 0
        cornerBox.fillColor = NSColor(calibratedRed: 0.92, green: 0.91, blue: 0.88, alpha: 1.0)
        cornerBox.wantsLayer = true
        cornerBox.layer?.masksToBounds = true

        previewDivider.boxType = .separator

        previewTitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        previewTitleLabel.textColor = .labelColor

        viewportSeg.selectedSegment = 0
        viewportSeg.controlSize = .small
        viewportSeg.target = self
        viewportSeg.action = #selector(viewportSegChanged(_:))

        closePreviewBtn.bezelStyle = .recessed
        closePreviewBtn.controlSize = .small
        closePreviewBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        closePreviewBtn.target = self
        closePreviewBtn.action = #selector(togglePreviewAction)

        previewHeader.addSubview(previewTitleLabel)
        previewHeader.addSubview(viewportSeg)
        previewHeader.addSubview(closePreviewBtn)
        previewContainer.addSubview(previewHeader)

        statusBar.wantsLayer = true
        statusBar.layer?.masksToBounds = true
        [statusPosLabel, statusHexLabel, statusProfileLabel].forEach {
            $0.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            $0.textColor = .labelColor
            $0.lineBreakMode = .byTruncatingTail
            statusBar.addSubview($0)
        }
        statusHexLabel.textColor = NSColor(srgbRed: 0.08, green: 0.36, blue: 0.68, alpha: 1.0)

        TextEncodingOption.concreteCases.forEach { encodingPopup.addItem(withTitle: $0.rawValue) }
        encodingPopup.controlSize = .small
        encodingPopup.font = NSFont.systemFont(ofSize: 11)
        encodingPopup.target = self
        encodingPopup.action = #selector(encodingChangedAction)

        [LineEndingOption.crlf, LineEndingOption.lf].forEach { lineEndingPopup.addItem(withTitle: $0.rawValue) }
        lineEndingPopup.controlSize = .small
        lineEndingPopup.font = NSFont.systemFont(ofSize: 11)
        lineEndingPopup.target = self
        lineEndingPopup.action = #selector(lineEndingChangedAction)

        zoomOutBtn.bezelStyle = .inline
        zoomOutBtn.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        zoomOutBtn.toolTip = "縮小 (⌘-)"
        zoomOutBtn.target = self; zoomOutBtn.action = #selector(zoomOutAction)

        zoomResetBtn.bezelStyle = .inline
        zoomResetBtn.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        zoomResetBtn.toolTip = "クリックで100%に戻す (⌘0)"
        zoomResetBtn.target = self; zoomResetBtn.action = #selector(zoomResetAction)

        zoomInBtn.bezelStyle = .inline
        zoomInBtn.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        zoomInBtn.toolTip = "拡大 (⌘+)"
        zoomInBtn.target = self; zoomInBtn.action = #selector(zoomInAction)

        statusBar.addSubview(zoomOutBtn)
        statusBar.addSubview(zoomResetBtn)
        statusBar.addSubview(zoomInBtn)
        statusBar.addSubview(encodingPopup)
        statusBar.addSubview(lineEndingPopup)

        grepProgressBar.isHidden = true
        grepProgressBar.onCancel = { [weak self] in
            guard let self = self, !self.tabs.isEmpty else { return }
            self.grepSessions[self.activeTab.id]?.token?.cancel()
        }
        grepProgressBar.onRerun = { [weak self] in
            guard let self = self, !self.tabs.isEmpty,
                  let sess = self.grepSessions[self.activeTab.id], !sess.snapshot.isRunning else { return }
            self.startStreamingGrep(config: sess.config, doReplace: sess.doReplace, reuseTabIndex: self.activeTabIndex)
        }
        grepProgressBar.onDismiss = { [weak self] in
            guard let self = self, !self.tabs.isEmpty else { return }
            self.grepSessions[self.activeTab.id]?.barDismissed = true
            self.layoutAllSubviews()
        }

        // Add workspace views first, then top chrome on top so nothing can ever paint over the tab bar or toolbar!
        sidebarDivider.isHidden = true
        sidebarDivider.onDragDeltaX = { [weak self] dx in
            guard let self = self, let sidebar = self.folderSidebar else { return }
            PreferencesManager.shared.sidebarWidth = max(140, min(600, sidebar.frame.width + dx))
            self.layoutAllSubviews()
        }
        rootView.addSubview(sidebarDivider)
        rootView.addSubview(grepProgressBar)
        rootView.addSubview(cornerBox)
        rootView.addSubview(rulerView)
        rootView.addSubview(gutterView)
        rootView.addSubview(editorScroll)
        rootView.addSubview(splitDividerView)
        rootView.addSubview(splitGutterView)
        rootView.addSubview(splitEditorScroll)
        rootView.addSubview(previewDivider)
        rootView.addSubview(previewContainer)
        bottomChromeGlass.drawTopSeparator = true
        topChromeGlass.drawBottomSeparator = true
        rootView.addSubview(bottomChromeGlass)
        rootView.addSubview(fnKeyBar)
        rootView.addSubview(statusBar)
        rootView.addSubview(topChromeGlass)
        rootView.addSubview(toolbarStrip)
        rootView.addSubview(tabBar)
        rootView.addSubview(hoverBadgeView)
    }

    /// 左側のファイル一覧を並べ、エディタの左端の位置を返す
    private func layoutSidebar(top: CGFloat, height: CGFloat, windowWidth: CGFloat) -> CGFloat {
        folderSidebar?.isHidden = !sidebarVisible
        sidebarDivider.isHidden = !sidebarVisible
        guard sidebarVisible, let sidebar = folderSidebar else { return 0 }
        // エディタが狭くなりすぎない幅に収める
        let width = floor(max(140, min(PreferencesManager.shared.sidebarWidth, max(140, windowWidth - 320))))
        sidebar.frame = NSRect(x: 0, y: top, width: width, height: height)
        sidebarDivider.frame = NSRect(x: width, y: top, width: 5, height: height)
        return width + 5
    }

    private func layoutAllSubviews() {
        let W = rootView.bounds.width
        let H = rootView.bounds.height
        guard W > 50 && H > 50 else { return }

        let titleTabBarH: CGFloat = 36
        let toolbarH: CGFloat = 38
        let statusH: CGFloat = 25
        let fnH: CGFloat = PreferencesManager.shared.prefs.showFunctionKeyBar ? 24 : 0
        let rulerH: CGFloat = 20
        let totalLineCount = tabs.isEmpty ? 1 : max(1, activeTab.cachedLineCount)
        let digitCount = max(3, String(totalLineCount).count)
        let gutterDigitW = max(6.4, (effectiveFontSize() * 0.84) * 0.62)
        let gutterW: CGFloat = ceil(CGFloat(digitCount) * gutterDigitW + 10.0)

        topChromeGlass.frame = NSRect(x: 0, y: 0, width: W, height: titleTabBarH + toolbarH)
        tabBar.frame = NSRect(x: 0, y: 0, width: W, height: titleTabBarH)
        toolbarStrip.frame = NSRect(x: 0, y: titleTabBarH, width: W, height: toolbarH)

        if let win = window {
            let btns: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for bType in btns {
                if let b = win.standardWindowButton(bType), let superV = b.superview {
                    var f = b.frame
                    f.origin.y = superV.bounds.height - titleTabBarH + floor((titleTabBarH - f.height) * 0.5)
                    b.frame = f
                }
            }
        }

        let bodyTop = titleTabBarH + toolbarH
        let bodyBottom = H - statusH - fnH
        let bodyH = max(40, bodyBottom - bodyTop)

        let previewW: CGFloat = previewVisible ? max(360, floor(W * 0.45)) : 0
        let dividerW: CGFloat = previewVisible ? 1 : 0
        let left = layoutSidebar(top: bodyTop, height: bodyH, windowWidth: W - previewW - dividerW)
        let editorAreaW = max(120, W - left - previewW - dividerW)
        let textScrollW = max(20, editorAreaW - gutterW)

        let activeGrepSession = (!tabs.isEmpty && !csvTableVisible) ? grepSessions[activeTab.id] : nil
        let showGrepBar = (activeGrepSession != nil && !(activeGrepSession?.barDismissed ?? true))
        let grepBarH: CGFloat = showGrepBar ? 29 : 0

        if csvTableVisible {
            grepProgressBar.isHidden = true
            let csvV = ensureCSVTableView()
            csvV.isHidden = false
            csvV.frame = NSRect(x: left, y: bodyTop, width: editorAreaW, height: bodyH)

            cornerBox.isHidden = true
            rulerView.isHidden = true
            gutterView.isHidden = true
            editorScroll.isHidden = true
            splitDividerView.isHidden = true
            splitGutterView.isHidden = true
            splitEditorScroll.isHidden = true
        } else {
            csvTableView?.isHidden = true
            if showGrepBar, let sess = activeGrepSession {
                grepProgressBar.isHidden = false
                grepProgressBar.frame = NSRect(x: left, y: bodyTop, width: editorAreaW, height: grepBarH)
                grepProgressBar.update(with: sess.snapshot)
            } else {
                grepProgressBar.isHidden = true
            }

            let editorBodyTop = bodyTop + grepBarH
            let editorBodyH = max(40, bodyH - grepBarH)

            cornerBox.isHidden = false
            rulerView.isHidden = false
            gutterView.isHidden = false
            editorScroll.isHidden = false

            cornerBox.frame = NSRect(x: left, y: editorBodyTop, width: gutterW, height: rulerH)
            rulerView.frame = NSRect(x: left + gutterW, y: editorBodyTop, width: textScrollW, height: rulerH)

            let panesTopY = editorBodyTop + rulerH
            let panesTotalH = max(40, editorBodyH - rulerH)

            if splitEditorVisible {
                let divH: CGFloat = 6
                let topH = max(42, floor((panesTotalH - divH) * splitRatio))
                let botY = panesTopY + topH + divH
                let botH = max(42, panesTotalH - topH - divH)

                gutterView.frame = NSRect(x: left, y: panesTopY, width: gutterW, height: topH)
                editorScroll.frame = NSRect(x: left + gutterW, y: panesTopY, width: textScrollW, height: topH)

                splitDividerView.isHidden = false
                splitGutterView.isHidden = false
                splitEditorScroll.isHidden = false
                splitDividerView.frame = NSRect(x: left, y: panesTopY + topH, width: editorAreaW, height: divH)
                splitGutterView.frame = NSRect(x: left, y: botY, width: gutterW, height: botH)
                splitEditorScroll.frame = NSRect(x: left + gutterW, y: botY, width: textScrollW, height: botH)
            } else {
                gutterView.frame = NSRect(x: left, y: panesTopY, width: gutterW, height: panesTotalH)
                editorScroll.frame = NSRect(x: left + gutterW, y: panesTopY, width: textScrollW, height: panesTotalH)
                splitDividerView.isHidden = true
                splitGutterView.isHidden = true
                splitEditorScroll.isHidden = true
            }
        }

        previewDivider.isHidden = !previewVisible
        previewContainer.isHidden = !previewVisible
        if previewVisible {
            let wv = ensureWebView()
            previewDivider.frame = NSRect(x: left + editorAreaW, y: bodyTop, width: 1, height: bodyH)
            previewContainer.frame = NSRect(x: left + editorAreaW + 1, y: bodyTop, width: previewW, height: bodyH)
            let hdrH: CGFloat = 28
            previewHeader.frame = NSRect(x: 0, y: 0, width: previewW, height: hdrH)
            previewTitleLabel.frame = NSRect(x: 8, y: 6, width: max(80, previewW - 255), height: 16)
            viewportSeg.frame = NSRect(x: max(10, previewW - 242), y: 4, width: 126, height: 20)
            closePreviewBtn.frame = NSRect(x: max(10, previewW - 110), y: 4, width: 102, height: 20)
            wv.frame = NSRect(x: 0, y: hdrH, width: previewW, height: max(20, bodyH - hdrH))
        }

        bottomChromeGlass.frame = NSRect(x: 0, y: H - statusH - fnH, width: W, height: statusH + fnH)
        fnKeyBar.isHidden = (fnH == 0)
        if fnH > 0 {
            fnKeyBar.frame = NSRect(x: 0, y: H - statusH - fnH, width: W, height: fnH)
        }

        statusBar.frame = NSRect(x: 0, y: H - statusH, width: W, height: statusH)
        statusPosLabel.frame = NSRect(x: 10, y: 4, width: 175, height: 17)
        statusHexLabel.frame = NSRect(x: 190, y: 4, width: 155, height: 17)
        statusProfileLabel.frame = NSRect(x: 350, y: 4, width: max(80, W - 710), height: 17)
        zoomOutBtn.frame = NSRect(x: max(10, W - 348), y: 3, width: 22, height: 19)
        zoomResetBtn.frame = NSRect(x: max(10, W - 324), y: 3, width: 52, height: 19)
        zoomInBtn.frame = NSRect(x: max(10, W - 270), y: 3, width: 22, height: 19)
        encodingPopup.frame = NSRect(x: max(10, W - 238), y: 3, width: 132, height: 19)
        lineEndingPopup.frame = NSRect(x: max(10, W - 98), y: 3, width: 88, height: 19)
        if !hoverBadgeView.isHidden, let anchor = hoverAnchorView, !hoverBadgeView.tipString.isEmpty {
            positionHoverBadge(tip: hoverBadgeView.tipString, for: anchor)
        }
    }

    // MARK: - Function Key Dispatcher (F1 - F12)
    private func executeFunctionKey(_ fnNum: Int, shift: Bool) {
        switch fnNum {
        case 1: openOutlineAction()
        case 2: shift ? prevBookmarkAction() : nextBookmarkAction()
        case 3: shift ? findPrevShortcutAction() : findNextShortcutAction()
        case 4: togglePreviewAction()
        case 5: refreshHighlightingAndPreview()
        case 6: toLowerAction()
        case 7: toUpperAction()
        case 8: shift ? toFullWidthAction() : toHalfWidthAction()
        case 9: shift ? sortDescAction() : sortAscAction()
        case 10: mergeDuplicatesAction()
        case 11: openGrepPanelAction()
        case 12:
            let ed = currentEditor
            if activeTab.isGrepResult && !ed.string.isEmpty {
                handleGrepJumpIfApplicable(in: ed)
            } else {
                openJumpToLineDialogAction()
            }
        default: break
        }
    }

    // MARK: - Context Menu Action Dispatcher (v3.17)
    private func handleEditorContextAction(_ action: EditorContextAction) {
        switch action {
        case .grepSelectedWordImmediate:
            grepSelectedWordImmediateAction()
        case .grepSelectedWordDialog:
            openGrepWithWordOrSelectionAction()
        case .toggleBookmark:
            toggleCurrentLineBookmarkAction()
        case .jumpToLine:
            openJumpToLineDialogAction()
        case .duplicateLine:
            duplicateLineAction()
        case .moveLineUp:
            moveLineUpAction()
        case .moveLineDown:
            moveLineDownAction()
        case .deleteLine:
            deleteLineAction()
        case .indentLines:
            indentLinesAction()
        case .outdentLines:
            outdentLinesAction()
        case .insertTimestamp:
            insertTimestampAction()
        case .toHalfWidth:
            toHalfWidthAction()
        case .toFullWidth:
            toFullWidthAction()
        case .alignCSVSpaces:
            alignCSVSpacesAction()
        case .alignCSVTabs:
            alignCSVTabsAction()
        case .formatJSONPretty:
            formatJSONPrettyAction()
        case .formatJSONMinify:
            formatJSONMinifyAction()
        case .urlEncode:
            urlEncodeAction()
        case .urlDecode:
            urlDecodeAction()
        case .base64Encode:
            base64EncodeAction()
        case .base64Decode:
            base64DecodeAction()
        case .toggleCSVTableView:
            toggleCSVTableViewAction()
        }
    }

    // MARK: - Tab Operations
    var activeTab: DocumentTab { tabs[activeTabIndex] }

    private func applyWindowChromeColors() {
        PreferencesManager.shared.syncAppAppearance()
        let prefs = PreferencesManager.shared.prefs
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        let targetApp = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window?.appearance = targetApp
        let editorBg = prefs.spec(for: .text).bg.nsColor
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : editorBg
        editorScroll.drawsBackground = true
        editorScroll.backgroundColor = editorBg
        splitEditorScroll.drawsBackground = true
        splitEditorScroll.backgroundColor = editorBg
        topChromeGlass.isHidden = !glassOn
        topChromeGlass.refreshGlass()
        bottomChromeGlass.isHidden = !glassOn
        bottomChromeGlass.refreshGlass()

        cornerBox.fillColor = prefs.spec(for: .ruler).bg.nsColor
        previewHeader.wantsLayer = true
        previewHeader.layer?.backgroundColor = (isDark
            ? NSColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0)
            : NSColor(calibratedWhite: 0.94, alpha: 1.0)).cgColor
        previewTitleLabel.textColor = isDark ? NSColor(calibratedWhite: 0.90, alpha: 1.0) : .labelColor

        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = glassOn
            ? NSColor.clear.cgColor
            : (isDark
                ? NSColor(srgbRed: 0.105, green: 0.114, blue: 0.140, alpha: 1.0)
                : NSColor(calibratedWhite: 0.94, alpha: 1.0)).cgColor

        let statusTextCol = isDark ? NSColor(calibratedWhite: 0.88, alpha: 1.0) : .labelColor
        statusPosLabel.textColor = statusTextCol
        statusProfileLabel.textColor = statusTextCol
        statusHexLabel.textColor = isDark
            ? NSColor(srgbRed: 0.42, green: 0.78, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.36, blue: 0.68, alpha: 1.0)

        tabBar.needsDisplay = true
        toolbarStrip.refreshAllButtonTints()
        toolbarStrip.needsDisplay = true
        hoverBadgeView.needsDisplay = true
        fnKeyBar.needsDisplay = true
        rulerView.needsDisplay = true
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        splitDividerView.needsDisplay = true
        if !grepProgressBar.isHidden, !tabs.isEmpty, let sess = grepSessions[activeTab.id] {
            grepProgressBar.update(with: sess.snapshot)
        }
        if csvTableVisible, !tabs.isEmpty {
            csvTableView?.applyThemeAndFont(fontSize: effectiveFontSize(), rainbowCSV: activeTab.rainbowCSV)
        }
    }

    @objc func toggleDarkModeAction() {
        PreferencesManager.shared.toggleDarkMode()
    }

    /// v3.25.4: 今表示しているタブのカーソルとスクロール位置を覚えておき、戻ってきたときに復元する
    func rememberViewState() {
        guard let shown = textView.activeTab else { return }
        shown.savedSelection = textView.selectedRange()
        shown.savedScrollOrigin = editorScroll.contentView.bounds.origin
    }

    /// v3.27.0: 前回のタブを並べる。新しく作ったウィンドウに対して 1 回だけ呼ぶ
    func restoreTabs(_ restored: [DocumentTab], activeIndex: Int) {
        // 最初から置いてある空のタブを、閉じるアニメーションなしで取り除く
        tabBar.reload(tabs: [], activeIndex: 0, animated: false)
        tabs = restored
        selectTab(at: activeIndex)
        for (index, tab) in tabs.enumerated() where tab.isTailFollowEnabled {
            startTailMonitoring(for: tab)
            pollTailForTab(at: index, forceScrollBottom: true)
        }
    }

    func selectTab(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        rememberViewState()
        textView.activeTab?.detachFromEditor()
        activeTabIndex = index
        let tab = tabs[index]
        let prefs = PreferencesManager.shared.prefs

        if let prof = prefs.profile(for: tab.fileURL) {
            tab.activeProfileName = prof.profileName
            tab.rainbowCSV = prof.rainbowCSV
            if !previewInitializedTabIDs.contains(tab.id) {
                previewInitializedTabIDs.insert(tab.id)
                if prof.autoOpenPreview {
                    previewOpenTabIDs.insert(tab.id)
                }
            }
        } else if !tab.isGrepResult {
            tab.activeProfileName = "共通"
            previewInitializedTabIDs.insert(tab.id)
        }
        if !csvInitializedTabIDs.contains(tab.id) {
            csvInitializedTabIDs.insert(tab.id)
            if PreferencesManager.shared.autoOpenCSVViewer,
               let ext = tab.fileURL?.pathExtension.lowercased(),
               (ext == "csv" || ext == "tsv"),
               !tab.text.isEmpty {
                csvOpenTabIDs.insert(tab.id)
            }
        }
        csvTableVisible = csvOpenTabIDs.contains(tab.id)
        previewVisible = previewOpenTabIDs.contains(tab.id)
        splitEditorVisible = splitOpenTabIDs.contains(tab.id)
        if !splitEditorVisible { isBottomSplitFocused = false }

        let fontSize = effectiveFontSize()
        let font = NSFont(name: prefs.fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let tabW = max(2, prefs.profile(for: tab.fileURL)?.tabWidth ?? 4)

        // v3.28.0: 前のタブの本文に新しいフォントなどを適用しても捨てるだけなので、先に空にする
        textView.string = ""
        for tv in [textView!, splitTextView!] {
            tv.applyEditorFont(font)
            tv.activeTab = tab
            let ps = NSMutableParagraphStyle()
            ps.tabStops = []
            ps.defaultTabInterval = CGFloat(tabW) * tv.unitCharWidth()
            tv.defaultParagraphStyle = ps
            tv.applyColorSpecs()
        }

        gutterView.activeTab = tab
        splitGutterView.activeTab = tab
        applyWindowChromeColors()
        rulerView.leftInset = textView.textOriginLeftX()
        rulerView.charWidth = textView.unitCharWidth()
        rulerView.needsDisplay = true
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true

        applyWrapMode(tab.wrapLines)
        textView.string = tab.text
        encodingPopup.selectItem(withTitle: tab.encoding.rawValue)
        lineEndingPopup.selectItem(withTitle: (tab.lineEnding == .lf ? LineEndingOption.lf : LineEndingOption.crlf).rawValue)

        layoutAllSubviews()
        refreshHighlightingOnly(isFreshText: true)
        if previewVisible { refreshPreview() }
        if csvTableVisible {
            ensureCSVTableView().loadDocument(
                text: tab.text,
                fileURL: tab.fileURL,
                lineEnding: tab.lineEnding,
                rainbowCSV: tab.rainbowCSV,
                fontSize: effectiveFontSize()
            )
        }
        tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
        tabBar.needsLayout = true
        updateToolbarToggleHighlights()
        restoreSelectionAndScroll(of: tab)
        currentEditor.notifyCursor()

        let pathInfo = tab.fileURL?.path ?? tab.title
        window?.title = "\(tab.isDirty ? "* " : "")\(pathInfo) — Anzu Editor"
        if !csvTableVisible {
            window?.makeFirstResponder(currentEditor)
        }
        if sidebarVisible {
            folderSidebar?.refreshAppearance()
            folderSidebar?.reveal(tab.fileURL)
        }
        NotificationCenter.default.post(name: .anzuActiveTabChanged, object: nil)
    }

    /// v3.25.4: タブに覚えておいたカーソルとスクロール位置を復元する (本文の長さに合わせて切り詰める)
    private func restoreSelectionAndScroll(of tab: DocumentTab) {
        let len = (textView.string as NSString).length
        let sel = tab.savedSelection ?? NSRange(location: 0, length: 0)
        let loc = min(max(0, sel.location), len)
        let selLen = min(max(0, sel.length), len - loc)
        textView.setSelectedRange(NSRange(location: loc, length: selLen))
        let origin = tab.savedScrollOrigin ?? .zero
        let clipH = editorScroll.contentView.bounds.height
        // 戻り先までのレイアウトを先に済ませておく (まだレイアウトされていないと手前で止まってしまうため)
        if origin.y > 0, let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: tc.size.width, height: origin.y + clipH), in: tc)
        }
        editorScroll.contentView.scroll(to: NSPoint(x: max(0, origin.x), y: max(0, origin.y)))
        editorScroll.reflectScrolledClipView(editorScroll.contentView)
    }

    // MARK: - Per-tab Undo (v3.25.4)
    /// 取り消し履歴をタブごとに分ける。テキストビューは全タブで共有しているため、
    /// 共通の履歴のままだと別のタブの本文に取り消しが適用されてしまう。
    func undoManager(for view: NSTextView) -> UndoManager? {
        if let tab = (view as? AnzuTextView)?.activeTab { return tab.undoManager }
        return tabs.isEmpty ? nil : activeTab.undoManager
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        return tabs.isEmpty ? nil : activeTab.undoManager
    }

    func confirmCanCloseTab(at index: Int) -> Bool {
        guard index >= 0 && index < tabs.count else { return true }
        let tab = tabs[index]
        guard tab.isDirty else { return true }

        selectTab(at: index)
        let alert = NSAlert()
        alert.messageText = "「\(tab.title)」の変更内容を保存しますか？"
        alert.informativeText = "保存せずに閉じると、変更した内容は失われます。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "保存しない")
        alert.addButton(withTitle: "キャンセル")

        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn {
            return saveTabSynchronously(tab)
        } else if resp == .alertSecondButtonReturn {
            return true
        } else {
            return false
        }
    }

    func confirmSaveAllDirtyTabsBeforeClosing() -> Bool {
        for i in 0..<tabs.count {
            if tabs[i].isDirty {
                if !confirmCanCloseTab(at: i) {
                    return false
                }
            }
        }
        return true
    }

    func closeTab(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        guard confirmCanCloseTab(at: index) else { return }
        forceRemoveTabWithoutPrompt(at: index)
    }

    private func forceRemoveTabWithoutPrompt(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        let removedTab = tabs[index]
        cancelGrepSession(forTabID: removedTab.id)
        stopTailMonitoring(forTabID: removedTab.id)
        previewOpenTabIDs.remove(removedTab.id)
        previewInitializedTabIDs.remove(removedTab.id)
        splitOpenTabIDs.remove(removedTab.id)
        csvOpenTabIDs.remove(removedTab.id)
        csvInitializedTabIDs.remove(removedTab.id)
        tabs.remove(at: index)
        if tabs.isEmpty {
            let fresh = DocumentTab(title: "(無題1)")
            fresh.markSaved()
            tabs.append(fresh)
        }
        selectTab(at: min(activeTabIndex, tabs.count - 1))
    }

    private func closeOtherTabs(keeping index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        let keepTab = tabs[index]
        for i in (0..<tabs.count).reversed() where i != index {
            if !confirmCanCloseTab(at: i) { return }
            stopTailMonitoring(forTabID: tabs[i].id)
        }
        tabs = [keepTab]
        selectTab(at: 0)
    }

    func tabBarScreenRect() -> NSRect? {
        guard let win = window else { return nil }
        let rectInWin = tabBar.convert(tabBar.bounds, to: nil)
        return win.convertToScreen(rectInWin).insetBy(dx: -8, dy: -16)
    }

    func receiveDockedTab(_ incoming: DocumentTab, atScreenPoint screenPt: NSPoint) {
        incoming.discardUndoHistoryForWindowMove()
        if incoming.isTailFollowEnabled {
            startTailMonitoring(for: incoming)
        }
        if hasSingleUntouchedEmptyTab {
            let oldID = tabs[0].id
            stopTailMonitoring(forTabID: oldID)
            previewOpenTabIDs.remove(oldID)
            previewInitializedTabIDs.remove(oldID)
            splitOpenTabIDs.remove(oldID)
            csvOpenTabIDs.remove(oldID)
            csvInitializedTabIDs.remove(oldID)
            tabs[0] = incoming
            selectTab(at: 0)
        } else {
            tabs.append(incoming)
            selectTab(at: tabs.count - 1)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func tryDockTabToAnotherWindow(at index: Int, screenPoint: NSPoint) -> Bool {
        guard index >= 0 && index < tabs.count,
              let targetWC = AppDelegate.shared?.findDockTargetWindow(excluding: self, atScreenPoint: screenPoint) else {
            return false
        }
        let moving = tabs.remove(at: index)
        stopTailMonitoring(forTabID: moving.id)
        previewOpenTabIDs.remove(moving.id)
        previewInitializedTabIDs.remove(moving.id)
        splitOpenTabIDs.remove(moving.id)
        csvOpenTabIDs.remove(moving.id)
        csvInitializedTabIDs.remove(moving.id)
        targetWC.receiveDockedTab(moving, atScreenPoint: screenPoint)

        if tabs.isEmpty {
            window?.close()
        } else {
            selectTab(at: min(activeTabIndex, tabs.count - 1))
        }
        return true
    }

    private func moveTab(from fromIdx: Int, to toIdx: Int) {
        guard fromIdx != toIdx,
              fromIdx >= 0 && fromIdx < tabs.count,
              toIdx >= 0 && toIdx < tabs.count else { return }
        let currentActiveID = activeTab.id
        let item = tabs.remove(at: fromIdx)
        tabs.insert(item, at: toIdx)
        if let newActiveIdx = tabs.firstIndex(where: { $0.id == currentActiveID }) {
            activeTabIndex = newActiveIdx
        }
        tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
    }

    private func detachTabToNewWindow(at index: Int, atScreenPoint screenPt: NSPoint?) {
        guard tabs.count > 1, index >= 0 && index < tabs.count else { return }
        let moving = tabs.remove(at: index)
        stopTailMonitoring(forTabID: moving.id)
        selectTab(at: min(activeTabIndex, tabs.count - 1))
        AppDelegate.shared?.createWindow(with: moving, atScreenTopLeft: screenPt)
    }

    // MARK: - Tab File Path / Finder / Terminal Utilities (v3.17)
    private func copyFullPathForTab(at index: Int) {
        guard index >= 0 && index < tabs.count, let url = tabs[index].fileURL else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    private func revealTabInFinder(at index: Int) {
        guard index >= 0 && index < tabs.count, let url = tabs[index].fileURL else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func openTabFolderInTerminal(at index: Int) {
        guard index >= 0 && index < tabs.count, let url = tabs[index].fileURL else { NSSound.beep(); return }
        let folderPath = url.deletingLastPathComponent().path
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", "Terminal", folderPath]
        try? proc.run()
    }

    @objc func copyCurrentFilePathAction() { copyFullPathForTab(at: activeTabIndex) }
    @objc func revealCurrentFileInFinderAction() { revealTabInFinder(at: activeTabIndex) }
    @objc func openCurrentFolderInTerminalAction() { openTabFolderInTerminal(at: activeTabIndex) }



    private func applyWrapMode(_ wrap: Bool) {
        for (tv, sc) in [(textView!, editorScroll), (splitTextView!, splitEditorScroll)] {
            guard let tc = tv.textContainer else { continue }
            if wrap {
                tc.widthTracksTextView = true
                tc.containerSize = NSSize(width: max(200, sc.contentSize.width), height: CGFloat.greatestFiniteMagnitude)
                tv.isHorizontallyResizable = false
            } else {
                tc.widthTracksTextView = false
                tc.containerSize = NSSize(width: 24_000, height: CGFloat.greatestFiniteMagnitude)
                tv.isHorizontallyResizable = true
            }
            tv.needsDisplay = true
        }
    }

    func textDidChange(_ notification: Notification) { syncEditorToActiveTab() }

    private func syncEditorToActiveTab() {
        guard !tabs.isEmpty else { return }
        activeTab.noteEdited(in: sharedTextStorage, lineCount: textTracker.lineIndex.lineCount)
        if let detected = textTracker.lineIndex.lineEnding {
            activeTab.lineEnding = detected
            if activeTab.lineEnding != .mixed {
                lineEndingPopup.selectItem(withTitle: activeTab.lineEnding.rawValue)
            }
        }
        refreshAfterEdit()
        if csvTableVisible {
            csvTableView?.loadDocument(
                text: activeTab.text,
                fileURL: activeTab.fileURL,
                lineEnding: activeTab.lineEnding,
                rainbowCSV: activeTab.rainbowCSV,
                fontSize: effectiveFontSize()
            )
        }
        layoutAllSubviews()
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        textView.needsDisplay = true
        if splitEditorVisible { splitTextView.needsDisplay = true }
        let pathInfo = activeTab.fileURL?.path ?? activeTab.title
        let newTitle = "\(activeTab.isDirty ? "* " : "")\(pathInfo) — Anzu Editor"
        if window?.title != newTitle {
            tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
            window?.title = newTitle
        }
    }

    /// 入力のたびに呼ばれる。変わった行だけをその場で色付けし、時間のかかる処理は入力が落ち着いてから行う
    private func refreshAfterEdit() {
        guard let edited = textTracker.takePendingRange() else { return }
        let highlighted = SyntaxHighlighter.highlightEdited(
            textStorage: sharedTextStorage,
            editedRange: edited,
            fileURL: activeTab.fileURL,
            rainbowCSV: activeTab.rainbowCSV,
            selectedRange: currentEditor.selectedRange(),
            fontSizeOverride: effectiveFontSize()
        )
        let previewIsSlow = previewVisible && sharedTextStorage.length > 200_000
        if previewVisible && !previewIsSlow { refreshPreview() }
        deferredRefreshTimer?.invalidate()
        deferredRefreshTimer = nil
        if !highlighted || previewIsSlow {
            deferredRefreshTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                guard let self = self, !self.tabs.isEmpty else { return }
                if !highlighted {
                    SyntaxHighlighter.highlightMultiline(
                        textStorage: self.sharedTextStorage,
                        fileURL: self.activeTab.fileURL,
                        rainbowCSV: self.activeTab.rainbowCSV,
                        selectedRange: self.currentEditor.selectedRange(),
                        fontSizeOverride: self.effectiveFontSize()
                    )
                }
                if previewIsSlow && self.previewVisible { self.refreshPreview() }
            }
        }
    }

    private func refreshHighlightingOnly(isFreshText: Bool = false) {
        guard let storage = sharedTextStorage else { return }
        _ = textTracker.takePendingRange()
        let rainbow = RainbowColumns(fileURL: activeTab.fileURL, enabled: activeTab.rainbowCSV)
        for case let tv? in [textView, splitTextView] {
            (tv.layoutManager as? FixedLineLayoutManager)?.rainbow = rainbow
            tv.needsDisplay = true
        }
        SyntaxHighlighter.highlight(
            textStorage: storage,
            fileURL: activeTab.fileURL,
            rainbowCSV: activeTab.rainbowCSV,
            selectedRange: currentEditor.selectedRange(),
            fontSizeOverride: effectiveFontSize(),
            isFreshText: isFreshText
        )
    }

    private func refreshCursorHighlightingOnly() {
        guard let storage = sharedTextStorage else { return }
        SyntaxHighlighter.updateCursorOverlays(
            textStorage: storage,
            selectedRange: currentEditor.selectedRange(),
            fontSizeOverride: effectiveFontSize()
        )
    }

    private func refreshHighlightingAndPreview() {
        refreshHighlightingOnly()
        if previewVisible { refreshPreview() }
    }

    private func refreshPreview() {
        let html = PreviewRenderer.renderHTML(for: activeTab.text, fileURL: activeTab.fileURL, mobileWidth: previewMobileMode)
        ensureWebView().loadHTMLString(html, baseURL: activeTab.fileURL?.deletingLastPathComponent())
    }

    @objc private func editorDidScroll() {
        let bounds = editorScroll.contentView.bounds
        if !splitEditorVisible || !isBottomSplitFocused {
            rulerView.horizontalOffset = bounds.origin.x
        }
        gutterView.needsDisplay = true
        if previewVisible, let wv = webView, let docView = editorScroll.documentView {
            let maxScroll = max(1, docView.bounds.height - bounds.height)
            let ratio = min(1.0, max(0.0, bounds.origin.y / maxScroll))
            wv.evaluateJavaScript("window.scrollTo(0, (document.body.scrollHeight - window.innerHeight) * \(ratio));", completionHandler: nil)
        }
    }

    @objc private func splitEditorDidScroll() {
        let bounds = splitEditorScroll.contentView.bounds
        if splitEditorVisible && isBottomSplitFocused {
            rulerView.horizontalOffset = bounds.origin.x
        }
        splitGutterView.needsDisplay = true
    }

    private func updateStatusBar(line: Int, col: Int, selCount: Int, hexInfo: String) {
        let macroTag = KeyMacroEngine.shared.isRecording ? " [●マクロ記録中]" : ""
        let splitTag = (splitEditorVisible && !csvTableVisible) ? (isBottomSplitFocused ? " [2分割:下]" : " [2分割:上]") : ""
        let csvTag = csvTableVisible ? " [CSV表モード]" : ""
        let tailTag = activeTab.isTailFollowEnabled ? " [TAIL追従中]" : ""
        let modeStr = csvTableVisible ? "表編集" : (currentEditor.boxModeEnabled ? "矩形" : "挿入")
        statusPosLabel.stringValue = String(format: "%4d行 %3d桁 (選択:%d)", line, col, selCount)
        statusHexLabel.stringValue = hexInfo
        statusProfileLabel.stringValue = "タイプ:\(activeTab.activeProfileName) | マーク:\(activeTab.bookmarkedLines.count)行 | \(modeStr)\(csvTag)\(splitTag)\(tailTag)\(macroTag)"
    }

    // MARK: - Split View & Log Tail-Follow (tail -f) (v3.17)
    @objc func toggleSplitEditorAction() {
        guard !tabs.isEmpty else { return }
        splitEditorVisible.toggle()
        if splitEditorVisible {
            splitOpenTabIDs.insert(activeTab.id)
            layoutAllSubviews()
            applyWrapMode(activeTab.wrapLines)
            let topOrigin = editorScroll.contentView.bounds.origin
            splitEditorScroll.contentView.scroll(to: topOrigin)
            splitEditorScroll.reflectScrolledClipView(splitEditorScroll.contentView)
            splitTextView.setSelectedRange(textView.selectedRange())
            if activeTab.isTailFollowEnabled {
                let endPos = (splitTextView.string as NSString).length
                let endRange = NSRange(location: endPos, length: 0)
                splitTextView.setSelectedRange(endRange)
                splitTextView.scrollRangeToVisible(endRange)
            }
            splitGutterView.needsDisplay = true
            splitTextView.needsDisplay = true
        } else {
            splitOpenTabIDs.remove(activeTab.id)
            isBottomSplitFocused = false
            layoutAllSubviews()
            window?.makeFirstResponder(textView)
        }
        updateToolbarToggleHighlights()
        currentEditor.notifyCursor()
    }

    @objc func toggleTailFollowAction() {
        guard !tabs.isEmpty else { return }
        let tab = activeTab
        guard tab.fileURL != nil else {
            NSSound.beep()
            let a = NSAlert()
            a.messageText = "ログ追従 (tail -f) は保存済みファイルで使用できます"
            a.informativeText = "ログファイル等のディスク上のファイルを開いてから実行してください。"
            a.runModal()
            return
        }

        if !tab.isTailFollowEnabled && tab.isDirty {
            let a = NSAlert()
            a.messageText = "未保存の編集を破棄してログ追従 (tail -f) を開始しますか？"
            a.addButton(withTitle: "開始する")
            a.addButton(withTitle: "キャンセル")
            if a.runModal() != .alertFirstButtonReturn { return }
        }

        tab.isTailFollowEnabled.toggle()
        if tab.isTailFollowEnabled {
            startTailMonitoring(for: tab)
            pollTailForTab(at: activeTabIndex, forceScrollBottom: true)
        } else {
            stopTailMonitoring(forTabID: tab.id)
        }
        tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
        updateToolbarToggleHighlights()
        currentEditor.notifyCursor()
    }

    private func startTailMonitoring(for tab: DocumentTab) {
        stopTailMonitoring(forTabID: tab.id, keepTimerCheck: true)
        if let url = tab.fileURL {
            let fd = open(url.path, O_EVTONLY)
            if fd >= 0 {
                let src = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: [.write, .extend, .attrib, .rename, .delete],
                    queue: .main
                )
                let tabID = tab.id
                src.setEventHandler { [weak self] in
                    guard let self = self,
                          let idx = self.tabs.firstIndex(where: { $0.id == tabID }),
                          self.tabs[idx].isTailFollowEnabled else { return }
                    let flags = src.data
                    if flags.contains(.rename) || flags.contains(.delete) {
                        // Log rotated: reopen descriptor after brief delay
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                            guard let self = self,
                                  let rIdx = self.tabs.firstIndex(where: { $0.id == tabID }),
                                  self.tabs[rIdx].isTailFollowEnabled else { return }
                            self.startTailMonitoring(for: self.tabs[rIdx])
                            self.pollTailForTab(at: rIdx, forceScrollBottom: false)
                        }
                    } else {
                        self.pollTailForTab(at: idx, forceScrollBottom: false)
                    }
                }
                src.setCancelHandler {
                    Darwin.close(fd)
                }
                tailWatchSources[tab.id] = src
                src.resume()
            }
        }
        ensureTailPollingTimer()
    }

    private func stopTailMonitoring(forTabID tabID: UUID, keepTimerCheck: Bool = false) {
        if let src = tailWatchSources.removeValue(forKey: tabID) {
            src.cancel()
        }
        if !keepTimerCheck {
            ensureTailPollingTimer()
        }
    }

    private func stopAllTailMonitoring() {
        for (_, src) in tailWatchSources {
            src.cancel()
        }
        tailWatchSources.removeAll()
        tailTimer?.invalidate()
        tailTimer = nil
    }

    private func ensureTailPollingTimer() {
        let anyTail = tabs.contains(where: { $0.isTailFollowEnabled })
        if anyTail && tailTimer == nil {
            tailTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.pollAllTailTabs()
            }
        } else if !anyTail {
            tailTimer?.invalidate()
            tailTimer = nil
        }
    }

    private func pollAllTailTabs() {
        for i in 0..<tabs.count where tabs[i].isTailFollowEnabled {
            pollTailForTab(at: i, forceScrollBottom: false)
        }
    }

    private func pollTailForTab(at index: Int, forceScrollBottom: Bool) {
        guard index >= 0 && index < tabs.count else { return }
        let tab = tabs[index]
        guard let url = tab.fileURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return }

        let diskSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let diskMod = attrs[.modificationDate] as? Date
        let sizeChanged = (diskSize != tab.lastTailFileSize)
        let modChanged: Bool = {
            guard let dm = diskMod, let km = tab.lastKnownModDate else { return diskMod != nil }
            return dm.timeIntervalSince(km) > 0.05
        }()

        guard forceScrollBottom || sizeChanged || modChanged else { return }

        // v3.25.1: 追従中に手で編集した内容がある場合は、ディスクの内容で黙って上書きしない
        if tab.isDirty && !forceScrollBottom { return }

        let maxTailBytes: UInt64 = 8_000_000
        var rawData: Data?
        var isPartial = false
        if diskSize > maxTailBytes, let fh = try? FileHandle(forReadingFrom: url) {
            defer { try? fh.close() }
            try? fh.seek(toOffset: diskSize - maxTailBytes)
            rawData = try? fh.readToEnd()
            isPartial = true
        } else {
            rawData = try? Data(contentsOf: url)
        }
        guard let data = rawData else { return }

        // 途中から読んだ場合は先頭の文字が欠けて判別を誤りやすいので、今の文字コードのまま読む
        let (decoded, enc) = TextEncodingOption.decode(data: data, forced: isPartial ? tab.encoding : .autoDetect)
        let changedText = (decoded != tab.text)
        if changedText { tab.undoManager.removeAllActions() }
        tab.text = decoded
        tab.encoding = enc
        tab.lineEnding = LineEndingOption.detect(in: decoded)
        tab.isPartialContent = isPartial
        tab.markSaved()

        guard index == activeTabIndex else { return }

        let savedTopScroll = editorScroll.contentView.bounds.origin
        if changedText {
            textView.string = decoded
            refreshHighlightingAndPreview()
            layoutAllSubviews()
        }

        let endRange = NSRange(location: (textView.string as NSString).length, length: 0)
        if splitEditorVisible {
            // Preserve top pane scroll so user can inspect earlier lines while bottom pane follows tail -f!
            editorScroll.contentView.scroll(to: savedTopScroll)
            editorScroll.reflectScrolledClipView(editorScroll.contentView)
            splitTextView.setSelectedRange(endRange)
            splitTextView.scrollRangeToVisible(endRange)
        } else {
            textView.setSelectedRange(endRange)
            textView.scrollRangeToVisible(endRange)
        }
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        currentEditor.notifyCursor()
    }

    // MARK: - Sakura-Style Line Editing Menu Actions (v3.17)
    @objc func duplicateLineAction() { currentEditor.duplicateSelectedLines() }
    @objc func moveLineUpAction() { currentEditor.moveSelectedLines(up: true) }
    @objc func moveLineDownAction() { currentEditor.moveSelectedLines(up: false) }
    @objc func deleteLineAction() { currentEditor.deleteSelectedLines() }
    @objc func indentLinesAction() { currentEditor.indentSelectedLines(outdent: false) }
    @objc func outdentLinesAction() { currentEditor.indentSelectedLines(outdent: true) }
    @objc func toggleCommentAction() { currentEditor.toggleCommentOnSelectedLines() }
    @objc func toggleAutoIndentAction() { PreferencesManager.shared.autoIndentsNewline.toggle() }
    @objc func insertTimestampAction() { currentEditor.insertCurrentTimestamp(isoFormat: false) }
    @objc func insertISOTimestampAction() { currentEditor.insertCurrentTimestamp(isoFormat: true) }

    // MARK: - Bookmarks
    private func toggleBookmark(atLine lineNo: Int) {
        if activeTab.bookmarkedLines.contains(lineNo) {
            activeTab.bookmarkedLines.remove(lineNo)
        } else {
            activeTab.bookmarkedLines.insert(lineNo)
        }
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        textView.needsDisplay = true
        splitTextView.needsDisplay = true
        currentEditor.notifyCursor()
    }

    @objc func toggleCurrentLineBookmarkAction() { toggleBookmark(atLine: currentEditor.currentCursorLineAndColumn().line) }

    @objc func nextBookmarkAction() {
        let sorted = activeTab.bookmarkedLines.sorted()
        guard !sorted.isEmpty else { NSSound.beep(); return }
        let cur = currentEditor.currentCursorLineAndColumn().line
        jumpToLineNumber(sorted.first(where: { $0 > cur }) ?? sorted.first!)
    }

    @objc func prevBookmarkAction() {
        let sorted = activeTab.bookmarkedLines.sorted()
        guard !sorted.isEmpty else { NSSound.beep(); return }
        let cur = currentEditor.currentCursorLineAndColumn().line
        jumpToLineNumber(sorted.last(where: { $0 < cur }) ?? sorted.last!)
    }

    @objc func clearBookmarksAction() {
        activeTab.bookmarkedLines.removeAll()
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        textView.needsDisplay = true
        splitTextView.needsDisplay = true
        currentEditor.notifyCursor()
    }

    @objc func extractBookmarkedLinesAction() {
        let marks = activeTab.bookmarkedLines.sorted()
        guard !marks.isEmpty else {
            NSSound.beep()
            let a = NSAlert(); a.messageText = "ブックマーク(検索マーク)された行がありません"; a.informativeText = "行番号クリック、または検索窓の「該当行マーク」で行をマークしてから実行してください。"; a.runModal()
            return
        }
        let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
        let lines = textView.string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var extracted: [String] = []
        for ln in marks where ln >= 1 && ln <= lines.count {
            extracted.append(lines[ln - 1])
        }
        let newTab = DocumentTab(
            title: "抽出_\(activeTab.title)",
            fileURL: nil,
            text: extracted.joined(separator: sep),
            encoding: activeTab.encoding,
            lineEnding: activeTab.lineEnding
        )
        tabs.append(newTab)
        selectTab(at: tabs.count - 1)
    }

    @objc func deleteBookmarkedLinesAction() {
        let marks = activeTab.bookmarkedLines
        guard !marks.isEmpty else { NSSound.beep(); return }
        let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
        let lines = textView.string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var kept: [String] = []
        for (i, line) in lines.enumerated() where !marks.contains(i + 1) {
            kept.append(line)
        }
        activeTab.bookmarkedLines.removeAll()
        currentEditor.replaceAllPreservingUndo(kept.joined(separator: sep))
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        currentEditor.notifyCursor()
    }

    @objc func keepOnlyBookmarkedLinesAction() {
        let marks = activeTab.bookmarkedLines
        guard !marks.isEmpty else { NSSound.beep(); return }
        let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
        let lines = textView.string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var kept: [String] = []
        for (i, line) in lines.enumerated() where marks.contains(i + 1) {
            kept.append(line)
        }
        activeTab.bookmarkedLines = Set(1...max(1, kept.count))
        currentEditor.replaceAllPreservingUndo(kept.joined(separator: sep))
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        currentEditor.notifyCursor()
    }

    func bookmarkAllSearchHits() -> Int {
        let lines = SearchEngine.matchingLineNumbers(in: textView.string, config: SearchState.shared.config)
        activeTab.bookmarkedLines.formUnion(lines)
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        textView.needsDisplay = true
        splitTextView.needsDisplay = true
        currentEditor.notifyCursor()
        return lines.count
    }

    // MARK: - Key Macro & Outline
    @objc func toggleMacroRecordAction() {
        _ = KeyMacroEngine.shared.toggleRecording()
        currentEditor.notifyCursor()
    }

    @objc func playMacroAction() {
        guard !KeyMacroEngine.shared.isRecording, !KeyMacroEngine.shared.steps.isEmpty else {
            NSSound.beep(); return
        }
        currentEditor.replayMacroSteps(KeyMacroEngine.shared.steps)
    }

    @objc func openOutlineAction() {
        let ext = activeTab.fileURL?.pathExtension ?? "md"
        OutlineWindowController.shared.presentAndRefresh(text: activeTab.text, ext: ext)
    }

    @objc func showUnsavedChangesAction() {
        DiffWindowController.shared.present()
    }

    @objc func compareFilesAction() {
        guard !tabs.isEmpty else { return }
        DiffWindowController.comparison.present(comparing: nil, with: activeTab)
    }

    @objc func openDevUtilityAction() {
        let ed = currentEditor
        let sel = ed.selectedRange()
        let str = sel.length > 0 ? (ed.string as NSString).substring(with: sel) : nil
        DevUtilityWindowController.shared.present(tool: nil, initialInput: str)
    }

    // MARK: - Search / Replace / Grep
    @objc func openFindPanelAction() {
        if csvTableVisible, let csvV = csvTableView {
            csvV.focusFilterBar()
            return
        }
        let ed = currentEditor
        let sel = ed.selectedRange()
        let str = sel.length > 0 ? (ed.string as NSString).substring(with: sel) : nil
        SearchCenterWindowController.shared.present(tab: .find, initialQuery: str)
    }

    @objc func openReplacePanelAction() {
        let ed = currentEditor
        let sel = ed.selectedRange()
        let str = sel.length > 0 ? (ed.string as NSString).substring(with: sel) : nil
        SearchCenterWindowController.shared.present(tab: .replace, initialQuery: str)
    }

    @objc func openGrepPanelAction() {
        let ed = currentEditor
        let sel = ed.selectedRange()
        let str = sel.length > 0 ? (ed.string as NSString).substring(with: sel) : nil
        SearchCenterWindowController.shared.present(tab: .grep, initialQuery: str, currentFolder: activeTab.fileURL?.deletingLastPathComponent().path)
    }

    @objc func openGrepWithWordOrSelectionAction() {
        let word = currentEditor.wordOrSelectionForLookup()
        SearchCenterWindowController.shared.present(
            tab: .grep,
            initialQuery: word.isEmpty ? nil : word,
            currentFolder: activeTab.fileURL?.deletingLastPathComponent().path
        )
    }

    @objc func grepSelectedWordImmediateAction() {
        let word = currentEditor.wordOrSelectionForLookup()
        guard !word.isEmpty else {
            openGrepPanelAction()
            return
        }
        var cfg = SearchState.shared.config
        cfg.query = word
        if let docFolder = activeTab.fileURL?.deletingLastPathComponent().path {
            cfg.grepFolderPath = docFolder
        }
        cfg.grepExcludeDirs = PreferencesManager.shared.prefs.grepExcludeDirs
        SearchState.shared.config = cfg
        PreferencesManager.shared.pushHistory(word, into: \.searchHistory)
        startStreamingGrep(config: cfg, doReplace: false)
    }

    @objc func findNextShortcutAction() {
        if SearchState.shared.config.query.isEmpty { openFindPanelAction() }
        else { _ = performFindStep(forward: true) }
    }

    @objc func findPrevShortcutAction() {
        if SearchState.shared.config.query.isEmpty { openFindPanelAction() }
        else { _ = performFindStep(forward: false) }
    }

    func performFindStep(forward: Bool) -> Bool {
        let ed = currentEditor
        guard let nextRange = SearchEngine.findNext(in: ed.string, from: ed.selectedRange(), forward: forward, config: SearchState.shared.config) else {
            return false
        }
        ed.setSelectedRange(nextRange)
        ed.scrollRangeToVisible(nextRange)
        refreshCursorHighlightingOnly()
        return true
    }

    func countCurrentMatches() -> Int {
        return SearchEngine.allMatches(in: currentEditor.string, config: SearchState.shared.config).count
    }

    func performReplaceSingleAndNext() -> Bool {
        let ed = currentEditor
        let cfg = SearchState.shared.config
        let sel = ed.selectedRange()
        // v3.25.4: 前後の文字を含めて一致を確かめ、その一致に対する置換結果を使う
        if let r = SearchEngine.singleReplacement(in: ed.string, matching: sel, config: cfg) {
            ed.insertText(r.text, replacementRange: r.range)
            syncEditorToActiveTab()
        }
        return performFindStep(forward: true)
    }

    func performReplaceAll() -> Int {
        let ed = currentEditor
        let cfg = SearchState.shared.config
        let range: NSRange? = cfg.selectionOnly && ed.selectedRange().length > 0 ? ed.selectedRange() : nil
        let (newText, count) = SearchEngine.replaceAll(in: ed.string, targetRange: range, config: cfg)
        if count > 0 { ed.replaceAllPreservingUndo(newText) }
        return count
    }

    private func cancelGrepSession(forTabID tabID: UUID) {
        if let sess = grepSessions.removeValue(forKey: tabID) {
            sess.token?.cancel()
        }
    }

    private func cancelAllGrepSessions() {
        for (_, sess) in grepSessions {
            sess.token?.cancel()
        }
        grepSessions.removeAll()
        grepProgressBar.stopSpinner()
    }

    func startStreamingGrep(config: SearchConfiguration, doReplace: Bool, reuseTabIndex: Int? = nil, keepDialogKey: Bool = false) {
        let header = SearchEngine.makeGrepHeader(config: config, doReplace: doReplace)
        let prefixTitle = doReplace ? "Grep置換(\(config.query))" : "Grep(\(config.query))"
        let folderPath = (config.grepFolderPath as NSString).expandingTildeInPath

        let targetTab: DocumentTab
        let targetIndex: Int
        if let rIdx = reuseTabIndex, rIdx >= 0 && rIdx < tabs.count {
            targetTab = tabs[rIdx]
            cancelGrepSession(forTabID: targetTab.id)
            targetTab.undoManager.removeAllActions()
            targetTab.text = header
            targetTab.title = "\(prefixTitle) [走査中]"
            targetTab.isGrepResult = true
            targetTab.markSaved()
            targetIndex = rIdx
        } else {
            let t = DocumentTab(title: "\(prefixTitle) [走査中]", text: header, isGrepResult: true)
            t.markSaved()
            tabs.append(t)
            targetTab = t
            targetIndex = tabs.count - 1
        }

        let token = GrepJobToken()
        let initialSnap = GrepProgressSnapshot(
            isRunning: true,
            isCancelled: false,
            doReplace: doReplace,
            query: config.query,
            rootFolder: folderPath,
            currentRelPath: "フォルダ構造を確認中...",
            latestHitPreview: "",
            inspectedItems: 0,
            scannedFiles: 0,
            matchedFiles: 0,
            totalHits: 0,
            elapsedSeconds: 0
        )
        grepSessions[targetTab.id] = TabGrepSession(
            config: config,
            doReplace: doReplace,
            token: token,
            snapshot: initialSnap,
            barDismissed: false,
            lastTabTitleUpdate: CFAbsoluteTimeGetCurrent()
        )

        // Sync SearchState query so hit words highlight naturally on completion
        SearchState.shared.config.query = config.query

        selectTab(at: targetIndex)
        if keepDialogKey {
            if let searchWin = SearchCenterWindowController.shared.window, searchWin.isVisible {
                window?.order(.below, relativeTo: searchWin.windowNumber)
            }
        } else {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        SearchCenterWindowController.shared.receiveGrepProgress(initialSnap, token: token)

        let tabID = targetTab.id
        SearchEngine.runGrepStreaming(config: config, doReplace: doReplace, token: token) { [weak self] appendedChunk, snap in
            SearchCenterWindowController.shared.receiveGrepProgress(snap, token: token)
            guard let self = self,
                  let tabIdx = self.tabs.firstIndex(where: { $0.id == tabID }) else {
                token.cancel()
                return
            }

            let tab = self.tabs[tabIdx]
            if !appendedChunk.isEmpty {
                tab.text += appendedChunk
                tab.markSaved()
            }

            let now = CFAbsoluteTimeGetCurrent()
            var shouldReloadTabBar = false
            if var sess = self.grepSessions[tabID] {
                sess.snapshot = snap
                if !snap.isRunning {
                    sess.token = nil
                    tab.title = "\(prefixTitle) (\(snap.totalHits))"
                    shouldReloadTabBar = true
                } else if (now - sess.lastTabTitleUpdate) >= 0.35 {
                    let nextTitle = "\(prefixTitle) [\(snap.totalHits)件]"
                    if tab.title != nextTitle {
                        tab.title = nextTitle
                        shouldReloadTabBar = true
                    }
                    sess.lastTabTitleUpdate = now
                }
                self.grepSessions[tabID] = sess
            }

            if shouldReloadTabBar {
                self.tabBar.reload(tabs: self.tabs, activeIndex: self.activeTabIndex)
            }

            guard self.activeTabIndex == tabIdx else { return }

            self.grepProgressBar.update(with: snap)

            if !appendedChunk.isEmpty, let storage = self.sharedTextStorage {
                let clip = self.editorScroll.contentView
                let docH = self.textView.bounds.height
                let wasAtBottom = (docH <= clip.bounds.height + 12) || (clip.bounds.maxY >= docH - 40)

                let prefs = PreferencesManager.shared.prefs
                let fontSize = self.effectiveFontSize()
                let font = NSFont(name: prefs.fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                let fg = prefs.spec(for: .text).fg.nsColor
                let attrChunk = NSMutableAttributedString(string: appendedChunk, attributes: [
                    .font: font,
                    .foregroundColor: fg
                ])

                let searchSpec = prefs.spec(for: .searchHit)
                if searchSpec.visible && !config.query.isEmpty {
                    let hits = SearchEngine.allMatches(in: appendedChunk, config: config)
                    for r in hits {
                        attrChunk.addAttributes([
                            .backgroundColor: searchSpec.bg.nsColor,
                            .foregroundColor: searchSpec.fg.nsColor
                        ], range: r)
                    }
                }

                storage.beginEditing()
                storage.append(attrChunk)
                storage.endEditing()

                self.gutterView.needsDisplay = true
                if self.splitEditorVisible { self.splitGutterView.needsDisplay = true }

                if wasAtBottom && snap.isRunning {
                    let endLoc = storage.length
                    self.textView.scrollRangeToVisible(NSRange(location: endLoc, length: 0))
                }
            }

            if !snap.isRunning {
                self.layoutAllSubviews()
                self.refreshHighlightingAndPreview()
                self.currentEditor.notifyCursor()
            }
        }
    }

    func openGrepReportTab(title: String, content: String) {
        let t = DocumentTab(title: title, text: content, isGrepResult: true)
        t.markSaved()
        tabs.append(t)
        selectTab(at: tabs.count - 1)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - File I/O & Jump
    @objc func newTabAction() {
        tabs.append(DocumentTab(title: "(無題\(tabs.count + 1))"))
        selectTab(at: tabs.count - 1)
    }

    @objc func closeCurrentTabAction() {
        if tabs.count > 1 { closeTab(at: activeTabIndex) }
        else { window?.performClose(nil) }
    }

    @objc func openDocumentAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls { openFile(url: url, jumpLine: nil) }
        }
    }

    // MARK: - フォルダのファイル一覧

    @objc func openFolderAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "一覧に表示するフォルダを選んでください"
        panel.prompt = "表示"
        panel.directoryURL = folderSidebar?.root?.url ?? activeTab.fileURL?.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { showSidebar(folder: url) }
    }

    @objc func toggleSidebarAction() {
        if sidebarVisible {
            sidebarVisible = false
            PreferencesManager.shared.sidebarVisible = false
            layoutAllSubviews()
            updateToolbarToggleHighlights()
            window?.makeFirstResponder(currentEditor)
        } else if let folder = folderSidebar?.root?.url ?? PreferencesManager.shared.sidebarFolder ?? activeTab.fileURL?.deletingLastPathComponent() {
            showSidebar(folder: folder)
        } else {
            openFolderAction()
        }
    }

    func showSidebar(folder: URL) {
        let sidebar: FolderSidebarView
        if let existing = folderSidebar {
            sidebar = existing
        } else {
            sidebar = FolderSidebarView(frame: .zero)
            sidebar.onOpenFile = { [weak self] url in self?.openFileFromSidebar(url) }
            sidebar.onCompareFile = { [weak self] url in
                guard let self = self else { return }
                DiffWindowController.comparison.present(comparingFile: url, with: self.activeTab)
            }
            sidebar.onChooseFolder = { [weak self] in self?.openFolderAction() }
            sidebar.onClose = { [weak self] in self?.toggleSidebarAction() }
            rootView.addSubview(sidebar, positioned: .below, relativeTo: sidebarDivider)
            folderSidebar = sidebar
        }
        sidebar.refreshAppearance()
        if sidebar.root?.url != folder.standardizedFileURL { sidebar.setFolder(folder) } else { sidebar.refresh() }
        sidebarVisible = true
        PreferencesManager.shared.sidebarFolder = folder
        PreferencesManager.shared.sidebarVisible = true
        layoutAllSubviews()
        updateToolbarToggleHighlights()
        sidebar.reveal(activeTab.fileURL)
    }

    private func openFileFromSidebar(_ url: URL) {
        let alreadyOpen = tabs.contains { $0.fileURL?.standardizedFileURL == url.standardizedFileURL }
        if !alreadyOpen && BinaryCheck.looksBinary(fileAt: url) {
            let a = NSAlert()
            a.messageText = "「\(url.lastPathComponent)」はテキストではないようです"
            a.informativeText = "画像や実行ファイルなどは、開いても文字として読めません。"
            a.addButton(withTitle: "キャンセル")
            a.addButton(withTitle: "Finderで表示")
            a.addButton(withTitle: "このまま開く")
            switch a.runModal() {
            case .alertSecondButtonReturn: NSWorkspace.shared.activateFileViewerSelecting([url]); return
            case .alertThirdButtonReturn: break
            default: return
            }
        }
        openFile(url: url, jumpLine: nil)
    }

    private var hasSingleUntouchedEmptyTab: Bool {
        guard tabs.count == 1 else { return false }
        let t = tabs[0]
        return t.fileURL == nil && t.text.isEmpty && !t.isDirty && !t.isGrepResult
    }

    func openFile(url: URL, jumpLine: Int?) {
        let stdURL = url.standardizedFileURL
        if let idx = tabs.firstIndex(where: { $0.fileURL?.standardizedFileURL == stdURL }) {
            PreferencesManager.shared.pushRecentFile(stdURL)
            selectTab(at: idx)
        } else if let data = try? Data(contentsOf: stdURL) {
            PreferencesManager.shared.pushRecentFile(stdURL)
            let strictOK = TextEncodingOption.decodeStrictForGrep(data: data) != nil
            let (decoded, enc) = TextEncodingOption.decode(data: data)
            let le = LineEndingOption.detect(in: decoded)
            let tab = DocumentTab(title: stdURL.lastPathComponent, fileURL: stdURL, text: decoded, encoding: enc, lineEnding: le)
            if hasSingleUntouchedEmptyTab {
                let oldID = tabs[0].id
                stopTailMonitoring(forTabID: oldID)
                previewOpenTabIDs.remove(oldID)
                previewInitializedTabIDs.remove(oldID)
                splitOpenTabIDs.remove(oldID)
                csvOpenTabIDs.remove(oldID)
                csvInitializedTabIDs.remove(oldID)
                tabs[0] = tab
                selectTab(at: 0)
            } else {
                tabs.append(tab)
                selectTab(at: tabs.count - 1)
            }
            if !strictOK { warnUndecodableFile(name: stdURL.lastPathComponent) }
        } else {
            // v3.25.3: 読み込めなかったとき (権限がない等) に何も起きないのではなく理由を表示する
            NSSound.beep()
            let a = NSAlert()
            a.messageText = "「\(stdURL.lastPathComponent)」を開けませんでした"
            a.informativeText = "ファイルが存在しないか、読み取り権限がありません。"
            a.runModal()
            return
        }
        if let ln = jumpLine, ln > 0 { jumpToLineNumber(ln) }
    }

    /// v3.25.3: 文字コードを判別できず、読めないバイトを「�」に置き換えて表示しているときの警告。
    /// 気づかずに保存すると元のバイトが失われるため、開いた時点で知らせる。
    private func warnUndecodableFile(name: String, encodingLabel: String? = nil) {
        let a = NSAlert()
        a.alertStyle = .warning
        if let label = encodingLabel {
            a.messageText = "「\(name)」は \(label) として正しく読めませんでした"
        } else {
            a.messageText = "「\(name)」の文字コードを判別できませんでした"
        }
        a.informativeText = "読めない部分は「�」で表示しています。このまま保存すると元のデータは失われます。メニューから文字コードを指定して開き直してください。"
        a.runModal()
    }

    func jumpToLineNumber(_ targetLine: Int) {
        let ed = currentEditor
        let nsStr = ed.string as NSString
        var curLine = 1
        var idx = 0
        while idx < nsStr.length && curLine < targetLine {
            idx = NSMaxRange(nsStr.lineRange(for: NSRange(location: idx, length: 0)))
            curLine += 1
        }
        if idx <= nsStr.length {
            let lr = nsStr.lineRange(for: NSRange(location: min(idx, max(0, nsStr.length - 1)), length: 0))
            ed.setSelectedRange(lr)
            ed.scrollRangeToVisible(lr)
        }
    }

    private func handleGrepJumpIfApplicable(in editor: NSTextView) {
        let targets = SearchEngine.grepJumpTargets(
            in: editor.string as NSString,
            at: editor.selectedRange().location,
            isGrepResult: activeTab.isGrepResult
        )
        if let t = targets.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            openFile(url: URL(fileURLWithPath: t.path), jumpLine: t.line)
        }
    }

    func openDroppedFileURLs(_ urls: [URL]) {
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue { showSidebar(folder: u) } else { openFile(url: u, jumpLine: nil) }
        }
    }

    func checkExternalFileModifications() {
        guard !isCheckingExternalChanges, !SessionController.shared.isRestoring else { return }
        isCheckingExternalChanges = true
        defer { isCheckingExternalChanges = false }

        let fm = FileManager.default
        for (idx, tab) in tabs.enumerated() {
            if tab.isTailFollowEnabled {
                pollTailForTab(at: idx, forceScrollBottom: false)
                continue
            }
            guard let url = tab.fileURL else { continue }
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let diskMod = attrs[.modificationDate] as? Date else {
                // v3.25.4: ファイルが外部で削除・移動されたときは 1 回だけ知らせる (以前は何も表示しなかった)
                if !fm.fileExists(atPath: url.path) && !tab.missingOnDiskNotified {
                    tab.missingOnDiskNotified = true
                    let a = NSAlert()
                    a.alertStyle = .warning
                    a.messageText = "「\(tab.title)」がディスク上から削除されたか、移動されました"
                    a.informativeText = "タブの内容はそのまま残っています。保存すると元の場所 (\(url.path)) にファイルを作り直します。"
                    a.runModal()
                }
                continue
            }
            tab.missingOnDiskNotified = false

            if let known = tab.lastKnownModDate, diskMod.timeIntervalSince(known) > 0.5 {
                tab.lastKnownModDate = diskMod
                guard let diskData = try? Data(contentsOf: url) else { continue }
                let (diskText, _) = TextEncodingOption.decode(data: diskData, forced: tab.encoding)
                if diskText == tab.text {
                    tab.markSaved()
                    continue
                }

                let a = NSAlert()
                a.messageText = "「\(tab.title)」が外部で更新されました"
                a.informativeText = tab.isDirty
                    ? "このタブには未保存の編集もあります。ディスク上の最新ファイルで再読み込みしますか？"
                    : "ディスク上の最新の内容で再読み込みしますか？"
                let reloadButton = a.addButton(withTitle: "再読み込み")
                let keepButton = a.addButton(withTitle: "現在の内容を維持")
                if tab.isDirty {
                    // v3.27.0: 未保存の編集があるときは、Return で編集を失わないようにする
                    reloadButton.keyEquivalent = ""
                    keepButton.keyEquivalent = "\r"
                }
                if a.runModal() == .alertFirstButtonReturn {
                    // v3.25.4: 文字コードを指定して開き直したタブは、その文字コードのまま読み直す
                    reloadTabFromDisk(at: idx, forcedEncoding: tab.encodingChosenByUser ? tab.encoding : .autoDetect)
                }
            }
        }
    }

    func reloadTabFromDisk(at index: Int, forcedEncoding: TextEncodingOption) {
        guard index >= 0 && index < tabs.count, let url = tabs[index].fileURL,
              let data = try? Data(contentsOf: url) else {
            NSSound.beep()
            return
        }
        let tab = tabs[index]
        let strictOK = TextEncodingOption.decodeStrictForGrep(data: data, forced: forcedEncoding) != nil
        let (decoded, enc) = TextEncodingOption.decode(data: data, forced: forcedEncoding)
        tab.undoManager.removeAllActions()
        tab.text = decoded
        tab.encoding = enc
        tab.encodingChosenByUser = (forcedEncoding != .autoDetect)
        tab.missingOnDiskNotified = false
        tab.lineEnding = LineEndingOption.detect(in: decoded)
        tab.isPartialContent = false
        tab.markSaved()
        if index == activeTabIndex {
            selectTab(at: index)
        } else {
            tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
        }
        if !strictOK {
            warnUndecodableFile(name: tab.title, encodingLabel: forcedEncoding == .autoDetect ? nil : forcedEncoding.rawValue)
        }
    }

    @objc func reloadCurrentFileAction() {
        guard activeTab.fileURL != nil else { NSSound.beep(); return }
        if activeTab.isDirty {
            let a = NSAlert()
            a.messageText = "未保存の編集を破棄してディスクから再読み込みしますか？"
            a.addButton(withTitle: "再読み込み")
            a.addButton(withTitle: "キャンセル")
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        reloadTabFromDisk(at: activeTabIndex, forcedEncoding: .autoDetect)
    }

    @objc func reopenWithUTF8Action() { reopenActiveTab(with: .utf8) }
    @objc func reopenWithShiftJISAction() { reopenActiveTab(with: .shiftJIS) }
    @objc func reopenWithEUCJPAction() { reopenActiveTab(with: .eucJP) }
    @objc func reopenWithJISAction() { reopenActiveTab(with: .iso2022JP) }

    private func reopenActiveTab(with encoding: TextEncodingOption) {
        guard activeTab.fileURL != nil else {
            let a = NSAlert()
            a.messageText = "まだファイルとして保存されていません"
            a.informativeText = "ディスク上のファイルを開いているタブで文字コード指定の開き直しが使えます。"
            a.runModal()
            return
        }
        if activeTab.isDirty {
            let a = NSAlert()
            a.messageText = "未保存の変更を破棄して「\(encoding.rawValue)」で開き直しますか？"
            a.addButton(withTitle: "開き直す")
            a.addButton(withTitle: "キャンセル")
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        reloadTabFromDisk(at: activeTabIndex, forcedEncoding: encoding)
    }

    @objc func openJumpToLineDialogAction() {
        let ed = currentEditor
        let totalLines = max(1, ed.string.unicodeScalars.reduce(1) { $1.value == 0x0A ? $0 + 1 : $0 })
        let curLine = ed.currentCursorLineAndColumn().line

        let alert = NSAlert()
        alert.messageText = "指定行へジャンプ (1 〜 \(totalLines) 行)"
        alert.informativeText = "移動先の行番号を入力してください:"
        alert.addButton(withTitle: "ジャンプ")
        alert.addButton(withTitle: "キャンセル")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        input.stringValue = "\(curLine)"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            let target = max(1, min(totalLines, Int(input.stringValue.trimmingCharacters(in: .whitespaces)) ?? curLine))
            jumpToLineNumber(target)
        }
    }

    @discardableResult
    func saveTabSynchronously(_ tab: DocumentTab) -> Bool {
        if let url = tab.fileURL {
            return writeTab(tab, to: url) && !tab.isDirty
        } else {
            let p = NSSavePanel()
            let base = tab.title.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            p.nameFieldStringValue = base.contains(".") ? base : (base + ".txt")
            if p.runModal() == .OK, let url = p.url {
                // v3.25.1: 書き込みに成功したときだけファイルの紐付けを更新する
                guard writeTab(tab, to: url) else { return false }
                tab.fileURL = url
                tab.title = url.lastPathComponent
                tab.markSaved()
                if let idx = tabs.firstIndex(where: { $0.id == tab.id }), idx == activeTabIndex {
                    selectTab(at: activeTabIndex)
                } else {
                    tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
                }
                return !tab.isDirty
            }
            return false
        }
    }

    @objc func saveDocumentAction() {
        saveTabSynchronously(activeTab)
    }

    @objc func saveDocumentAsAction() {
        let p = NSSavePanel()
        let base = activeTab.title.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        p.nameFieldStringValue = base.contains(".") ? base : (base + ".txt")
        if p.runModal() == .OK, let url = p.url {
            let tab = activeTab
            guard writeTab(tab, to: url) else { return }
            tab.fileURL = url
            tab.title = url.lastPathComponent
            tab.isPartialContent = false
            tab.markSaved()
            selectTab(at: activeTabIndex)
        }
    }

    // MARK: - Print & PDF Export
    private func makePrintDocument() -> PrintDocument {
        let prefs = PreferencesManager.shared.prefs
        return PrintDocument(
            text: currentEditor.string,
            title: activeTab.title,
            fontName: prefs.fontName,
            tabWidth: prefs.profile(for: activeTab.fileURL)?.tabWidth ?? 4
        )
    }

    @objc func printDocumentAction() {
        guard let win = window else { return }
        makePrintDocument().makePrintOperation(info: PrintDocument.makePrintInfo())
            .runModal(for: win, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc func exportPDFAction() {
        let document = makePrintDocument()
        let options = PrintOptionsController()
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        let base = document.title.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        p.nameFieldStringValue = (base as NSString).deletingPathExtension + ".pdf"
        p.accessoryView = options.view
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let data = document.pdfData(info: PrintDocument.makePrintInfo(), showLineNumbers: options.showLineNumbers) else {
            showSaveErrorAlert(title: "PDFを書き出せませんでした", detail: "PDFの作成に失敗しました。")
            return
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            showSaveErrorAlert(title: "PDFを書き出せませんでした", detail: "\(url.path)\n\(error.localizedDescription)")
        }
    }

    private func showSaveErrorAlert(title: String, detail: String) {
        NSSound.beep()
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = title
        a.informativeText = detail
        a.runModal()
    }

    /// v3.25.1: 書き込みに成功したときだけ true を返し、保存済み (markSaved) にする。
    /// 以前は `try?` でエラーを捨てていたため、保存に失敗しても未保存マークが消えていた。
    @discardableResult
    private func writeTab(_ tab: DocumentTab, to url: URL) -> Bool {
        // tail -f で末尾だけ読み込んでいるタブを保存すると、ファイルの先頭が消えてしまうため拒否する
        if tab.isPartialContent && tab.fileURL?.standardizedFileURL == url.standardizedFileURL {
            showSaveErrorAlert(
                title: "このタブはファイルの末尾だけを表示しています",
                detail: "ログ追従 (tail -f) 中の大きなファイルは末尾のみを読み込んでいるため、上書き保存するとファイルの先頭が失われます。保存が必要な場合は、ログ追従を止めてファイルを開き直してください。"
            )
            return false
        }

        // 改行コード: 「混在」はステータスバーの表示どおり CRLF として保存する (以前は LF になっていた)
        let lf = tab.text.replacingOccurrences(of: "\r\n", with: "\n")
        let finalStr = (tab.lineEnding == .lf) ? lf : lf.replacingOccurrences(of: "\n", with: "\r\n")

        var saveEncoding = tab.encoding
        var data = saveEncoding.encode(string: finalStr)
        if data == nil {
            // 選択中の文字コードで表せない文字 (絵文字など) がある。黙って「?」にせず、利用者に選んでもらう
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "「\(saveEncoding.rawValue)」で表せない文字が含まれています"
            a.informativeText = "このまま保存すると一部の文字が失われるため、保存を中止しました。UTF-8 で保存しますか？"
            a.addButton(withTitle: "UTF-8 で保存")
            a.addButton(withTitle: "キャンセル")
            guard a.runModal() == .alertFirstButtonReturn else { return false }
            saveEncoding = .utf8
            data = saveEncoding.encode(string: finalStr)
        }
        guard let outData = data else {
            showSaveErrorAlert(title: "保存できませんでした", detail: "文字コードの変換に失敗しました。")
            return false
        }

        // v3.25.4: シンボリックリンクはリンク先に書き込む (一時ファイル経由の保存でリンクが普通のファイルに置き換わらないように)。
        // また、元のファイルの権限 (chmod +x など) を保存後に戻す
        let fm = FileManager.default
        let writeURL = url.resolvingSymlinksInPath()
        let originalPermissions = (try? fm.attributesOfItem(atPath: writeURL.path))?[.posixPermissions] as? NSNumber

        if PreferencesManager.shared.prefs.createBackupOnSave, fm.fileExists(atPath: writeURL.path) {
            let bak = url.appendingPathExtension("bak")
            do {
                if fm.fileExists(atPath: bak.path) {
                    try fm.removeItem(at: bak)
                }
                try fm.copyItem(at: writeURL, to: bak)
            } catch {
                showSaveErrorAlert(
                    title: "バックアップ (.bak) を作成できなかったため、保存を中止しました",
                    detail: error.localizedDescription
                )
                return false
            }
        }

        do {
            try outData.write(to: writeURL, options: .atomic)
        } catch {
            showSaveErrorAlert(title: "「\(url.lastPathComponent)」を保存できませんでした", detail: error.localizedDescription)
            return false
        }
        if let perms = originalPermissions {
            try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: writeURL.path)
        }
        tab.missingOnDiskNotified = false

        PreferencesManager.shared.pushRecentFile(url)
        tab.encoding = saveEncoding
        if tab.text != finalStr {
            // 画面上のテキストも保存した内容 (改行コード変換後) にそろえる。
            // v3.25.4: 以前は textView.string を丸ごと差し替えていたため、取り消し履歴の位置がずれ、
            // カーソルも行頭に飛んでいた。取り消しできる編集として置き換え、カーソルとスクロール位置を保つ
            if let idx = tabs.firstIndex(where: { $0.id == tab.id }), idx == activeTabIndex {
                let oldNS = textView.string as NSString
                let sel = textView.selectedRange()
                let origin = editorScroll.contentView.bounds.origin
                let useLF = (tab.lineEnding == .lf)
                func mappedLocation(_ loc: Int) -> Int {
                    let prefix = oldNS.substring(to: min(max(0, loc), oldNS.length)).replacingOccurrences(of: "\r\n", with: "\n")
                    let converted = useLF ? prefix : prefix.replacingOccurrences(of: "\n", with: "\r\n")
                    return (converted as NSString).length
                }
                let newStart = mappedLocation(sel.location)
                let newEnd = mappedLocation(NSMaxRange(sel))
                textView.breakUndoCoalescing()
                textView.replaceAllPreservingUndo(finalStr)
                textView.undoManager?.setActionName("改行コードの統一")
                textView.breakUndoCoalescing()
                tab.text = finalStr
                let len = (finalStr as NSString).length
                let loc = min(newStart, len)
                textView.setSelectedRange(NSRange(location: loc, length: max(0, min(newEnd, len) - loc)))
                editorScroll.contentView.scroll(to: origin)
                editorScroll.reflectScrolledClipView(editorScroll.contentView)
                refreshHighlightingAndPreview()
            } else {
                // 表示していないタブは本文だけ差し替えるので、そのタブの取り消し履歴は使えなくなる
                tab.text = finalStr
                tab.undoManager.removeAllActions()
            }
        }
        tab.markSaved()
        if let idx = tabs.firstIndex(where: { $0.id == tab.id }), idx == activeTabIndex {
            encodingPopup.selectItem(withTitle: saveEncoding.rawValue)
        }
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        tabBar.reload(tabs: tabs, activeIndex: activeTabIndex)
        window?.title = "\(url.path) — Anzu Editor"
        // 保存した直後に落ちても、保存前の控えが復元されないようにする
        SessionController.shared.saveIfChanged()
        return true
    }

    // MARK: - Zoom Controls (50% - 300%)
    private func effectiveFontSize() -> CGFloat {
        let base = PreferencesManager.shared.prefs.fontSize
        return max(8.0, min(42.0, round(base * zoomScale * 2.0) / 2.0))
    }

    private func adjustZoom(by delta: CGFloat) {
        let next = max(0.5, min(3.0, round((zoomScale + delta) * 10.0) / 10.0))
        guard next != zoomScale else { return }
        zoomScale = next
        applyZoomState()
    }

    private func applyZoomState() {
        let prefs = PreferencesManager.shared.prefs
        let sz = effectiveFontSize()
        let font = NSFont(name: prefs.fontName, size: sz) ?? NSFont.monospacedSystemFont(ofSize: sz, weight: .regular)
        let tabW = max(2, prefs.profile(for: activeTab.fileURL)?.tabWidth ?? 4)
        for tv in [textView!, splitTextView!] {
            tv.applyEditorFont(font)
            let ps = NSMutableParagraphStyle()
            ps.tabStops = []
            ps.defaultTabInterval = CGFloat(tabW) * tv.unitCharWidth()
            tv.defaultParagraphStyle = ps
        }
        rulerView.charWidth = textView.unitCharWidth()
        zoomResetBtn.title = "\(Int(round(zoomScale * 100)))%"
        if #available(macOS 11.0, *) {
            webView?.pageZoom = zoomScale
        }
        if csvTableVisible {
            csvTableView?.applyThemeAndFont(fontSize: sz, rainbowCSV: activeTab.rainbowCSV)
        }
        rulerView.leftInset = textView.textOriginLeftX()
        layoutAllSubviews()
        refreshHighlightingOnly()
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
        }
        if splitEditorVisible, let sLM = splitTextView.layoutManager, let sTC = splitTextView.textContainer {
            sLM.ensureLayout(for: sTC)
        }
        currentEditor.notifyCursor()
        rulerView.needsDisplay = true
        gutterView.needsDisplay = true
        splitGutterView.needsDisplay = true
        textView.needsDisplay = true
        splitTextView.needsDisplay = true
    }

    @objc func zoomInAction() { adjustZoom(by: 0.1) }
    @objc func zoomOutAction() { adjustZoom(by: -0.1) }
    @objc func zoomResetAction() {
        zoomScale = 1.0
        applyZoomState()
    }

    @objc func toggleBoxModeAction() {
        let next = !currentEditor.boxModeEnabled
        textView.boxModeEnabled = next
        splitTextView.boxModeEnabled = next
        updateToolbarToggleHighlights()
        currentEditor.notifyCursor()
    }

    @objc func toggleWrapAction() {
        activeTab.wrapLines.toggle()
        applyWrapMode(activeTab.wrapLines)
        updateToolbarToggleHighlights()
    }

    @objc func toggleAutoLinkURLsAction() {
        PreferencesManager.shared.autoLinkURLs.toggle()
    }

    @objc func toggleSingleClickURLAction() {
        PreferencesManager.shared.singleClickOpensURL.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutoLinkURLsAction) {
            menuItem.state = PreferencesManager.shared.autoLinkURLs ? .on : .off
            return true
        } else if menuItem.action == #selector(toggleSingleClickURLAction) {
            menuItem.state = PreferencesManager.shared.singleClickOpensURL ? .on : .off
            menuItem.isEnabled = PreferencesManager.shared.autoLinkURLs
            return true
        } else if menuItem.action == #selector(toggleAutoIndentAction) {
            menuItem.state = PreferencesManager.shared.autoIndentsNewline ? .on : .off
            return true
        } else if menuItem.action == #selector(toggleSidebarAction) {
            menuItem.state = sidebarVisible ? .on : .off
            return true
        } else if menuItem.action == #selector(toggleWrapAction) {
            menuItem.state = (!tabs.isEmpty && activeTab.wrapLines) ? .on : .off
            return true
        } else if menuItem.action == #selector(toggleCSVTableViewAction) {
            menuItem.state = csvTableVisible ? .on : .off
            return true
        } else if menuItem.action == #selector(togglePreviewAction) {
            menuItem.state = previewVisible ? .on : .off
            return true
        }
        return true
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto", "ftp"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    @objc func toggleCSVTableViewAction() {
        guard !tabs.isEmpty else { return }
        csvTableVisible.toggle()
        csvInitializedTabIDs.insert(activeTab.id)
        if csvTableVisible {
            csvOpenTabIDs.insert(activeTab.id)
            layoutAllSubviews()
            ensureCSVTableView().loadDocument(
                text: activeTab.text,
                fileURL: activeTab.fileURL,
                lineEnding: activeTab.lineEnding,
                rainbowCSV: activeTab.rainbowCSV,
                fontSize: effectiveFontSize(),
                forceReload: true
            )
        } else {
            csvOpenTabIDs.remove(activeTab.id)
            layoutAllSubviews()
            window?.makeFirstResponder(currentEditor)
        }
        updateToolbarToggleHighlights()
        currentEditor.notifyCursor()
    }

    @objc func togglePreviewAction() {
        previewVisible.toggle()
        if !tabs.isEmpty {
            previewInitializedTabIDs.insert(activeTab.id)
            if previewVisible {
                previewOpenTabIDs.insert(activeTab.id)
            } else {
                previewOpenTabIDs.remove(activeTab.id)
            }
        }
        layoutAllSubviews()
        if previewVisible {
            refreshHighlightingAndPreview()
        }
        updateToolbarToggleHighlights()
    }

    @objc private func viewportSegChanged(_ sender: NSSegmentedControl) {
        previewMobileMode = (sender.selectedSegment == 1)
        refreshHighlightingAndPreview()
    }

    @objc func openPreferencesAction() { AppDelegate.shared?.showPreferences() }

    @objc private func encodingChangedAction() {
        guard let t = encodingPopup.selectedItem?.title, let enc = TextEncodingOption(rawValue: t) else { return }
        let prevEnc = activeTab.encoding
        guard enc != prevEnc else { return }

        if activeTab.fileURL != nil {
            let a = NSAlert()
            a.messageText = "文字コード「\(enc.rawValue)」の適用方法"
            a.informativeText = "文字化け解消のためにファイルを読み直しますか？それとも保存時の文字コードを変更しますか？"
            a.addButton(withTitle: "この文字コードで開き直す (文字化け解消)")
            a.addButton(withTitle: "保存時の文字コードを変更")
            a.addButton(withTitle: "キャンセル")
            let r = a.runModal()
            if r == .alertFirstButtonReturn {
                reloadTabFromDisk(at: activeTabIndex, forcedEncoding: enc)
            } else if r == .alertSecondButtonReturn {
                activeTab.encoding = enc
            } else {
                encodingPopup.selectItem(withTitle: prevEnc.rawValue)
            }
        } else {
            activeTab.encoding = enc
        }
    }

    @objc private func lineEndingChangedAction() {
        guard let t = lineEndingPopup.selectedItem?.title, let le = LineEndingOption(rawValue: t) else { return }
        activeTab.lineEnding = le
        let ed = currentEditor
        let cur = ed.string
        if !cur.isEmpty {
            let lfOnly = cur.replacingOccurrences(of: "\r\n", with: "\n")
            let converted = (le == .crlf) ? lfOnly.replacingOccurrences(of: "\n", with: "\r\n") : lfOnly
            if converted != cur {
                let selLoc = min(ed.selectedRange().location, (converted as NSString).length)
                ed.replaceAllPreservingUndo(converted)
                ed.setSelectedRange(NSRange(location: selLoc, length: 0))
            }
        }
        textView.needsDisplay = true
        splitTextView.needsDisplay = true
        ed.notifyCursor()
    }

    @objc private func onPrefsChanged() {
        rebuildToolbarButtons()
        selectTab(at: activeTabIndex)
    }

    @objc private func onSearchHighlightChanged() { refreshHighlightingOnly() }

    // MARK: - Text Transforms & CSV/TSV Alignment
    private func transformSelectionOrAll(_ block: (String) -> String) {
        let ed = currentEditor
        let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
        let r = ed.selectedRange()
        if r.length > 0 {
            let sub = (ed.string as NSString).substring(with: r)
            let res = block(sub).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: sep)
            ed.insertText(res, replacementRange: r)
        } else {
            let res = block(ed.string).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: sep)
            ed.replaceAllPreservingUndo(res)
        }
        syncEditorToActiveTab()
    }

    @objc func sortAscAction() { transformSelectionOrAll { TextTransformTools.sortLines($0, ascending: true) } }
    @objc func sortDescAction() { transformSelectionOrAll { TextTransformTools.sortLines($0, ascending: false) } }
    @objc func mergeDuplicatesAction() { transformSelectionOrAll { TextTransformTools.removeDuplicateLines($0) } }
    @objc func trimTrailingAction() { transformSelectionOrAll { TextTransformTools.trimTrailingSpaces($0) } }

    @objc func alignCSVSpacesAction() {
        let ext = activeTab.fileURL?.pathExtension ?? ""
        let tabW = PreferencesManager.shared.prefs.profile(for: activeTab.fileURL)?.tabWidth ?? 4
        transformSelectionOrAll { src in
            let delim = TextTransformTools.detectDelimiter(in: src, fileExtension: ext)
            return TextTransformTools.alignDelimitedColumns(src, delimiter: delim, useTabs: false, tabWidth: tabW)
        }
    }

    @objc func alignCSVTabsAction() {
        let ext = activeTab.fileURL?.pathExtension ?? ""
        let tabW = PreferencesManager.shared.prefs.profile(for: activeTab.fileURL)?.tabWidth ?? 4
        transformSelectionOrAll { src in
            let delim = TextTransformTools.detectDelimiter(in: src, fileExtension: ext)
            return TextTransformTools.alignDelimitedColumns(src, delimiter: delim, useTabs: true, tabWidth: tabW)
        }
    }

    @objc func compactCSVColumnsAction() {
        let ext = activeTab.fileURL?.pathExtension ?? ""
        transformSelectionOrAll { src in
            let delim = TextTransformTools.detectDelimiter(in: src, fileExtension: ext)
            return TextTransformTools.compactDelimitedColumns(src, delimiter: delim)
        }
    }

    @objc func toHalfWidthAction() {
        if KeyMacroEngine.shared.isRecording { KeyMacroEngine.shared.record(.toHalfWidth) }
        transformSelectionOrAll { TextTransformTools.toHalfWidth($0) }
    }
    @objc func toFullWidthAction() {
        if KeyMacroEngine.shared.isRecording { KeyMacroEngine.shared.record(.toFullWidth) }
        transformSelectionOrAll { TextTransformTools.toFullWidth($0) }
    }
    @objc func toUpperAction() {
        if KeyMacroEngine.shared.isRecording { KeyMacroEngine.shared.record(.toUpper) }
        transformSelectionOrAll { $0.uppercased() }
    }
    @objc func toLowerAction() {
        if KeyMacroEngine.shared.isRecording { KeyMacroEngine.shared.record(.toLower) }
        transformSelectionOrAll { $0.lowercased() }
    }

    @objc func formatJSONPrettyAction() {
        let ed = currentEditor
        let r = ed.selectedRange()
        let src = r.length > 0 ? (ed.string as NSString).substring(with: r) : ed.string
        switch TextTransformTools.formatJSON(src, pretty: true) {
        case .success(let formatted):
            let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
            let normalized = formatted.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: sep)
            if r.length > 0 { ed.insertText(normalized, replacementRange: r) }
            else { ed.replaceAllPreservingUndo(normalized) }
            syncEditorToActiveTab()
        case .failure(let err):
            NSSound.beep()
            let a = NSAlert(); a.messageText = "JSON整形エラー"; a.informativeText = err.localizedDescription; a.runModal()
        }
    }

    @objc func formatJSONMinifyAction() {
        let ed = currentEditor
        let r = ed.selectedRange()
        let src = r.length > 0 ? (ed.string as NSString).substring(with: r) : ed.string
        switch TextTransformTools.formatJSON(src, pretty: false) {
        case .success(let minified):
            if r.length > 0 { ed.insertText(minified, replacementRange: r) }
            else { ed.replaceAllPreservingUndo(minified) }
            syncEditorToActiveTab()
        case .failure(let err):
            NSSound.beep()
            let a = NSAlert(); a.messageText = "JSON圧縮エラー"; a.informativeText = err.localizedDescription; a.runModal()
        }
    }

    @objc func urlEncodeAction() { transformSelectionOrAll { TextTransformTools.urlEncode($0) } }
    @objc func urlDecodeAction() { transformSelectionOrAll { TextTransformTools.urlDecode($0) } }
    @objc func base64EncodeAction() { transformSelectionOrAll { TextTransformTools.base64Encode($0) } }
    @objc func base64DecodeAction() {
        let ed = currentEditor
        let r = ed.selectedRange()
        let src = r.length > 0 ? (ed.string as NSString).substring(with: r) : ed.string
        if let decoded = TextTransformTools.base64Decode(src) {
            let sep = (activeTab.lineEnding == .lf) ? "\n" : "\r\n"
            let normalized = decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: sep)
            if r.length > 0 { ed.insertText(normalized, replacementRange: r) }
            else { ed.replaceAllPreservingUndo(normalized) }
            syncEditorToActiveTab()
        } else {
            NSSound.beep()
            let a = NSAlert(); a.messageText = "Base64デコード失敗"; a.informativeText = "有効なUTF-8文字列としてデコードできませんでした。"; a.runModal()
        }
    }
}
