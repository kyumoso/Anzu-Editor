import CryptoKit
import Foundation

// v3.26.0: アプリ内アップデートの中核処理 (UI なし)。
// GitHub Releases の最新版を調べ、ビルド済みアプリをダウンロード・検証し、今のアプリと入れ替える。

enum UpdateError: LocalizedError {
    case badResponse(Int)
    case unreadableRelease
    case missingDigest
    case untrustedURL(String)
    case digestMismatch
    case commandFailed(String, String)
    case invalidApp(String)
    case notReplaceable(String)
    case replaceFailed(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code):
            if code == 403 || code == 429 { return "GitHub へのアクセス回数が上限に達しました。しばらくしてからもう一度お試しください。" }
            return "GitHub から正しい応答が得られませんでした (HTTP \(code))。"
        case .unreadableRelease: return "リリース情報を読み取れませんでした。"
        case .missingDigest: return "リリースにチェックサムがないため、ファイルが正しいか確認できません。"
        case .untrustedURL(let url): return "ダウンロード元が GitHub ではないため中止しました。\n\(url)"
        case .digestMismatch: return "ダウンロードしたファイルのチェックサムが一致しません。"
        case .commandFailed(let tool, let detail): return "\(tool) に失敗しました。\n\(detail)"
        case .invalidApp(let reason): return "ダウンロードしたアプリを確認できませんでした。\n\(reason)"
        case .notReplaceable(let reason): return reason
        case .replaceFailed(let reason): return "アプリを入れ替えられませんでした。今のバージョンはそのまま使えます。\n\(reason)"
        }
    }
}

/// "3.25.5" や "v3.26.0" を数値として比べるためのバージョン。末尾の 0 は無視する (3.26 と 3.26.0 は同じ)
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    init?(_ text: String) {
        let body = text.hasPrefix("v") ? String(text.dropFirst()) : text
        var nums: [Int] = []
        for piece in body.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(piece), n >= 0 else { return nil }
            nums.append(n)
        }
        guard !nums.isEmpty else { return nil }
        parts = nums
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    private static func compare(_ a: AppVersion, _ b: AppVersion) -> Int {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    static func == (a: AppVersion, b: AppVersion) -> Bool { compare(a, b) == 0 }
    static func < (a: AppVersion, b: AppVersion) -> Bool { compare(a, b) < 0 }
}

struct ReleaseInfo {
    struct Package {
        let url: URL
        let sha256: String
    }

    let version: AppVersion
    let notes: String
    /// ビルド済みアプリ。リリース直後でまだ添付されていないときは nil
    let package: Package?

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let browser_download_url: URL
            let digest: String?
        }
        let tag_name: String
        let body: String?
        let assets: [Asset]
    }

    static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let version = AppVersion(payload.tag_name) else { throw UpdateError.unreadableRelease }
        let name = "AnzuEditor-\(payload.tag_name).zip"
        var package: Package?
        if let asset = payload.assets.first(where: { $0.name == name && $0.state == "uploaded" }) {
            guard let digest = asset.digest, digest.hasPrefix("sha256:") else { throw UpdateError.missingDigest }
            package = Package(url: asset.browser_download_url, sha256: String(digest.dropFirst("sha256:".count)).lowercased())
        }
        return ReleaseInfo(version: version, notes: payload.body ?? "", package: package)
    }
}

/// 検証まで終わり、入れ替えるだけになった新しいアプリ
struct StagedUpdate {
    let version: AppVersion
    let app: URL
    /// app を含む作業フォルダ。入れ替え後は古いアプリの退避先にもなり、終了後にまとめて削除する
    let workDir: URL
}

enum Updater {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/kyumoso/Anzu-Editor/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/kyumoso/Anzu-Editor/releases/latest")!

    static func isTrustedDownload(_ url: URL) -> Bool {
        return url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix("/kyumoso/Anzu-Editor/releases/download/")
    }

    // MARK: - 確認

