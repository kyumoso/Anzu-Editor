import Cocoa

/// v3.26.0: アプリ内アップデートの画面と進行管理。
/// 確認 → ダウンロード → 検証 → 保存確認 → 入れ替え → 再起動 の順に進む。
/// 入れ替えは必ず保存確認が済んだ後 (AppDelegate.applicationShouldTerminate) に行う。
/// 保存確認でキャンセルされたときは準備済みの更新を残し、次にアプリを終了したときに入れ替える。
final class UpdateController: NSObject, URLSessionDownloadDelegate {
    static let shared = UpdateController()

    private let autoCheckKey = "AnzuAutoCheckUpdates_v326"
    private let lastCheckKey = "AnzuLastUpdateCheck_v326"
    private let skippedVersionKey = "AnzuSkippedUpdateVersion_v326"
    private let checkInterval: TimeInterval = 24 * 60 * 60

    private enum State {
        case idle
        case checking
        case downloading(ReleaseInfo, ReleaseInfo.Package)
        case ready(StagedUpdate)
    }

    private var state = State.idle
    private var relaunchAfterInstall = false
    /// 自動確認の通信中に、メニューから確認が選ばれたら true にして結果を必ず表示する
    private var reportsCheckResult = false
    private var session: URLSession?
    private var panel: NSPanel?
    private var progressBar: NSProgressIndicator?
    private var statusLabel: NSTextField?

    var autoCheckEnabled: Bool {
        get { UserDefaults.standard.object(forKey: autoCheckKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoCheckKey) }
    }

    private var currentApp: URL { Bundle.main.bundleURL }

