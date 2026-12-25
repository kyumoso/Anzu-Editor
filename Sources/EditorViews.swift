import Cocoa

struct BoxSelection {
    var startLine: Int
    var endLine: Int
    var startCol: Int
    var endCol: Int

    var normalized: BoxSelection {
        return BoxSelection(
            startLine: min(startLine, endLine),
            endLine: max(startLine, endLine),
            startCol: min(startCol, endCol),
            endCol: max(startCol, endCol)
        )
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Compact High-Density Icon Toolbar & Instant Hover/Focus Badge
struct SakuraToolButtonSpec {
    var id: String
    var title: String
    var symbol: String
    var tooltip: String
    var action: Selector
}

final class SakuraToolButton: NSButton {
    var tipText: String = "" {
        didSet { setAccessibilityLabel(tipText) }
    }
    var showLabelMode: Bool = false
    var isActiveToggle: Bool = false {
        didSet {
            refreshAppearanceTint()
            needsDisplay = true
        }
    }
    var customAccentTint: NSColor? = nil {
        didSet {
            refreshAppearanceTint()
            needsDisplay = true
        }
    }
    private(set) var isHovered: Bool = false
    private(set) var isKeyboardFocused: Bool = false
    var onHoverOrFocusChanged: ((Bool, NSView, String) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func commonInit() {
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        setButtonType(.momentaryChange)
        if let c = cell as? NSButtonCell {
            c.highlightsBy = []
            c.showsStateBy = []
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            isKeyboardFocused = true
            refreshAppearanceTint()
            needsDisplay = true
            onHoverOrFocusChanged?(true, self, tipText)
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            isKeyboardFocused = false
            refreshAppearanceTint()
            needsDisplay = true
            onHoverOrFocusChanged?(isHovered, self, tipText)
        }
        return ok
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        refreshAppearanceTint()
        needsDisplay = true
        onHoverOrFocusChanged?(true, self, tipText)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        refreshAppearanceTint()
        needsDisplay = true
        onHoverOrFocusChanged?(isKeyboardFocused, self, tipText)
    }

    override func mouseDown(with event: NSEvent) {
        onHoverOrFocusChanged?(false, self, tipText)
        super.mouseDown(with: event)
        if let win = window {
            let pt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
            isHovered = bounds.contains(pt)
        } else {
            isHovered = false
        }
        refreshAppearanceTint()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isHovered = false
            isKeyboardFocused = false
        }
    }

    func preferredButtonWidth() -> CGFloat {
        if !showLabelMode {
            return 28.0
        }
        sizeToFit()
        return max(34.0, ceil(frame.width) + 10.0)
    }

    func refreshAppearanceTint() {
        let isDark = PreferencesManager.shared.isDarkUI
        if isActiveToggle {
            contentTintColor = isDark
                ? NSColor(srgbRed: 1.0, green: 0.62, blue: 0.28, alpha: 1.0)
                : NSColor(srgbRed: 0.86, green: 0.36, blue: 0.08, alpha: 1.0)
        } else if let custom = customAccentTint {
            contentTintColor = custom
        } else if isHovered || isKeyboardFocused {
            contentTintColor = isDark
                ? NSColor(calibratedWhite: 0.98, alpha: 1.0)
                : NSColor(calibratedWhite: 0.05, alpha: 1.0)
        } else {
            contentTintColor = isDark
                ? NSColor(calibratedWhite: 0.84, alpha: 1.0)
                : NSColor(calibratedWhite: 0.22, alpha: 1.0)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let pillRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: 5.0, yRadius: 5.0)

        if isHighlighted {
            let pressBg = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.20)
                : NSColor(calibratedWhite: 0.0, alpha: 0.14)
            pressBg.setFill()
            pill.fill()
        } else if isActiveToggle {
            let actBg = isDark
                ? NSColor(srgbRed: 1.0, green: 0.58, blue: 0.24, alpha: 0.22)
                : NSColor(srgbRed: 0.92, green: 0.44, blue: 0.12, alpha: 0.16)
            actBg.setFill()
            pill.fill()

            let actStroke = isDark
                ? NSColor(srgbRed: 1.0, green: 0.60, blue: 0.26, alpha: 0.72)
                : NSColor(srgbRed: 0.88, green: 0.40, blue: 0.10, alpha: 0.62)
            actStroke.setStroke()
            pill.lineWidth = 1.0
            pill.stroke()
        } else if isHovered || isKeyboardFocused {
            let hovBg = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.12)
                : NSColor(calibratedWhite: 0.0, alpha: 0.08)
            hovBg.setFill()
            pill.fill()

            let strokeCol: NSColor
            if isKeyboardFocused {
                strokeCol = isDark
                    ? NSColor(srgbRed: 0.45, green: 0.76, blue: 1.0, alpha: 0.90)
                    : NSColor(srgbRed: 0.12, green: 0.50, blue: 0.88, alpha: 0.85)
            } else {
                strokeCol = isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.22)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.15)
            }
            strokeCol.setStroke()
            pill.lineWidth = 1.0
            pill.stroke()
        }

        super.draw(dirtyRect)
    }
}

final class SakuraHoverPopUpButton: NSPopUpButton {
    var tipText: String = "" {
        didSet { setAccessibilityLabel(tipText) }
    }
    var onHoverOrFocusChanged: ((Bool, NSView, String) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverOrFocusChanged?(true, self, tipText)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverOrFocusChanged?(false, self, tipText)
    }

    override func mouseDown(with event: NSEvent) {
        onHoverOrFocusChanged?(false, self, tipText)
        super.mouseDown(with: event)
    }
}

final class ToolbarHoverBadgeView: FlippedView {
    private(set) var tipString: String = ""
    var arrowLocalX: CGFloat = 20.0 { didSet { needsDisplay = true } }
    private let arrowH: CGFloat = 4.5
    private let glassBg = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 12)
    private let textLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(glassBg)
        textLabel.isBezeled = false
        textLabel.drawsBackground = false
        textLabel.isEditable = false
        textLabel.isSelectable = false
        textLabel.alignment = .center
        textLabel.lineBreakMode = .byClipping
        addSubview(textLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func splitLabelAndShortcut(_ raw: String) -> (label: String, shortcut: String?) {
        if let range = raw.range(of: " (", options: .backwards), raw.hasSuffix(")") {
            let mainPart = String(raw[..<range.lowerBound])
            let keyPart = String(raw[range.lowerBound...])
            return (mainPart, keyPart)
        }
        return (raw, nil)
    }

    private func buildAttributedTip(for raw: String) -> NSAttributedString {
        let parts = splitLabelAndShortcut(raw)
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        let isDark = PreferencesManager.shared.isDarkUI
        let mainColor: NSColor = glassOn
            ? (isDark ? NSColor(calibratedWhite: 0.98, alpha: 1.0) : NSColor(calibratedWhite: 0.10, alpha: 1.0))
            : NSColor(calibratedWhite: 0.98, alpha: 1.0)
        let keyColor: NSColor = glassOn
            ? (isDark ? NSColor(srgbRed: 1.0, green: 0.72, blue: 0.34, alpha: 1.0) : NSColor(srgbRed: 0.82, green: 0.36, blue: 0.08, alpha: 1.0))
            : NSColor(srgbRed: 1.0, green: 0.74, blue: 0.36, alpha: 1.0)
        let out = NSMutableAttributedString(
            string: parts.label,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: mainColor
            ]
        )
        if let sc = parts.shortcut {
            out.append(NSAttributedString(
                string: sc,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: keyColor
                ]
            ))
        }
        return out
    }

    func setTip(_ text: String) -> NSSize {
        self.tipString = text
        let attr = buildAttributedTip(for: text)
        textLabel.attributedStringValue = attr
        let textSz = attr.size()
        let w = ceil(textSz.width) + 22.0
        let h = arrowH + 24.0
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        glassBg.isHidden = !glassOn
        glassBg.refreshGlass()
        needsLayout = true
        needsDisplay = true
        return NSSize(width: max(54.0, w), height: h)
    }

    override func layout() {
        super.layout()
        let bodyRect = NSRect(x: 0, y: arrowH, width: bounds.width, height: max(10, bounds.height - arrowH))
        glassBg.frame = bodyRect
        glassBg.glassCornerRadius = bodyRect.height * 0.5
        let textH = ceil(textLabel.attributedStringValue.size().height)
        let labelH = max(14, textH + 2)
        textLabel.frame = NSRect(x: 8, y: arrowH + floor((bodyRect.height - labelH) * 0.5), width: max(10, bounds.width - 16), height: labelH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !tipString.isEmpty else { return }
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        guard !glassOn else { return }
        let isDark = PreferencesManager.shared.isDarkUI
        let bodyRect = NSRect(x: 0.5, y: arrowH, width: max(10, bounds.width - 1.0), height: max(10, bounds.height - arrowH - 0.5))

        let bgCol = isDark
            ? NSColor(srgbRed: 0.085, green: 0.095, blue: 0.122, alpha: 0.97)
            : NSColor(srgbRed: 0.135, green: 0.148, blue: 0.180, alpha: 0.96)
        let borderCol = isDark
            ? NSColor(srgbRed: 0.42, green: 0.47, blue: 0.56, alpha: 0.92)
            : NSColor(srgbRed: 0.32, green: 0.35, blue: 0.42, alpha: 0.90)
        let r: CGFloat = 6.0
        let clampedArrowX = max(bodyRect.minX + r + 5.0, min(bodyRect.maxX - r - 5.0, arrowLocalX))
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bodyRect.minX + r, y: bodyRect.minY))
        path.line(to: NSPoint(x: clampedArrowX - 4.5, y: bodyRect.minY))
        path.line(to: NSPoint(x: clampedArrowX, y: 0.5))
        path.line(to: NSPoint(x: clampedArrowX + 4.5, y: bodyRect.minY))
        path.line(to: NSPoint(x: bodyRect.maxX - r, y: bodyRect.minY))
        path.appendArc(withCenter: NSPoint(x: bodyRect.maxX - r, y: bodyRect.minY + r), radius: r, startAngle: 270, endAngle: 360, clockwise: false)
        path.line(to: NSPoint(x: bodyRect.maxX, y: bodyRect.maxY - r))
        path.appendArc(withCenter: NSPoint(x: bodyRect.maxX - r, y: bodyRect.maxY - r), radius: r, startAngle: 0, endAngle: 90, clockwise: false)
        path.line(to: NSPoint(x: bodyRect.minX + r, y: bodyRect.maxY))
        path.appendArc(withCenter: NSPoint(x: bodyRect.minX + r, y: bodyRect.maxY - r), radius: r, startAngle: 90, endAngle: 180, clockwise: false)
        path.line(to: NSPoint(x: bodyRect.minX, y: bodyRect.minY + r))
        path.appendArc(withCenter: NSPoint(x: bodyRect.minX + r, y: bodyRect.minY + r), radius: r, startAngle: 180, endAngle: 270, clockwise: false)
        path.close()
        bgCol.setFill()
        path.fill()
        borderCol.setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}

final class SakuraToolbarStripView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    weak var target: AnyObject?
    var onHoverTip: ((String?, NSView?) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            window?.zoom(nil)
            return
        }
    }

    override func mouseDragged(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    private var buttonsByID: [String: SakuraToolButton] = [:]
    private var groupedButtons: [[SakuraToolButton]] = []
    private var groupGlassPills: [AnzuGlassSurfaceView] = []
    private var groupSeparators: [NSBox] = []
    private let rightGlassPill = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 11)
    private var rightPinnedButton: SakuraToolButton?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(target: AnyObject, groups: [[SakuraToolButtonSpec]], rightSpec: SakuraToolButtonSpec?, showLabels: Bool) {
        self.target = target
        subviews.forEach { $0.removeFromSuperview() }
        buttonsByID.removeAll()
        groupedButtons.removeAll()
        groupGlassPills.removeAll()
        groupSeparators.removeAll()
        rightPinnedButton = nil

        func makeButton(_ spec: SakuraToolButtonSpec) -> SakuraToolButton {
            let btn = SakuraToolButton()
            btn.showLabelMode = showLabels
            btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            btn.title = showLabels ? spec.title : ""
            btn.imagePosition = showLabels ? .imageLeading : .imageOnly
            if let img = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: spec.title) {
                btn.image = img
                btn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: showLabels ? 11.5 : 13.0, weight: .medium)
            }
            btn.tipText = spec.tooltip
            btn.toolTip = nil
            btn.target = target
            btn.action = spec.action
            btn.onHoverOrFocusChanged = { [weak self] active, senderView, tip in
                self?.onHoverTip?(active ? tip : nil, active ? senderView : nil)
            }
            btn.refreshAppearanceTint()
            buttonsByID[spec.id] = btn
            return btn
        }

        for (gIdx, group) in groups.enumerated() {
            let pill = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 11)
            addSubview(pill)
            groupGlassPills.append(pill)
            if gIdx > 0 {
                let sep = NSBox()
                sep.boxType = .separator
                addSubview(sep)
                groupSeparators.append(sep)
            }
            var btns: [SakuraToolButton] = []
            for spec in group {
                let btn = makeButton(spec)
                addSubview(btn)
                btns.append(btn)
            }
            groupedButtons.append(btns)
        }

        addSubview(rightGlassPill)
        if let rSpec = rightSpec {
            let rb = makeButton(rSpec)
            addSubview(rb)
            rightPinnedButton = rb
        }
        if let dmBtn = darkToggleBtnRef {
            dmBtn.onHoverOrFocusChanged = { [weak self] active, senderView, tip in
                self?.onHoverTip?(active ? tip : nil, active ? senderView : nil)
            }
            dmBtn.refreshAppearanceTint()
            addSubview(dmBtn)
        }
        needsLayout = true
    }

    var darkToggleBtnRef: SakuraToolButton?

    override func layout() {
        super.layout()
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        let h = bounds.height
        let pillH = min(30, max(24, h - 6))
        let pillY = floor((h - pillH) * 0.5)
        let btnH = min(24, max(20, pillH - 4))
        let btnY = floor((h - btnH) * 0.5)

        var rightEdge = bounds.width - 10
        var rightStart = rightEdge
        if let rBtn = rightPinnedButton {
            let rw = rBtn.preferredButtonWidth()
            rBtn.frame = NSRect(x: max(8, rightEdge - rw - (glassOn ? 4 : 0)), y: btnY, width: rw, height: btnH)
            rightEdge = rBtn.frame.minX - 2
            rightStart = rBtn.frame.minX
        }
        if let dmBtn = darkToggleBtnRef {
            if dmBtn.superview !== self { addSubview(dmBtn) }
            let dw = dmBtn.preferredButtonWidth()
            dmBtn.frame = NSRect(x: max(8, rightEdge - dw), y: btnY, width: dw, height: btnH)
            rightEdge = dmBtn.frame.minX - 4
            rightStart = dmBtn.frame.minX
        }
        if glassOn, let rBtn = rightPinnedButton {
            rightGlassPill.isHidden = false
            rightGlassPill.frame = NSRect(x: rightStart - 4, y: pillY, width: (rBtn.frame.maxX + 4) - (rightStart - 4), height: pillH)
            rightGlassPill.glassCornerRadius = pillH * 0.5
            rightGlassPill.refreshGlass()
        } else {
            rightGlassPill.isHidden = true
        }

        let maxLeftX = rightStart - 12
        var x: CGFloat = 10

        for (gIdx, btns) in groupedButtons.enumerated() {
            if gIdx > 0 {
                let sep = groupSeparators[gIdx - 1]
                if glassOn {
                    sep.isHidden = true
                    x += 8
                } else {
                    sep.frame = NSRect(x: x + 2, y: 7, width: 1, height: max(10, h - 14))
                    sep.isHidden = (x + 6 > maxLeftX)
                    x += 7
                }
            }
            let pill = groupGlassPills[gIdx]
            let groupStartX = x
            if glassOn { x += 4 }
            var anyVisible = false
            var lastMaxX = x
            for btn in btns {
                let bw = btn.preferredButtonWidth()
                let vis = (x + bw <= maxLeftX)
                btn.frame = NSRect(x: x, y: btnY, width: bw, height: btnH)
                btn.isHidden = !vis
                if vis {
                    anyVisible = true
                    lastMaxX = btn.frame.maxX
                }
                x += bw + 2
            }
            if glassOn { x += 2 }
            if glassOn && anyVisible {
                pill.isHidden = false
                pill.frame = NSRect(x: groupStartX, y: pillY, width: (lastMaxX + 4) - groupStartX, height: pillH)
                pill.glassCornerRadius = pillH * 0.5
                pill.refreshGlass()
            } else {
                pill.isHidden = true
            }
        }
    }

    func setActiveState(id: String, active: Bool) {
        guard let btn = buttonsByID[id] else { return }
        btn.isActiveToggle = active
    }

    func refreshAllButtonTints() {
        buttonsByID.values.forEach { $0.refreshAppearanceTint(); $0.needsDisplay = true }
        rightPinnedButton?.refreshAppearanceTint()
        rightPinnedButton?.needsDisplay = true
        darkToggleBtnRef?.refreshAppearanceTint()
        darkToggleBtnRef?.needsDisplay = true
        groupGlassPills.forEach { $0.refreshGlass() }
        rightGlassPill.refreshGlass()
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        if !PreferencesManager.shared.enableLiquidGlass {
            let bg = isDark
                ? NSColor(srgbRed: 0.155, green: 0.168, blue: 0.202, alpha: 1.0)
                : NSColor(calibratedWhite: 0.95, alpha: 1.0)
            bg.setFill()
            bounds.fill()
        }

        let sep = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.12)
            : NSColor(calibratedWhite: 0.0, alpha: 0.14)
        sep.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        line.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        line.stroke()
    }
}

