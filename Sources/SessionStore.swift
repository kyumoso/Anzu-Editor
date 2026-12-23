import Foundation

/// 前回の状態 (ウィンドウとタブの並び) の記録。未保存の本文は別のファイルに分け、ここには名前だけを持つ
struct SessionSnapshot: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var title: String
        var path: String?
        /// 本文の控えのファイル名。nil ならディスク上のファイルを開き直す
        var backup: String?
        var isDirty: Bool
        var isActive: Bool
        var isGrepResult: Bool
        var isPartialContent: Bool
        var isTailFollowEnabled: Bool
        var encoding: String
        var encodingChosenByUser: Bool
        var lineEnding: String
        var bookmarkedLines: [Int]
        var selectionLocation: Int
        var selectionLength: Int
        var scrollX: Double
        var scrollY: Double
        /// 最後に読み書きした時点の更新日時。次の起動までに外部で変更されたかどうかの判定に使う
        var knownModDate: Date?
    }

    struct Window: Codable, Equatable {
        var frame: String
        var isActive: Bool
        var tabs: [Tab]
    }

    /// 保存確認を済ませて終了したときだけ true。クラッシュや強制終了では false のまま残る
    var endedCleanly: Bool
    var windows: [Window]
}

struct SessionBackup {
    let name: String
    /// 本文が変わるたびに増える番号。同じ番号なら書き直さない
    let revision: Int
    let text: String
}

/// v3.27.0: 自動保存の読み書き。画面には触れない (Tests/SessionStoreTests で単体で確認する)。
///   <root>/lock                 二重起動の検出
///   <root>/restoring            復元中の目印 (復元の途中で落ちたことを次の起動で知るため)
///   <root>/Session/session.json ウィンドウとタブの並び
///   <root>/Session/<ID>.txt     未保存の本文 (UTF-8)
final class SessionStore {
    let root: URL
    private let fm = FileManager.default
    private var writtenRevisions: [String: Int] = [:]
    private var lockDescriptor: Int32 = -1

    private var sessionDir: URL { root.appendingPathComponent("Session", isDirectory: true) }
    private var indexURL: URL { sessionDir.appendingPathComponent("session.json") }
    private var restoringMarkerURL: URL { root.appendingPathComponent("restoring") }

    init(root: URL) {
        self.root = root
    }

    deinit {
        if lockDescriptor >= 0 { close(lockDescriptor) }
    }

    /// 書きかけの本文が入るため、本人だけが読めるフォルダにする
    private func createPrivateDirectory(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// 同じフォルダを使えるのは 1 つのアプリだけ。ロックはプロセスが終わると (クラッシュでも) 自動で外れる
    func acquireLock() throws -> Bool {
        try createPrivateDirectory(root)
        // O_CLOEXEC がないと、起動した子プロセスがロックを持ち続けることがある
        let fd = open(root.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        lockDescriptor = fd
        return true
    }

    // MARK: - 復元中の目印

    var wasInterruptedWhileRestoring: Bool { fm.fileExists(atPath: restoringMarkerURL.path) }

    func markRestoring(_ restoring: Bool) {
        if restoring {
            fm.createFile(atPath: restoringMarkerURL.path, contents: nil)
        } else {
            try? fm.removeItem(at: restoringMarkerURL)
        }
    }

    // MARK: - 読み込み

    func load() throws -> SessionSnapshot? {
        guard fm.fileExists(atPath: indexURL.path) else { return nil }
        return try JSONDecoder().decode(SessionSnapshot.self, from: Data(contentsOf: indexURL))
    }

    func readBackup(_ name: String) throws -> String {
        let data = try Data(contentsOf: sessionDir.appendingPathComponent(name))
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        return text
    }

    // MARK: - 書き込み

    /// 本文 → 一覧 → 不要になった本文の削除、の順に行う。途中で落ちても、一覧が指す本文は必ず残る
    func save(_ snapshot: SessionSnapshot, backups: [SessionBackup]) throws {
        try createPrivateDirectory(sessionDir)
        for backup in backups where writtenRevisions[backup.name] != backup.revision {
            try Data(backup.text.utf8).write(to: sessionDir.appendingPathComponent(backup.name), options: .atomic)
            writtenRevisions[backup.name] = backup.revision
        }
        try JSONEncoder().encode(snapshot).write(to: indexURL, options: .atomic)

        let inUse = Set(backups.map(\.name))
        writtenRevisions = writtenRevisions.filter { inUse.contains($0.key) }
        for name in try fm.contentsOfDirectory(atPath: sessionDir.path) where name.hasSuffix(".txt") && !inUse.contains(name) {
            try? fm.removeItem(at: sessionDir.appendingPathComponent(name))
        }
    }

    /// 復元できなかった記録を消さずに別名で残す
    func setAside() throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dest = root.appendingPathComponent("Session-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(4))", isDirectory: true)
        try fm.moveItem(at: sessionDir, to: dest)
        writtenRevisions = [:]
        return dest
    }
}