    private var currentVersion: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap { AppVersion($0) }
    }

    // MARK: - 確認

    /// 起動時の自動確認。1 日 1 回までとし、更新がないときや通信できないときは何も表示しない
    func checkInBackgroundIfNeeded() {
        guard autoCheckEnabled else { return }
        if let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date {
            let elapsed = Date().timeIntervalSince(last)
            if elapsed >= 0 && elapsed < checkInterval { return }
        }
        check(userInitiated: false)
    }

    func checkFromMenu() {
        switch state {
        case .idle:
            check(userInitiated: true)
        case .checking:
            reportsCheckResult = true
        case .downloading:
            panel?.makeKeyAndOrderFront(nil)
        case .ready(let staged):
            confirmRestart(staged)
        }
    }

    private func check(userInitiated: Bool) {
        guard let current = currentVersion else {
            if userInitiated { showError(UpdateError.notReplaceable("今のアプリのバージョンを確認できませんでした。")) }
            return
        }
        state = .checking
        reportsCheckResult = userInitiated
        Updater.fetchLatest { result in
            self.onMainRunLoop { self.finishCheck(result, current: current) }
        }
    }

    private func finishCheck(_ result: Result<ReleaseInfo, Error>, current: AppVersion) {
        state = .idle
        let userInitiated = reportsCheckResult
        switch result {
        case .failure(let error):
            if userInitiated { showError(error) }
        case .success(let release):
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            guard release.version > current else {
                if userInitiated { showInfo("最新版を使用しています", "Anzu Editor \(current) が最新です。") }
                return
            }
            guard let package = release.package else {
                if userInitiated {
                    showInfo("新しいバージョン \(release.version) は準備中です", "ダウンロード用のアプリがまだ用意されていません。しばらくしてからもう一度お試しください。")
                }
                return
            }
            if !userInitiated && UserDefaults.standard.string(forKey: skippedVersionKey) == release.version.description { return }
            offer(release, package: package, current: current, userInitiated: userInitiated)
        }
    }

    private func offer(_ release: ReleaseInfo, package: ReleaseInfo.Package, current: AppVersion, userInitiated: Bool) {
        let a = NSAlert()
        a.messageText = "Anzu Editor \(release.version) に更新できます"
        a.informativeText = "今のバージョンは \(current) です。ダウンロードが終わると、未保存の内容を確認してから再起動します。"
        a.accessoryView = makeNotesView(release.notes)
        let updateButton = a.addButton(withTitle: "更新")
        a.addButton(withTitle: "あとで")
        a.addButton(withTitle: "このバージョンをスキップ")
        // 自動確認のときは、文字入力中の Return で更新が始まらないようにする
        if !userInitiated { updateButton.keyEquivalent = "" }
        switch a.runModal() {
        case .alertFirstButtonReturn:
            startDownload(release, package: package)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version.description, forKey: skippedVersionKey)
        default:
            break
        }
    }

    private func makeNotesView(_ notes: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 200)
        scroll.borderType = .bezelBorder
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.font = NSFont.systemFont(ofSize: 12)
            tv.textContainerInset = NSSize(width: 4, height: 6)
            tv.string = notes.isEmpty ? "(変更内容の記載はありません)" : notes
        }
        return scroll
    }

    // MARK: - ダウンロード

    private func startDownload(_ release: ReleaseInfo, package: ReleaseInfo.Package) {
        do {
            try Updater.checkReplaceable(currentApp)
            guard Updater.isTrustedDownload(package.url) else { throw UpdateError.untrustedURL(package.url.absoluteString) }
        } catch {
            showError(error)
            return
        }
        state = .downloading(release, package)
        showProgress("Anzu Editor \(release.version) をダウンロードしています...")
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        self.session = session
        session.downloadTask(with: package.url).resume()
    }

    @objc private func cancelDownload() {
        session?.invalidateAndCancel()
        endDownload()
    }

    private func endDownload() {
        session?.finishTasksAndInvalidate()
        session = nil
        state = .idle
        panel?.close()
        panel = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard session === self.session, totalBytesExpectedToWrite > 0 else { return }
        progressBar?.isIndeterminate = false
        progressBar?.doubleValue = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard session === self.session, case .downloading(let release, let package) = state else { return }
        // location のファイルはこのメソッドを抜けると消えるため、先に移しておく
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("AnzuEditor-\(UUID().uuidString).zip")
        do {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw UpdateError.badResponse(code) }
            try FileManager.default.moveItem(at: location, to: zip)
        } catch {
            endDownload()
            onMainRunLoop { self.showError(error) }
            return
        }
        statusLabel?.stringValue = "ダウンロードしたアプリを確認しています..."
        progressBar?.isIndeterminate = true
        progressBar?.startAnimation(nil)
        let app = currentApp
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Updater.stage(zip: zip, sha256: package.sha256, version: release.version, replacing: app) }
            try? FileManager.default.removeItem(at: zip)
            self.onMainRunLoop { self.finishStaging(result, from: session) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard session === self.session, let error = error else { return }
        endDownload()
        onMainRunLoop { self.showError(error) }
    }

    private func finishStaging(_ result: Result<StagedUpdate, Error>, from session: URLSession) {
        guard session === self.session else {
            // 確認中にキャンセルされた
            if case .success(let staged) = result { try? FileManager.default.removeItem(at: staged.workDir) }
            return
        }
        endDownload()
        switch result {
        case .failure(let error):
            showError(error)
        case .success(let staged):
            state = .ready(staged)
            confirmRestart(staged)
        }
    }

    // MARK: - 入れ替えと再起動

    private func confirmRestart(_ staged: StagedUpdate) {
        let a = NSAlert()
        a.messageText = "Anzu Editor \(staged.version) の準備ができました"
        a.informativeText = "再起動すると更新が完了します。未保存の内容があれば、先に保存を確認します。\n「あとで」を選ぶと、次にアプリを終了したときに更新します。"
        a.addButton(withTitle: "再起動して更新").keyEquivalent = ""
        a.addButton(withTitle: "あとで")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        relaunchAfterInstall = true
        NSApp.terminate(nil)
    }

    /// 保存確認でアプリの終了が取り消されたとき。準備済みの更新は残し、次の終了時に入れ替える
    func terminationCancelled() {
        relaunchAfterInstall = false
    }

    /// 保存確認が済み、アプリを終了する直前に呼ぶ。終了を続けてよければ true を返す
    func installBeforeTermination() -> Bool {
        guard case .ready(let staged) = state else { return true }
        let relaunch = relaunchAfterInstall
        relaunchAfterInstall = false
        state = .idle
        do {
            try Updater.install(staged, over: currentApp)
        } catch {
            // 作業フォルダに元のアプリが残っている可能性があるため、ここでは削除しない
            guard relaunch else { return true }
            showError(error)
            return false
        }
        do {
            try Updater.finishAfterExit(pid: ProcessInfo.processInfo.processIdentifier, app: currentApp, workDir: staged.workDir, relaunch: relaunch)
        } catch {
            if relaunch { showInfo("更新が完了しました", "自動で再起動できないため、アプリを開き直してください。") }
        }
        return true
    }

    // MARK: - 表示

    /// メインのイベントループで実行する。DispatchQueue.main の中で runModal すると、ダイアログを閉じるまで
    /// 他の DispatchQueue.main の処理が止まるため使わない。通常モードでのみ動くので、
    /// 保存確認などのダイアログやメニューの操作中にも割り込まない
    private func onMainRunLoop(_ work: @escaping () -> Void) {
        RunLoop.main.perform(inModes: [.default], block: work)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func showProgress(_ message: String) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 112), styleMask: [.titled], backing: .buffered, defer: false)
        p.title = "ソフトウェア・アップデート"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        let label = NSTextField(labelWithString: message)
        label.frame = NSRect(x: 20, y: 78, width: 340, height: 18)
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 52, width: 340, height: 20))
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let cancel = NSButton(title: "キャンセル", target: self, action: #selector(cancelDownload))
        cancel.frame = NSRect(x: 260, y: 12, width: 100, height: 30)
        cancel.keyEquivalent = "\u{1b}"
        [label, bar, cancel].forEach { p.contentView?.addSubview($0) }
        p.center()
        p.makeKeyAndOrderFront(nil)
        panel = p
        progressBar = bar
        statusLabel = label
    }

    private func showInfo(_ title: String, _ detail: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.runModal()
    }

    private func showError(_ error: Error) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "アップデートできませんでした"
        a.informativeText = error.localizedDescription
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "ダウンロードページを開く")
        if a.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(Updater.releasesPageURL)
        }
    }
}