// MARK: - Authentic Sakura Bottom Function Key Bar (F1 - F12)
final class SakuraFunctionKeyBarView: NSView {
    override var isFlipped: Bool { true }
    var onFunctionKey: ((Int) -> Void)?
    private var fnButtons: [NSButton] = []

    private let labels: [(Int, String)] = [
        (1, "F1:アウトライン"),
        (2, "F2:次マーク"),
        (3, "F3:次検索"),
        (4, "F4:プレビュー"),
        (5, "F5:再描画"),
        (6, "F6:小文字化"),
        (7, "F7:大文字化"),
        (8, "F8:全→半角"),
        (9, "F9:昇順ソート"),
        (10, "F10:重複削除"),
        (11, "F11:Grep"),
        (12, "F12:タグジャンプ")
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
        for (fNum, title) in labels {
            let btn = NSButton(title: title, target: self, action: #selector(fnClicked(_:)))
            btn.tag = fNum
            btn.bezelStyle = .smallSquare
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .medium)
            addSubview(btn)
            fnButtons.append(btn)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard !fnButtons.isEmpty else { return }
        let pad: CGFloat = 3
        let gap: CGFloat = 2
        let totalW = max(100, bounds.width - pad * 2 - gap * CGFloat(fnButtons.count - 1))
        let btnW = totalW / CGFloat(fnButtons.count)
        let btnH = max(18, bounds.height - 4)
        for (i, btn) in fnButtons.enumerated() {
            btn.frame = NSRect(x: pad + CGFloat(i) * (btnW + gap), y: 2, width: btnW, height: btnH)
        }
    }

    @objc private func fnClicked(_ sender: NSButton) {
        onFunctionKey?(sender.tag)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        if !PreferencesManager.shared.enableLiquidGlass {
            let bg = isDark
                ? NSColor(srgbRed: 0.125, green: 0.135, blue: 0.165, alpha: 1.0)
                : NSColor(calibratedWhite: 0.91, alpha: 1.0)
            bg.setFill()
            bounds.fill()
        }

        let topStroke = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.10)
            : NSColor(calibratedWhite: 0.0, alpha: 0.12)
        topStroke.setStroke()
        let top = NSBezierPath()
        top.move(to: NSPoint(x: 0, y: 0.5))
        top.line(to: NSPoint(x: bounds.width, y: 0.5))
        top.stroke()
    }
}

// MARK: - Chrome-Style Titlebar Tab Bar (Middle-Click Close + Horizontal Reorder + Drag Tear-Off!)
final class SakuraTabItemView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    let tabID: UUID
    var index: Int
    var isSelected: Bool
    var showTrailingDivider: Bool = false { didSet { if oldValue != showTrailingDivider { needsDisplay = true } } }
    var isClosing: Bool = false
    private var hasFileURL: Bool
    private var isHovered: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onDetach: ((Int) -> Void)?
    var onDetachAtScreenPoint: ((Int, NSPoint) -> Void)?
    var onTryDockToOtherWindow: ((Int, NSPoint) -> Bool)?
    var onDragHorizontal: ((Int, CGFloat) -> Void)?
    var onDragFinished: (() -> Void)?
    var onCloseOthers: ((Int) -> Void)?
    var onCompare: ((Int) -> Void)?
    var onCopyFullPath: ((Int) -> Void)?
    var onRevealInFinder: ((Int) -> Void)?
    var onOpenInTerminal: ((Int) -> Void)?

    private let glassCard = AnzuGlassSurfaceView(role: .floatingPill, cornerRadius: 8)
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeBtn = NSButton(title: "", target: nil, action: nil)
    private var dragStartScreenPt: NSPoint?
    private var didTearOff: Bool = false

    init(index: Int, tab: DocumentTab, selected: Bool) {
        self.tabID = tab.id
        self.index = index
        self.isSelected = selected
        self.hasFileURL = (tab.fileURL != nil)
        super.init(frame: .zero)
        self.wantsLayer = true
        self.layer?.masksToBounds = true

        addSubview(glassCard)

        titleLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(iconView)
        addSubview(titleLabel)

        closeBtn.isBordered = false
        closeBtn.wantsLayer = true
        if let xImg = NSImage(systemSymbolName: "xmark", accessibilityDescription: "閉じる") {
            closeBtn.image = xImg
            closeBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
            closeBtn.imagePosition = .imageOnly
        } else {
            closeBtn.title = "×"
            closeBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        }
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        addSubview(closeBtn)

        update(index: index, tab: tab, selected: selected)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(index: Int, tab: DocumentTab, selected: Bool) {
        self.index = index
        self.isSelected = selected
        self.hasFileURL = (tab.fileURL != nil)

        let dirtyMark = tab.isDirty ? "● " : ""
        let tailMark = tab.isTailFollowEnabled ? "[TAIL] " : ""
        titleLabel.stringValue = "\(dirtyMark)\(tailMark)\(tab.title)"

        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        let ext = tab.fileURL?.pathExtension.lowercased() ?? ""
        let isCSVTab = (ext == "csv" || ext == "tsv")
        let symName = tab.isTailFollowEnabled ? "arrow.down.doc" : (tab.isGrepResult ? "magnifyingglass" : (isCSVTab ? "tablecells" : "doc.text"))
        if let img = NSImage(systemSymbolName: symName, accessibilityDescription: nil) {
            iconView.image = img
            iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: selected ? .semibold : .regular)
            if selected {
                iconView.contentTintColor = isDark
                    ? NSColor(srgbRed: 1.0, green: 0.60, blue: 0.28, alpha: 1.0)
                    : NSColor(srgbRed: 0.86, green: 0.40, blue: 0.12, alpha: 1.0)
            } else {
                iconView.contentTintColor = isDark
                    ? NSColor(calibratedWhite: 0.62, alpha: 0.88)
                    : NSColor(calibratedWhite: 0.42, alpha: 0.88)
            }
        }

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: selected ? .semibold : .regular)
        if isDark {
            titleLabel.textColor = selected ? NSColor(calibratedWhite: 0.97, alpha: 1.0) : NSColor(calibratedWhite: 0.70, alpha: 0.92)
        } else {
            titleLabel.textColor = selected ? NSColor(calibratedWhite: 0.08, alpha: 1.0) : NSColor(calibratedWhite: 0.30, alpha: 0.92)
        }

        glassCard.isHidden = !(glassOn && selected)
        if glassOn && selected {
            glassCard.customTintColor = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.08)
                : NSColor(calibratedWhite: 1.0, alpha: 0.55)
            glassCard.refreshGlass()
        }
        refreshCloseButtonAppearance()
        needsLayout = true
        needsDisplay = true
    }

    private func refreshCloseButtonAppearance() {
        let isDark = PreferencesManager.shared.isDarkUI
        let showStrong = isSelected || isHovered
        closeBtn.alphaValue = showStrong ? 0.85 : 0.32
        closeBtn.contentTintColor = isDark
            ? NSColor(calibratedWhite: showStrong ? 0.88 : 0.68, alpha: 1.0)
            : NSColor(calibratedWhite: showStrong ? 0.25 : 0.45, alpha: 1.0)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isClosing else { return }
        isHovered = true
        refreshCloseButtonAppearance()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        refreshCloseButtonAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return isClosing ? nil : super.hitTest(point)
    }

    func preferredWidth() -> CGFloat {
        titleLabel.sizeToFit()
        return min(216, max(116, titleLabel.frame.width + 56))
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let cardRect = bounds.insetBy(dx: 1.5, dy: 2.0)
        glassCard.frame = cardRect
        glassCard.glassCornerRadius = 8.0
        iconView.frame = NSRect(x: 10, y: floor((h - 14) * 0.5), width: 14, height: 14)
        closeBtn.frame = NSRect(x: bounds.width - 23, y: floor((h - 16) * 0.5), width: 16, height: 16)
        titleLabel.frame = NSRect(x: 27, y: floor((h - 16) * 0.5), width: max(20, bounds.width - 54), height: 16)
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            onClose?(index)
            return
        }
        super.otherMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isClosing else { return }
        if event.buttonNumber == 2 {
            onClose?(index)
            return
        }
        didTearOff = false
        dragStartScreenPt = NSEvent.mouseLocation
        onSelect?(index)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isClosing, !didTearOff, let startPt = dragStartScreenPt else { return }
        let curScreen = NSEvent.mouseLocation
        let dy = abs(curScreen.y - startPt.y)
        let dx = curScreen.x - startPt.x

        if (dy > 14 || abs(dx) > 24), onTryDockToOtherWindow?(index, curScreen) == true {
            didTearOff = true
            NSCursor.arrow.set()
            return
        }

        if dy > 32 {
            didTearOff = true
            NSCursor.arrow.set()
            onDetachAtScreenPoint?(index, curScreen)
            return
        }

        if abs(dx) > 4 {
            onDragHorizontal?(index, curScreen.x)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let curScreen = NSEvent.mouseLocation
        if !didTearOff, let startPt = dragStartScreenPt, hypot(curScreen.x - startPt.x, curScreen.y - startPt.y) > 12 {
            _ = onTryDockToOtherWindow?(index, curScreen)
        }
        dragStartScreenPt = nil
        if !didTearOff {
            onDragFinished?()
        }
        didTearOff = false
    }

    @objc private func closeTapped() { onClose?(index) }
    @objc private func detachTapped() { onDetach?(index) }
    @objc private func compareTapped() { onCompare?(index) }
    @objc private func closeOthersTapped() { onCloseOthers?(index) }
    @objc private func copyFullPathTapped() { onCopyFullPath?(index) }
    @objc private func revealInFinderTapped() { onRevealInFinder?(index) }
    @objc private func openInTerminalTapped() { onOpenInTerminal?(index) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.autoenablesItems = false

        let pCopy = NSMenuItem(title: "フルパスをコピー", action: #selector(copyFullPathTapped), keyEquivalent: "")
        pCopy.target = self; pCopy.isEnabled = hasFileURL
        m.addItem(pCopy)

        let pFinder = NSMenuItem(title: "Finderで表示", action: #selector(revealInFinderTapped), keyEquivalent: "")
        pFinder.target = self; pFinder.isEnabled = hasFileURL
        m.addItem(pFinder)

        let pTerm = NSMenuItem(title: "このフォルダをターミナルで開く", action: #selector(openInTerminalTapped), keyEquivalent: "")
        pTerm.target = self; pTerm.isEnabled = hasFileURL
        m.addItem(pTerm)

        m.addItem(.separator())
        let c = NSMenuItem(title: "表示中のタブと比較", action: #selector(compareTapped), keyEquivalent: "")
        c.target = self; c.isEnabled = !isSelected
        m.addItem(c)
        m.addItem(.separator())
        let d = NSMenuItem(title: "このタブを別ウィンドウへ切り出す", action: #selector(detachTapped), keyEquivalent: "")
        d.target = self
        m.addItem(d)
        m.addItem(.separator())
        let o = NSMenuItem(title: "このタブ以外をすべて閉じる", action: #selector(closeOthersTapped), keyEquivalent: "")
        o.target = self
        m.addItem(o)
        let x = NSMenuItem(title: "閉じる (ホイールクリック)", action: #selector(closeTapped), keyEquivalent: "")
        x.target = self
        m.addItem(x)
        return m
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let glassOn = PreferencesManager.shared.enableLiquidGlass
        let cardRect = bounds.insetBy(dx: 1.5, dy: 2.0)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 8.0, yRadius: 8.0)

        if glassOn {
            if !isSelected && isHovered {
                let hovFill = isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.08)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.06)
                hovFill.setFill()
                cardPath.fill()
            }
            if !isSelected && showTrailingDivider && !isHovered {
                let divCol = isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.13)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.13)
                divCol.setStroke()
                let div = NSBezierPath()
                div.move(to: NSPoint(x: bounds.width - 0.5, y: 7))
                div.line(to: NSPoint(x: bounds.width - 0.5, y: bounds.height - 7))
                div.stroke()
            }
            return
        }

        if isSelected {
            let activeBg = isDark
                ? NSColor(srgbRed: 0.185, green: 0.200, blue: 0.240, alpha: 1.0)
                : NSColor(calibratedWhite: 0.99, alpha: 1.0)
            activeBg.setFill()
            cardPath.fill()

            let activeBorder = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
                : NSColor(calibratedWhite: 0.0, alpha: 0.14)
            activeBorder.setStroke()
            cardPath.lineWidth = 1.0
            cardPath.stroke()
        } else {
            if isHovered {
                let hovBg = isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.07)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.06)
                hovBg.setFill()
                cardPath.fill()
            }
            if showTrailingDivider && !isHovered {
                let divCol = isDark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.14)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.14)
                divCol.setStroke()
                let div = NSBezierPath()
                div.move(to: NSPoint(x: bounds.width - 0.5, y: 7))
                div.line(to: NSPoint(x: bounds.width - 0.5, y: bounds.height - 7))
                div.stroke()
            }
        }
    }
}