    static func fetchLatest(completion: @escaping (Result<ReleaseInfo, Error>) -> Void) {
        var request = URLRequest(url: latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AnzuEditor", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            completion(Result {
                if let error = error { throw error }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200, let data = data else { throw UpdateError.badResponse(code) }
                return try ReleaseInfo.parse(data)
            })
        }.resume()
    }

    // MARK: - 入れ替えできる場所か

    /// ダウンロードを始める前に、今のアプリを入れ替えられる場所にあるか確かめる
    static func checkReplaceable(_ app: URL) throws {
        if app.path.contains("/AppTranslocation/") {
            throw UpdateError.notReplaceable("Anzu Editor を「アプリケーション」フォルダへ移動してから、もう一度お試しください。")
        }
        guard app.pathExtension == "app" else {
            throw UpdateError.notReplaceable("アプリの場所を確認できませんでした。")
        }
        let folder = app.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: folder), FileManager.default.isWritableFile(atPath: app.path) else {
            throw UpdateError.notReplaceable("\(folder) に書き込む権限がないため、アプリ内から更新できません。")
        }
    }

    // MARK: - 検証と展開

    /// ダウンロードした zip を検証・展開する。時間がかかるのでメインスレッド以外で呼ぶ
    static func stage(zip: URL, sha256: String, version: AppVersion, replacing current: URL) throws -> StagedUpdate {
        guard try fileSHA256(zip) == sha256 else { throw UpdateError.digestMismatch }

        // 最後の入れ替えが同じボリューム内の rename で済むよう、今のアプリと同じボリュームに作業フォルダを作る
        let workDir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        do {
            let unpacked = workDir.appendingPathComponent("new", isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            let app = unpacked.appendingPathComponent("Anzu Editor.app", isDirectory: true)
            try validate(app: app, version: version, replacing: current)
            return StagedUpdate(version: version, app: app, workDir: workDir)
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            throw error
        }
    }

    private static func validate(app: URL, version: AppVersion, replacing current: URL) throws {
        guard let info = infoPlist(of: app) else { throw UpdateError.invalidApp("Info.plist がありません。") }
        guard let id = info["CFBundleIdentifier"] as? String, id == infoPlist(of: current)?["CFBundleIdentifier"] as? String else {
            throw UpdateError.invalidApp("別のアプリが入っています。")
        }
        guard let text = info["CFBundleShortVersionString"] as? String, AppVersion(text) == version else {
            throw UpdateError.invalidApp("バージョンがリリースと一致しません。")
        }
        if let text = info["LSMinimumSystemVersion"] as? String, let required = AppVersion(text) {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard let running = AppVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"), running >= required else {
                throw UpdateError.invalidApp("この版には macOS \(required) 以降が必要です。")
            }
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }

    /// Bundle(url:) は同じパスの内容をキャッシュするため、Info.plist を直接読む
    private static func infoPlist(of app: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    static func fileSHA256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 入れ替えと後始末

    /// 今のアプリを作業フォルダへ退避し、新しいアプリを同じ場所に置く。失敗したら元に戻す
    static func install(_ staged: StagedUpdate, over current: URL) throws {
        let fm = FileManager.default
        let backup = staged.workDir.appendingPathComponent("old.app", isDirectory: true)
        do {
            try fm.moveItem(at: current, to: backup)
        } catch {
            throw UpdateError.replaceFailed(error.localizedDescription)
        }
        do {
            try fm.moveItem(at: staged.app, to: current)
        } catch {
            let reason = error.localizedDescription
            do {
                try fm.moveItem(at: backup, to: current)
            } catch {
                throw UpdateError.replaceFailed("\(reason)\n元のアプリは次の場所にあります:\n\(backup.path)")
            }
            throw UpdateError.replaceFailed(reason)
        }
        // Finder と LaunchServices に新しいアイコンや版数を読み直させる
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: current.path)
    }

    /// 指定したプロセスの終了を待ち、必要ならアプリを開き直して、作業フォルダ (古いアプリ) を削除する
    static func finishAfterExit(pid: Int32, app: URL, workDir: URL, relaunch: Bool) throws {
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        if [ "$4" = 1 ]; then /usr/bin/open "$2"; fi
        rm -rf "$3"
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "anzu-update", String(pid), app.path, workDir.path, relaunch ? "1" : "0"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let proc = Process()
        let errors = Pipe()
        proc.executableURL = URL(fileURLWithPath: tool)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errors
        try proc.run()
        let detail = errors.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw UpdateError.commandFailed((tool as NSString).lastPathComponent, String(decoding: detail, as: UTF8.self))
        }
    }
}
