import Cocoa

// MARK: - フォルダのファイル一覧 (⇧⌘E)
/// エディタの左側に、選んだフォルダの中身を並べる。クリックしたファイルをタブで開く。
final class FolderSidebarView: FlippedView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    var onOpenFile: ((URL) -> Void)?
    var onCompareFile: ((URL) -> Void)?
    var onChooseFolder: (() -> Void)?
    var onClose: (() -> Void)?

    private static let headerHeight: CGFloat = 28

    private(set) var root: FileNode?
    private let folderButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let scrollView = NSScrollView()
    private let outline = SidebarOutlineView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    /// 開いているファイルに合わせて選択を動かしている間は、選択の変化を操作とみなさない
    private var activeURL: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        folderButton.isBordered = false
        folderButton.alignment = .left
        folderButton.imagePosition = .imageLeading
        folderButton.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        folderButton.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        folderButton.lineBreakMode = .byTruncatingMiddle
        folderButton.target = self
        folderButton.action = #selector(chooseFolder)
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "ファイル一覧を閉じる")
        closeButton.toolTip = "ファイル一覧を閉じる (⇧⌘E)"
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        addSubview(folderButton)
        addSubview(closeButton)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.headerView = nil
        outline.rowHeight = 22
        outline.indentationPerLevel = 13
        outline.style = .plain
        outline.backgroundColor = .clear
        outline.autosaveExpandedItems = false
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(rowClicked)
        outline.onReturn = { [weak self] in self?.openSelected() }
        outline.setAccessibilityLabel("フォルダのファイル一覧")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        outline.menu = menu

        scrollView.documentView = outline
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        addSubview(scrollView)

        messageLabel.font = NSFont.systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        addSubview(messageLabel)
        updateHeader()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, header = Self.headerHeight
        folderButton.frame = NSRect(x: 8, y: 3, width: max(20, w - 40), height: 22)
        closeButton.frame = NSRect(x: max(0, w - 28), y: 4, width: 20, height: 20)
        scrollView.frame = NSRect(x: 0, y: header, width: w, height: max(0, h - header))
        messageLabel.frame = NSRect(x: 12, y: header + 20, width: max(20, w - 24), height: 60)
        outline.sizeLastColumnToFit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        (isDark ? NSColor(srgbRed: 0.115, green: 0.125, blue: 0.153, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.962, blue: 0.950, alpha: 1)).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: Self.headerHeight - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    func refreshAppearance() {
        appearance = NSAppearance(named: PreferencesManager.shared.isDarkUI ? .darkAqua : .aqua)
        needsDisplay = true
    }

    // MARK: - 中身

    func setFolder(_ url: URL) {
        root = FileNode(url: url.standardizedFileURL, isDirectory: true)
        outline.reloadData()
        outline.scroll(.zero)
        updateHeader()
        if let active = activeURL { reveal(active) }
    }

    /// ほかのアプリでファイルが増減したときのために、ウィンドウが手前に来るたびに呼ぶ
    func refresh() {
        guard let root = root else { return }
        if root.refresh() {
            let selected = selectedNode
            outline.reloadData()
            select(selected)
        }
        updateHeader()
    }

    /// 開いているファイルを一覧の中で選ぶ。フォルダの外のファイルなら選択を外す
    func reveal(_ url: URL?) {
        activeURL = url
        guard let root = root else { return }
        guard let url = url, let path = root.path(to: url), let last = path.last else {
            outline.deselectAll(nil)
            return
        }
        for node in path.dropLast() { outline.expandItem(node) }
        select(last)
        if outline.selectedRow >= 0 { outline.scrollRowToVisible(outline.selectedRow) }
    }

    private var selectedNode: FileNode? { outline.item(atRow: outline.selectedRow) as? FileNode }

    private func select(_ node: FileNode?) {
        let row = node.map { outline.row(forItem: $0) } ?? -1
        if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) } else { outline.deselectAll(nil) }
    }

    private func updateHeader() {
        folderButton.title = " " + (root?.name ?? "フォルダを選ぶ...")
        folderButton.toolTip = root.map { "\($0.url.path)\nクリックすると別のフォルダを選べます" } ?? "一覧にするフォルダを選びます"
        if let root = root {
            let readable = (try? FileManager.default.contentsOfDirectory(atPath: root.url.path)) != nil
            messageLabel.stringValue = !readable ? "このフォルダを読み込めませんでした。移動されたか、アクセスが許可されていません。" : (root.children.isEmpty ? "このフォルダは空です。" : "")
        } else {
            messageLabel.stringValue = ""
        }
        messageLabel.isHidden = messageLabel.stringValue.isEmpty
    }

    // MARK: - 操作

    @objc private func chooseFolder() { onChooseFolder?() }
    @objc private func closeTapped() { onClose?() }

    @objc private func rowClicked() {
        guard outline.clickedRow >= 0 else { return }
        open(outline.item(atRow: outline.clickedRow) as? FileNode)
    }

    private func openSelected() { open(selectedNode) }

    private func open(_ node: FileNode?) {
        guard let node = node else { return }
        if node.isDirectory {
            if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
        } else {
            onOpenFile?(node.url)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard outline.clickedRow >= 0, let node = outline.item(atRow: outline.clickedRow) as? FileNode else { return }
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = node
            menu.addItem(item)
        }
        if !node.isDirectory {
            add("開く", #selector(openFromMenu(_:)))
            add("表示中のタブと比較", #selector(compareFromMenu(_:)))
            menu.addItem(.separator())
        }
        add("フルパスをコピー", #selector(copyPathFromMenu(_:)))
        add("Finderで表示", #selector(revealFromMenu(_:)))
    }

    @objc private func openFromMenu(_ sender: NSMenuItem) { open(sender.representedObject as? FileNode) }
    @objc private func compareFromMenu(_ sender: NSMenuItem) {
        if let node = sender.representedObject as? FileNode { onCompareFile?(node.url) }
    }
    @objc private func copyPathFromMenu(_ sender: NSMenuItem) {
        guard let node = sender.representedObject as? FileNode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.url.path, forType: .string)
    }
    @objc private func revealFromMenu(_ sender: NSMenuItem) {
        if let node = sender.representedObject as? FileNode { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
    }

    // MARK: - NSOutlineView

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? FileNode) ?? root)?.children.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FileNode) ?? root!).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.isDirectory == true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let c = NSTableCellView()
            c.identifier = id
            let image = NSImageView(), text = NSTextField(labelWithString: "")
            text.font = NSFont.systemFont(ofSize: 12)
            text.lineBreakMode = .byTruncatingMiddle
            for v in [image, text] {
                v.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview(v)
            }
            c.imageView = image
            c.textField = text
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
                text.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: c.centerYAnchor)
            ])
            return c
        }()
        cell.textField?.stringValue = node.name
        cell.toolTip = node.url.path
        cell.imageView?.image = NSImage(systemSymbolName: node.isDirectory ? "folder.fill" : "doc.text", accessibilityDescription: node.isDirectory ? "フォルダ" : "ファイル")
        cell.imageView?.contentTintColor = node.isDirectory ? .systemOrange : .secondaryLabelColor
        return cell
    }
}

private final class SidebarOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?() } else { super.keyDown(with: event) }
    }
}

/// 一覧とエディタの境目。ドラッグで幅を変える
final class SidebarDividerView: FlippedView {
    var onDragDeltaX: ((CGFloat) -> Void)?
    private var lastX: CGFloat?

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) { lastX = NSEvent.mouseLocation.x }
    override func mouseDragged(with event: NSEvent) {
        guard let previous = lastX else { return }
        lastX = NSEvent.mouseLocation.x
        onDragDeltaX?(NSEvent.mouseLocation.x - previous)
    }
    override func mouseUp(with event: NSEvent) { lastX = nil }
    override func draw(_ dirtyRect: NSRect) {
        let isDark = PreferencesManager.shared.isDarkUI
        (isDark ? NSColor(srgbRed: 0.145, green: 0.158, blue: 0.192, alpha: 1) : NSColor(calibratedWhite: 0.86, alpha: 1)).setFill()
        bounds.fill()
    }
}