final class ModernTabBarView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            window?.zoom(nil)
            return
        }
    }

    override func mouseDragged(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    private let addBtn = SakuraToolButton()
    private var tabItemViews: [SakuraTabItemView] = []
    private var viewsByID: [UUID: SakuraTabItemView] = [:]
    private var departingViews: [SakuraTabItemView] = []
    private var isAnimatingTransition: Bool = false
    let trafficLightInset: CGFloat = 78.0

    var onSelectTab: ((Int) -> Void)?
    var onCloseTab: ((Int) -> Void)?
    var onNewTab: (() -> Void)?
    var onDetachTab: ((Int) -> Void)?
    var onDetachTabAtScreenPoint: ((Int, NSPoint) -> Void)?
    var onTryDockTabToOtherWindow: ((Int, NSPoint) -> Bool)?
    var onMoveTab: ((Int, Int) -> Void)?
    var onDropFileURLs: (([URL]) -> Void)?
    var onCloseOtherTabs: ((Int) -> Void)?
    var onCompareTab: ((Int) -> Void)?
    var onCopyFullPathTab: ((Int) -> Void)?
    var onRevealInFinderTab: ((Int) -> Void)?
    var onOpenInTerminalTab: ((Int) -> Void)?
    var onHoverTip: ((String?, NSView?) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true

        addBtn.showLabelMode = false
        if let plusImg = NSImage(systemSymbolName: "plus", accessibilityDescription: "新規タブ") {
            addBtn.image = plusImg
            addBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        } else {
            addBtn.title = "+"
        }
        addBtn.target = self
        addBtn.action = #selector(plusClicked)
        addBtn.tipText = "新規タブを追加 (⌘T)"
        addBtn.toolTip = nil
        addBtn.onHoverOrFocusChanged = { [weak self] active, senderView, tip in
            self?.onHoverTip?(active ? tip : nil, active ? senderView : nil)
        }
        addBtn.refreshAppearanceTint()
        addSubview(addBtn)
        registerForDraggedTypes([.fileURL])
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

    required init?(coder: NSCoder) { fatalError() }

    @objc private func plusClicked() { onNewTab?() }

    private func computeTabFrames(for items: [SakuraTabItemView]) -> (tabFrames: [NSRect], plusFrame: NSRect) {
        let h = bounds.height
        let w = bounds.width
        let tabH = min(28.0, max(22.0, h - 8.0))
        let tabY = floor((h - tabH) * 0.5)

        let availableForTabs = max(120, w - trafficLightInset - 40)
        let count = max(1, items.count)
        let gap: CGFloat = 3.0
        var widths = items.map { $0.preferredWidth() }
        let sumW = widths.reduce(0, +) + CGFloat(max(0, count - 1)) * gap
        if sumW > availableForTabs {
            let eachW = max(72, floor((availableForTabs - CGFloat(max(0, count - 1)) * gap) / CGFloat(count)))
            widths = Array(repeating: eachW, count: items.count)
        }

        var x: CGFloat = trafficLightInset
        var frames: [NSRect] = []
        for iw in widths {
            frames.append(NSRect(x: x, y: tabY, width: iw, height: tabH))
            x += iw + gap
        }
        let plusSize: CGFloat = 24.0
        let plusX = min(max(trafficLightInset, w - plusSize - 8), x + 3)
        let plusFrame = NSRect(x: plusX, y: floor((h - plusSize) * 0.5), width: plusSize, height: plusSize)
        return (frames, plusFrame)
    }

    func reload(tabs: [DocumentTab], activeIndex: Int, animated: Bool = true) {
        let oldIDs = tabItemViews.map { $0.tabID }
        let newIDs = tabs.map { $0.id }
        let newIDSet = Set(newIDs)
        let canAnimate = animated && bounds.width > 50 && !oldIDs.isEmpty

        var newlyDeparting: [SakuraTabItemView] = []
        for oldView in tabItemViews where !newIDSet.contains(oldView.tabID) {
            viewsByID.removeValue(forKey: oldView.tabID)
            if canAnimate {
                oldView.isClosing = true
                newlyDeparting.append(oldView)
                departingViews.append(oldView)
            } else {
                oldView.removeFromSuperview()
            }
        }

        var nextViews: [SakuraTabItemView] = []
        var newlyAdded: [SakuraTabItemView] = []
        for (i, t) in tabs.enumerated() {
            let isSel = (i == activeIndex)
            let v: SakuraTabItemView
            if let existing = viewsByID[t.id] {
                existing.update(index: i, tab: t, selected: isSel)
                v = existing
            } else {
                v = SakuraTabItemView(index: i, tab: t, selected: isSel)
                v.onSelect = { [weak self] idx in self?.onSelectTab?(idx) }
                v.onClose = { [weak self] idx in self?.onCloseTab?(idx) }
                v.onDetach = { [weak self] idx in self?.onDetachTab?(idx) }
                v.onDetachAtScreenPoint = { [weak self] idx, pt in self?.onDetachTabAtScreenPoint?(idx, pt) }
                v.onTryDockToOtherWindow = { [weak self] idx, pt in self?.onTryDockTabToOtherWindow?(idx, pt) ?? false }
                v.onDragHorizontal = { [weak self] idx, screenX in self?.handleTabHorizontalDrag(fromIndex: idx, screenX: screenX) }
                v.onDragFinished = { [weak self] in self?.needsLayout = true }
                v.onCompare = { [weak self] idx in self?.onCompareTab?(idx) }
                v.onCloseOthers = { [weak self] idx in self?.onCloseOtherTabs?(idx) }
                v.onCopyFullPath = { [weak self] idx in self?.onCopyFullPathTab?(idx) }
                v.onRevealInFinder = { [weak self] idx in self?.onRevealInFinderTab?(idx) }
                v.onOpenInTerminal = { [weak self] idx in self?.onOpenInTerminalTab?(idx) }
                addSubview(v)
                viewsByID[t.id] = v
                newlyAdded.append(v)
            }
            nextViews.append(v)
        }

        for i in 0..<nextViews.count {
            let isLast = (i == nextViews.count - 1)
            let nextSelected = !isLast && nextViews[i + 1].isSelected
            nextViews[i].showTrailingDivider = !isLast && !nextViews[i].isSelected && !nextSelected
        }

        tabItemViews = nextViews
        let structureChanged = (oldIDs != newIDs)

        if canAnimate && structureChanged {
            let (targetFrames, targetPlusFrame) = computeTabFrames(for: tabItemViews)
            for added in newlyAdded {
                if let idx = tabItemViews.firstIndex(where: { $0 === added }), idx < targetFrames.count {
                    let tf = targetFrames[idx]
                    added.frame = NSRect(x: tf.minX, y: tf.minY, width: max(18, tf.width * 0.25), height: tf.height)
                    added.alphaValue = 0.0
                }
            }

            isAnimatingTransition = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                for (i, item) in tabItemViews.enumerated() where i < targetFrames.count {
                    item.animator().frame = targetFrames[i]
                    item.animator().alphaValue = 1.0
                }
                for dep in newlyDeparting {
                    let f = dep.frame
                    dep.animator().frame = NSRect(x: f.minX, y: f.minY, width: 8, height: f.height)
                    dep.animator().alphaValue = 0.0
                }
                addBtn.animator().frame = targetPlusFrame
            }, completionHandler: { [weak self] in
                guard let self = self else { return }
                self.isAnimatingTransition = false
                for dep in newlyDeparting {
                    dep.removeFromSuperview()
                    self.departingViews.removeAll { $0 === dep }
                }
            })
        } else {
            needsLayout = true
        }
        needsDisplay = true
    }

    private func handleTabHorizontalDrag(fromIndex: Int, screenX: CGFloat) {
        guard let win = window, fromIndex >= 0 && fromIndex < tabItemViews.count else { return }
        let winPt = win.convertPoint(fromScreen: NSPoint(x: screenX, y: 0))
        let localPt = convert(winPt, from: nil)
        for (targetIdx, item) in tabItemViews.enumerated() where targetIdx != fromIndex {
            let midX = item.frame.midX
            if (fromIndex < targetIdx && localPt.x > midX) || (fromIndex > targetIdx && localPt.x < midX) {
                onMoveTab?(fromIndex, targetIdx)
                break
            }
        }
    }

    override func layout() {
        super.layout()
        guard !isAnimatingTransition else { return }
        let (frames, plusFrame) = computeTabFrames(for: tabItemViews)
        for (i, item) in tabItemViews.enumerated() where i < frames.count {
            item.frame = frames[i]
            item.alphaValue = 1.0
        }
        addBtn.frame = plusFrame
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        addBtn.refreshAppearanceTint()
        if !PreferencesManager.shared.enableLiquidGlass {
            let bg = isDark
                ? NSColor(srgbRed: 0.095, green: 0.102, blue: 0.125, alpha: 1.0)
                : NSColor(calibratedWhite: 0.85, alpha: 1.0)
            bg.setFill()
            bounds.fill()
        }

        let sep = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.11)
            : NSColor(calibratedWhite: 0.0, alpha: 0.13)
        sep.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        line.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        line.stroke()
    }
}

// MARK: - Authentic Sakura Column Ruler (with Inverted Triangle Cursor Marker)
final class ColumnRulerView: NSView {
    var charWidth: CGFloat = 7.8 { didSet { needsDisplay = true } }
    var horizontalOffset: CGFloat = 0.0 { didSet { needsDisplay = true } }
    var leftInset: CGFloat = 6.0
    var cursorColumn: Int = 0 { didSet { needsDisplay = true } }
    var cursorPixelX: CGFloat? { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let spec = PreferencesManager.shared.prefs.spec(for: .ruler)
        guard spec.visible else {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            return
        }
        spec.bg.nsColor.setFill()
        bounds.fill()

        let fg = spec.fg.nsColor
        fg.withAlphaComponent(0.55).setStroke()
        let bottomLine = NSBezierPath()
        bottomLine.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        bottomLine.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        bottomLine.stroke()

        guard charWidth > 2 else { return }

        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold),
            .foregroundColor: fg
        ]

        let startCol = max(0, Int(floor((horizontalOffset - leftInset) / charWidth)))
        let maxCol = startCol + Int(ceil(bounds.width / charWidth)) + 4

        fg.setStroke()
        for col in startCol...maxCol {
            let x = leftInset - horizontalOffset + CGFloat(col) * charWidth
            if x < -20 || x > bounds.width + 20 { continue }

            let p = NSBezierPath()
            if col % 10 == 0 {
                p.move(to: NSPoint(x: x + 0.5, y: bounds.height - 11))
                p.line(to: NSPoint(x: x + 0.5, y: bounds.height - 1))
                p.stroke()
                if col > 0 {
                    let label = "\(col / 10)" as NSString
                    label.draw(at: NSPoint(x: x + 2, y: 0), withAttributes: numAttrs)
                }
            } else if col % 5 == 0 {
                p.move(to: NSPoint(x: x + 0.5, y: bounds.height - 7.5))
                p.line(to: NSPoint(x: x + 0.5, y: bounds.height - 1))
                p.stroke()
            } else {
                p.move(to: NSPoint(x: x + 0.5, y: bounds.height - 3.5))
                p.line(to: NSPoint(x: x + 0.5, y: bounds.height - 1))
                p.stroke()
            }
        }

        let cx = (cursorPixelX ?? (leftInset + CGFloat(cursorColumn) * charWidth)) - horizontalOffset
        if cx >= -10 && cx <= bounds.width + 10 {
            let markerCol = PreferencesManager.shared.isDarkUI
                ? NSColor(srgbRed: 0.98, green: 0.68, blue: 0.32, alpha: 0.90)
                : NSColor(srgbRed: 0.15, green: 0.15, blue: 0.18, alpha: 0.85)
            markerCol.setFill()
            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: cx - 4.5, y: bounds.height - 9))
            tri.line(to: NSPoint(x: cx + 5.5, y: bounds.height - 9))
            tri.line(to: NSPoint(x: cx + 0.5, y: bounds.height - 1))
            tri.close()
            tri.fill()
            NSRect(x: cx, y: 0, width: max(2.0, charWidth), height: bounds.height - 9).fill(using: .sourceOver)
        }
    }
}

// MARK: - Authentic Sakura Line Number Gutter (Strictly Clipped to Bounds!)
final class LineNumberGutterView: NSView {
    weak var textView: AnzuTextView?
    weak var activeTab: DocumentTab?
    var onToggleBookmarkAtLine: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        guard let tv = textView else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let visibleOriginY = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
        let textY = pt.y - tv.textContainerInset.height + visibleOriginY
        let lineH = tv.editorLineHeight
        let clickedLine = max(1, Int(floor(max(0, textY) / max(1, lineH))) + 1)
        onToggleBookmarkAtLine?(clickedLine)
    }

    override func draw(_ dirtyRect: NSRect) {
        let prefs = PreferencesManager.shared.prefs
        let spec = prefs.spec(for: .lineNumber)
        spec.bg.nsColor.setFill()
        bounds.fill()

        let sepColor = spec.fg.nsColor.withAlphaComponent(0.45)
        sepColor.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: bounds.width - 1.5, y: 0))
        border.line(to: NSPoint(x: bounds.width - 1.5, y: bounds.height))
        border.stroke()

        guard spec.visible, let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }

        let visibleRect = tv.enclosingScrollView?.contentView.bounds ?? tv.bounds
        let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let nsString = tv.liveText
        let currentLineIndex = tv.currentCursorLineAndColumn().line

        let gutterPt = max(9.0, min(32.0, tv.editorFont.pointSize * 0.84))
        let normalAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: gutterPt, weight: .regular),
            .foregroundColor: spec.fg.nsColor
        ]
        let activeNumCol = PreferencesManager.shared.isDarkUI
            ? NSColor(srgbRed: 1.0, green: 0.64, blue: 0.28, alpha: 1.0)
            : NSColor(srgbRed: 0.85, green: 0.25, blue: 0.08, alpha: 1.0)
        let activeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: gutterPt, weight: .bold),
            .foregroundColor: activeNumCol
        ]

        let savedSnap = activeTab?.savedLinesSnapshot ?? []
        let bookmarks = activeTab?.bookmarkedLines ?? []
        let bmSpec = prefs.spec(for: .bookmarkLine)

        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        var lineNumber = tv.lineNumberAtUTF16Offset(charRange.location)

        var idx = charRange.location
        let upper = NSMaxRange(charRange)
        while idx < upper {
            let lineRange = nsString.lineRange(for: NSRange(location: idx, length: 0))
            let gIdx = lm.glyphIndexForCharacter(at: lineRange.location)
            var rect = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
            rect.origin.y += tv.textContainerInset.height - visibleRect.origin.y

            if bookmarks.contains(lineNumber) && bmSpec.visible {
                bmSpec.fg.nsColor.withAlphaComponent(0.28).setFill()
                NSRect(x: 0, y: rect.origin.y, width: bounds.width - 2, height: rect.height).fill()
                bmSpec.fg.nsColor.setFill()
                NSRect(x: 2, y: rect.origin.y + 3, width: 5, height: max(4, rect.height - 6)).fill()
            }

            let isLineModified: Bool = {
                let arrIdx = lineNumber - 1
                guard arrIdx >= 0 else { return false }
                if arrIdx >= savedSnap.count { return true }
                var trimLen = lineRange.length
                while trimLen > 0 {
                    let ch = nsString.character(at: lineRange.location + trimLen - 1)
                    if ch == 0x000A || ch == 0x000D { trimLen -= 1 } else { break }
                }
                let curLine = trimLen > 0 ? nsString.substring(with: NSRange(location: lineRange.location, length: trimLen)) : ""
                return curLine != savedSnap[arrIdx]
            }()
            if isLineModified {
                NSColor(srgbRed: 0.92, green: 0.56, blue: 0.12, alpha: 0.95).setFill()
                NSRect(x: bounds.width - 4.5, y: rect.origin.y + 1, width: 3.0, height: max(2, rect.height - 2)).fill()
            }

            let label = "\(lineNumber)" as NSString
            let attrs = (lineNumber == currentLineIndex) ? activeAttrs : normalAttrs
            let sz = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: bounds.width - sz.width - 5, y: rect.origin.y + (rect.height - sz.height) * 0.5), withAttributes: attrs)

            lineNumber += 1
            idx = NSMaxRange(lineRange)
        }

        if nsString.length == 0 {
            let label = "1" as NSString
            let sz = label.size(withAttributes: activeAttrs)
            label.draw(at: NSPoint(x: bounds.width - sz.width - 5, y: tv.textContainerInset.height + (tv.editorLineHeight - sz.height) * 0.5), withAttributes: activeAttrs)
        }
    }
}

