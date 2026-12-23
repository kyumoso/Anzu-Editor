import Cocoa

/// v3.27.0: 未保存の内容の自動保存と、前回のタブの復元。
/// 控えはアプリ専用のフォルダにだけ書き、利用者のファイルを上書きすることはない。
/// 数秒ごとに今の状態を調べて変わったときだけ書くので、編集やタブ操作の側から呼び出す必要はない。
final class SessionController {
    static let shared = SessionController()

    private let restoreTabsKey = "AnzuRestoreTabs_v327"
    private let interval: TimeInterval = 3

    private let store: SessionStore
    /// store への書き込みはすべてこのキューで順番に行う
    private let queue = DispatchQueue(label: "jp.anzueditor.session", qos: .utility)
    private var timer: Timer?
    private var isAutosaving = false
    private var isWriting = false
    private var didReportWriteFailure = false
    private var lastSnapshot: SessionSnapshot?
    private var lastRevisions: [String: Int] = [:]
    private var notices: [String] = []

    /// 復元が終わるまで true。この間は外部更新の確認ダイアログを出さない
    private(set) var isRestoring = false

    /// 起動時に前回のタブを開くか。オフでも、異常終了したときの未保存の内容は復元する
    var restoresTabs: Bool {
        get { UserDefaults.standard.object(forKey: restoreTabsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: restoreTabsKey) }
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = SessionStore(root: support.appendingPathComponent("Anzu Editor", isDirectory: true))
    }

    // MARK: - 復元

