import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static weak var shared: AppDelegate?
    var windowControllers: [MainWindowController] = []
    weak var activeMainWindowController: MainWindowController?
    private var prefsWC: PreferencesWindowController?
    private var statusItem: NSStatusItem?
    private let recentFilesMenu = NSMenu(title: "最近使ったファイルを開く")
    private var didFinishLaunching = false
    private var pathsToOpenAfterLaunch: [String] = []

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        PreferencesManager.shared.syncAppAppearance()
        recentFilesMenu.delegate = self
        buildMainMenu()
        syncMenuBarStatusItem()
        NotificationCenter.default.addObserver(self, selector: #selector(syncMenuBarStatusItem), name: .anzuMenuBarModeChanged, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        SessionController.shared.restoreAndStartAutosave(in: self)
        if windowControllers.isEmpty {
            createWindow(with: nil)
        }
        didFinishLaunching = true
        openFiles(pathsToOpenAfterLaunch)
        pathsToOpenAfterLaunch = []
        RunLoop.main.perform(inModes: [.default]) { SessionController.shared.finishRestoring() }
        UpdateController.shared.checkInBackgroundIfNeeded()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && windowControllers.isEmpty {
            createWindow(with: nil)
        }
        return true
    }

    func createWindow(with tab: DocumentTab?, atScreenTopLeft topLeft: NSPoint? = nil) {
        let wc = MainWindowController(initialTab: tab)
        windowControllers.append(wc)
        activeMainWindowController = wc
        if let pt = topLeft, let win = wc.window {
            win.setFrameTopLeftPoint(NSPoint(x: max(20, pt.x - 110), y: pt.y + 14))
        }
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
    }

    /// v3.27.0: 前回のウィンドウを作り直す。画面の外になる位置は使わず、既定の位置に開く
    func createRestoredWindow(tabs: [DocumentTab], activeIndex: Int, frame: NSRect) -> MainWindowController {
        let wc = MainWindowController()
        windowControllers.append(wc)
        activeMainWindowController = wc
        let isReachable = NSScreen.screens.contains {
            let visible = $0.visibleFrame.intersection(frame)
            return visible.width >= 200 && visible.height >= 100
        }
        if isReachable { wc.window?.setFrame(frame, display: false) }
        wc.restoreTabs(tabs, activeIndex: activeIndex)
        wc.showWindow(nil)
        return wc
    }

    func removeWindowController(_ wc: MainWindowController) {
        windowControllers.removeAll { $0 === wc }
        if activeMainWindowController === wc {
            activeMainWindowController = windowControllers.last
        }
        if windowControllers.isEmpty {
            DiffWindowController.shared.closeWindow()
            DiffWindowController.comparison.closeWindow()
        }
    }

    func showPreferences() {
        if prefsWC == nil { prefsWC = PreferencesWindowController() }
        prefsWC?.showWindow(nil)
        prefsWC?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func newWindowAction() {
        createWindow(with: DocumentTab(title: "(無題1)"))
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if didFinishLaunching {
            openFiles(filenames)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // ファイルを指定して起動したときは起動処理より先に呼ばれるため、前回のタブを復元してから開く
            pathsToOpenAfterLaunch += filenames
        }
        sender.reply(toOpenOrPrint: .success)
    }

    private func openFiles(_ filenames: [String]) {
        guard !filenames.isEmpty else { return }
        if windowControllers.isEmpty { createWindow(with: nil) }
        let target = activeMainWindowController ?? windowControllers.first
        for path in filenames {
            target?.openFile(url: URL(fileURLWithPath: path), jumpLine: nil)
        }
        target?.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for wc in windowControllers {
            if !wc.confirmSaveAllDirtyTabsBeforeClosing() {
                UpdateController.shared.terminationCancelled()
                return .terminateCancel
            }
        }
        // v3.26.0: 準備済みの更新があれば、保存確認が済んだここで新しいアプリに入れ替える
        guard UpdateController.shared.installBeforeTermination() else { return .terminateCancel }
        SessionController.shared.applicationWillFinish()
        return .terminateNow
    }

    // MARK: - 前回のタブの復元 (v3.27.0)
    @objc func toggleRestoreTabsAction() {
        SessionController.shared.restoresTabs.toggle()
    }

    // MARK: - Software Update (v3.26.0)
    @objc func checkForUpdatesAction() {
        UpdateController.shared.checkFromMenu()
    }

    @objc func toggleAutoCheckUpdatesAction() {
        UpdateController.shared.autoCheckEnabled.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutoCheckUpdatesAction) {
            menuItem.state = UpdateController.shared.autoCheckEnabled ? .on : .off
        } else if menuItem.action == #selector(toggleRestoreTabsAction) {
            menuItem.state = SessionController.shared.restoresTabs ? .on : .off
        }
        return true
    }

    func findDockTargetWindow(excluding sourceWC: MainWindowController, atScreenPoint screenPt: NSPoint) -> MainWindowController? {
        for wc in windowControllers where wc !== sourceWC {
            if let barRect = wc.tabBarScreenRect(), barRect.contains(screenPt) {
                return wc
            }
        }
        return nil
    }

    @objc func mergeAllWindowsAction() {
        guard windowControllers.count >= 2,
              let primary = activeMainWindowController ?? windowControllers.first else { return }
        let others = windowControllers.filter { $0 !== primary }
        for other in others {
            for tab in other.tabs {
                if !(tab.fileURL == nil && tab.text.isEmpty && !tab.isDirty) {
                    primary.receiveDockedTab(tab, atScreenPoint: .zero)
                }
            }
            other.window?.close()
        }
        primary.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return !PreferencesManager.shared.enableMenuBarResident
    }

    // MARK: - Menu Bar Resident Status Item (v3.25)
    @objc func syncMenuBarStatusItem() {
        let enabled = PreferencesManager.shared.enableMenuBarResident
        if enabled {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let btn = item.button {
                    btn.image = makeApricotMenuBarTemplateImage()
                    btn.toolTip = "Anzu Editor — 開発ユーティリティ / クイック整形"
                }
                let menu = NSMenu()
                let openUtil = NSMenuItem(title: "開発ユーティリティを開く (⌥⌘U)", action: #selector(menuBarOpenDevUtility), keyEquivalent: "")
                openUtil.target = self
                menu.addItem(openUtil)

                let clipJSON = NSMenuItem(title: "クリップボードを JSON 整形して開く", action: #selector(menuBarFormatClipboardJSON), keyEquivalent: "")
                clipJSON.target = self
                menu.addItem(clipJSON)

                let openRx = NSMenuItem(title: "正規表現テスターを開く", action: #selector(menuBarOpenRegex), keyEquivalent: "")
                openRx.target = self
                menu.addItem(openRx)

                let openDt = NSMenuItem(title: "日時・タイムスタンプ変換を開く", action: #selector(menuBarOpenDateTime), keyEquivalent: "")
                openDt.target = self
                menu.addItem(openDt)

                menu.addItem(.separator())
                let showEd = NSMenuItem(title: "Anzu Editor を表示 / 新規タブ", action: #selector(menuBarOpenEditor), keyEquivalent: "")
                showEd.target = self
                menu.addItem(showEd)

                let quitItem = NSMenuItem(title: "Anzu Editor を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
                menu.addItem(quitItem)
                item.menu = menu
                statusItem = item
            }
        } else {
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
        }
    }

    private func makeApricotMenuBarTemplateImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            let cx = rect.midX
            let cy = rect.midY
            NSColor.black.setFill()
            for i in 0..<5 {
                let angle = CGFloat(i) * (2.0 * .pi / 5.0) + (.pi / 2.0)
                let px = cx + cos(angle) * 4.4
                let py = cy + sin(angle) * 4.4
                let petal = NSBezierPath(ovalIn: NSRect(x: px - 3.1, y: py - 3.1, width: 6.2, height: 6.2))
                petal.fill()
            }
            NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
            NSBezierPath(ovalIn: NSRect(x: cx - 2.3, y: cy - 2.3, width: 4.6, height: 4.6)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    @objc func openDevUtilityGlobalAction() {
        let selStr: String? = {
            guard let wc = activeMainWindowController else { return nil }
            let ed = wc.currentEditor
            let r = ed.selectedRange()
            return r.length > 0 ? (ed.string as NSString).substring(with: r) : nil
        }()
        DevUtilityWindowController.shared.present(tool: nil, initialInput: selStr)
    }

    @objc private func menuBarOpenDevUtility() {
        DevUtilityWindowController.shared.present(tool: nil, initialInput: nil)
    }

    @objc private func menuBarFormatClipboardJSON() {
        let clip = NSPasteboard.general.string(forType: .string)
        DevUtilityWindowController.shared.present(tool: .formatters, initialInput: clip)
    }

    @objc private func menuBarOpenRegex() {
        DevUtilityWindowController.shared.present(tool: .regex, initialInput: nil)
    }

    @objc private func menuBarOpenDateTime() {
        DevUtilityWindowController.shared.present(tool: .dateTime, initialInput: nil)
    }

    @objc private func menuBarOpenEditor() {
        if windowControllers.isEmpty {
            createWindow(with: nil)
        } else {
            (activeMainWindowController ?? windowControllers.first)?.window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openHelpGuideAction() {
        AnzuHelpWindowController.shared.present(anchor: nil)
    }

    @objc func openHelpDevUtilAction() {
        AnzuHelpWindowController.shared.present(anchor: "devutil")
    }

    @objc func openHelpShortcutsAction() {
        AnzuHelpWindowController.shared.present(anchor: "shortcuts")
    }

    // MARK: - Recent Files Menu Population (v3.17)
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentFilesMenu else { return }
        menu.removeAllItems()
        let paths = PreferencesManager.shared.recentFilePaths
        if paths.isEmpty {
            let emptyItem = NSMenuItem(title: "(履歴なし)", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
            return
        }
        for (idx, path) in paths.enumerated() {
            let u = URL(fileURLWithPath: path)
            let parent = u.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            let item = NSMenuItem(title: "\(idx + 1). \(u.lastPathComponent)  —  \(parent)", action: #selector(openRecentFileItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clearItem = NSMenuItem(title: "履歴を消去", action: #selector(clearRecentFilesAction), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
    }

    @objc private func openRecentFileItem(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        guard FileManager.default.fileExists(atPath: path) else {
            NSSound.beep()
            let a = NSAlert()
            a.messageText = "ファイルが見つかりません"
            a.informativeText = "\(path)\n履歴から削除します。"
            a.runModal()
            PreferencesManager.shared.removeRecentFile(path: path)
            return
        }
        if windowControllers.isEmpty { createWindow(with: nil) }
        let target = activeMainWindowController ?? windowControllers.first
        target?.openFile(url: URL(fileURLWithPath: path), jumpLine: nil)
        target?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func clearRecentFilesAction() {
        PreferencesManager.shared.clearRecentFiles()
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App
        let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Anzu Editor について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updateItem = NSMenuItem(title: "アップデートを確認...", action: #selector(AppDelegate.checkForUpdatesAction), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(updateItem)
        let autoUpdateItem = NSMenuItem(title: "起動時にアップデートを自動で確認", action: #selector(AppDelegate.toggleAutoCheckUpdatesAction), keyEquivalent: "")
        autoUpdateItem.target = self
        appMenu.addItem(autoUpdateItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "共通設定 / タイプ別設定...", action: #selector(MainWindowController.openPreferencesAction), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Anzu Editor を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; mainMenu.addItem(appItem)

        // File
        let fileItem = NSMenuItem(); let fileMenu = NSMenu(title: "ファイル")
        fileMenu.addItem(withTitle: "新規タブ", action: #selector(MainWindowController.newTabAction), keyEquivalent: "t")
        let nw = NSMenuItem(title: "新規ウィンドウ", action: #selector(AppDelegate.newWindowAction), keyEquivalent: "n"); nw.target = self
        fileMenu.addItem(nw)
        fileMenu.addItem(withTitle: "開く...", action: #selector(MainWindowController.openDocumentAction), keyEquivalent: "o")

        fileMenu.addItem(withTitle: "フォルダを開く...", action: #selector(MainWindowController.openFolderAction), keyEquivalent: "O")

        let recentHolder = NSMenuItem(title: "最近使ったファイルを開く", action: nil, keyEquivalent: "")
        recentHolder.submenu = recentFilesMenu
        fileMenu.addItem(recentHolder)
        let restoreTabsItem = NSMenuItem(title: "起動時に前回のタブを開く", action: #selector(AppDelegate.toggleRestoreTabsAction), keyEquivalent: "")
        restoreTabsItem.target = self
        fileMenu.addItem(restoreTabsItem)

        fileMenu.addItem(withTitle: "ディスクから再読み込み", action: #selector(MainWindowController.reloadCurrentFileAction), keyEquivalent: "")

        let reopenItem = NSMenuItem(title: "文字コードを指定して開き直す", action: nil, keyEquivalent: "")
        let reopenSub = NSMenu(title: "文字コードを指定して開き直す")
        reopenSub.addItem(withTitle: "UTF-8 で開き直す", action: #selector(MainWindowController.reopenWithUTF8Action), keyEquivalent: "")
        reopenSub.addItem(withTitle: "SJIS (CP932) で開き直す", action: #selector(MainWindowController.reopenWithShiftJISAction), keyEquivalent: "")
        reopenSub.addItem(withTitle: "EUC-JP で開き直す", action: #selector(MainWindowController.reopenWithEUCJPAction), keyEquivalent: "")
        reopenSub.addItem(withTitle: "JIS (ISO-2022-JP) で開き直す", action: #selector(MainWindowController.reopenWithJISAction), keyEquivalent: "")
        reopenItem.submenu = reopenSub
        fileMenu.addItem(reopenItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "フルパスをコピー", action: #selector(MainWindowController.copyCurrentFilePathAction), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Finderで表示", action: #selector(MainWindowController.revealCurrentFileInFinderAction), keyEquivalent: "")
        fileMenu.addItem(withTitle: "このフォルダをターミナルで開く", action: #selector(MainWindowController.openCurrentFolderInTerminalAction), keyEquivalent: "")
        fileMenu.addItem(.separator())

        let mergeWinItem = NSMenuItem(title: "すべてのウィンドウのタブを1つに統合", action: #selector(AppDelegate.mergeAllWindowsAction), keyEquivalent: "")
        mergeWinItem.target = self
        fileMenu.addItem(mergeWinItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "タブを閉じる", action: #selector(MainWindowController.closeCurrentTabAction), keyEquivalent: "w")
        fileMenu.addItem(withTitle: "上書き保存", action: #selector(MainWindowController.saveDocumentAction), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "名前を付けて保存...", action: #selector(MainWindowController.saveDocumentAsAction), keyEquivalent: "S")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "PDFとして書き出す...", action: #selector(MainWindowController.exportPDFAction), keyEquivalent: "")
        fileMenu.addItem(withTitle: "ページ設定...", action: #selector(NSApplication.runPageLayout(_:)), keyEquivalent: "")
        // ⌘P は以前からプレビュー切替に使っているため、印刷は ⌥⌘P にする
        let printItem = NSMenuItem(title: "印刷...", action: #selector(MainWindowController.printDocumentAction), keyEquivalent: "p")
        printItem.keyEquivalentModifierMask = [.command, .option]
        fileMenu.addItem(printItem)
        fileItem.submenu = fileMenu; mainMenu.addItem(fileItem)

        // Edit
        let editItem = NSMenuItem(); let editMenu = NSMenu(title: "編集")
        editMenu.addItem(withTitle: "元に戻す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "やり直し", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "切り取り", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "貼り付け", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべて選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())

        // Sakura-Style Line Editing (v3.17)
        editMenu.addItem(withTitle: "現在行を複製", action: #selector(MainWindowController.duplicateLineAction), keyEquivalent: "L")
        let upKey = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let downKey = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let moveUpItem = NSMenuItem(title: "行を上へ移動", action: #selector(MainWindowController.moveLineUpAction), keyEquivalent: upKey)
        moveUpItem.keyEquivalentModifierMask = [.command, .control]
        editMenu.addItem(moveUpItem)
        let moveDownItem = NSMenuItem(title: "行を下へ移動", action: #selector(MainWindowController.moveLineDownAction), keyEquivalent: downKey)
        moveDownItem.keyEquivalentModifierMask = [.command, .control]
        editMenu.addItem(moveDownItem)
        editMenu.addItem(withTitle: "1行丸ごと削除", action: #selector(MainWindowController.deleteLineAction), keyEquivalent: "K")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "行インデント増 (複数行Tab対応)", action: #selector(MainWindowController.indentLinesAction), keyEquivalent: "]")
        editMenu.addItem(withTitle: "行逆インデント (Shift+Tab対応)", action: #selector(MainWindowController.outdentLinesAction), keyEquivalent: "[")
        editMenu.addItem(withTitle: "コメントの切替 (ソースコード)", action: #selector(MainWindowController.toggleCommentAction), keyEquivalent: "/")
        editMenu.addItem(withTitle: "改行時に自動で字下げ (ソースコード)", action: #selector(MainWindowController.toggleAutoIndentAction), keyEquivalent: "")
        editMenu.addItem(withTitle: "現在日時を挿入 (yyyy/MM/dd HH:mm:ss)", action: #selector(MainWindowController.insertTimestampAction), keyEquivalent: ";")
        editMenu.addItem(withTitle: "現在日時を挿入 (ISO: yyyy-MM-dd HH:mm:ss)", action: #selector(MainWindowController.insertISOTimestampAction), keyEquivalent: "")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "矩形選択モード切替 (Option+ドラッグ対応)", action: #selector(MainWindowController.toggleBoxModeAction), keyEquivalent: "b")
        editItem.submenu = editMenu; mainMenu.addItem(editItem)

        // View (Zoom, Split, Tail, Bars)
        let viewItem = NSMenuItem(); let viewMenu = NSMenu(title: "表示")
        viewMenu.addItem(withTitle: "拡大 (ズームイン)", action: #selector(MainWindowController.zoomInAction), keyEquivalent: "+")
        viewMenu.addItem(withTitle: "縮小 (ズームアウト)", action: #selector(MainWindowController.zoomOutAction), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "実際のサイズ (100%)", action: #selector(MainWindowController.zoomResetAction), keyEquivalent: "0")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "フォルダのファイル一覧", action: #selector(MainWindowController.toggleSidebarAction), keyEquivalent: "E")
        viewMenu.addItem(withTitle: "同一ファイルの上下2分割表示 (スプリットビュー)", action: #selector(MainWindowController.toggleSplitEditorAction), keyEquivalent: "\\")
        let tailItem = NSMenuItem(title: "ログ追従 (tail -f) モード切替", action: #selector(MainWindowController.toggleTailFollowAction), keyEquivalent: "t")
        tailItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(tailItem)
        let diffItem = NSMenuItem(title: "保存前との差分を表示", action: #selector(MainWindowController.showUnsavedChangesAction), keyEquivalent: "s")
        diffItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(diffItem)
        viewMenu.addItem(withTitle: "2つのファイルを比較...", action: #selector(MainWindowController.compareFilesAction), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "ダークモード / ライトモード切替", action: #selector(MainWindowController.toggleDarkModeAction), keyEquivalent: "D")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "折り返し切替", action: #selector(MainWindowController.toggleWrapAction), keyEquivalent: "")
        viewMenu.addItem(withTitle: "URLを自動でリンク化", action: #selector(MainWindowController.toggleAutoLinkURLsAction), keyEquivalent: "")
        viewMenu.addItem(withTitle: "URLをシングルクリックで開く (オフ時は⌘+クリック)", action: #selector(MainWindowController.toggleSingleClickURLAction), keyEquivalent: "")
        viewMenu.addItem(.separator())
        let csvMenuItem = NSMenuItem(title: "CSV / TSV ビューアー (テーブル表示) 切替", action: #selector(MainWindowController.toggleCSVTableViewAction), keyEquivalent: "g")
        csvMenuItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(csvMenuItem)
        viewMenu.addItem(withTitle: "Markdown / HTML プレビュー切替 (F4)", action: #selector(MainWindowController.togglePreviewAction), keyEquivalent: "p")
        viewItem.submenu = viewMenu; mainMenu.addItem(viewItem)

        // Transform
        let convItem = NSMenuItem(); let convMenu = NSMenu(title: "変換・整形")
        convMenu.addItem(withTitle: "選択行を昇順ソート (F9)", action: #selector(MainWindowController.sortAscAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "選択行を降順ソート (⇧F9)", action: #selector(MainWindowController.sortDescAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "重複行を削除・マージ (F10)", action: #selector(MainWindowController.mergeDuplicatesAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "行末の空白を一括削除", action: #selector(MainWindowController.trimTrailingAction), keyEquivalent: "")
        convMenu.addItem(.separator())
        convMenu.addItem(withTitle: "CSV / TSV カラム縦揃え (スペース桁揃え)", action: #selector(MainWindowController.alignCSVSpacesAction), keyEquivalent: "A")
        convMenu.addItem(withTitle: "CSV / TSV カラム縦揃え (タブ桁揃え)", action: #selector(MainWindowController.alignCSVTabsAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "CSV / TSV 桁揃え空白を解除 (スリム化)", action: #selector(MainWindowController.compactCSVColumnsAction), keyEquivalent: "")
        convMenu.addItem(.separator())
        convMenu.addItem(withTitle: "全角 → 半角 (F8)", action: #selector(MainWindowController.toHalfWidthAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "半角 → 全角 (⇧F8)", action: #selector(MainWindowController.toFullWidthAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "小文字化 (F6)", action: #selector(MainWindowController.toLowerAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "大文字化 (F7)", action: #selector(MainWindowController.toUpperAction), keyEquivalent: "")
        convMenu.addItem(.separator())
        convMenu.addItem(withTitle: "JSON 整形 (Pretty Print)", action: #selector(MainWindowController.formatJSONPrettyAction), keyEquivalent: "J")
        convMenu.addItem(withTitle: "JSON 1行圧縮 (Minify)", action: #selector(MainWindowController.formatJSONMinifyAction), keyEquivalent: "")
        convMenu.addItem(.separator())
        convMenu.addItem(withTitle: "URL エンコード", action: #selector(MainWindowController.urlEncodeAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "URL デコード", action: #selector(MainWindowController.urlDecodeAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "Base64 エンコード", action: #selector(MainWindowController.base64EncodeAction), keyEquivalent: "")
        convMenu.addItem(withTitle: "Base64 デコード", action: #selector(MainWindowController.base64DecodeAction), keyEquivalent: "")
        convItem.submenu = convMenu; mainMenu.addItem(convItem)

        // Search & Bookmarks
        let searchItem = NSMenuItem(); let searchMenu = NSMenu(title: "検索")
        searchMenu.addItem(withTitle: "検索...", action: #selector(MainWindowController.openFindPanelAction), keyEquivalent: "f")
        searchMenu.addItem(withTitle: "置換...", action: #selector(MainWindowController.openReplacePanelAction), keyEquivalent: "r")
        searchMenu.addItem(withTitle: "Grep検索 / 一括置換... (F11)", action: #selector(MainWindowController.openGrepPanelAction), keyEquivalent: "g")
        searchMenu.addItem(withTitle: "選択語を現在フォルダでGrep検索", action: #selector(MainWindowController.grepSelectedWordImmediateAction), keyEquivalent: "G")
        searchMenu.addItem(withTitle: "指定行へジャンプ...", action: #selector(MainWindowController.openJumpToLineDialogAction), keyEquivalent: "j")
        searchMenu.addItem(.separator())
        searchMenu.addItem(withTitle: "現在行のブックマーク切替", action: #selector(MainWindowController.toggleCurrentLineBookmarkAction), keyEquivalent: "m")
        searchMenu.addItem(withTitle: "次のブックマークへ (F2)", action: #selector(MainWindowController.nextBookmarkAction), keyEquivalent: "")
        searchMenu.addItem(withTitle: "前のブックマークへ (⇧F2)", action: #selector(MainWindowController.prevBookmarkAction), keyEquivalent: "")
        searchMenu.addItem(.separator())
        searchMenu.addItem(withTitle: "ブックマーク行を新規タブへ抽出", action: #selector(MainWindowController.extractBookmarkedLinesAction), keyEquivalent: "")
        searchMenu.addItem(withTitle: "ブックマーク行を一括削除", action: #selector(MainWindowController.deleteBookmarkedLinesAction), keyEquivalent: "")
        searchMenu.addItem(withTitle: "ブックマーク行以外を一括削除 (抽出残し)", action: #selector(MainWindowController.keepOnlyBookmarkedLinesAction), keyEquivalent: "")
        searchMenu.addItem(withTitle: "ブックマークを全解除", action: #selector(MainWindowController.clearBookmarksAction), keyEquivalent: "")
        searchItem.submenu = searchMenu; mainMenu.addItem(searchItem)

        // Tools & Macro
        let toolItem = NSMenuItem(); let toolMenu = NSMenu(title: "ツール")
        let devUtilMenuItem = NSMenuItem(title: "開発ユーティリティ (JSON/YAML/XML・正規表現・日時・エンコード)...", action: #selector(AppDelegate.openDevUtilityGlobalAction), keyEquivalent: "u")
        devUtilMenuItem.keyEquivalentModifierMask = [.command, .option]
        devUtilMenuItem.target = self
        toolMenu.addItem(devUtilMenuItem)
        toolMenu.addItem(.separator())
        toolMenu.addItem(withTitle: "アウトライン解析 (F1)", action: #selector(MainWindowController.openOutlineAction), keyEquivalent: "l")
        toolMenu.addItem(withTitle: "CSV / TSV ビューアー (テーブル表示) 切替 (⌃⌘G)", action: #selector(MainWindowController.toggleCSVTableViewAction), keyEquivalent: "")
        toolMenu.addItem(withTitle: "Markdown / HTML プレビュー切替 (F4)", action: #selector(MainWindowController.togglePreviewAction), keyEquivalent: "")
        toolMenu.addItem(.separator())
        toolMenu.addItem(withTitle: "キーマクロ記録開始 / 停止", action: #selector(MainWindowController.toggleMacroRecordAction), keyEquivalent: "")
        toolMenu.addItem(withTitle: "キーマクロ再生", action: #selector(MainWindowController.playMacroAction), keyEquivalent: "M")
        toolItem.submenu = toolMenu; mainMenu.addItem(toolItem)

        // Window Menu (allows standard window switching between Editor and Search/Grep windows)
        let winItem = NSMenuItem(); let winMenu = NSMenu(title: "ウィンドウ")
        winMenu.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "拡大/縮小", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winMenu.addItem(.separator())
        winMenu.addItem(withTitle: "すべてを手前に移動", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        winItem.submenu = winMenu; mainMenu.addItem(winItem)
        NSApp.windowsMenu = winMenu

        // Help Menu
        let helpItem = NSMenuItem(); let helpMenu = NSMenu(title: "ヘルプ")
        let guideItem = NSMenuItem(title: "Anzu Editor 操作ガイド (ヘルプ)...", action: #selector(AppDelegate.openHelpGuideAction), keyEquivalent: "?")
        guideItem.target = self
        helpMenu.addItem(guideItem)
        let devHelpItem = NSMenuItem(title: "開発ユーティリティの使い方...", action: #selector(AppDelegate.openHelpDevUtilAction), keyEquivalent: "")
        devHelpItem.target = self
        helpMenu.addItem(devHelpItem)
        let kbdHelpItem = NSMenuItem(title: "ショートカットキー早見表...", action: #selector(AppDelegate.openHelpShortcutsAction), keyEquivalent: "")
        kbdHelpItem.target = self
        helpMenu.addItem(kbdHelpItem)
        helpItem.submenu = helpMenu; mainMenu.addItem(helpItem)
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