// MARK: - Horizontal Split Divider Bar (v3.17 Same-File Top/Bottom Split View)
final class SplitDividerBarView: FlippedView {
    var onDragDeltaY: ((CGFloat) -> Void)?
    var onDoubleClickReset: (() -> Void)?
    private var lastScreenY: CGFloat?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClickReset?()
            return
        }
        lastScreenY = NSEvent.mouseLocation.y
    }

    override func mouseDragged(with event: NSEvent) {
        guard let prev = lastScreenY else { return }
        let cur = NSEvent.mouseLocation.y
        // Screen Y grows upward while FlippedView Y grows downward
        let dyFlipped = prev - cur
        if abs(dyFlipped) >= 1.0 {
            lastScreenY = cur
            onDragDeltaY?(dyFlipped)
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastScreenY = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let bg = isDark
            ? NSColor(srgbRed: 0.145, green: 0.158, blue: 0.192, alpha: 1.0)
            : NSColor(calibratedWhite: 0.89, alpha: 1.0)
        bg.setFill()
        bounds.fill()

        let lineCol = isDark
            ? NSColor(srgbRed: 0.28, green: 0.30, blue: 0.36, alpha: 1.0)
            : NSColor(calibratedWhite: 0.72, alpha: 1.0)
        lineCol.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: 0, y: 0.5))
        border.line(to: NSPoint(x: bounds.width, y: 0.5))
        border.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        border.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        border.stroke()

        let gripW: CGFloat = 34
        let gripRect = NSRect(x: (bounds.width - gripW) * 0.5, y: (bounds.height - 2) * 0.5, width: gripW, height: 2)
        let gripCol = isDark ? NSColor(calibratedWhite: 0.52, alpha: 0.85) : NSColor(calibratedWhite: 0.50, alpha: 0.85)
        gripCol.setFill()
        gripRect.fill()
    }
}

// MARK: - Live Streaming Grep Progress Bar (Real-Time Scan Path & Hit Counter)
final class GrepLiveProgressBarView: FlippedView {
    var onCancel: (() -> Void)?
    var onRerun: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let cancelBtn = NSButton(title: "中断", target: nil, action: nil)
    private let rerunBtn = NSButton(title: "再検索", target: nil, action: nil)
    private let dismissBtn = NSButton(title: "×", target: nil, action: nil)

    private var isRunningState: Bool = false
    private var isCancelledState: Bool = false
    private var spinAngle: CGFloat = 0
    private var animTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        pathLabel.font = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(pathLabel)

        cancelBtn.bezelStyle = .recessed
        cancelBtn.controlSize = .small
        cancelBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelClicked)
        addSubview(cancelBtn)

        rerunBtn.bezelStyle = .recessed
        rerunBtn.controlSize = .small
        rerunBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        rerunBtn.target = self
        rerunBtn.action = #selector(rerunClicked)
        addSubview(rerunBtn)

        dismissBtn.isBordered = false
        dismissBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        dismissBtn.toolTip = "進捗バーを閉じる"
        dismissBtn.target = self
        dismissBtn.action = #selector(dismissClicked)
        addSubview(dismissBtn)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        animTimer?.invalidate()
    }

    @objc private func cancelClicked() { onCancel?() }
    @objc private func rerunClicked() { onRerun?() }
    @objc private func dismissClicked() { onDismiss?() }

    func update(with snap: GrepProgressSnapshot) {
        isRunningState = snap.isRunning
        isCancelledState = snap.isCancelled

        let modeWord = snap.doReplace ? "Grep一括置換" : "Grep検索"
        let hitWord = snap.doReplace ? "置換" : "一致"
        let isDark = PreferencesManager.shared.isDarkUI
        let binNote = snap.skippedBinaryFiles > 0 ? " · バイナリ除外 \(snap.skippedBinaryFiles)" : ""

        if snap.isRunning {
            statusLabel.stringValue = "\(modeWord)中: \(snap.scannedFiles) 件走査\(binNote) / \(snap.totalHits) 件\(hitWord) (\(snap.matchedFiles) ファイル)"
            pathLabel.stringValue = "走査位置: \(snap.currentRelPath)"
            statusLabel.textColor = isDark
                ? NSColor(srgbRed: 1.0, green: 0.72, blue: 0.34, alpha: 1.0)
                : NSColor(srgbRed: 0.80, green: 0.34, blue: 0.04, alpha: 1.0)
            cancelBtn.isHidden = false
            rerunBtn.isHidden = true
            dismissBtn.isHidden = true
            startSpinnerIfNeeded()
        } else {
            stopSpinner()
            let sec = String(format: "%.2f秒", snap.elapsedSeconds)
            if snap.isCancelled {
                statusLabel.stringValue = "\(modeWord)中断: \(snap.scannedFiles) 件走査時点\(binNote) / \(snap.totalHits) 件\(hitWord) (\(sec))"
                statusLabel.textColor = isDark
                    ? NSColor(srgbRed: 0.96, green: 0.62, blue: 0.36, alpha: 1.0)
                    : NSColor(srgbRed: 0.76, green: 0.32, blue: 0.08, alpha: 1.0)
            } else {
                statusLabel.stringValue = "\(modeWord)完了: \(snap.scannedFiles) 件走査\(binNote) / \(snap.totalHits) 件\(hitWord) (\(snap.matchedFiles) ファイル · \(sec))"
                statusLabel.textColor = isDark
                    ? NSColor(srgbRed: 0.46, green: 0.88, blue: 0.66, alpha: 1.0)
                    : NSColor(srgbRed: 0.08, green: 0.48, blue: 0.26, alpha: 1.0)
            }
            let prettyRoot = snap.rootFolder.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            pathLabel.stringValue = "対象フォルダ: \(prettyRoot)"
            cancelBtn.isHidden = true
            rerunBtn.isHidden = snap.doReplace
            dismissBtn.isHidden = false
        }

        pathLabel.textColor = isDark
            ? NSColor(calibratedWhite: 0.80, alpha: 1.0)
            : NSColor(calibratedWhite: 0.28, alpha: 1.0)
        dismissBtn.contentTintColor = isDark
            ? NSColor(calibratedWhite: 0.75, alpha: 1.0)
            : NSColor(calibratedWhite: 0.35, alpha: 1.0)

        needsLayout = true
        needsDisplay = true
    }

    private func startSpinnerIfNeeded() {
        guard animTimer == nil else { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 0.055, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.spinAngle = (self.spinAngle + 28.0).truncatingRemainder(dividingBy: 360.0)
            self.setNeedsDisplay(NSRect(x: 0, y: 0, width: 30, height: self.bounds.height))
        }
    }

    func stopSpinner() {
        animTimer?.invalidate()
        animTimer = nil
    }

    override func layout() {
        super.layout()
        let W = bounds.width
        let H = bounds.height
        guard W > 60 && H > 10 else { return }

        var rightX = W - 8
        if !cancelBtn.isHidden {
            let cw: CGFloat = 54
            cancelBtn.frame = NSRect(x: max(30, rightX - cw), y: floor((H - 20) * 0.5), width: cw, height: 20)
            rightX -= (cw + 8)
        } else {
            if !dismissBtn.isHidden {
                dismissBtn.frame = NSRect(x: max(30, rightX - 20), y: floor((H - 20) * 0.5), width: 20, height: 20)
                rightX -= 24
            }
            if !rerunBtn.isHidden {
                let rw: CGFloat = 58
                rerunBtn.frame = NSRect(x: max(30, rightX - rw), y: floor((H - 20) * 0.5), width: rw, height: 20)
                rightX -= (rw + 8)
            }
        }

        let leftStart: CGFloat = 28
        let availW = max(80, rightX - leftStart)
        statusLabel.sizeToFit()
        let statusW = min(availW, ceil(statusLabel.frame.width) + 6)
        let textY = floor((H - 16) * 0.5)
        statusLabel.frame = NSRect(x: leftStart, y: textY, width: statusW, height: 16)

        let pathX = leftStart + statusW + 12
        let pathW = rightX - pathX
        if pathW >= 90 {
            pathLabel.isHidden = false
            pathLabel.frame = NSRect(x: pathX, y: textY, width: pathW, height: 16)
        } else {
            pathLabel.isHidden = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        let bg = isDark
            ? NSColor(srgbRed: 0.140, green: 0.155, blue: 0.192, alpha: 1.0)
            : NSColor(srgbRed: 0.945, green: 0.955, blue: 0.975, alpha: 1.0)
        bg.setFill()
        bounds.fill()

        // Vector status indicator (spinner arc while running, crisp check/stop circle when finished)
        let cx: CGFloat = 15.0
        let cy: CGFloat = bounds.height * 0.5
        let r: CGFloat = 6.0

        if isRunningState {
            let trackCol = isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.16) : NSColor(calibratedWhite: 0.0, alpha: 0.14)
            trackCol.setStroke()
            let track = NSBezierPath()
            track.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 0, endAngle: 360)
            track.lineWidth = 1.8
            track.stroke()

            let arcCol = isDark
                ? NSColor(srgbRed: 1.0, green: 0.66, blue: 0.26, alpha: 1.0)
                : NSColor(srgbRed: 0.88, green: 0.38, blue: 0.06, alpha: 1.0)
            arcCol.setStroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: spinAngle, endAngle: spinAngle + 250)
            arc.lineWidth = 2.0
            arc.lineCapStyle = .round
            arc.stroke()
        } else if isCancelledState {
            let col = isDark
                ? NSColor(srgbRed: 0.96, green: 0.58, blue: 0.32, alpha: 1.0)
                : NSColor(srgbRed: 0.80, green: 0.32, blue: 0.08, alpha: 1.0)
            col.setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            circle.lineWidth = 1.6
            circle.stroke()
            col.setFill()
            NSRect(x: cx - 2.5, y: cy - 2.5, width: 5.0, height: 5.0).fill()
        } else {
            let col = isDark
                ? NSColor(srgbRed: 0.40, green: 0.86, blue: 0.62, alpha: 1.0)
                : NSColor(srgbRed: 0.08, green: 0.54, blue: 0.28, alpha: 1.0)
            col.setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            circle.lineWidth = 1.6
            circle.stroke()

            let chk = NSBezierPath()
            chk.move(to: NSPoint(x: cx - 3.0, y: cy + 0.2))
            chk.line(to: NSPoint(x: cx - 0.8, y: cy + 2.5))
            chk.line(to: NSPoint(x: cx + 3.4, y: cy - 2.4))
            chk.lineWidth = 1.7
            chk.lineCapStyle = .round
            chk.lineJoinStyle = .round
            chk.stroke()
        }

        let sep = isDark
            ? NSColor(srgbRed: 0.25, green: 0.28, blue: 0.35, alpha: 1.0)
            : NSColor(calibratedWhite: 0.78, alpha: 1.0)
        sep.setStroke()
        let bottom = NSBezierPath()
        bottom.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        bottom.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        bottom.stroke()
    }
}

enum EditorContextAction: Int {
    case grepSelectedWordImmediate = 1
    case grepSelectedWordDialog = 2
    case toggleBookmark = 3
    case jumpToLine = 4
    case duplicateLine = 5
    case moveLineUp = 6
    case moveLineDown = 7
    case deleteLine = 8
    case indentLines = 9
    case outdentLines = 10
    case insertTimestamp = 11
    case toHalfWidth = 12
    case toFullWidth = 13
    case alignCSVSpaces = 14
    case alignCSVTabs = 15
    case formatJSONPretty = 16
    case formatJSONMinify = 17
    case urlEncode = 18
    case urlDecode = 19
    case base64Encode = 20
    case base64Decode = 21
    case toggleCSVTableView = 22
}

// MARK: - AnzuTextView
/// v3.25.5: 行の高さとベースラインを、行の内容によらず一定にするレイアウトマネージャー。
/// 標準では、日本語など代替フォントの文字が入った行だけ高くなり、入力した瞬間に行番号や [EOF] が下へずれていた。
final class FixedLineLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    private(set) var baseFont = NSFont.monospacedSystemFont(ofSize: 13.0, weight: .regular)
    private(set) var fixedLineHeight: CGFloat = 0
    private var fixedBaseline: CGFloat = 0

    /// v3.28.0: CSV の列の色。nil なら色分けしない
    var rainbow: RainbowColumns? { didSet { rainbowLine = nil } }
    /// 直前に描いた行の列の範囲。1 行の中で何度も呼ばれるので覚えておく
    private var rainbowLine: (range: NSRange, columns: [NSRange])?

    override init() {
        super.init()
        delegate = self
        updateMetrics()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setBaseFont(_ font: NSFont) {
        guard font != baseFont else { return }
        baseFont = font
        updateMetrics()
        if let storage = textStorage, storage.length > 0 {
            invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
        }
    }

    private func updateMetrics() {
        // 日本語の代替フォントも収まる高さにし、文字は基準フォントの上下中央に置く
        let sample = "あ" as CFString
        let fallback = CTFontCreateForString(baseFont as CTFont, sample, CFRange(location: 0, length: CFStringGetLength(sample))) as NSFont
        fixedLineHeight = ceil(max(defaultLineHeight(for: baseFont), defaultLineHeight(for: fallback)))
        let glyphHeight = baseFont.ascender - baseFont.descender
        fixedBaseline = round((fixedLineHeight - glyphHeight) * 0.5 + baseFont.ascender)
    }

    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions, range newCharRange: NSRange, changeInLength delta: Int, invalidatedRange invalidatedCharRange: NSRange) {
        rainbowLine = nil
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldUseTemporaryAttributes attrs: [NSAttributedString.Key: Any] = [:],
                       forDrawingToScreen toScreen: Bool,
                       atCharacterIndex charIndex: Int,
                       effectiveRange: NSRangePointer?) -> [NSAttributedString.Key: Any]? {
        guard let rainbow = rainbow, let storage = textStorage, charIndex < storage.length else { return attrs }
        let text = storage.mutableString
        if rainbowLine == nil || !NSLocationInRange(charIndex, rainbowLine!.range) {
            let line = text.lineRange(for: NSRange(location: charIndex, length: 0))
            rainbowLine = (line, rainbow.columns(of: line, in: text))
        }
        let columns = rainbowLine!.columns
        // charIndex を含む列を二分探索で探す
        var low = 0, high = columns.count - 1
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(columns[mid]) <= charIndex { low = mid + 1 } else { high = mid }
        }
        var run = NSRange()
        let own = storage.attribute(.foregroundColor, at: charIndex, effectiveRange: &run) as? NSColor
        if let given = effectiveRange {
            let narrowed = NSIntersectionRange(NSIntersectionRange(given.pointee, run), columns[low])
            if narrowed.length > 0 { given.pointee = narrowed }
        }
        guard own == nil || own == rainbow.baseColor else { return attrs }
        var result = attrs
        result[.foregroundColor] = rainbow.palette[low % rainbow.palette.count]
        return result
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        lineFragmentRect.pointee.size.height = fixedLineHeight
        lineFragmentUsedRect.pointee.size.height = fixedLineHeight
        baselineOffset.pointee = fixedBaseline
        return true
    }

    /// 空の文書や末尾の改行の後ろの行には上の delegate が呼ばれないため、ここで高さをそろえる
    override func setExtraLineFragmentRect(_ fragmentRect: NSRect, usedRect: NSRect, textContainer container: NSTextContainer) {
        var frag = fragmentRect
        var used = usedRect
        if frag.height > 0 {
            frag.size.height = fixedLineHeight
            used.size.height = fixedLineHeight
        }
        super.setExtraLineFragmentRect(frag, usedRect: used, textContainer: container)
    }
}

final class AnzuTextView: NSTextView {
    weak var activeTab: DocumentTab?
    /// 設定で選ばれているフォント。NSTextView.font は先頭の文字のフォントを返すため、
    /// 日本語で始まる文書では代替フォントになることがあり、幅や高さの基準には使えない
    private(set) var editorFont = NSFont.monospacedSystemFont(ofSize: 13.0, weight: .regular)

    func applyEditorFont(_ newFont: NSFont) {
        editorFont = newFont
        (layoutManager as? FixedLineLayoutManager)?.setBaseFont(newFont)
        font = newFont
    }

