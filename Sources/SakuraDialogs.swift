import Cocoa

enum SearchPanelTab: String {
    case find = "find"
    case replace = "replace"
    case grep = "grep"
}

// MARK: - Live Progress Card Embedded Inside Search / Replace / Grep Dialog
private final class GrepDialogProgressCardView: FlippedView {
    var onCancel: (() -> Void)?
    var onFocusResultTab: (() -> Void)?

    private let headlineLabel = NSTextField(labelWithString: "Grep進捗: 待機中")
    private let actionBtn = NSButton(title: "結果タブへ移動", target: nil, action: nil)
    private let scanKeyLabel = NSTextField(labelWithString: "走査位置:")
    private let scanPathValueLabel = NSTextField(labelWithString: "検索を実行すると、現在走査中のフォルダとファイルをリアルタイム表示します")
    private let hitKeyLabel = NSTextField(labelWithString: "最新一致:")
    private let hitValueLabel = NSTextField(labelWithString: "—")

    private enum CardMode { case idle, running, completed, cancelled }
    private var mode: CardMode = .idle
    private var animPhase: CGFloat = 0.0
    private var spinAngle: CGFloat = 0.0
    private var animTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        headlineLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        headlineLabel.lineBreakMode = .byTruncatingTail
        addSubview(headlineLabel)

        actionBtn.bezelStyle = .recessed
        actionBtn.controlSize = .small
        actionBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        actionBtn.target = self
        actionBtn.action = #selector(actionBtnClicked)
        actionBtn.isHidden = true
        addSubview(actionBtn)

        for k in [scanKeyLabel, hitKeyLabel] {
            k.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            k.textColor = .secondaryLabelColor
            addSubview(k)
        }

        scanPathValueLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        scanPathValueLabel.lineBreakMode = .byTruncatingMiddle
        scanPathValueLabel.textColor = .secondaryLabelColor
        addSubview(scanPathValueLabel)

        hitValueLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        hitValueLabel.lineBreakMode = .byTruncatingTail
        hitValueLabel.textColor = .secondaryLabelColor
        addSubview(hitValueLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        animTimer?.invalidate()
    }

    @objc private func actionBtnClicked() {
        if mode == .running {
            onCancel?()
        } else {
            onFocusResultTab?()
        }
    }

    func applySnapshot(_ snap: GrepProgressSnapshot) {
        let isDark = PreferencesManager.shared.isDarkUI
        let opName = snap.doReplace ? "一括置換" : "検索"
        let hitName = snap.doReplace ? "置換" : "一致"
        let secStr = String(format: "%.2f秒", snap.elapsedSeconds)
        let binInfo = snap.skippedBinaryFiles > 0 ? " / バイナリ除外 \(snap.skippedBinaryFiles)" : ""

        if snap.isRunning {
            mode = .running
            headlineLabel.stringValue = "\(opName)中...  テキスト走査: \(snap.scannedFiles) 件\(binInfo)  |  \(hitName): \(snap.totalHits) 件 (\(snap.matchedFiles) ファイル)  |  \(secStr)"
            headlineLabel.textColor = isDark
                ? NSColor(srgbRed: 0.48, green: 0.78, blue: 1.0, alpha: 1.0)
                : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.84, alpha: 1.0)
            scanPathValueLabel.stringValue = snap.currentRelPath
            scanPathValueLabel.textColor = .labelColor
            if snap.latestHitPreview.isEmpty {
                hitValueLabel.stringValue = "一致が見つかり次第ここに表示し、背後のGrepタブへ順次出力します..."
                hitValueLabel.textColor = .secondaryLabelColor
            } else {
                hitValueLabel.stringValue = snap.latestHitPreview
                hitValueLabel.textColor = .labelColor
            }
            actionBtn.title = "中断"
            actionBtn.isHidden = false
            startAnimationIfNeeded()
        } else if snap.isCancelled {
            mode = .cancelled
            stopAnimation()
            headlineLabel.stringValue = "\(opName)を中断 — テキスト走査: \(snap.scannedFiles) 件時点\(binInfo)  |  \(hitName): \(snap.totalHits) 件 (\(snap.matchedFiles) ファイル)  |  \(secStr)"
            headlineLabel.textColor = isDark
                ? NSColor(srgbRed: 0.98, green: 0.66, blue: 0.34, alpha: 1.0)
                : NSColor(srgbRed: 0.80, green: 0.34, blue: 0.06, alpha: 1.0)
            scanPathValueLabel.stringValue = "中断時の位置: \(snap.currentRelPath)"
            scanPathValueLabel.textColor = .secondaryLabelColor
            hitValueLabel.stringValue = snap.latestHitPreview.isEmpty ? "—" : snap.latestHitPreview
            actionBtn.title = "結果タブを見る"
            actionBtn.isHidden = false
        } else {
            mode = .completed
            stopAnimation()
            headlineLabel.stringValue = "\(opName)完了 — テキスト走査: \(snap.scannedFiles) 件\(binInfo)  |  \(hitName): \(snap.totalHits) 件 (\(snap.matchedFiles) ファイル)  |  \(secStr)"
            headlineLabel.textColor = isDark
                ? NSColor(srgbRed: 0.44, green: 0.90, blue: 0.66, alpha: 1.0)
                : NSColor(srgbRed: 0.08, green: 0.50, blue: 0.26, alpha: 1.0)
            let prettyRoot = snap.rootFolder.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            let largeNote = snap.skippedLargeFiles > 0 ? " · 20MB超スキップ \(snap.skippedLargeFiles)件" : ""
            scanPathValueLabel.stringValue = "走査完了 (\(prettyRoot)\(largeNote))"
            scanPathValueLabel.textColor = .secondaryLabelColor
            hitValueLabel.stringValue = snap.latestHitPreview.isEmpty ? "該当なし (0件)" : snap.latestHitPreview
            actionBtn.title = "結果タブを見る"
            actionBtn.isHidden = false
        }