    /// 起動時に 1 回だけ呼ぶ。前回のウィンドウを作り、自動保存を始める
    func restoreAndStartAutosave(in app: AppDelegate) {
        do {
            guard try store.acquireLock() else { return }  // 先に起動している Anzu Editor が使っている
        } catch {
            notices.append("自動保存用のフォルダを使えないため、未保存の内容は自動保存されません。\n\(error.localizedDescription)")
            return
        }
        isRestoring = true
        if store.wasInterruptedWhileRestoring && !confirmRetryAfterInterruption() {
            setAsideRecords(reason: "前回の内容は復元していません。")
        } else {
            store.markRestoring(true)
            restoreWindows(in: app)
        }
        isAutosaving = true
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // 最初の書き込みまで落ちずに動いたら、復元は成功したとみなす
            self?.saveIfChanged()
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 復元の結果を知らせ、保留していた外部更新の確認を行う。ウィンドウを表示した後に呼ぶ
    func finishRestoring() {
        isRestoring = false
        if !notices.isEmpty {
            let a = NSAlert()
            a.messageText = "前回の状態について"
            a.informativeText = notices.joined(separator: "\n\n")
            notices = []
            a.runModal()
        }
        AppDelegate.shared?.activeMainWindowController?.checkExternalFileModifications()
    }

    private func confirmRetryAfterInterruption() -> Bool {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "前回は、タブの復元中に終了しました"
        a.informativeText = "もう一度復元しますか？\n復元しない場合も、未保存の内容は削除せずに残します。"
        a.addButton(withTitle: "復元する")
        a.addButton(withTitle: "復元せずに起動")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func setAsideRecords(reason: String) {
        do {
            let dir = try store.setAside()
            notices.append("\(reason)\n記録は次のフォルダに残してあります。\n\(dir.path)")
        } catch {
            notices.append("\(reason)\n\(error.localizedDescription)")
        }
    }

    private func restoreWindows(in app: AppDelegate) {
        let snapshot: SessionSnapshot
        do {
            guard let loaded = try store.load() else { return }
            snapshot = loaded
        } catch {
            setAsideRecords(reason: "前回の記録を読み取れなかったため、復元できませんでした。")
            return
        }

        var recovered: [String] = []
        var missing: [String] = []
        var undecodable: [String] = []
        var unreadableBackups: [String] = []
        var activeWindow: MainWindowController?

        for window in snapshot.windows {
            var tabs: [DocumentTab] = []
            var activeIndex = 0
            for record in window.tabs {
                guard restoresTabs || (record.backup != nil && !snapshot.endedCleanly) else { continue }
                let tab: DocumentTab
                if let backup = record.backup {
                    guard let text = try? store.readBackup(backup) else {
                        unreadableBackups.append(record.title)
                        continue
                    }
                    tab = makeTab(from: record, backupText: text)
                    if !snapshot.endedCleanly && tab.isDirty { recovered.append(record.title) }
                } else {
                    guard let path = record.path, let opened = openTab(from: record, path: path) else {
                        missing.append(record.path ?? record.title)
                        continue
                    }
                    tab = opened.tab
                    if !opened.isDecodable { undecodable.append(record.title) }
                }
                tab.bookmarkedLines = Set(record.bookmarkedLines.filter { $0 <= tab.cachedLineCount })
                tab.savedSelection = NSRange(location: record.selectionLocation, length: record.selectionLength)
                tab.savedScrollOrigin = NSPoint(x: record.scrollX, y: record.scrollY)
                if record.isActive { activeIndex = tabs.count }
                tabs.append(tab)
            }
            guard !tabs.isEmpty else { continue }
            let wc = app.createRestoredWindow(tabs: tabs, activeIndex: min(activeIndex, tabs.count - 1), frame: NSRectFromString(window.frame))
            if window.isActive { activeWindow = wc }
        }
        activeWindow?.window?.makeKeyAndOrderFront(nil)
        if let wc = activeWindow { app.activeMainWindowController = wc }

        if !recovered.isEmpty {
            notices.append("前回は正常に終了しなかったため、未保存の内容を復元しました。ファイルにはまだ保存していません。\n\(list(recovered))")
        }
        if !unreadableBackups.isEmpty {
            setAsideRecords(reason: "次のタブの未保存の内容を読み取れませんでした。\n\(list(unreadableBackups))")
        }
        if !missing.isEmpty {
            notices.append("次のファイルは見つからないか読み取れないため、開きませんでした。\n\(list(missing))")
        }
        if !undecodable.isEmpty {
            notices.append("次のファイルは文字コードを判別できず、読めない部分を「�」で表示しています。このまま保存すると元のデータは失われます。\n\(list(undecodable))")
        }
    }

    private func list(_ names: [String]) -> String {
        let shown = names.prefix(10).map { "・\($0)" }
        return (shown + (names.count > shown.count ? ["ほか \(names.count - shown.count) 件"] : [])).joined(separator: "\n")
    }

    /// 控えの本文でタブを作る。ファイルがあればその今の内容と比べて、未保存かどうかを決める
    private func makeTab(from record: SessionSnapshot.Tab, backupText: String) -> DocumentTab {
        let encoding = TextEncodingOption(rawValue: record.encoding) ?? .utf8
        let tab = DocumentTab(
            title: record.title,
            fileURL: record.path.map { URL(fileURLWithPath: $0) },
            text: backupText,
            encoding: encoding,
            lineEnding: LineEndingOption(rawValue: record.lineEnding) ?? .lf,
            isGrepResult: record.isGrepResult
        )
        tab.encodingChosenByUser = record.encodingChosenByUser
        // 末尾だけを読み込んだタブは、復元後も上書き保存を禁止する必要がある
        tab.isPartialContent = record.isPartialContent
        if let url = tab.fileURL {
            var diskText = ""
            if !record.isPartialContent, let data = try? Data(contentsOf: url) {
                diskText = TextEncodingOption.decode(data: data, forced: record.encodingChosenByUser ? encoding : .autoDetect).0
            }
            tab.setSavedBaseline(diskText)
            // 記録した日時に戻しておくと、終了中に外部で変更されていた場合に通常の確認ダイアログが出る
            if let known = record.knownModDate { tab.lastKnownModDate = known }
        } else if record.isDirty {
            tab.setSavedBaseline("")
        }
        return tab
    }

    /// 未保存の内容がなかったタブを、ディスク上のファイルから開き直す
    private func openTab(from record: SessionSnapshot.Tab, path: String) -> (tab: DocumentTab, isDecodable: Bool)? {
        let url = URL(fileURLWithPath: path)
        if record.isTailFollowEnabled {
            guard FileManager.default.isReadableFile(atPath: path) else { return nil }
            // 本文はウィンドウの作成後にログ追従が読み込む (大きなログは末尾だけになる)
            let tab = DocumentTab(title: record.title, fileURL: url)
            tab.isTailFollowEnabled = true
            return (tab, true)
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let forced = record.encodingChosenByUser ? (TextEncodingOption(rawValue: record.encoding) ?? .autoDetect) : .autoDetect
        let (text, encoding) = TextEncodingOption.decode(data: data, forced: forced)
        let tab = DocumentTab(title: record.title, fileURL: url, text: text, encoding: encoding, lineEnding: LineEndingOption.detect(in: text))
        tab.encodingChosenByUser = record.encodingChosenByUser
        return (tab, TextEncodingOption.decodeStrictForGrep(data: data, forced: forced) != nil)
    }

    // MARK: - 自動保存

    /// 前回の書き込みから変わっていれば、裏で書き込む
    func saveIfChanged() {
        guard isAutosaving, !isWriting, let windows = AppDelegate.shared?.windowControllers, !windows.isEmpty else { return }
        let (snapshot, backups) = capture(windows, discardingUnsaved: false)
        let revisions = Dictionary(uniqueKeysWithValues: backups.map { ($0.name, $0.revision) })
        guard snapshot != lastSnapshot || revisions != lastRevisions else { return }
        lastSnapshot = snapshot
        lastRevisions = revisions
        isWriting = true
        queue.async { [store] in
            let result = Result { try store.save(snapshot, backups: backups) }
            if case .success = result { store.markRestoring(false) }
            // ダイアログの表示中も結果を受け取れるよう .common で戻す
            RunLoop.main.perform(inModes: [.common]) { self.finishWriting(result) }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private func finishWriting(_ result: Result<Void, Error>) {
        isWriting = false
        guard case .failure(let error) = result else {
            didReportWriteFailure = false
            return
        }
        lastSnapshot = nil  // 次の回でもう一度書き込む
        guard !didReportWriteFailure else { return }
        didReportWriteFailure = true
        RunLoop.main.perform(inModes: [.default]) {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "未保存の内容を自動保存できませんでした"
            a.informativeText = "このまま異常終了すると、編集中の内容は復元できません。\n\(error.localizedDescription)"
            a.runModal()
        }
    }

    /// 最後のウィンドウを閉じるときに呼ぶ。アプリはメニューバーに残ることがあるため、終了時ではなくここで記録する
    func lastWindowWillClose(_ window: MainWindowController) {
        guard isAutosaving else { return }
        saveFinalState(of: [window])
    }

    /// 保存確認が済み、アプリを終了する直前に呼ぶ
    func applicationWillFinish() {
        guard isAutosaving else { return }
        if let windows = AppDelegate.shared?.windowControllers, !windows.isEmpty {
            saveFinalState(of: windows)
        }
        isAutosaving = false
        timer?.invalidate()
    }

    /// 「保存しない」を選んだ内容は残さず、開いていたファイルだけを記録する
    private func saveFinalState(of windows: [MainWindowController]) {
        let captured = capture(windows, discardingUnsaved: true)
        var snapshot = captured.0
        snapshot.endedCleanly = true
        lastSnapshot = nil
        queue.sync {
            do {
                try store.save(snapshot, backups: captured.1)
                store.markRestoring(false)
            } catch {
                NSLog("Anzu Editor: 終了時の状態を記録できませんでした: \(error)")
            }
        }
    }

    private func capture(_ windows: [MainWindowController], discardingUnsaved: Bool) -> (SessionSnapshot, [SessionBackup]) {
        var backups: [SessionBackup] = []
        var records: [SessionSnapshot.Window] = []
        for wc in windows {
            wc.rememberViewState()
            var tabs: [SessionSnapshot.Tab] = []
            for (index, tab) in wc.tabs.enumerated() {
                // 「無題」のまま保存確認の対象にならない本文 (ブックマーク行の抽出など) と、
                // ファイルが外部で削除されたタブの本文も、ここにしか残っていないので控える
                let isOnlyInMemory = tab.fileURL == nil
                    ? !tab.isDirty && !tab.text.isEmpty && !tab.isGrepResult
                    : tab.missingOnDiskNotified && !discardingUnsaved
                let needsBackup = isOnlyInMemory || (tab.isDirty && !discardingUnsaved)
                guard needsBackup || tab.fileURL != nil else { continue }
                var name: String?
                if needsBackup {
                    let file = "\(tab.id.uuidString).txt"
                    backups.append(SessionBackup(name: file, revision: tab.contentRevision, text: tab.text))
                    name = file
                }
                tabs.append(SessionSnapshot.Tab(
                    title: tab.title,
                    path: tab.fileURL?.path,
                    backup: name,
                    isDirty: tab.isDirty,
                    isActive: index == wc.activeTabIndex,
                    isGrepResult: tab.isGrepResult,
                    isPartialContent: tab.isPartialContent,
                    isTailFollowEnabled: tab.isTailFollowEnabled,
                    encoding: tab.encoding.rawValue,
                    encodingChosenByUser: tab.encodingChosenByUser,
                    lineEnding: tab.lineEnding.rawValue,
                    bookmarkedLines: tab.bookmarkedLines.sorted(),
                    selectionLocation: tab.savedSelection?.location ?? 0,
                    selectionLength: tab.savedSelection?.length ?? 0,
                    scrollX: Double(tab.savedScrollOrigin?.x ?? 0),
                    scrollY: Double(tab.savedScrollOrigin?.y ?? 0),
                    knownModDate: tab.lastKnownModDate
                ))
            }
            guard !tabs.isEmpty else { continue }
            records.append(SessionSnapshot.Window(
                frame: NSStringFromRect(wc.window?.frame ?? .zero),
                isActive: wc === AppDelegate.shared?.activeMainWindowController,
                tabs: tabs
            ))
        }
        return (SessionSnapshot(endedCleanly: false, windows: records), backups)
    }
}