    var editorLineHeight: CGFloat {
        if let lm = layoutManager as? FixedLineLayoutManager { return lm.fixedLineHeight }
        return layoutManager?.defaultLineHeight(for: editorFont) ?? 19
    }

    var boxModeEnabled: Bool = false { didSet { if !boxModeEnabled { boxSelection = nil; boxCursor = nil }; needsDisplay = true } }
    var boxSelection: BoxSelection? { didSet { needsDisplay = true } }
    private var boxAnchor: (line: Int, col: Int)?
    private var boxCursor: (line: Int, col: Int)?
    private var dragStartGridPos: (line: Int, col: Int)?
    private var preMarkedSnapshot: String?
    private var pinchAccumulator: CGFloat = 0.0
    /// 上下のエディタで共有する行の索引
    var textTracker: TextTracker!
    private var cursorNotificationPending = false
    private var urlTrackingAreaRef: NSTrackingArea?
    private var isShowingURLHandCursor: Bool = false
    private var contextMenuDetectedURL: URL?

    /// 本文をコピーせずに参照する (string は呼ぶたびに全文をコピーするため、入力や描画の処理では使わない)
    var liveText: NSString { textStorage?.mutableString ?? NSMutableString() }

    var onCursorMoved: ((Int, Int, Int, String, CGFloat) -> Void)?
    var onDoubleClickLine: (() -> Void)?
    var onTextModified: (() -> Void)?
    var onFunctionKeyPressed: ((Int, NSEvent.ModifierFlags) -> Void)?
    var onZoomStep: ((CGFloat) -> Void)?
    var onZoomReset: (() -> Void)?
    var onDropFileURLs: (([URL]) -> Void)?
    var onBecameFocused: (() -> Void)?
    var onContextAction: ((EditorContextAction) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onBecameFocused?() }
        return ok
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = urlTrackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        urlTrackingAreaRef = area
    }

    /// Hit-tests only actual rendered URL glyphs (excluding blank space to the right of EOL).
    func detectedURLAtViewPoint(_ pointInView: NSPoint) -> (url: URL, range: NSRange, raw: String)? {
        guard PreferencesManager.shared.autoLinkURLs,
              let storage = textStorage,
              let lm = layoutManager,
              let tc = textContainer else { return nil }
        let len = storage.length
        guard len > 0 else { return nil }

        let containerPt = NSPoint(
            x: pointInView.x - textContainerInset.width,
            y: pointInView.y - textContainerInset.height
        )
        guard containerPt.x >= 0 && containerPt.y >= 0 else { return nil }

        let glyphCount = lm.numberOfGlyphs
        guard glyphCount > 0 else { return nil }

        var fraction: CGFloat = 0
        let glyphIdx = lm.glyphIndex(for: containerPt, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard glyphIdx < glyphCount else { return nil }

        let usedLineRect = lm.lineFragmentUsedRect(forGlyphAt: glyphIdx, effectiveRange: nil)
        guard usedLineRect.insetBy(dx: -1.5, dy: -1.5).contains(containerPt) else { return nil }

        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -2.0, dy: -2.0).contains(containerPt) else { return nil }

        let charIdx = lm.characterIndexForGlyph(at: glyphIdx)
        guard charIdx < len else { return nil }

        var effRange = NSRange(location: 0, length: 0)
        guard let rawStr = storage.attribute(SyntaxHighlighter.autoURLAttributeKey, at: charIdx, effectiveRange: &effRange) as? String,
              let url = URLDetector.makeOpeningURL(from: rawStr) else {
            return nil
        }
        return (url, effRange, rawStr)
    }

    private func refreshURLHoverCursor(at viewPt: NSPoint, modifierFlags: NSEvent.ModifierFlags) {
        let flags = modifierFlags.intersection(.deviceIndependentFlagsMask)
        let canClickOpen = PreferencesManager.shared.singleClickOpensURL || flags.contains(.command)
        if canClickOpen && !flags.contains(.option), detectedURLAtViewPoint(viewPt) != nil {
            NSCursor.pointingHand.set()
            isShowingURLHandCursor = true
        } else if isShowingURLHandCursor {
            NSCursor.iBeam.set()
            isShowingURLHandCursor = false
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if detectedURLAtViewPoint(pt) != nil {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if (PreferencesManager.shared.singleClickOpensURL || flags.contains(.command)) && !flags.contains(.option) {
                NSCursor.pointingHand.set()
                isShowingURLHandCursor = true
                return
            }
        }
        if isShowingURLHandCursor {
            isShowingURLHandCursor = false
            NSCursor.iBeam.set()
        }
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        if isShowingURLHandCursor {
            isShowingURLHandCursor = false
            NSCursor.arrow.set()
        }
        super.mouseExited(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        if let win = window {
            let pt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(pt) {
                refreshURLHoverCursor(at: pt, modifierFlags: event.modifierFlags)
            }
        }
        super.flagsChanged(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onDropFileURLs?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    func applyColorSpecs() {
        let textSpec = PreferencesManager.shared.prefs.spec(for: .text)
        backgroundColor = textSpec.bg.nsColor
        let lum = 0.299 * textSpec.bg.r + 0.587 * textSpec.bg.g + 0.114 * textSpec.bg.b
        insertionPointColor = lum < 0.45 ? .orange : .black
        needsDisplay = true
    }

    func unitCharWidth() -> CGFloat {
        let f = editorFont
        let sz = ("0" as NSString).size(withAttributes: [.font: f])
        return max(sz.width, 4.5)
    }

    func fullWidthUnit() -> CGFloat {
        let f = editorFont
        let sz = ("あ" as NSString).size(withAttributes: [.font: f])
        return max(sz.width, unitCharWidth() * 1.8)
    }

    /// Computes the exact X coordinate (inside text container) for a given (line, visualCol),
    /// matching NSLayoutManager glyph positions inside existing characters and exact fullwidth/halfwidth steps past EOL!
    func textOriginLeftX() -> CGFloat {
        return textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0.0)
    }

    func pixelXFor(lineIndex: Int, visualCol: Int, lines: DocumentLines) -> CGFloat {
        let starts = lines.starts
        let hw = unitCharWidth()
        let padLeft = textOriginLeftX()
        guard lineIndex >= 0 && lineIndex < lines.count else {
            return padLeft + CGFloat(max(0, visualCol)) * hw
        }
        let lineStr = lines[lineIndex]
        var curCol = 0
        var utf16Offset = 0

        for ch in lineStr {
            let w = ch.unicodeScalars.first.map { EastAsianWidth.columnWidth(of: $0) } ?? 1
            if curCol >= visualCol {
                break
            }
            curCol += w
            utf16Offset += String(ch).utf16.count
        }

        var absoluteTextX: CGFloat = padLeft
        if let lm = layoutManager, let tc = textContainer, lineIndex < starts.count {
            let ns = liveText
            let lineStartChar = starts[lineIndex]
            // v3.25.4: 以前は 1 文字入力するたびに文書全体をレイアウトし直していたため、大きなファイルで入力が固まっていた。
            // 必要なのはこの行の位置だけなので、この行までのレイアウトにとどめる
            let lineLen = min((lineStr as NSString).length + 1, ns.length - lineStartChar)
            if lineLen > 0 {
                lm.ensureLayout(forCharacterRange: NSRange(location: lineStartChar, length: lineLen))
            }
            let docCharIdx = lineStartChar + utf16Offset
            if utf16Offset == 0 {
                if docCharIdx < ns.length {
                    let gIdx = lm.glyphIndexForCharacter(at: docCharIdx)
                    let frag = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                    let loc = lm.location(forGlyphAt: gIdx)
                    absoluteTextX = textContainerInset.width + frag.origin.x + loc.x
                } else {
                    absoluteTextX = padLeft
                }
            } else if docCharIdx < ns.length {
                let chAtTarget = ns.character(at: docCharIdx)
                if chAtTarget != 0x000D && chAtTarget != 0x000A {
                    let gIdx = lm.glyphIndexForCharacter(at: docCharIdx)
                    let frag = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                    let loc = lm.location(forGlyphAt: gIdx)
                    absoluteTextX = textContainerInset.width + frag.origin.x + loc.x
                } else {
                    // Right before CRLF/LF at end of line: measure exact right edge of preceding glyphs on this line!
                    let charRange = NSRange(location: lineStartChar, length: utf16Offset)
                    let glyphRange = lm.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
                    let bRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
                    absoluteTextX = textContainerInset.width + NSMaxX(bRect)
                }
            } else if utf16Offset > 0 && lineStartChar < ns.length {
                // At very end of document (no trailing newline): measure exact right edge of all glyphs on this line!
                let safeLen = min(utf16Offset, ns.length - lineStartChar)
                let charRange = NSRange(location: lineStartChar, length: safeLen)
                let glyphRange = lm.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
                let bRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
                absoluteTextX = textContainerInset.width + NSMaxX(bRect)
            } else {
                let f = editorFont
                let pref = (lineStr as NSString).substring(to: min(utf16Offset, (lineStr as NSString).length))
                absoluteTextX = padLeft + (pref as NSString).size(withAttributes: [.font: f]).width
            }
        }

        let extraCols = max(0, visualCol - curCol)
        return absoluteTextX + CGFloat(extraCols) * hw
    }

    /// Snaps a visual column on a specific line so it NEVER lands inside the middle of a 2-column (full-width) character!
    func snapVisualCol(_ rawCol: Int, onLine lineIndex: Int, lines: DocumentLines) -> Int {
        let target = max(0, rawCol)
        guard lineIndex >= 0 && lineIndex < lines.count else { return target }
        let lineStr = lines[lineIndex]
        var curCol = 0
        for ch in lineStr {
            let w = ch.unicodeScalars.first.map { EastAsianWidth.columnWidth(of: $0) } ?? 1
            if target == curCol { return curCol }
            if target > curCol && target < curCol + w {
                // Inside a full-width character: snap to nearest boundary
                return (target - curCol >= 1) ? (curCol + w) : curCol
            }
            curCol += w
        }
        return target
    }

    private func currentLines() -> DocumentLines {
        return DocumentLines(text: liveText, starts: textTracker.lineIndex.starts)
    }

    func lineNumberAtUTF16Offset(_ offset: Int) -> Int {
        guard offset > 0 else { return 1 }
        return textTracker.lineIndex.lineIndex(at: offset) + 1
    }

    func currentCursorLineAndColumn() -> (line: Int, col: Int) {
        if let bc = boxCursor {
            return (bc.line + 1, bc.col)
        }
        let lines = currentLines()
        let loc = min(selectedRange().location, lines.text.length)
        let lineIdx = textTracker.lineIndex.lineIndex(at: loc)
        let lineStr = lines[lineIdx] as NSString
        let prefixInLine = lineStr.substring(to: max(0, min(loc - lines.starts[lineIdx], lineStr.length)))
        let col = EastAsianWidth.visualColumn(in: prefixInLine, upToCharOffset: prefixInLine.count)
        return (lineIdx + 1, col)
    }

    func currentCursorPixelX() -> CGFloat {
        let pos = currentCursorLineAndColumn()
        return pixelXFor(lineIndex: pos.line - 1, visualCol: pos.col, lines: currentLines())
    }

    func charHexUnderCursor() -> String {
        let ns = liveText
        let loc = selectedRange().location
        guard loc >= 0 && loc < ns.length else { return "[EOF]" }
        let r = ns.rangeOfComposedCharacterSequence(at: loc)
        let sub = ns.substring(with: r)
        if let ch = sub.first {
            return TextEncodingOption.hexInfoForCharacter(ch)
        }
        return "-"
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        needsDisplay = true
        // 文字の挿入中 (NSTextStorage の編集処理の途中) にも呼ばれる。そこで文字の位置を調べると、
        // 編集箇所より後ろのレイアウトがすべてやり直しになるため、編集が終わってから知らせる
        if textStorage?.editedMask.contains(.editedCharacters) == true {
            cursorNotificationPending = true
            DispatchQueue.main.async { [weak self] in self?.flushCursorNotification() }
        } else {
            notifyCursor()
        }
    }

    override func didChangeText() {
        super.didChangeText()
        flushCursorNotification()
    }

    private func flushCursorNotification() {
        if cursorNotificationPending { notifyCursor() }
    }

    func notifyCursor() {
        cursorNotificationPending = false
        let pos = currentCursorLineAndColumn()
        let selCount: Int
        if let box = boxSelection?.normalized {
            let rows = box.endLine - box.startLine + 1
            let cols = box.endCol - box.startCol
            selCount = cols == 0 ? rows : (rows * cols)
        } else {
            selCount = selectedRange().length
        }
        onCursorMoved?(pos.line, pos.col, selCount, charHexUnderCursor(), currentCursorPixelX())
    }

    private func lineStartOffsets() -> [Int] {
        return textTracker.lineIndex.starts
    }

    /// Maps mouse click/drag point to exact (line, visualCol) using real character widths so full-width characters never split mid-glyph!
    private func lineAndVisualCol(at point: NSPoint) -> (line: Int, col: Int) {
        let hw = unitCharWidth()
        let lines = currentLines()
        guard let lm = layoutManager, let tc = textContainer else { return (0, 0) }
        let containerPt = NSPoint(x: max(0, point.x - textOriginLeftX()),
                                  y: max(0, point.y - textContainerInset.height))
        let nsStr = liveText
        let lineH = editorLineHeight

        var foundLine = max(0, min(lines.count - 1, Int(floor(containerPt.y / max(1, lineH)))))
        if nsStr.length > 0 {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 && containerPt.y >= extra.minY {
                foundLine = lines.count - 1
            } else {
                let gIdx = lm.glyphIndex(for: containerPt, in: tc)
                foundLine = textTracker.lineIndex.lineIndex(at: lm.characterIndexForGlyph(at: gIdx))
            }
        }
        foundLine = max(0, min(lines.count - 1, foundLine))

        // Walk characters on foundLine using actual rendered widths so cursor snaps to real character edges
        let lineStr = lines[foundLine]
        let f = editorFont
        var accX: CGFloat = 0
        var accCol: Int = 0
        for ch in lineStr {
            let s = String(ch)
            let chPixelW = (s as NSString).size(withAttributes: [.font: f]).width
            let chColW = ch.unicodeScalars.first.map { EastAsianWidth.columnWidth(of: $0) } ?? 1
            if containerPt.x < accX + chPixelW * 0.5 {
                return (foundLine, accCol)
            }
            accX += chPixelW
            accCol += chColW
            if containerPt.x <= accX {
                return (foundLine, accCol)
            }
        }
        let extraCols = max(0, Int(round((containerPt.x - accX) / hw)))
        return (foundLine, accCol + extraCols)
    }

    // MARK: - Zoom via Trackpad Pinch & Cmd/Ctrl + Scroll Wheel
    override func magnify(with event: NSEvent) {
        pinchAccumulator += event.magnification
        if abs(pinchAccumulator) >= 0.06 {
            let step: CGFloat = pinchAccumulator > 0 ? 0.1 : -0.1
            pinchAccumulator = 0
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

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) && !flags.contains(.option) {
            if let ch = event.charactersIgnoringModifiers {
                if ch == "+" || ch == "=" || ch == ";" {
                    onZoomStep?(0.1)
                    return true
                } else if ch == "-" {
                    onZoomStep?(-0.1)
                    return true
                } else if ch == "0" {
                    onZoomReset?()
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Sakura-Style Alt (Option) + Mouse Drag & Keyboard Rectangular Selection
    override func mouseDown(with event: NSEvent) {
        onBecameFocused?()
        let pt = convert(event.locationInWindow, from: nil)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.clickCount == 2 {
            if !PreferencesManager.shared.singleClickOpensURL, let hit = detectedURLAtViewPoint(pt) {
                URLDetector.openSafely(hit.url)
                return
            }
            boxSelection = nil; boxAnchor = nil; boxCursor = nil
            super.mouseDown(with: event)
            onDoubleClickLine?()
            return
        }

        // Command + Click on a detected URL always opens immediately without disturbing selection
        if event.clickCount == 1 && flags.contains(.command) && !flags.contains(.option) && !flags.contains(.shift) {
            if let hit = detectedURLAtViewPoint(pt) {
                URLDetector.openSafely(hit.url)
                return
            }
        }

        let gridPos = lineAndVisualCol(at: pt)
        dragStartGridPos = gridPos

        if flags.contains(.option) || boxModeEnabled {
            window?.makeFirstResponder(self)
            if flags.contains(.shift), let existingAnchor = boxAnchor {
                boxCursor = gridPos
                boxSelection = BoxSelection(startLine: existingAnchor.line, endLine: gridPos.line, startCol: existingAnchor.col, endCol: gridPos.col)
            } else if flags.contains(.shift) {
                let curPos = currentCursorLineAndColumn()
                let anchor = (line: max(0, curPos.line - 1), col: curPos.col)
                boxAnchor = anchor
                boxCursor = gridPos
                boxSelection = BoxSelection(startLine: anchor.line, endLine: gridPos.line, startCol: anchor.col, endCol: gridPos.col)
            } else {
                boxAnchor = gridPos
                boxCursor = gridPos
                boxSelection = BoxSelection(startLine: gridPos.line, endLine: gridPos.line, startCol: gridPos.col, endCol: gridPos.col)
            }
            let starts = lineStartOffsets()
            if gridPos.line < starts.count {
                let safeOff = min(starts[gridPos.line], liveText.length)
                super.setSelectedRanges([NSValue(range: NSRange(location: safeOff, length: 0))], affinity: .downstream, stillSelecting: false)
            }
            notifyCursor()
            return
        }

        let hadSelectionBefore = (selectedRange().length > 0 || boxSelection != nil)
        boxSelection = nil
        boxAnchor = nil
        boxCursor = nil

        let downScreenPt = NSEvent.mouseLocation
        let hitBefore = (event.clickCount == 1 && PreferencesManager.shared.singleClickOpensURL && !hadSelectionBefore && flags.isEmpty)
            ? detectedURLAtViewPoint(pt)
            : nil

        super.mouseDown(with: event)

        // NSTextView.mouseDown runs an internal mouse-tracking loop until mouse-up;
        // open the URL only if the user released cleanly without dragging/selecting.
        if let hit = hitBefore {
            let upScreenPt = NSEvent.mouseLocation
            let movedDist = hypot(upScreenPt.x - downScreenPt.x, upScreenPt.y - downScreenPt.y)
            if movedDist <= 3.5 && selectedRange().length == 0 {
                URLDetector.openSafely(hit.url)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.option) || boxModeEnabled {
            let pt = convert(event.locationInWindow, from: nil)
            let cur = lineAndVisualCol(at: pt)
            if boxAnchor == nil {
                let start = dragStartGridPos ?? cur
                boxAnchor = start
                let safeLoc = min(selectedRange().location, liveText.length)
                super.setSelectedRanges([NSValue(range: NSRange(location: safeLoc, length: 0))], affinity: .downstream, stillSelecting: false)
            }
            if let anchor = boxAnchor {
                boxCursor = cur
                boxSelection = BoxSelection(startLine: anchor.line, endLine: cur.line, startCol: anchor.col, endCol: cur.col)
                autoscroll(with: event)
                notifyCursor()
            }
            return
        }
        super.mouseDragged(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        if boxSelection != nil {
            boxSelection = nil; boxAnchor = nil; boxCursor = nil
        }
        let nl = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        let sel = selectedRange()
        let ext = activeTab?.fileURL?.pathExtension.lowercased() ?? ""
        guard PreferencesManager.shared.autoIndentsNewline, AutoIndent.isEnabled(forExtension: ext) else {
            super.insertText(nl, replacementRange: sel)
            return
        }
        // v3.28.0: 前の行の字下げを引き継ぎ、開き括弧の後ろでは 1 段深くする
        let ns = string as NSString
        let lineStart = ns.lineRange(for: NSRange(location: sel.location, length: 0)).location
        var contentsEnd = 0
        ns.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(sel), length: 0))
        let inserted = AutoIndent.newline(
            before: ns.substring(with: NSRange(location: lineStart, length: sel.location - lineStart)),
            after: ns.substring(with: NSRange(location: NSMaxRange(sel), length: max(0, contentsEnd - NSMaxRange(sel)))),
            newline: nl,
            unit: AutoIndent.unit(in: ns),
            ext: ext
        )
        super.insertText(inserted.text, replacementRange: sel)
        if inserted.caretOffset < (inserted.text as NSString).length {
            setSelectedRange(NSRange(location: sel.location + inserted.caretOffset, length: 0))
        }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if boxSelection != nil && preMarkedSnapshot == nil {
            preMarkedSnapshot = self.string
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    override func unmarkText() {
        preMarkedSnapshot = nil
        super.unmarkText()
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let str: String
        if let s = insertString as? String {
            str = s
        } else if let attr = insertString as? NSAttributedString {
            str = attr.string
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }

        if let box = boxSelection?.normalized {
            if let snap = preMarkedSnapshot {
                preMarkedSnapshot = nil
                let full = NSRange(location: 0, length: (self.string as NSString).length)
                replaceCharacters(in: full, with: snap)
            }
            insertIntoBoxSelection(box, text: str)
            return
        }
        if ["}", ")", "]"].contains(str), !hasMarkedText(), let range = rangeForDedent(closing: str) {
            super.insertText(range.indent + str, replacementRange: range.whitespace)
            return
        }
        super.insertText(insertString, replacementRange: replacementRange)
    }

    /// 空白だけの行で閉じ括弧を打ったとき、開き括弧の行に字下げをそろえる
    private func rangeForDedent(closing: String) -> (whitespace: NSRange, indent: String)? {
        let ext = activeTab?.fileURL?.pathExtension ?? ""
        let sel = selectedRange()
        guard PreferencesManager.shared.autoIndentsNewline, CodeLanguage.forExtension(ext) != nil, sel.length == 0 else { return nil }
        let ns = string as NSString
        let lineStart = ns.lineRange(for: NSRange(location: sel.location, length: 0)).location
        let whitespace = NSRange(location: lineStart, length: sel.location - lineStart)
        let current = ns.substring(with: whitespace)
        guard !current.isEmpty, current.allSatisfy({ $0 == " " || $0 == "\t" }),
              let indent = AutoIndent.closingIndent(for: closing, in: ns, at: lineStart), indent != current else { return nil }
        return (whitespace, indent)
    }

    private func stepColumnByCharacter(in lineStr: String, fromCol: Int, delta: Int) -> Int {
        var boundaries: [Int] = [0]
        var c = 0
        for ch in lineStr {
            c += ch.unicodeScalars.first.map { EastAsianWidth.columnWidth(of: $0) } ?? 1
            boundaries.append(c)
        }
        if delta < 0 {
            if let prev = boundaries.last(where: { $0 < fromCol }) { return prev }
            return max(0, fromCol - 1)
        } else {
            if let next = boundaries.first(where: { $0 > fromCol }) { return next }
            return fromCol + 1
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 && boxSelection != nil {
            boxSelection = nil; boxAnchor = nil; boxCursor = nil
            if boxModeEnabled { boxModeEnabled = false }
            notifyCursor()
            return
        }

        if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first {
            let v = Int(scalar.value)
            if v >= 0xF704 && v <= 0xF70F {
                onFunctionKeyPressed?(v - 0xF704 + 1, event.modifierFlags)
                return
            }
        }

        // Option + Shift + Arrow Keys => Character-aware Keyboard Rectangular Selection!
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (flags.contains(.option) && flags.contains(.shift)) || (boxModeEnabled && flags.contains(.shift)) {
            if [123, 124, 125, 126].contains(event.keyCode) {
                let lines = currentLines()
                let totalLines = max(1, lines.count)
                if boxAnchor == nil {
                    let pos = currentCursorLineAndColumn()
                    let start = (line: max(0, pos.line - 1), col: pos.col)
                    boxAnchor = start
                    boxCursor = start
                }
                if var cur = boxCursor, let anchor = boxAnchor {
                    let curLineText = cur.line < lines.count ? lines[cur.line] : ""
                    switch event.keyCode {
                    case 123: cur.col = stepColumnByCharacter(in: curLineText, fromCol: cur.col, delta: -1)
                    case 124: cur.col = stepColumnByCharacter(in: curLineText, fromCol: cur.col, delta: 1)
                    case 126:
                        cur.line = max(0, cur.line - 1)
                        cur.col = snapVisualCol(cur.col, onLine: cur.line, lines: lines)
                    case 125:
                        cur.line = min(totalLines - 1, cur.line + 1)
                        cur.col = snapVisualCol(cur.col, onLine: cur.line, lines: lines)
                    default: break
                    }
                    boxCursor = cur
                    boxSelection = BoxSelection(startLine: anchor.line, endLine: cur.line, startCol: anchor.col, endCol: cur.col)
                    notifyCursor()
                    return
                }
            }
        }

        if KeyMacroEngine.shared.isRecording && !flags.contains(.command) {
            switch event.keyCode {
            case 36: KeyMacroEngine.shared.record(.newline)
            case 48: KeyMacroEngine.shared.record(.tab)
            case 51: KeyMacroEngine.shared.record(.deleteBackward)
            case 117: KeyMacroEngine.shared.record(.deleteForward)
            case 123: KeyMacroEngine.shared.record(.moveLeft)
            case 124: KeyMacroEngine.shared.record(.moveRight)
            case 125: KeyMacroEngine.shared.record(.moveDown)
            case 126: KeyMacroEngine.shared.record(.moveUp)
            default:
                if let chars = event.characters, !chars.isEmpty, chars.unicodeScalars.first!.value >= 0x20 {
                    KeyMacroEngine.shared.record(.insertText(chars))
                }
            }
        }

        if let box = boxSelection?.normalized, !hasMarkedText() {
            if event.keyCode == 51 {
                deleteBoxSelection(box, backward: true)
                return
            } else if event.keyCode == 117 {
                deleteBoxSelection(box, backward: false)
                return
            } else if [123, 124, 125, 126].contains(event.keyCode) && !flags.contains(.shift) && !boxModeEnabled {
                boxSelection = nil; boxAnchor = nil; boxCursor = nil
            }
        }
        super.keyDown(with: event)
    }

    func replayMacroSteps(_ steps: [MacroStep]) {
        for step in steps {
            switch step {
            case .insertText(let s): insertText(s, replacementRange: selectedRange())
            case .newline: insertNewline(nil)
            case .tab: insertTab(nil)
            case .deleteBackward: deleteBackward(nil)
            case .deleteForward: deleteForward(nil)
            case .moveLeft: moveLeft(nil)
            case .moveRight: moveRight(nil)
            case .moveUp: moveUp(nil)
            case .moveDown: moveDown(nil)
            case .moveLineStart: moveToBeginningOfLine(nil)
            case .moveLineEnd: moveToEndOfLine(nil)
            case .toUpper: uppercaseWord(nil)
            case .toLower: lowercaseWord(nil)
            case .toHalfWidth:
                let r = selectedRange()
                if r.length > 0 {
                    insertText(TextTransformTools.toHalfWidth((string as NSString).substring(with: r)), replacementRange: r)
                }
            case .toFullWidth:
                let r = selectedRange()
                if r.length > 0 {
                    insertText(TextTransformTools.toFullWidth((string as NSString).substring(with: r)), replacementRange: r)
                }
            }
        }
        onTextModified?()
    }

    override func copy(_ sender: Any?) {
        if let box = boxSelection?.normalized {
            let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(extractBoxText(box, separator: sep), forType: .string)
            return
        }
        super.copy(sender)
    }

    override func cut(_ sender: Any?) {
        if let box = boxSelection?.normalized {
            let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(extractBoxText(box, separator: sep), forType: .string)
            deleteBoxSelection(box, backward: true)
            return
        }
        super.cut(sender)
    }

    override func paste(_ sender: Any?) {
        if let box = boxSelection?.normalized,
           let rawClip = NSPasteboard.general.string(forType: .string), !rawClip.isEmpty {
            pasteIntoBoxSelection(box, clipboardText: rawClip)
            return
        }
        super.paste(sender)
    }

    func extractBoxText(_ box: BoxSelection, separator: String = "\n") -> String {
        let lines = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        for row in box.startLine...min(box.endLine, max(0, lines.count - 1)) {
            out.append(EastAsianWidth.sliceByVisualColumns(line: lines[row], startCol: box.startCol, endCol: box.endCol).middle)
        }
        return out.joined(separator: separator)
    }

    func deleteBoxSelection(_ box: BoxSelection, backward: Bool) {
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var lines = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var nextCol = box.startCol

        if box.startCol == box.endCol {
            if backward {
                guard box.startCol > 0 else { return }
                var minRemovedWidth = 1
                for row in box.startLine...min(box.endLine, max(0, lines.count - 1)) {
                    let s = EastAsianWidth.sliceByVisualColumns(line: lines[row], startCol: box.startCol, endCol: box.startCol)
                    if !s.prefix.isEmpty && s.actualStartCol == box.startCol {
                        var pref = s.prefix
                        let removed = pref.removeLast()
                        let w = removed.unicodeScalars.first.map { EastAsianWidth.columnWidth(of: $0) } ?? 1
                        minRemovedWidth = max(minRemovedWidth, w)
                        lines[row] = pref + s.suffix
                    }
                }
                nextCol = max(0, box.startCol - minRemovedWidth)
            } else {
                for row in box.startLine...min(box.endLine, max(0, lines.count - 1)) {
                    let s = EastAsianWidth.sliceByVisualColumns(line: lines[row], startCol: box.startCol, endCol: box.startCol)
                    if !s.suffix.isEmpty {
                        var suf = s.suffix
                        suf.removeFirst()
                        lines[row] = s.prefix + suf
                    }
                }
                nextCol = box.startCol
            }
        } else {
            for row in box.startLine...min(box.endLine, max(0, lines.count - 1)) {
                let s = EastAsianWidth.sliceByVisualColumns(line: lines[row], startCol: box.startCol, endCol: box.endCol)
                lines[row] = s.prefix + s.suffix
            }
            nextCol = box.startCol
        }

        replaceAllPreservingUndo(lines.joined(separator: sep))
        boxAnchor = (line: box.startLine, col: nextCol)
        boxCursor = (line: box.endLine, col: nextCol)
        boxSelection = BoxSelection(startLine: box.startLine, endLine: box.endLine, startCol: nextCol, endCol: nextCol)
        notifyCursor()
    }

    func insertIntoBoxSelection(_ box: BoxSelection, text insertStr: String) {
        let cleanInsert = insertStr.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var lines = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let addWidth = EastAsianWidth.visualColumn(in: cleanInsert, upToCharOffset: cleanInsert.count)
        for row in box.startLine...min(box.endLine, max(0, lines.count - 1)) {
            let s = EastAsianWidth.sliceByVisualColumns(line: lines[row], startCol: box.startCol, endCol: box.endCol)
            let pad = String(repeating: " ", count: max(0, box.startCol - s.actualStartCol))
            lines[row] = s.prefix + pad + cleanInsert + s.suffix
        }
        replaceAllPreservingUndo(lines.joined(separator: sep))
        let nextCol = box.startCol + addWidth
        boxAnchor = (line: box.startLine, col: nextCol)
        boxCursor = (line: box.endLine, col: nextCol)
        boxSelection = BoxSelection(startLine: box.startLine, endLine: box.endLine, startCol: nextCol, endCol: nextCol)
        notifyCursor()
    }

    func pasteIntoBoxSelection(_ box: BoxSelection, clipboardText: String) {
        var clipLines = clipboardText.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if clipLines.count > 1 && clipLines.last == "" {
            clipLines.removeLast()
        }
        if clipLines.count == 1 {
            insertIntoBoxSelection(box, text: clipLines[0])
            return
        }

        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var lines = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let totalRowsNeeded = box.startLine + clipLines.count
        while lines.count < totalRowsNeeded {
            lines.append("")
        }

        var maxInsertedWidth = 0
        for (i, clipRow) in clipLines.enumerated() {
            let targetRow = box.startLine + i
            let endColForRow = (targetRow <= box.endLine) ? box.endCol : box.startCol
            let s = EastAsianWidth.sliceByVisualColumns(line: lines[targetRow], startCol: box.startCol, endCol: endColForRow)
            let pad = String(repeating: " ", count: max(0, box.startCol - s.actualStartCol))
            lines[targetRow] = s.prefix + pad + clipRow + s.suffix
            let w = EastAsianWidth.visualColumn(in: clipRow, upToCharOffset: clipRow.count)
            if w > maxInsertedWidth { maxInsertedWidth = w }
        }

        replaceAllPreservingUndo(lines.joined(separator: sep))
        let nextCol = box.startCol + maxInsertedWidth
        let lastRow = box.startLine + clipLines.count - 1
        boxAnchor = (line: box.startLine, col: nextCol)
        boxCursor = (line: lastRow, col: nextCol)
        boxSelection = BoxSelection(startLine: box.startLine, endLine: lastRow, startCol: nextCol, endCol: nextCol)
        notifyCursor()
    }

    func replaceAllPreservingUndo(_ newString: String) {
        let fullRange = NSRange(location: 0, length: (string as NSString).length)
        if shouldChangeText(in: fullRange, replacementString: newString) {
            replaceCharacters(in: fullRange, with: newString)
            didChangeText()
            onTextModified?()
        }
    }

    // MARK: - Sakura-Style Line Editing & Tab Batch Indent (v3.17)
    override func insertTab(_ sender: Any?) {
        if let box = boxSelection?.normalized {
            insertIntoBoxSelection(box, text: "\t")
            return
        }
        let sel = selectedRange()
        if sel.length > 0 {
            let sub = (string as NSString).substring(with: sel)
            if sub.contains("\n") || sub.contains("\r") {
                indentSelectedLines(outdent: false)
                return
            }
        }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if boxSelection != nil { return }
        indentSelectedLines(outdent: true)
    }

    private func selectedLineSpanInfo() -> (lines: [String], sLine: Int, eLine: Int, caretOffsetInStartLine: Int, hadSelection: Bool) {
        let ns = string as NSString
        let lines = string.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let starts = lineStartOffsets()
        let sel = selectedRange()
        let safeStartLoc = min(sel.location, ns.length)
        let safeEndLoc = min(NSMaxRange(sel), ns.length)

        let sIdx = max(0, min(lines.count - 1, starts.lastIndex(where: { $0 <= safeStartLoc }) ?? 0))
        var eIdx = max(sIdx, min(lines.count - 1, starts.lastIndex(where: { $0 <= safeEndLoc }) ?? sIdx))
        if sel.length > 0 && eIdx > sIdx && eIdx < starts.count && starts[eIdx] == safeEndLoc {
            eIdx -= 1
        }
        let colOff = max(0, safeStartLoc - (sIdx < starts.count ? starts[sIdx] : 0))
        return (lines, sIdx, eIdx, colOff, sel.length > 0 || sIdx < eIdx)
    }

    private func utf16RangeForLines(in lines: [String], separator: String, startLine: Int, endLine: Int) -> NSRange {
        let sepLen = (separator as NSString).length
        let clampedStart = max(0, min(lines.count - 1, startLine))
        let clampedEnd = max(clampedStart, min(lines.count - 1, endLine))
        var startLoc = 0
        for i in 0..<clampedStart {
            startLoc += (lines[i] as NSString).length + sepLen
        }
        var endLoc = startLoc
        for i in clampedStart...clampedEnd {
            endLoc += (lines[i] as NSString).length
            if i < clampedEnd { endLoc += sepLen }
        }
        return NSRange(location: startLoc, length: max(0, endLoc - startLoc))
    }

    func duplicateSelectedLines() {
        boxSelection = nil; boxAnchor = nil; boxCursor = nil
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var info = selectedLineSpanInfo()
        let slice = Array(info.lines[info.sLine...info.eLine])
        let dupCount = slice.count
        info.lines.insert(contentsOf: slice, at: info.eLine + 1)

        if let tab = activeTab, !tab.bookmarkedLines.isEmpty {
            var updated = Set<Int>()
            for b in tab.bookmarkedLines {
                updated.insert(b > info.eLine + 1 ? b + dupCount : b)
            }
            tab.bookmarkedLines = updated
        }

        replaceAllPreservingUndo(info.lines.joined(separator: sep))
        let newStart = info.eLine + 1
        let newEnd = info.eLine + dupCount
        let blockRange = utf16RangeForLines(in: info.lines, separator: sep, startLine: newStart, endLine: newEnd)
        if info.hadSelection {
            setSelectedRange(blockRange)
            scrollRangeToVisible(blockRange)
        } else {
            let lineLen = (info.lines[newStart] as NSString).length
            let caret = NSRange(location: blockRange.location + min(info.caretOffsetInStartLine, lineLen), length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
        }
    }

    func moveSelectedLines(up: Bool) {
        boxSelection = nil; boxAnchor = nil; boxCursor = nil
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var info = selectedLineSpanInfo()
        let newStart: Int
        let newEnd: Int

        if up {
            guard info.sLine > 0 else { NSSound.beep(); return }
            let above = info.lines.remove(at: info.sLine - 1)
            info.lines.insert(above, at: info.eLine)
            if let tab = activeTab, !tab.bookmarkedLines.isEmpty {
                var updated = Set<Int>()
                for b in tab.bookmarkedLines {
                    if b == info.sLine { updated.insert(info.eLine + 1) }
                    else if b >= info.sLine + 1 && b <= info.eLine + 1 { updated.insert(b - 1) }
                    else { updated.insert(b) }
                }
                tab.bookmarkedLines = updated
            }
            newStart = info.sLine - 1
            newEnd = info.eLine - 1
        } else {
            guard info.eLine < info.lines.count - 1 else { NSSound.beep(); return }
            let below = info.lines.remove(at: info.eLine + 1)
            info.lines.insert(below, at: info.sLine)
            if let tab = activeTab, !tab.bookmarkedLines.isEmpty {
                var updated = Set<Int>()
                for b in tab.bookmarkedLines {
                    if b == info.eLine + 2 { updated.insert(info.sLine + 1) }
                    else if b >= info.sLine + 1 && b <= info.eLine + 1 { updated.insert(b + 1) }
                    else { updated.insert(b) }
                }
                tab.bookmarkedLines = updated
            }
            newStart = info.sLine + 1
            newEnd = info.eLine + 1
        }

        replaceAllPreservingUndo(info.lines.joined(separator: sep))
        let blockRange = utf16RangeForLines(in: info.lines, separator: sep, startLine: newStart, endLine: newEnd)
        if info.hadSelection {
            setSelectedRange(blockRange)
            scrollRangeToVisible(blockRange)
        } else {
            let lineLen = (info.lines[newStart] as NSString).length
            let caret = NSRange(location: blockRange.location + min(info.caretOffsetInStartLine, lineLen), length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
        }
    }

    func deleteSelectedLines() {
        boxSelection = nil; boxAnchor = nil; boxCursor = nil
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var info = selectedLineSpanInfo()
        let removedCount = info.eLine - info.sLine + 1
        info.lines.removeSubrange(info.sLine...info.eLine)
        if info.lines.isEmpty { info.lines = [""] }

        if let tab = activeTab, !tab.bookmarkedLines.isEmpty {
            var updated = Set<Int>()
            for b in tab.bookmarkedLines {
                if b >= info.sLine + 1 && b <= info.eLine + 1 { continue }
                updated.insert(b > info.eLine + 1 ? b - removedCount : b)
            }
            tab.bookmarkedLines = updated
        }

        replaceAllPreservingUndo(info.lines.joined(separator: sep))
        let targetLine = min(info.sLine, info.lines.count - 1)
        let r = utf16RangeForLines(in: info.lines, separator: sep, startLine: targetLine, endLine: targetLine)
        let lineLen = (info.lines[targetLine] as NSString).length
        let caret = NSRange(location: r.location + min(info.caretOffsetInStartLine, lineLen), length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
    }

    func indentSelectedLines(outdent: Bool) {
        boxSelection = nil; boxAnchor = nil; boxCursor = nil
        let sep = (activeTab?.lineEnding == .lf) ? "\n" : "\r\n"
        var info = selectedLineSpanInfo()
        let tabW = max(2, PreferencesManager.shared.prefs.profile(for: activeTab?.fileURL)?.tabWidth ?? 4)
        var firstLineDelta = 0

        for row in info.sLine...info.eLine {
            let orig = info.lines[row]
            if !outdent {
                info.lines[row] = "\t" + orig
                if row == info.sLine { firstLineDelta = 1 }
            } else {
                if orig.hasPrefix("\t") {
                    info.lines[row] = String(orig.dropFirst())
                    if row == info.sLine { firstLineDelta = -1 }
                } else if orig.hasPrefix("　") {
                    info.lines[row] = String(orig.dropFirst())
                    if row == info.sLine { firstLineDelta = -1 }
                } else {
                    var removed = 0
                    var s = orig
                    while removed < tabW && s.first == " " {
                        s.removeFirst()
                        removed += 1
                    }
                    info.lines[row] = s
                    if row == info.sLine { firstLineDelta = -removed }
                }
            }
        }

        replaceAllPreservingUndo(info.lines.joined(separator: sep))
        let blockRange = utf16RangeForLines(in: info.lines, separator: sep, startLine: info.sLine, endLine: info.eLine)
        if info.hadSelection {
            setSelectedRange(blockRange)
            scrollRangeToVisible(blockRange)
        } else {
            let lineLen = (info.lines[info.sLine] as NSString).length
            let nextOff = max(0, min(info.caretOffsetInStartLine + firstLineDelta, lineLen))
            let caret = NSRange(location: blockRange.location + nextOff, length: 0)
            setSelectedRange(caret)
            scrollRangeToVisible(caret)
        }
    }

    /// v3.28.0: 選択した行 (選択がなければ現在行) のコメントを付け外しする
    func toggleCommentOnSelectedLines() {
        boxSelection = nil; boxAnchor = nil; boxCursor = nil
        let ns = string as NSString
        let sel = selectedRange()
        // 次の行の先頭で終わる選択では、その行を含めない
        let target = NSRange(location: sel.location, length: sel.length > 0 ? sel.length - 1 : 0)
        var start = 0
        var contentsEnd = 0
        ns.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: target)
        let block = NSRange(location: start, length: contentsEnd - start)
        let old = ns.substring(with: block)
        let sep = old.contains("\r\n") ? "\r\n" : "\n"
        let oldLines = old.components(separatedBy: sep)
        let firstLine = oldLines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
        guard let style = CommentToggle.style(forExtension: activeTab?.fileURL?.pathExtension ?? "", firstLine: firstLine) else {
            NSSound.beep()
            return
        }
        let new = CommentToggle.toggle(oldLines, style: style).joined(separator: sep)
        guard new != old, shouldChangeText(in: block, replacementString: new) else { return }
        replaceCharacters(in: block, with: new)
        didChangeText()
        let newLength = (new as NSString).length
        if sel.length > 0 {
            setSelectedRange(NSRange(location: start, length: newLength))
        } else {
            // カーソルは、行末からの距離を保つ
            setSelectedRange(NSRange(location: max(start, start + newLength - (contentsEnd - min(sel.location, contentsEnd))), length: 0))
        }
        onTextModified?()
    }

    func insertCurrentTimestamp(isoFormat: Bool = false) {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = isoFormat ? "yyyy-MM-dd HH:mm:ss" : "yyyy/MM/dd HH:mm:ss"
        let stamp = df.string(from: Date())
        if KeyMacroEngine.shared.isRecording {
            KeyMacroEngine.shared.record(.insertText(stamp))
        }
        insertText(stamp, replacementRange: selectedRange())
        onTextModified?()
    }

    func wordOrSelectionForLookup() -> String {
        if let box = boxSelection?.normalized {
            return extractBoxText(box, separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length > 0, NSMaxRange(sel) <= ns.length {
            return ns.substring(with: sel).trimmingCharacters(in: .newlines)
        }
        guard ns.length > 0 else { return "" }
        let probe = min(sel.location, ns.length - 1)
        let wordRange = selectionRange(forProposedRange: NSRange(location: probe, length: 0), granularity: .selectByWord)
        if wordRange.length > 0, NSMaxRange(wordRange) <= ns.length {
            return ns.substring(with: wordRange).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    // MARK: - Sakura-Style Custom Editor Context Menu (v3.17)
    @objc private func handleContextMenuItem(_ sender: NSMenuItem) {
        guard let act = EditorContextAction(rawValue: sender.tag) else { return }
        onContextAction?(act)
    }

    @objc private func openContextMenuURLAction() {
        guard let u = contextMenuDetectedURL else { return }
        URLDetector.openSafely(u)
    }

    @objc private func copyContextMenuURLAction() {
        guard let u = contextMenuDetectedURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.absoluteString, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBecameFocused?()
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        if selectedRange().length == 0 && boxSelection == nil {
            let idx = characterIndexForInsertion(at: pt)
            if idx != NSNotFound && idx <= (string as NSString).length {
                setSelectedRange(NSRange(location: idx, length: 0))
            }
        }

        contextMenuDetectedURL = nil
        if let hit = detectedURLAtViewPoint(pt) {
            contextMenuDetectedURL = hit.url
        } else if selectedRange().length > 0 {
            let ns = string as NSString
            if NSMaxRange(selectedRange()) <= ns.length {
                let selText = ns.substring(with: selectedRange())
                contextMenuDetectedURL = URLDetector.firstURL(in: selText)
            }
        }

        let m = NSMenu()
        if let url = contextMenuDetectedURL {
            let disp = url.absoluteString
            let shortURL = disp.count > 42 ? String(disp.prefix(39)) + "..." : disp
            let openItem = NSMenuItem(title: "URLを開く (\(shortURL))", action: #selector(openContextMenuURLAction), keyEquivalent: "")
            openItem.target = self
            m.addItem(openItem)

            let copyURLItem = NSMenuItem(title: "URLをコピー", action: #selector(copyContextMenuURLAction), keyEquivalent: "")
            copyURLItem.target = self
            m.addItem(copyURLItem)
            m.addItem(.separator())
        }
        m.addItem(withTitle: "元に戻す", action: Selector(("undo:")), keyEquivalent: "")
        m.addItem(withTitle: "やり直し", action: Selector(("redo:")), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "切り取り", action: #selector(NSText.cut(_:)), keyEquivalent: "")
        m.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        m.addItem(withTitle: "貼り付け", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        m.addItem(withTitle: "すべて選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "")
        m.addItem(.separator())

        func makeCtxItem(_ title: String, _ action: EditorContextAction, checked: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(handleContextMenuItem(_:)), keyEquivalent: "")
            item.target = self
            item.tag = action.rawValue
            if checked { item.state = .on }
            return item
        }

        let lookupWord = wordOrSelectionForLookup()
        if !lookupWord.isEmpty {
            let shortWord = lookupWord.count > 22 ? String(lookupWord.prefix(22)) + "..." : lookupWord
            m.addItem(makeCtxItem("「\(shortWord)」を現在フォルダでGrep検索", .grepSelectedWordImmediate))
            m.addItem(makeCtxItem("「\(shortWord)」でGrepダイアログを開く...", .grepSelectedWordDialog))
        } else {
            m.addItem(makeCtxItem("Grep検索 / 一括置換...", .grepSelectedWordDialog))
        }

        let curLine = currentCursorLineAndColumn().line
        let isBookmarked = activeTab?.bookmarkedLines.contains(curLine) ?? false
        m.addItem(makeCtxItem("現在行のブックマーク切替 (\(curLine)行目)", .toggleBookmark, checked: isBookmarked))
        m.addItem(makeCtxItem("指定行へジャンプ...", .jumpToLine))
        m.addItem(.separator())

        m.addItem(makeCtxItem("現在行を複製", .duplicateLine))
        m.addItem(makeCtxItem("行を上へ移動", .moveLineUp))
        m.addItem(makeCtxItem("行を下へ移動", .moveLineDown))
        m.addItem(makeCtxItem("1行丸ごと削除", .deleteLine))
        m.addItem(makeCtxItem("現在日時を挿入", .insertTimestamp))
        m.addItem(.separator())

        m.addItem(makeCtxItem("全角 → 半角", .toHalfWidth))
        m.addItem(makeCtxItem("半角 → 全角", .toFullWidth))
        m.addItem(makeCtxItem("CSV / TSV ビューアー (テーブル表示) 切替", .toggleCSVTableView))
        m.addItem(makeCtxItem("CSV / TSV カラム縦揃え (スペース)", .alignCSVSpaces))
        m.addItem(makeCtxItem("CSV / TSV カラム縦揃え (タブ)", .alignCSVTabs))
        m.addItem(makeCtxItem("JSON 整形 (Pretty Print)", .formatJSONPretty))
        m.addItem(makeCtxItem("JSON 1行圧縮 (Minify)", .formatJSONMinify))
        m.addItem(.separator())

        m.addItem(makeCtxItem("URL エンコード", .urlEncode))
        m.addItem(makeCtxItem("URL デコード", .urlDecode))
        m.addItem(makeCtxItem("Base64 エンコード", .base64Encode))
        m.addItem(makeCtxItem("Base64 デコード", .base64Decode))
        return m
    }

    /// 指定した範囲に表示されている文字の範囲 (その手前までのレイアウトだけで求める)
    private func visibleCharacterRange(in rect: NSRect) -> NSRange {
        guard let lm = layoutManager, let tc = textContainer else { return NSRange() }
        let containerRect = rect.offsetBy(dx: -textContainerInset.width, dy: -textContainerInset.height)
        return lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: containerRect, in: tc), actualGlyphRange: nil)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let prefs = PreferencesManager.shared.prefs
        let cw = unitCharWidth()
        guard let lm = layoutManager else { return }
        let nsStr = liveText

        let bmSpec = prefs.spec(for: .bookmarkLine)
        if bmSpec.visible, let bookmarks = activeTab?.bookmarkedLines, !bookmarks.isEmpty, nsStr.length > 0 {
            bmSpec.bg.nsColor.setFill()
            let starts = lineStartOffsets()
            let shown = visibleCharacterRange(in: rect)
            for lineNo in bookmarks where lineNo >= 1 && lineNo <= starts.count {
                let off = starts[lineNo - 1]
                guard off < nsStr.length, NSLocationInRange(off, shown) else { continue }
                let gIdx = lm.glyphIndexForCharacter(at: off)
                var frag = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                frag.origin.y += textContainerInset.height
                frag.origin.x = 0
                frag.size.width = bounds.width
                frag.fill()
            }
        }

        let colSpec = prefs.spec(for: .columnGuide)
        if colSpec.visible && prefs.guideColumnNumber > 0 {
            let gx = textOriginLeftX() + CGFloat(prefs.guideColumnNumber) * cw
            colSpec.fg.nsColor.setStroke()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: gx + 0.5, y: rect.minY))
            p.line(to: NSPoint(x: gx + 0.5, y: rect.maxY))
            p.stroke()
        }

        let curSpec = prefs.spec(for: .cursorLine)
        if curSpec.visible {
            var lineRect = NSRect(x: 0, y: textContainerInset.height, width: bounds.width, height: editorLineHeight)
            if nsStr.length > 0 {
                let starts = lineStartOffsets()
                let curLineZero = max(0, min(starts.count - 1, currentCursorLineAndColumn().line - 1))
                let off = starts[curLineZero]
                if off < nsStr.length {
                    let gIdx = lm.glyphIndexForCharacter(at: off)
                    lineRect = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                    lineRect.origin.y += textContainerInset.height
                    lineRect.origin.x = 0
                    lineRect.size.width = bounds.width
                } else {
                    let extra = lm.extraLineFragmentRect
                    if extra.height > 0 {
                        lineRect = NSRect(x: 0, y: extra.origin.y + textContainerInset.height, width: bounds.width, height: extra.height)
                    }
                }
            }
            curSpec.bg.nsColor.setFill()
            lineRect.fill()

            if prefs.drawCursorUnderline {
                curSpec.fg.nsColor.setStroke()
                let ul = NSBezierPath()
                ul.lineWidth = 1.0
                ul.move(to: NSPoint(x: 0, y: lineRect.maxY - 0.5))
                ul.line(to: NSPoint(x: bounds.width, y: lineRect.maxY - 0.5))
                ul.stroke()
            }
        }

        let vSpec = prefs.spec(for: .cursorVert)
        if vSpec.visible {
            let vx = currentCursorPixelX()
            vSpec.fg.nsColor.setStroke()
            let vp = NSBezierPath()
            vp.move(to: NSPoint(x: vx + 0.5, y: rect.minY))
            vp.line(to: NSPoint(x: vx + 0.5, y: rect.maxY))
            vp.stroke()
        }

        // Authentic Sakura Rectangular Selection Overlay:
        // Uses a unified virtual-column grid across all selected rows (so empty/short lines never produce jagged steps),
        // while snapping full-width characters cleanly so no glyph is ever cut in half!
        if let box = boxSelection?.normalized {
            let lines = currentLines()
            let starts = lines.starts
            let lineH = editorLineHeight
            let fillCol = NSColor(srgbRed: 0.20, green: 0.54, blue: 0.96, alpha: 0.25)
            let borderCol = NSColor(srgbRed: 0.16, green: 0.46, blue: 0.90, alpha: 0.90)
            let caretCol = NSColor(srgbRed: 0.92, green: 0.36, blue: 0.08, alpha: 0.95)

            var unifiedStartX = textOriginLeftX() + CGFloat(box.startCol) * cw
            var unifiedEndX = textOriginLeftX() + CGFloat(box.endCol) * cw
            let anchorRow = boxAnchor?.line ?? box.startLine
            let cursorRow = boxCursor?.line ?? box.endLine
            if anchorRow >= 0 && anchorRow < lines.count {
                let sCol = snapVisualCol(box.startCol, onLine: anchorRow, lines: lines)
                let eCol = snapVisualCol(box.endCol, onLine: anchorRow, lines: lines)
                unifiedStartX = pixelXFor(lineIndex: anchorRow, visualCol: sCol, lines: lines)
                unifiedEndX = pixelXFor(lineIndex: anchorRow, visualCol: eCol, lines: lines)
            }
            if cursorRow >= 0 && cursorRow < lines.count {
                let cEndCol = snapVisualCol(box.endCol, onLine: cursorRow, lines: lines)
                let cEndX = pixelXFor(lineIndex: cursorRow, visualCol: cEndCol, lines: lines)
                if box.endCol > box.startCol {
                    unifiedEndX = max(unifiedEndX, cEndX)
                }
            }

            let activeCol = boxCursor?.col ?? box.endCol
            let unifiedCaretX = (cursorRow >= 0 && cursorRow < lines.count)
                ? pixelXFor(lineIndex: cursorRow, visualCol: snapVisualCol(activeCol, onLine: cursorRow, lines: lines), lines: lines)
                : (textOriginLeftX() + CGFloat(activeCol) * cw)

            let firstRow = box.startLine
            let lastRow = min(box.endLine, max(0, starts.count - 1))

            for row in firstRow...lastRow {
                var yPos = textContainerInset.height + CGFloat(row) * lineH
                var h = lineH
                let off = starts[row]
                if off < nsStr.length {
                    let gIdx = lm.glyphIndexForCharacter(at: off)
                    let frag = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                    yPos = frag.origin.y + textContainerInset.height
                    h = frag.height
                } else if lm.extraLineFragmentRect.height > 0 {
                    yPos = lm.extraLineFragmentRect.origin.y + textContainerInset.height
                    h = lm.extraLineFragmentRect.height
                }

                let w = unifiedEndX - unifiedStartX
                if w > 0.5 {
                    let boxRect = NSRect(x: unifiedStartX, y: yPos, width: w, height: h)
                    fillCol.setFill()
                    boxRect.fill()

                    borderCol.setStroke()
                    let edge = NSBezierPath()
                    edge.lineWidth = 1.2
                    edge.move(to: NSPoint(x: unifiedStartX, y: yPos))
                    edge.line(to: NSPoint(x: unifiedStartX, y: yPos + h))
                    edge.move(to: NSPoint(x: unifiedEndX, y: yPos))
                    edge.line(to: NSPoint(x: unifiedEndX, y: yPos + h))
                    if row == firstRow {
                        edge.move(to: NSPoint(x: unifiedStartX, y: yPos + 0.5))
                        edge.line(to: NSPoint(x: unifiedEndX, y: yPos + 0.5))
                    }
                    if row == lastRow {
                        edge.move(to: NSPoint(x: unifiedStartX, y: yPos + h - 0.5))
                        edge.line(to: NSPoint(x: unifiedEndX, y: yPos + h - 0.5))
                    }
                    edge.stroke()
                }
                caretCol.setFill()
                NSRect(x: unifiedCaretX - 0.5, y: yPos, width: 2.0, height: h).fill()
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawInvisibleMarks(in: dirtyRect)
    }

    private func drawInvisibleMarks(in dirtyRect: NSRect) {
        let prefs = PreferencesManager.shared.prefs
        guard let lm = layoutManager, let tc = textContainer else { return }
        let nsStr = liveText
        let ptSize = max(8.0, editorFont.pointSize * 0.84)

        let fwSpec = prefs.spec(for: .fullSpace)
        let hwSpec = prefs.spec(for: .halfSpace)
        let tabSpec = prefs.spec(for: .tabMark)
        let nlSpec = prefs.spec(for: .newlineMark)
        let eofSpec = prefs.spec(for: .eofMark)

        let hwAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: ptSize, weight: .regular), .foregroundColor: hwSpec.fg.nsColor]
        let tabAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: ptSize, weight: .regular), .foregroundColor: tabSpec.fg.nsColor]
        let nlAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: ptSize, weight: nlSpec.bold ? .bold : .regular), .foregroundColor: nlSpec.fg.nsColor]

        // 記号は本文より小さいフォントで描くため、行の上下中央にそろえる
        func markY(_ mark: String, _ attrs: [NSAttributedString.Key: Any]) -> CGFloat {
            return max(0, (editorLineHeight - (mark as NSString).size(withAttributes: attrs).height) * 0.5)
        }
        let hwY = markY("･", hwAttrs)
        let tabY = markY("→", tabAttrs)
        let nlY = markY("↓", nlAttrs)
        var reachesEnd = false

        if nsStr.length > 0 {
            let glyphRange = lm.glyphRange(forBoundingRect: dirtyRect, in: tc)
            let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let end = min(nsStr.length, NSMaxRange(charRange))
            reachesEnd = (end == nsStr.length)

            var idx = charRange.location
            while idx < end {
                let u = nsStr.character(at: idx)
                // 記号を描く文字だけ位置を調べる (全部の文字で調べると、1 画面分でも時間がかかる)
                guard u == 0x3000 || u == 0x0020 || u == 0x0009 || u == 0x000D || u == 0x000A else {
                    idx += 1
                    continue
                }
                let gIdx = lm.glyphIndexForCharacter(at: idx)
                let frag = lm.lineFragmentRect(forGlyphAt: gIdx, effectiveRange: nil)
                let loc = lm.location(forGlyphAt: gIdx)
                let pt = NSPoint(x: frag.origin.x + loc.x + textContainerInset.width,
                                 y: frag.origin.y + textContainerInset.height)

                if u == 0x3000 && fwSpec.visible {
                    let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: gIdx, length: 1), in: tc)
                    let cellW = glyphRect.width > 4 ? glyphRect.width : fullWidthUnit()
                    let side = floor(max(6.0, min(cellW - 3.0, frag.height - 6.0)))
                    let sqX = pt.x + floor((cellW - side) * 0.5) + 0.5
                    let sqY = pt.y + floor((frag.height - side) * 0.5) + 0.5
                    let sq = NSRect(x: sqX, y: sqY, width: side, height: side)
                    fwSpec.fg.nsColor.setStroke()
                    let path = NSBezierPath(rect: sq)
                    path.lineWidth = 1.0
                    path.stroke()
                } else if u == 0x0020 && hwSpec.visible {
                    ("･" as NSString).draw(at: NSPoint(x: pt.x, y: pt.y + hwY), withAttributes: hwAttrs)
                } else if u == 0x0009 && tabSpec.visible {
                    ("→" as NSString).draw(at: NSPoint(x: pt.x + 1, y: pt.y + tabY), withAttributes: tabAttrs)
                } else if u == 0x000D && nlSpec.visible {
                    if idx + 1 < nsStr.length && nsStr.character(at: idx + 1) == 0x000A {
                        ("↵" as NSString).draw(at: NSPoint(x: pt.x + 1, y: pt.y + nlY), withAttributes: nlAttrs)
                        idx += 1
                    }
                } else if u == 0x000A && nlSpec.visible {
                    ("↓" as NSString).draw(at: NSPoint(x: pt.x + 1, y: pt.y + nlY), withAttributes: nlAttrs)
                }
                idx += 1
            }
        }

        if eofSpec.visible {
            let curFontPt = editorFont.pointSize
            let eofPt = max(8.5, curFontPt * 0.76)
            let eofFont = NSFont.monospacedSystemFont(ofSize: eofPt, weight: eofSpec.bold ? .bold : .medium)
            let eofAttrs: [NSAttributedString.Key: Any] = [
                .font: eofFont,
                .foregroundColor: eofSpec.fg.nsColor,
                .backgroundColor: eofSpec.bg.nsColor
            ]
            let badgeSize = ("[EOF]" as NSString).size(withAttributes: eofAttrs)
            let leftStart = textOriginLeftX()
            let gap = max(4.0, curFontPt * 0.22)

            if nsStr.length == 0 {
                let lineH = editorLineHeight
                let yOff = textContainerInset.height + max(0, (lineH - badgeSize.height) * 0.5)
                ("[EOF]" as NSString).draw(at: NSPoint(x: leftStart, y: yOff), withAttributes: eofAttrs)
            } else {
                let extraRect = lm.extraLineFragmentRect
                if extraRect.height > 0 {
                    let yOff = extraRect.origin.y + textContainerInset.height + max(0, (extraRect.height - badgeSize.height) * 0.5)
                    ("[EOF]" as NSString).draw(at: NSPoint(x: leftStart, y: yOff), withAttributes: eofAttrs)
                } else if reachesEnd {
                    // 末尾が見えているときだけ描く (見えていない末尾の位置を求めると、文書全体のレイアウトが必要になる)
                    // Place [EOF] strictly AFTER the full rendered width (maxX) of the last character!
                    let lastCharRange = nsStr.rangeOfComposedCharacterSequence(at: nsStr.length - 1)
                    let lastGlyphRange = lm.glyphRange(forCharacterRange: lastCharRange, actualCharacterRange: nil)
                    let bRect = lm.boundingRect(forGlyphRange: lastGlyphRange, in: tc)
                    let frag = lm.lineFragmentRect(forGlyphAt: lastGlyphRange.location, effectiveRange: nil)
                    let xPos = textContainerInset.width + NSMaxX(bRect) + gap
                    let yOff = frag.origin.y + textContainerInset.height + max(0, (frag.height - badgeSize.height) * 0.5)
                    ("[EOF]" as NSString).draw(at: NSPoint(x: xPos, y: yOff), withAttributes: eofAttrs)
                }
            }
        }
    }
}