        needsLayout = true
        needsDisplay = true
    }

    private func startAnimationIfNeeded() {
        guard animTimer == nil else { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.spinAngle = (self.spinAngle + 24.0).truncatingRemainder(dividingBy: 360.0)
            self.animPhase += 0.032
            if self.animPhase > 1.25 { self.animPhase = -0.25 }
            self.needsDisplay = true
        }
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    override func layout() {
        super.layout()
        let W = bounds.width
        guard W > 100 else { return }

        let btnW: CGFloat = (mode == .running) ? 58 : 102
        if !actionBtn.isHidden {
            actionBtn.frame = NSRect(x: W - btnW - 10, y: 6, width: btnW, height: 20)
        }
        let headMaxW = actionBtn.isHidden ? (W - 38) : (W - btnW - 44)
        headlineLabel.frame = NSRect(x: 28, y: 8, width: max(80, headMaxW), height: 16)

        scanKeyLabel.frame = NSRect(x: 12, y: 46, width: 58, height: 16)
        scanPathValueLabel.frame = NSRect(x: 72, y: 46, width: max(80, W - 84), height: 16)

        hitKeyLabel.frame = NSRect(x: 12, y: 67, width: 58, height: 16)
        hitValueLabel.frame = NSRect(x: 72, y: 67, width: max(80, W - 84), height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let cardRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 7.0, yRadius: 7.0)

        let bg = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.055)
            : NSColor(calibratedWhite: 0.0, alpha: 0.035)
        bg.setFill()
        cardPath.fill()

        let border = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.14)
            : NSColor(calibratedWhite: 0.0, alpha: 0.13)
        border.setStroke()
        cardPath.lineWidth = 1.0
        cardPath.stroke()

        let cx: CGFloat = 17.0
        let cy: CGFloat = 16.0
        let r: CGFloat = 5.5
        switch mode {
        case .idle:
            let c = isDark ? NSColor(calibratedWhite: 0.55, alpha: 0.7) : NSColor(calibratedWhite: 0.45, alpha: 0.7)
            c.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ring.lineWidth = 1.5
            ring.stroke()
        case .running:
            let track = isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.16) : NSColor(calibratedWhite: 0.0, alpha: 0.14)
            track.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ring.lineWidth = 1.6
            ring.stroke()

            let col = isDark
                ? NSColor(srgbRed: 0.36, green: 0.72, blue: 1.0, alpha: 1.0)
                : NSColor(srgbRed: 0.06, green: 0.46, blue: 0.92, alpha: 1.0)
            col.setStroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: spinAngle, endAngle: spinAngle + 250)
            arc.lineWidth = 2.0
            arc.lineCapStyle = .round
            arc.stroke()
        case .completed:
            let col = isDark
                ? NSColor(srgbRed: 0.40, green: 0.88, blue: 0.62, alpha: 1.0)
                : NSColor(srgbRed: 0.08, green: 0.54, blue: 0.28, alpha: 1.0)
            col.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ring.lineWidth = 1.6
            ring.stroke()
            let chk = NSBezierPath()
            chk.move(to: NSPoint(x: cx - 2.8, y: cy + 0.2))
            chk.line(to: NSPoint(x: cx - 0.7, y: cy + 2.3))
            chk.line(to: NSPoint(x: cx + 3.2, y: cy - 2.2))
            chk.lineWidth = 1.7
            chk.lineCapStyle = .round
            chk.lineJoinStyle = .round
            chk.stroke()
        case .cancelled:
            let col = isDark
                ? NSColor(srgbRed: 0.96, green: 0.60, blue: 0.32, alpha: 1.0)
                : NSColor(srgbRed: 0.82, green: 0.34, blue: 0.08, alpha: 1.0)
            col.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ring.lineWidth = 1.6
            ring.stroke()
            col.setFill()
            NSRect(x: cx - 2.3, y: cy - 2.3, width: 4.6, height: 4.6).fill()
        }

        let barRect = NSRect(x: 12, y: 32, width: max(40, bounds.width - 24), height: 6.5)
        let trackPath = NSBezierPath(roundedRect: barRect, xRadius: 3.25, yRadius: 3.25)
        let trackBg = isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.10) : NSColor(calibratedWhite: 0.0, alpha: 0.09)
        trackBg.setFill()
        trackPath.fill()

        NSGraphicsContext.saveGraphicsState()
        trackPath.addClip()
        switch mode {
        case .idle:
            break
        case .running:
            let segW = max(90.0, barRect.width * 0.32)
            let segX = barRect.minX + (barRect.width + segW) * animPhase - segW * 0.5
            let fillCol = isDark
                ? NSColor(srgbRed: 0.28, green: 0.66, blue: 1.0, alpha: 0.95)
                : NSColor(srgbRed: 0.08, green: 0.50, blue: 0.95, alpha: 0.92)
            fillCol.setFill()
            NSBezierPath(roundedRect: NSRect(x: segX, y: barRect.minY, width: segW, height: barRect.height), xRadius: 3.25, yRadius: 3.25).fill()
        case .completed:
            let fillCol = isDark
                ? NSColor(srgbRed: 0.34, green: 0.82, blue: 0.56, alpha: 0.92)
                : NSColor(srgbRed: 0.10, green: 0.58, blue: 0.32, alpha: 0.88)
            fillCol.setFill()
            barRect.fill()
        case .cancelled:
            let fillCol = isDark
                ? NSColor(srgbRed: 0.94, green: 0.58, blue: 0.28, alpha: 0.90)
                : NSColor(srgbRed: 0.86, green: 0.40, blue: 0.10, alpha: 0.88)
            fillCol.setFill()
            barRect.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// Standard normal-level auxiliary window (never floats on top of editor or other apps)
final class AnzuAuxiliaryWindow: NSWindow {
    override var canBecomeMain: Bool { false }
}

// MARK: - Authentic Sakura Search / Replace / Grep Window (Explicit Frame Layout - Zero Overlap!)
final class SearchCenterWindowController: NSWindowController {
    static let shared = SearchCenterWindowController()

    private let tabView = NSTabView()
    private let statusLabel = NSTextField(labelWithString: "")

    // Find Controls
    private let findCombo = NSComboBox()
    private let findModePopup = NSPopUpButton()
    private let findCaseChk = NSButton(checkboxWithTitle: "英大文字と小文字を区別する", target: nil, action: nil)
    private let findEscChk = NSButton(checkboxWithTitle: "エスケープ展開 (\\n, \\t, \\\\)", target: nil, action: nil)
    private let findWrapChk = NSButton(checkboxWithTitle: "先頭(末尾)から再検索する", target: nil, action: nil)
    private let findHlChk = NSButton(checkboxWithTitle: "該当箇所をすべて強調表示", target: nil, action: nil)
    private let findCloseChk = NSButton(checkboxWithTitle: "検索ダイアログを自動的に閉じる", target: nil, action: nil)

    // Replace Controls
    private let repBeforeCombo = NSComboBox()
    private let repAfterCombo = NSComboBox()
    private let repModePopup = NSPopUpButton()
    private let repTargetPopup = NSPopUpButton()
    private let repSelOnlyChk = NSButton(checkboxWithTitle: "選択範囲のみ置換する", target: nil, action: nil)
    private let repCaseChk = NSButton(checkboxWithTitle: "英大文字と小文字を区別する", target: nil, action: nil)
    private let repEscChk = NSButton(checkboxWithTitle: "エスケープ展開 (\\n, \\t 等への変換)", target: nil, action: nil)

    // Grep Controls
    private let grepCondCombo = NSComboBox()
    private let grepRepCombo = NSComboBox()
    private let grepFileCombo = NSComboBox()
    private let grepFolderCombo = NSComboBox()
    private let grepModePopup = NSPopUpButton()
    private let grepEncPopup = NSPopUpButton()
    private let grepOutPopup = NSPopUpButton()
    private let grepContextPopup = NSPopUpButton()
    private static let grepContextChoices = [0, 1, 2, 3, 5, 10]
    private let grepSubChk = NSButton(checkboxWithTitle: "サブフォルダからも検索する", target: nil, action: nil)
    private let grepCaseChk = NSButton(checkboxWithTitle: "英大文字と小文字を区別する", target: nil, action: nil)
    private let grepSkipBinChk = NSButton(checkboxWithTitle: "バイナリファイルを自動除外 (OFF時は一致有無のみ通知・置換対象外)", target: nil, action: nil)
    private let grepBakChk = NSButton(checkboxWithTitle: "Grep置換時に元ファイルの .bak を作成", target: nil, action: nil)
    private var grepRunBtn: NSButton!
    private var grepReplaceBtn: NSButton!
    private var grepCancelBtn: NSButton!
    private let grepProgressCard = GrepDialogProgressCardView()
    private let dialogGlassBg = AnzuGlassSurfaceView(role: .windowChrome, cornerRadius: 0)
    private weak var activeGrepToken: GrepJobToken?

    private init() {
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 496),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "検索 / 置換 / Grep"
        win.backgroundColor = NSColor.windowBackgroundColor
        win.level = .normal
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        buildUI()
        syncAppearance()
        reloadFromState()
        NotificationCenter.default.addObserver(self, selector: #selector(syncAppearance), name: .anzuPreferencesChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func syncAppearance() {
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : NSColor.windowBackgroundColor
        dialogGlassBg.refreshGlass()
    }

    @objc func closeCurrentTabAction() {
        window?.performClose(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        if let tok = activeGrepToken {
            tok.cancel()
        } else {
            window?.performClose(nil)
        }
    }

    private var activeWC: MainWindowController? { AppDelegate.shared?.activeMainWindowController }

    func present(tab: SearchPanelTab, initialQuery: String? = nil, currentFolder: String? = nil) {
        syncAppearance()
        if let q = initialQuery, !q.isEmpty { SearchState.shared.config.query = q }
        if let folder = currentFolder, !folder.isEmpty { SearchState.shared.config.grepFolderPath = folder }
        reloadFromState()
        tabView.selectTabViewItem(withIdentifier: tab.rawValue)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        switch tab {
        case .find: window?.makeFirstResponder(findCombo)
        case .replace: window?.makeFirstResponder(repBeforeCombo)
        case .grep: window?.makeFirstResponder(grepCondCombo)
        }
    }

    private func addLabel(_ text: String, frame: NSRect, to parent: NSView, rightAlign: Bool = true) {
        let l = NSTextField(labelWithString: text)
        l.frame = frame
        l.alignment = rightAlign ? .right : .left
        l.font = NSFont.systemFont(ofSize: 12)
        l.textColor = .labelColor
        parent.addSubview(l)
    }

    private func makeBtn(_ title: String, frame: NSRect, action: Selector, isDefault: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.frame = frame
        b.bezelStyle = .rounded
        if isDefault { b.keyEquivalent = "\r" }
        return b
    }

    private func buildUI() {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 660, height: 496))
        dialogGlassBg.frame = root.bounds
        dialogGlassBg.autoresizingMask = [.width, .height]
        root.addSubview(dialogGlassBg)
        window?.contentView = root

        tabView.frame = NSRect(x: 12, y: 10, width: 636, height: 454)

        let tFind = NSTabViewItem(identifier: SearchPanelTab.find.rawValue)
        tFind.label = "検索 (⌘F)"
        tFind.view = buildSakuraFindView()

        let tRep = NSTabViewItem(identifier: SearchPanelTab.replace.rawValue)
        tRep.label = "置換 (⌘R)"
        tRep.view = buildSakuraReplaceView()

        let tGrep = NSTabViewItem(identifier: SearchPanelTab.grep.rawValue)
        tGrep.label = "Grep / 一括置換 (⌘G)"
        tGrep.view = buildSakuraGrepView()

        tabView.addTabViewItem(tFind)
        tabView.addTabViewItem(tRep)
        tabView.addTabViewItem(tGrep)

        statusLabel.frame = NSRect(x: 16, y: 470, width: 628, height: 18)
        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor

        root.addSubview(tabView)
        root.addSubview(statusLabel)
    }

    private func buildSakuraFindView() -> NSView {
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 620, height: 305))

        addLabel("条件:", frame: NSRect(x: 10, y: 18, width: 72, height: 20), to: v)
        findCombo.frame = NSRect(x: 88, y: 15, width: 365, height: 25)
        v.addSubview(findCombo)

        addLabel("検索方法:", frame: NSRect(x: 10, y: 52, width: 72, height: 20), to: v)
        SearchMatchMode.allCases.forEach { findModePopup.addItem(withTitle: $0.title) }
        findModePopup.frame = NSRect(x: 88, y: 49, width: 280, height: 25)
        v.addSubview(findModePopup)

        let optBox = NSBox(frame: NSRect(x: 18, y: 88, width: 435, height: 185))
        optBox.title = "検索詳細オプション"
        let optInner = FlippedView(frame: NSRect(x: 0, y: 0, width: 425, height: 160))
        optBox.contentView = optInner

        let checks = [findCaseChk, findEscChk, findWrapChk, findHlChk, findCloseChk]
        for (i, chk) in checks.enumerated() {
            chk.frame = NSRect(x: 14, y: 10 + CGFloat(i) * 28, width: 390, height: 22)
            optInner.addSubview(chk)
        }
        v.addSubview(optBox)

        // Right vertical button column (Authentic Sakura!)
        let bx: CGFloat = 472
        let bw: CGFloat = 132
        v.addSubview(makeBtn("下検索", frame: NSRect(x: bx, y: 15, width: bw, height: 28), action: #selector(onFindNext), isDefault: true))
        v.addSubview(makeBtn("上検索", frame: NSRect(x: bx, y: 49, width: bw, height: 28), action: #selector(onFindPrev)))
        v.addSubview(makeBtn("該当行マーク", frame: NSRect(x: bx, y: 83, width: bw, height: 28), action: #selector(onMarkHitLines)))
        v.addSubview(makeBtn("件数カウント", frame: NSRect(x: bx, y: 117, width: bw, height: 28), action: #selector(onCountMatches)))
        v.addSubview(makeBtn("閉じる", frame: NSRect(x: bx, y: 242, width: bw, height: 28), action: #selector(onCloseDialog)))

        return v
    }

    private func buildSakuraReplaceView() -> NSView {
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 620, height: 305))

        addLabel("置換前:", frame: NSRect(x: 10, y: 18, width: 72, height: 20), to: v)
        repBeforeCombo.frame = NSRect(x: 88, y: 15, width: 365, height: 25)
        v.addSubview(repBeforeCombo)

        addLabel("置換後:", frame: NSRect(x: 10, y: 50, width: 72, height: 20), to: v)
        repAfterCombo.frame = NSRect(x: 88, y: 47, width: 365, height: 25)
        v.addSubview(repAfterCombo)

        addLabel("検索方法:", frame: NSRect(x: 10, y: 84, width: 72, height: 20), to: v)
        SearchMatchMode.allCases.forEach { repModePopup.addItem(withTitle: $0.title) }
        repModePopup.frame = NSRect(x: 88, y: 81, width: 280, height: 25)
        v.addSubview(repModePopup)

        addLabel("置換対象:", frame: NSRect(x: 10, y: 116, width: 72, height: 20), to: v)
        ReplaceTargetStyle.allCases.forEach { repTargetPopup.addItem(withTitle: $0.title) }
        repTargetPopup.frame = NSRect(x: 88, y: 113, width: 280, height: 25)
        v.addSubview(repTargetPopup)

        let checks = [repSelOnlyChk, repCaseChk, repEscChk]
        for (i, chk) in checks.enumerated() {
            chk.frame = NSRect(x: 24, y: 154 + CGFloat(i) * 28, width: 410, height: 22)
            v.addSubview(chk)
        }

        let bx: CGFloat = 472
        let bw: CGFloat = 132
        v.addSubview(makeBtn("下検索", frame: NSRect(x: bx, y: 15, width: bw, height: 28), action: #selector(onReplaceFindNext)))
        v.addSubview(makeBtn("上検索", frame: NSRect(x: bx, y: 49, width: bw, height: 28), action: #selector(onReplaceFindPrev)))
        v.addSubview(makeBtn("置換 (& 次へ)", frame: NSRect(x: bx, y: 83, width: bw, height: 28), action: #selector(onReplaceAndNext), isDefault: true))
        v.addSubview(makeBtn("すべて置換", frame: NSRect(x: bx, y: 117, width: bw, height: 28), action: #selector(onReplaceAll)))
        v.addSubview(makeBtn("閉じる", frame: NSRect(x: bx, y: 242, width: bw, height: 28), action: #selector(onCloseDialog)))

        return v
    }

    private func buildSakuraGrepView() -> NSView {
        let v = FlippedView(frame: NSRect(x: 0, y: 0, width: 620, height: 410))

        addLabel("条件:", frame: NSRect(x: 10, y: 14, width: 72, height: 20), to: v)
        grepCondCombo.frame = NSRect(x: 88, y: 11, width: 365, height: 24)
        v.addSubview(grepCondCombo)

        addLabel("置換後:", frame: NSRect(x: 10, y: 44, width: 72, height: 20), to: v)
        grepRepCombo.frame = NSRect(x: 88, y: 41, width: 365, height: 24)
        grepRepCombo.placeholderString = "Grep一括置換を使う場合のみ入力"
        v.addSubview(grepRepCombo)

        addLabel("ファイル:", frame: NSRect(x: 10, y: 74, width: 72, height: 20), to: v)
        grepFileCombo.frame = NSRect(x: 88, y: 71, width: 365, height: 24)
        v.addSubview(grepFileCombo)

        addLabel("フォルダ:", frame: NSRect(x: 10, y: 104, width: 72, height: 20), to: v)
        grepFolderCombo.frame = NSRect(x: 88, y: 101, width: 318, height: 24)
        v.addSubview(grepFolderCombo)
        v.addSubview(makeBtn("...", frame: NSRect(x: 410, y: 100, width: 43, height: 25), action: #selector(onBrowseFolder)))

        addLabel("検索方式:", frame: NSRect(x: 10, y: 136, width: 72, height: 20), to: v)
        SearchMatchMode.allCases.forEach { grepModePopup.addItem(withTitle: $0.title) }
        grepModePopup.frame = NSRect(x: 88, y: 133, width: 170, height: 24)
        v.addSubview(grepModePopup)

        addLabel("文字コード:", frame: NSRect(x: 262, y: 136, width: 68, height: 20), to: v)
        TextEncodingOption.allCases.forEach { grepEncPopup.addItem(withTitle: $0.rawValue) }
        grepEncPopup.frame = NSRect(x: 334, y: 133, width: 119, height: 24)
        v.addSubview(grepEncPopup)

        addLabel("結果出力:", frame: NSRect(x: 10, y: 166, width: 72, height: 20), to: v)
        GrepOutputStyle.allCases.forEach { grepOutPopup.addItem(withTitle: $0.title) }
        grepOutPopup.frame = NSRect(x: 88, y: 163, width: 212, height: 24)
        grepOutPopup.target = self
        grepOutPopup.action = #selector(onGrepOutputStyleChanged)
        v.addSubview(grepOutPopup)

        addLabel("前後の行:", frame: NSRect(x: 304, y: 166, width: 60, height: 20), to: v)
        Self.grepContextChoices.forEach { grepContextPopup.addItem(withTitle: $0 == 0 ? "なし" : "\($0) 行") }
        grepContextPopup.frame = NSRect(x: 370, y: 163, width: 83, height: 24)
        grepContextPopup.toolTip = "一致した行の前後を何行ずつ結果に表示するか (「該当行」の出力で使えます)"
        v.addSubview(grepContextPopup)

        let checks = [grepSubChk, grepCaseChk, grepSkipBinChk, grepBakChk]
        for (i, chk) in checks.enumerated() {
            chk.frame = NSRect(x: 24, y: 194 + CGFloat(i) * 24, width: 438, height: 22)
            v.addSubview(chk)
        }

        let bx: CGFloat = 472
        let bw: CGFloat = 132
        grepRunBtn = makeBtn("Grep検索実行", frame: NSRect(x: bx, y: 11, width: bw, height: 28), action: #selector(onRunGrep), isDefault: true)
        grepReplaceBtn = makeBtn("Grep一括置換...", frame: NSRect(x: bx, y: 45, width: bw, height: 28), action: #selector(onRunGrepReplace))
        grepCancelBtn = makeBtn("検索中断", frame: NSRect(x: bx, y: 113, width: bw, height: 28), action: #selector(onCancelGrep))
        grepCancelBtn.isEnabled = false

        v.addSubview(grepRunBtn)
        v.addSubview(grepReplaceBtn)
        v.addSubview(makeBtn("現在フォルダ取得", frame: NSRect(x: bx, y: 79, width: bw, height: 28), action: #selector(onSetCurrentDocFolder)))
        v.addSubview(grepCancelBtn)
        v.addSubview(makeBtn("閉じる", frame: NSRect(x: bx, y: 262, width: bw, height: 28), action: #selector(onCloseDialog)))

        // Full-Width Real-Time Progress Card Inside This Window
        grepProgressCard.frame = NSRect(x: 14, y: 300, width: 590, height: 94)
        grepProgressCard.onCancel = { [weak self] in self?.onCancelGrep() }
        grepProgressCard.onFocusResultTab = { [weak self] in
            guard let self = self else { return }
            self.activeWC?.window?.makeKeyAndOrderFront(nil)
            self.window?.close()
        }
        v.addSubview(grepProgressCard)

        return v
    }

    private func reloadFromState() {
        let cfg = SearchState.shared.config
        let prefs = PreferencesManager.shared.prefs

        [findCombo, repBeforeCombo, grepCondCombo].forEach {
            $0.removeAllItems(); $0.addItems(withObjectValues: prefs.searchHistory); $0.stringValue = cfg.query
        }
        [repAfterCombo, grepRepCombo].forEach {
            $0.removeAllItems(); $0.addItems(withObjectValues: prefs.replaceHistory); $0.stringValue = cfg.replacement
        }
        grepFolderCombo.removeAllItems(); grepFolderCombo.addItems(withObjectValues: prefs.grepFolderHistory); grepFolderCombo.stringValue = cfg.grepFolderPath
        grepFileCombo.removeAllItems(); grepFileCombo.addItems(withObjectValues: prefs.grepMaskHistory); grepFileCombo.stringValue = cfg.grepFileMask

        findModePopup.selectItem(at: cfg.matchMode.rawValue)
        repModePopup.selectItem(at: cfg.matchMode.rawValue)
        grepModePopup.selectItem(at: cfg.matchMode.rawValue)

        findCaseChk.state = cfg.caseSensitive ? .on : .off
        repCaseChk.state = cfg.caseSensitive ? .on : .off
        grepCaseChk.state = cfg.caseSensitive ? .on : .off

        findEscChk.state = cfg.unescapeSequences ? .on : .off
        repEscChk.state = cfg.unescapeSequences ? .on : .off
        findWrapChk.state = cfg.wrapAround ? .on : .off
        findHlChk.state = cfg.highlightAll ? .on : .off
        findCloseChk.state = cfg.closeAfterSearch ? .on : .off

        repSelOnlyChk.state = cfg.selectionOnly ? .on : .off
        repTargetPopup.selectItem(at: cfg.replaceStyle.rawValue)

        grepEncPopup.selectItem(withTitle: cfg.grepEncoding.rawValue)
        grepOutPopup.selectItem(at: cfg.grepOutputStyle.rawValue)
        grepContextPopup.selectItem(at: Self.grepContextChoices.firstIndex(of: cfg.grepContextLines) ?? 0)
        onGrepOutputStyleChanged()
        grepSubChk.state = cfg.grepIncludeSubfolders ? .on : .off
        grepSkipBinChk.state = cfg.grepSkipBinary ? .on : .off
        grepBakChk.state = cfg.grepBackupOnReplace ? .on : .off
    }

    private func syncFind() {
        var cfg = SearchState.shared.config
        cfg.query = findCombo.stringValue
        cfg.matchMode = SearchMatchMode(rawValue: findModePopup.indexOfSelectedItem) ?? .normal
        cfg.caseSensitive = (findCaseChk.state == .on)
        cfg.unescapeSequences = (findEscChk.state == .on)
        cfg.wrapAround = (findWrapChk.state == .on)
        cfg.highlightAll = (findHlChk.state == .on)
        cfg.closeAfterSearch = (findCloseChk.state == .on)
        SearchState.shared.config = cfg
        PreferencesManager.shared.pushHistory(cfg.query, into: \.searchHistory)
        NotificationCenter.default.post(name: .anzuSearchHighlightChanged, object: nil)
    }

    private func syncReplace() {
        var cfg = SearchState.shared.config
        cfg.query = repBeforeCombo.stringValue
        cfg.replacement = repAfterCombo.stringValue
        cfg.matchMode = SearchMatchMode(rawValue: repModePopup.indexOfSelectedItem) ?? .normal
        cfg.replaceStyle = ReplaceTargetStyle(rawValue: repTargetPopup.indexOfSelectedItem) ?? .matchedPart
        cfg.selectionOnly = (repSelOnlyChk.state == .on)
        cfg.caseSensitive = (repCaseChk.state == .on)
        cfg.unescapeSequences = (repEscChk.state == .on)
        SearchState.shared.config = cfg
        PreferencesManager.shared.pushHistory(cfg.query, into: \.searchHistory)
        PreferencesManager.shared.pushHistory(cfg.replacement, into: \.replaceHistory)
        NotificationCenter.default.post(name: .anzuSearchHighlightChanged, object: nil)
    }

    private func syncGrep() {
        var cfg = SearchState.shared.config
        cfg.query = grepCondCombo.stringValue
        cfg.replacement = grepRepCombo.stringValue
        cfg.grepFileMask = grepFileCombo.stringValue
        cfg.grepFolderPath = grepFolderCombo.stringValue
        cfg.matchMode = SearchMatchMode(rawValue: grepModePopup.indexOfSelectedItem) ?? .normal
        if let t = grepEncPopup.selectedItem?.title, let enc = TextEncodingOption(rawValue: t) { cfg.grepEncoding = enc }
        cfg.grepOutputStyle = GrepOutputStyle(rawValue: grepOutPopup.indexOfSelectedItem) ?? .matchingLines
        if Self.grepContextChoices.indices.contains(grepContextPopup.indexOfSelectedItem) {
            cfg.grepContextLines = Self.grepContextChoices[grepContextPopup.indexOfSelectedItem]
        }
        PreferencesManager.shared.grepContextLines = cfg.grepContextLines
        cfg.grepIncludeSubfolders = (grepSubChk.state == .on)
        cfg.caseSensitive = (grepCaseChk.state == .on)
        cfg.grepSkipBinary = (grepSkipBinChk.state == .on)
        PreferencesManager.shared.grepSkipBinary = cfg.grepSkipBinary
        cfg.grepBackupOnReplace = (grepBakChk.state == .on)
        cfg.grepExcludeDirs = PreferencesManager.shared.prefs.grepExcludeDirs
        SearchState.shared.config = cfg
        PreferencesManager.shared.pushHistory(cfg.query, into: \.searchHistory)
        PreferencesManager.shared.pushHistory(cfg.grepFolderPath, into: \.grepFolderHistory)
        PreferencesManager.shared.pushHistory(cfg.grepFileMask, into: \.grepMaskHistory)
    }

    @objc private func onGrepOutputStyleChanged() {
        grepContextPopup.isEnabled = GrepOutputStyle(rawValue: grepOutPopup.indexOfSelectedItem) == .matchingLines
    }

    @objc private func onCloseDialog() { window?.close() }

    @objc private func onFindNext() {
        syncFind()
        guard let wc = activeWC else { return }
        if wc.performFindStep(forward: true) {
            statusLabel.stringValue = "下方向へヒット (合計 \(wc.countCurrentMatches()) 件)"
            if SearchState.shared.config.closeAfterSearch { window?.close() }
        } else {
            NSSound.beep(); statusLabel.stringValue = "見つかりませんでした。"
        }
        reloadFromState()
    }

    @objc private func onFindPrev() {
        syncFind()
        guard let wc = activeWC else { return }
        if wc.performFindStep(forward: false) {
            statusLabel.stringValue = "上方向へヒット (合計 \(wc.countCurrentMatches()) 件)"
            if SearchState.shared.config.closeAfterSearch { window?.close() }
        } else {
            NSSound.beep(); statusLabel.stringValue = "見つかりませんでした。"
        }
        reloadFromState()
    }

    @objc private func onMarkHitLines() {
        syncFind()
        guard let wc = activeWC else { return }
        let n = wc.bookmarkAllSearchHits()
        statusLabel.stringValue = n > 0 ? "該当 \(n) 行にブックマーク(検索マーク)を設定しました [F2で巡回]" : "該当行がありませんでした。"
    }

    @objc private func onCountMatches() {
        syncFind()
        guard let wc = activeWC else { return }
        statusLabel.stringValue = "該当件数: \(wc.countCurrentMatches()) 個"
    }

    @objc private func onReplaceFindNext() { syncReplace(); _ = activeWC?.performFindStep(forward: true); reloadFromState() }
    @objc private func onReplaceFindPrev() { syncReplace(); _ = activeWC?.performFindStep(forward: false); reloadFromState() }

    @objc private func onReplaceAndNext() {
        syncReplace()
        let ok = activeWC?.performReplaceSingleAndNext() ?? false
        statusLabel.stringValue = ok ? "置換して次を検索しました" : "該当箇所がありません"
        reloadFromState()
    }

    @objc private func onReplaceAll() {
        syncReplace()
        let c = activeWC?.performReplaceAll() ?? 0
        statusLabel.stringValue = "\(c) 個をすべて置換しました"
        reloadFromState()
    }

    @objc private func onBrowseFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        if p.runModal() == .OK, let u = p.url { grepFolderCombo.stringValue = u.path }
    }

    @objc private func onSetCurrentDocFolder() {
        if let f = activeWC?.activeTab.fileURL?.deletingLastPathComponent().path {
            grepFolderCombo.stringValue = f
        }
    }

    func receiveGrepProgress(_ snap: GrepProgressSnapshot, token: GrepJobToken?) {
        activeGrepToken = snap.isRunning ? token : nil
        grepRunBtn?.isEnabled = !snap.isRunning
        grepReplaceBtn?.isEnabled = !snap.isRunning
        grepCancelBtn?.isEnabled = snap.isRunning
        grepProgressCard.applySnapshot(snap)
        let binSuffix = snap.skippedBinaryFiles > 0 ? " / バイナリ除外 \(snap.skippedBinaryFiles) 件" : ""
        if snap.isRunning {
            statusLabel.stringValue = "Grep走査中: \(snap.currentRelPath)"
        } else if snap.isCancelled {
            statusLabel.stringValue = "Grepを中断しました (\(snap.totalHits) 件ヒット\(binSuffix))"
        } else {
            statusLabel.stringValue = "Grep完了: \(snap.totalHits) 件ヒット (\(snap.matchedFiles) ファイル / \(snap.scannedFiles) テキスト走査\(binSuffix))"
        }
    }

    @objc private func onCancelGrep() {
        activeGrepToken?.cancel()
    }

    @objc private func onRunGrep() {
        syncGrep()
        let cfg = SearchState.shared.config
        guard !cfg.query.isEmpty else { statusLabel.stringValue = "検索条件を入力してください"; return }
        activeGrepToken?.cancel()
        reloadFromState()
        activeWC?.startStreamingGrep(config: cfg, doReplace: false, keepDialogKey: true)
    }

    @objc private func onRunGrepReplace() {
        syncGrep()
        let cfg = SearchState.shared.config
        guard !cfg.query.isEmpty else { statusLabel.stringValue = "検索条件を入力してください"; return }
        let alert = NSAlert()
        alert.messageText = "フォルダ内Grep一括置換の確認"
        alert.informativeText = "フォルダ: \(cfg.grepFolderPath)\n「\(cfg.query)」→「\(cfg.replacement)」\n対象ファイルを直接書き換えます。実行しますか？"
        alert.addButton(withTitle: "一括置換を実行")
        alert.addButton(withTitle: "キャンセル")
        if alert.runModal() == .alertFirstButtonReturn {
            activeGrepToken?.cancel()
            reloadFromState()
            activeWC?.startStreamingGrep(config: cfg, doReplace: true, keepDialogKey: true)
        }
    }
}

// MARK: - Sakura Outline Analyzer Window (F1 / ⌘L)
final class OutlineWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = OutlineWindowController()
    private let tableView = NSTableView()
    private let outlineGlassBg = AnzuGlassSurfaceView(role: .sidebar, cornerRadius: 0)
    private var items: [OutlineItem] = []

    private init() {
        let win = AnzuAuxiliaryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 440),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "アウトライン解析"
        win.level = .normal
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        super.init(window: win)

        let colLine = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Line"))
        colLine.title = "行"
        colLine.width = 48
        let colTitle = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Title"))
        colTitle.title = "見出し / 構造"
        colTitle.width = 265
        tableView.addTableColumn(colLine)
        tableView.addTableColumn(colTitle)
        tableView.rowHeight = 22
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        let root = FlippedView(frame: win.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        outlineGlassBg.frame = root.bounds
        outlineGlassBg.autoresizingMask = [.width, .height]
        root.addSubview(outlineGlassBg)

        let scroll = NSScrollView(frame: root.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        root.addSubview(scroll)
        win.contentView = root
        NotificationCenter.default.addObserver(self, selector: #selector(syncAppearance), name: .anzuPreferencesChanged, object: nil)
        syncAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func syncAppearance() {
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window?.isOpaque = !glassOn
        window?.backgroundColor = glassOn ? .clear : NSColor.windowBackgroundColor
        outlineGlassBg.refreshGlass()
    }

    @objc func closeCurrentTabAction() {
        window?.performClose(nil)
    }

    func presentAndRefresh(text: String, ext: String) {
        syncAppearance()
        items = OutlineAnalyzer.parse(text: text, fileExtension: ext)
        tableView.reloadData()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let isLine = (tableColumn?.identifier.rawValue == "Line")
        let indent = String(repeating: "  ", count: max(0, item.level))
        let tf = NSTextField(labelWithString: isLine ? "\(item.lineNumber)" : "\(indent)\(item.title)")
        tf.font = isLine ? NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) : NSFont.systemFont(ofSize: 12)
        tf.textColor = isLine ? .secondaryLabelColor : .labelColor
        tf.lineBreakMode = .byTruncatingTail
        return tf
    }

    @objc private func rowClicked() {
        let r = tableView.selectedRow
        guard r >= 0 && r < items.count else { return }
        AppDelegate.shared?.activeMainWindowController?.jumpToLineNumber(items[r].lineNumber)
    }
}

// MARK: - Authentic Sakura Preferences Window
final class PreferencesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let colorTable = NSTableView()
    private let profileTable = NSTableView()
    private let presetPopup = NSPopUpButton()
    private let fontPopup = NSPopUpButton()
    private let fontSizeStepper = NSStepper()
    private let fontSizeLabel = NSTextField(labelWithString: "")

    private let chkFnBar = NSButton(checkboxWithTitle: "下部にファンクションキーバー (F1〜F12) を表示する", target: nil, action: nil)
    private let chkTbLabels = NSButton(checkboxWithTitle: "上部ツールバーに機能名ラベルを表示する", target: nil, action: nil)
    private let chkUnderline = NSButton(checkboxWithTitle: "カーソル行にサクラ式の青アンダーラインを引く", target: nil, action: nil)
    private let chkAutoMulti = NSButton(checkboxWithTitle: "ドラッグ選択した単語をファイル内で自動マルチハイライト", target: nil, action: nil)
    private let colNumField = NSTextField()

    private let chkExtProf = NSButton(checkboxWithTitle: "拡張子に応じたタイプ別プロファイル自動切替を有効にする", target: nil, action: nil)
    private let emphasisField = NSTextField()
    private let grepExclField = NSTextField()
    private let chkSaveBak = NSButton(checkboxWithTitle: "上書き保存時にバックアップ (.bak) を自動作成する", target: nil, action: nil)
    private let chkLiquidGlass = NSButton(checkboxWithTitle: "Liquid Glass 質感 (タブ・ツールバー・補助窓の透過) を有効にする", target: nil, action: nil)
    private let chkMenuBarResident = NSButton(checkboxWithTitle: "メニューバーに常駐する (ウィンドウを閉じても開発ユーティリティを即起動)", target: nil, action: nil)
    private let defLineEndingPopup = NSPopUpButton()
    private let defEncodingPopup = NSPopUpButton()

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 586),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "共通設定 / タイプ別設定 — Anzu Editor"
        win.center()
        super.init(window: win)
        setupTabs()
        loadValues()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupTabs() {
        let tv = NSTabView(frame: window!.contentView!.bounds)
        tv.autoresizingMask = [.width, .height]

        let tColor = NSTabViewItem(identifier: "colors")
        tColor.label = "カラー・記号指定"
        let vColor = NSStackView()
        vColor.orientation = .vertical
        vColor.alignment = .leading
        vColor.spacing = 8
        vColor.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.addArrangedSubview(NSTextField(labelWithString: "配色プリセット一括読込:"))
        ThemePreset.allCases.forEach { presetPopup.addItem(withTitle: $0.rawValue) }
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)
        topRow.addArrangedSubview(presetPopup)

        topRow.addArrangedSubview(NSTextField(labelWithString: "フォント:"))
        ["Menlo", "Osaka-Mono", "SF Mono", "Courier New", "Hiragino Sans"].forEach { fontPopup.addItem(withTitle: $0) }
        fontPopup.target = self
        fontPopup.action = #selector(generalChanged)
        topRow.addArrangedSubview(fontPopup)

        fontSizeStepper.minValue = 9; fontSizeStepper.maxValue = 28; fontSizeStepper.increment = 0.5
        fontSizeStepper.target = self; fontSizeStepper.action = #selector(fontSizeChanged)
        topRow.addArrangedSubview(fontSizeLabel)
        topRow.addArrangedSubview(fontSizeStepper)
        vColor.addArrangedSubview(topRow)

        let cols: [(String, String, CGFloat)] = [
            ("Item", "色指定項目 (サクラ共通カラー)", 250),
            ("Vis", "表示", 56),
            ("Bold", "太字", 56),
            ("FG", "文字/線色", 110),
            ("BG", "背景色", 110)
        ]
        for (id, title, w) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title; c.width = w
            colorTable.addTableColumn(c)
        }
        colorTable.rowHeight = 26
        colorTable.gridStyleMask = [.solidHorizontalGridLineMask]
        colorTable.tag = 100
        colorTable.dataSource = self
        colorTable.delegate = self

        let cScroll = NSScrollView()
        cScroll.documentView = colorTable
        cScroll.hasVerticalScroller = true
        cScroll.widthAnchor.constraint(equalToConstant: 665).isActive = true
        cScroll.heightAnchor.constraint(equalToConstant: 365).isActive = true
        vColor.addArrangedSubview(cScroll)

        tColor.view = vColor
        tv.addTabViewItem(tColor)

        let tWin = NSTabViewItem(identifier: "window")
        tWin.label = "ウィンドウ・改行・編集挙動"
        let vWin = FlippedView(frame: NSRect(x: 0, y: 0, width: 680, height: 470))

        // Default New-File Encoding & Line Ending Box
        let nlBox = NSBox(frame: NSRect(x: 18, y: 12, width: 644, height: 68))
        nlBox.title = "新規作成時のデフォルト文字コード・改行コード (入力時の改行にも連動)"
        let nlInner = FlippedView(frame: NSRect(x: 0, y: 0, width: 634, height: 44))
        nlBox.contentView = nlInner

        let lblLE = NSTextField(labelWithString: "標準改行コード:")
        lblLE.frame = NSRect(x: 12, y: 11, width: 105, height: 20)
        defLineEndingPopup.removeAllItems()
        defLineEndingPopup.addItems(withTitles: ["CRLF (\\r\\n : Windows/サクラ標準)", "LF (\\n : macOS/Unix)"])
        defLineEndingPopup.frame = NSRect(x: 120, y: 8, width: 235, height: 25)
        defLineEndingPopup.target = self; defLineEndingPopup.action = #selector(generalChanged)

        let lblEnc = NSTextField(labelWithString: "標準文字コード:")
        lblEnc.frame = NSRect(x: 370, y: 11, width: 105, height: 20)
        defEncodingPopup.removeAllItems()
        TextEncodingOption.concreteCases.forEach { defEncodingPopup.addItem(withTitle: $0.rawValue) }
        defEncodingPopup.frame = NSRect(x: 478, y: 8, width: 140, height: 25)
        defEncodingPopup.target = self; defEncodingPopup.action = #selector(generalChanged)

        [lblLE, defLineEndingPopup, lblEnc, defEncodingPopup].forEach { nlInner.addSubview($0) }
        vWin.addSubview(nlBox)

        let chks = [chkFnBar, chkTbLabels, chkUnderline, chkAutoMulti, chkSaveBak, chkLiquidGlass, chkMenuBarResident]
        for (i, c) in chks.enumerated() {
            c.target = self; c.action = #selector(generalChanged)
            c.frame = NSRect(x: 22, y: 88 + CGFloat(i) * 26, width: 620, height: 22)
            vWin.addSubview(c)
        }

        let lblCol = NSTextField(labelWithString: "指定桁縦線の桁数:")
        lblCol.frame = NSRect(x: 22, y: 276, width: 130, height: 20)
        colNumField.frame = NSRect(x: 156, y: 274, width: 64, height: 22)
        colNumField.target = self; colNumField.action = #selector(generalChanged)
        vWin.addSubview(lblCol); vWin.addSubview(colNumField)

        let lblEmp = NSTextField(labelWithString: "強調キーワード登録 (カンマ区切り):")
        lblEmp.frame = NSRect(x: 22, y: 308, width: 320, height: 20)
        emphasisField.frame = NSRect(x: 22, y: 330, width: 636, height: 24)
        emphasisField.target = self; emphasisField.action = #selector(generalChanged)
        vWin.addSubview(lblEmp); vWin.addSubview(emphasisField)

        let lblGrep = NSTextField(labelWithString: "Grep常時除外フォルダ (カンマ区切り):")
        lblGrep.frame = NSRect(x: 22, y: 364, width: 320, height: 20)
        grepExclField.frame = NSRect(x: 22, y: 386, width: 636, height: 24)
        grepExclField.target = self; grepExclField.action = #selector(generalChanged)
        vWin.addSubview(lblGrep); vWin.addSubview(grepExclField)

        let bExp = NSButton(title: "設定JSONをエクスポート...", target: self, action: #selector(exportJSON)); bExp.bezelStyle = .rounded
        bExp.frame = NSRect(x: 22, y: 428, width: 195, height: 28)
        let bImp = NSButton(title: "設定JSONをインポート...", target: self, action: #selector(importJSON)); bImp.bezelStyle = .rounded
        bImp.frame = NSRect(x: 226, y: 428, width: 195, height: 28)
        let bRes = NSButton(title: "標準設定に戻す", target: self, action: #selector(resetAll)); bRes.bezelStyle = .rounded
        bRes.frame = NSRect(x: 430, y: 428, width: 150, height: 28)
        [bExp, bImp, bRes].forEach { vWin.addSubview($0) }

        tWin.view = vWin
        tv.addTabViewItem(tWin)

        let tProf = NSTabViewItem(identifier: "profiles")
        tProf.label = "タイプ別設定 (拡張子連動)"
        let vProf = NSStackView()
        vProf.orientation = .vertical
        vProf.alignment = .leading
        vProf.spacing = 10
        vProf.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)

        chkExtProf.target = self; chkExtProf.action = #selector(generalChanged)
        vProf.addArrangedSubview(chkExtProf)

        let pCols: [(String, String, CGFloat)] = [("PName", "タイプ名", 140), ("PExt", "拡張子", 190), ("PTheme", "配色", 150), ("PMode", "動作", 160)]
        for (id, title, w) in pCols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title; c.width = w
            profileTable.addTableColumn(c)
        }
        profileTable.rowHeight = 24
        profileTable.tag = 200
        profileTable.dataSource = self
        profileTable.delegate = self

        let pScroll = NSScrollView()
        pScroll.documentView = profileTable
        pScroll.hasVerticalScroller = true
        pScroll.widthAnchor.constraint(equalToConstant: 660).isActive = true
        pScroll.heightAnchor.constraint(equalToConstant: 310).isActive = true
        vProf.addArrangedSubview(pScroll)

        let addPBtn = NSButton(title: "拡張子タイプを追加...", target: self, action: #selector(addProfileAction))
        addPBtn.bezelStyle = .rounded
        vProf.addArrangedSubview(addPBtn)

        tProf.view = vProf
        tv.addTabViewItem(tProf)

        window?.contentView?.addSubview(tv)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView.tag == 100 { return PreferencesManager.shared.prefs.colorSpecs.count }
        return PreferencesManager.shared.prefs.profiles.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = tableColumn?.identifier.rawValue ?? ""
        if tableView.tag == 100 {
            let spec = PreferencesManager.shared.prefs.colorSpecs[row]
            switch id {
            case "Item":
                let tf = NSTextField(labelWithString: spec.key.rawValue)
                tf.font = NSFont.systemFont(ofSize: 12, weight: .medium)
                return tf
            case "Vis":
                let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(colorVisToggled(_:)))
                chk.tag = row; chk.state = spec.visible ? .on : .off; chk.isEnabled = (spec.key != .text)
                return chk
            case "Bold":
                let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(colorBoldToggled(_:)))
                chk.tag = row; chk.state = spec.bold ? .on : .off
                return chk
            case "FG":
                let well = NSColorWell(frame: NSRect(x: 0, y: 2, width: 64, height: 22))
                well.color = spec.fg.nsColor; well.tag = row; well.target = self; well.action = #selector(fgColorChanged(_:))
                return well
            case "BG":
                let well = NSColorWell(frame: NSRect(x: 0, y: 2, width: 64, height: 22))
                well.color = spec.bg.nsColor; well.tag = row; well.target = self; well.action = #selector(bgColorChanged(_:))
                return well
            default: return nil
            }
        } else {
            let p = PreferencesManager.shared.prefs.profiles[row]
            let txt: String
            switch id {
            case "PName": txt = p.profileName
            case "PExt": txt = p.extensions.map { ".\($0)" }.joined(separator: ", ")
            case "PTheme": txt = p.theme.rawValue
            default:
                var flags = [p.wrapLines ? "折返ON" : "折返OFF"]
                if p.autoOpenPreview { flags.append("プレビュー") }
                if p.rainbowCSV { flags.append("CSV列色分") }
                txt = flags.joined(separator: " / ")
            }
            return NSTextField(labelWithString: txt)
        }
    }

    @objc private func colorVisToggled(_ sender: NSButton) {
        var spec = PreferencesManager.shared.prefs.colorSpecs[sender.tag]
        spec.visible = (sender.state == .on)
        PreferencesManager.shared.updateColorSpec(spec)
    }

    @objc private func colorBoldToggled(_ sender: NSButton) {
        var spec = PreferencesManager.shared.prefs.colorSpecs[sender.tag]
        spec.bold = (sender.state == .on)
        PreferencesManager.shared.updateColorSpec(spec)
    }

    @objc private func fgColorChanged(_ sender: NSColorWell) {
        var spec = PreferencesManager.shared.prefs.colorSpecs[sender.tag]
        spec.fg = RGBAColor(sender.color)
        PreferencesManager.shared.updateColorSpec(spec)
    }

    @objc private func bgColorChanged(_ sender: NSColorWell) {
        var spec = PreferencesManager.shared.prefs.colorSpecs[sender.tag]
        spec.bg = RGBAColor(sender.color)
        PreferencesManager.shared.updateColorSpec(spec)
    }

    @objc private func presetChanged() {
        if let t = presetPopup.selectedItem?.title, let p = ThemePreset(rawValue: t) {
            PreferencesManager.shared.applyPreset(p)
            colorTable.reloadData()
        }
    }

    @objc private func fontSizeChanged() {
        fontSizeLabel.stringValue = String(format: "%.1f pt", fontSizeStepper.doubleValue)
        generalChanged()
    }

    @objc private func generalChanged() {
        var p = PreferencesManager.shared.prefs
        if let f = fontPopup.selectedItem?.title { p.fontName = f }
        p.fontSize = CGFloat(fontSizeStepper.doubleValue)
        p.showFunctionKeyBar = (chkFnBar.state == .on)
        p.showToolbarLabels = (chkTbLabels.state == .on)
        p.drawCursorUnderline = (chkUnderline.state == .on)
        p.autoHighlightSelectedWord = (chkAutoMulti.state == .on)
        p.createBackupOnSave = (chkSaveBak.state == .on)
        p.guideColumnNumber = max(10, Int(colNumField.stringValue) ?? 80)
        p.enableExtensionProfiles = (chkExtProf.state == .on)
        p.emphasisKeywords = emphasisField.stringValue
        p.grepExcludeDirs = grepExclField.stringValue
        PreferencesManager.shared.prefs = p
        PreferencesManager.shared.enableLiquidGlass = (chkLiquidGlass.state == .on)
        PreferencesManager.shared.enableMenuBarResident = (chkMenuBarResident.state == .on)
        PreferencesManager.shared.defaultLineEnding = (defLineEndingPopup.indexOfSelectedItem == 1) ? .lf : .crlf
        if let encTitle = defEncodingPopup.selectedItem?.title, let enc = TextEncodingOption(rawValue: encTitle) {
            PreferencesManager.shared.defaultEncoding = enc
        }
    }

    private func loadValues() {
        let p = PreferencesManager.shared.prefs
        presetPopup.selectItem(withTitle: p.activePreset.rawValue)
        fontPopup.selectItem(withTitle: p.fontName)
        fontSizeStepper.doubleValue = Double(p.fontSize)
        fontSizeLabel.stringValue = String(format: "%.1f pt", p.fontSize)
        chkFnBar.state = p.showFunctionKeyBar ? .on : .off
        chkTbLabels.state = p.showToolbarLabels ? .on : .off
        chkUnderline.state = p.drawCursorUnderline ? .on : .off
        chkAutoMulti.state = p.autoHighlightSelectedWord ? .on : .off
        chkSaveBak.state = p.createBackupOnSave ? .on : .off
        chkLiquidGlass.state = PreferencesManager.shared.enableLiquidGlass ? .on : .off
        chkMenuBarResident.state = PreferencesManager.shared.enableMenuBarResident ? .on : .off
        colNumField.stringValue = "\(p.guideColumnNumber)"
        chkExtProf.state = p.enableExtensionProfiles ? .on : .off
        emphasisField.stringValue = p.emphasisKeywords
        grepExclField.stringValue = p.grepExcludeDirs
        defLineEndingPopup.selectItem(at: PreferencesManager.shared.defaultLineEnding == .lf ? 1 : 0)
        defEncodingPopup.selectItem(withTitle: PreferencesManager.shared.defaultEncoding.rawValue)
        colorTable.reloadData()
        profileTable.reloadData()
    }

    @objc private func addProfileAction() {
        let a = NSAlert()
        a.messageText = "新規タイプ別設定の追加"
        a.addButton(withTitle: "追加"); a.addButton(withTitle: "キャンセル")
        let s = NSStackView(frame: NSRect(x: 0, y: 0, width: 320, height: 130))
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 6
        let fName = NSTextField(string: "業務固定長"); let fExt = NSTextField(string: "dat, cob, prn")
        let pop = NSPopUpButton(); ThemePreset.allCases.forEach { pop.addItem(withTitle: $0.rawValue) }
        let wChk = NSButton(checkboxWithTitle: "折り返しON", target: nil, action: nil)
        let cChk = NSButton(checkboxWithTitle: "CSV/TSV列色分け", target: nil, action: nil)
        [fName, fExt, pop, wChk, cChk].forEach { s.addArrangedSubview($0) }
        a.accessoryView = s
        if a.runModal() == .alertFirstButtonReturn {
            let exts = fExt.stringValue.replacingOccurrences(of: ".", with: "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            guard !exts.isEmpty else { return }
            let th = ThemePreset(rawValue: pop.selectedItem?.title ?? "") ?? .sakuraClassic
            var prefs = PreferencesManager.shared.prefs
            prefs.profiles.append(ExtensionProfile(profileName: fName.stringValue, extensions: exts, theme: th, wrapLines: wChk.state == .on, tabWidth: 4, autoOpenPreview: false, rainbowCSV: cChk.state == .on))
            PreferencesManager.shared.prefs = prefs
            profileTable.reloadData()
        }
    }

    @objc private func exportJSON() {
        let p = NSSavePanel(); p.nameFieldStringValue = "Anzu_Editor_Settings.json"
        if p.runModal() == .OK, let u = p.url { try? PreferencesManager.shared.exportJSON(to: u) }
    }

    @objc private func importJSON() {
        let p = NSOpenPanel()
        if p.runModal() == .OK, let u = p.url { try? PreferencesManager.shared.importJSON(from: u); loadValues() }
    }

    @objc private func resetAll() {
        PreferencesManager.shared.prefs = AppPreferences()
        loadValues()
    }
}

