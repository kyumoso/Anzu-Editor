import Foundation

// Updater.swift の動作確認。実際にビルドしたアプリを使い、展開・検証・入れ替え・後始末までを通しで確かめる。
//   swiftc Sources/Updater.swift Tests/UpdaterTests/main.swift -o /tmp/updater_tests
//   /tmp/updater_tests "<出力先>/Anzu Editor.app"

let fm = FileManager.default
let builtApp = URL(fileURLWithPath: CommandLine.arguments[1])
let root = fm.temporaryDirectory.appendingPathComponent("anzu-updater-tests-\(UUID().uuidString)", isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: true)

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

func checkThrows(_ name: String, _ matches: (UpdateError) -> Bool, _ body: () throws -> Void) {
    do {
        try body()
        check("\(name) (エラーにならなかった)", false)
    } catch let error as UpdateError {
        check("\(name): \(error)", matches(error))
    } catch {
        check("\(name): 想定外のエラー \(error)", false)
    }
}

func shell(_ tool: String, _ args: String...) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { fatalError("\(tool) \(args) failed") }
}

func versionText(_ app: URL) -> String? {
    NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
}

func makeZip(_ app: URL, _ name: String) throws -> URL {
    let zip = root.appendingPathComponent(name)
    try shell("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app.path, zip.path)
    return zip
}

// MARK: - バージョン比較とリリース情報

check("3.25.10 > 3.25.9", AppVersion("3.25.10")! > AppVersion("3.25.9")!)
check("v3.26.0 == 3.26", AppVersion("v3.26.0")! == AppVersion("3.26")!)
check("3.26 > 3.25.5", AppVersion("3.26")! > AppVersion("3.25.5")!)
check("数値以外は読まない", AppVersion("3.26-beta") == nil && AppVersion("") == nil && AppVersion("v") == nil)

func releaseJSON(asset: String) -> Data {
    Data("""
    {"tag_name":"v9.8.7","body":"変更内容","assets":[\(asset)]}
    """.utf8)
}
let assetURL = "https://github.com/kyumoso/Anzu-Editor/releases/download/v9.8.7/AnzuEditor-v9.8.7.zip"
let parsed = try ReleaseInfo.parse(releaseJSON(asset: """
{"name":"AnzuEditor-v9.8.7.zip","state":"uploaded","browser_download_url":"\(assetURL)","digest":"sha256:ABCD"}
"""))
check("リリース情報を読む", parsed.version == AppVersion("9.8.7") && parsed.notes == "変更内容" && parsed.package?.sha256 == "abcd")
check("添付がないリリース", try ReleaseInfo.parse(releaseJSON(asset: "")).package == nil)
checkThrows("チェックサムなし", { if case .missingDigest = $0 { return true }; return false }) {
    _ = try ReleaseInfo.parse(releaseJSON(asset: """
    {"name":"AnzuEditor-v9.8.7.zip","state":"uploaded","browser_download_url":"\(assetURL)","digest":null}
    """))
}
check("GitHub の URL だけ許可", Updater.isTrustedDownload(URL(string: assetURL)!)
    && !Updater.isTrustedDownload(URL(string: "https://example.com/kyumoso/Anzu-Editor/releases/download/a.zip")!)
    && !Updater.isTrustedDownload(URL(string: assetURL.replacingOccurrences(of: "https", with: "http"))!))

// MARK: - 展開と検証

let newVersion = AppVersion(versionText(builtApp)!)!
let installed = root.appendingPathComponent("Applications/Anzu Editor.app")
try fm.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
try fm.copyItem(at: builtApp, to: installed)
try shell("/usr/bin/plutil", "-replace", "CFBundleShortVersionString", "-string", "1.0.0", installed.appendingPathComponent("Contents/Info.plist").path)
try shell("/usr/bin/codesign", "--force", "--sign", "-", installed.path)

let zip = try makeZip(builtApp, "good.zip")
let sha = try Updater.fileSHA256(zip)

checkThrows("チェックサム不一致", { if case .digestMismatch = $0 { return true }; return false }) {
    _ = try Updater.stage(zip: zip, sha256: String(repeating: "0", count: 64), version: newVersion, replacing: installed)
}
checkThrows("版数の不一致", { if case .invalidApp = $0 { return true }; return false }) {
    _ = try Updater.stage(zip: zip, sha256: sha, version: AppVersion("99.0")!, replacing: installed)
}

let tampered = root.appendingPathComponent("tampered/Anzu Editor.app")
try fm.createDirectory(at: tampered.deletingLastPathComponent(), withIntermediateDirectories: true)
try fm.copyItem(at: builtApp, to: tampered)
try Data("x".utf8).write(to: tampered.appendingPathComponent("Contents/Resources/AnzuEditor_Help.html"))
let tamperedZip = try makeZip(tampered, "tampered.zip")
checkThrows("署名の不一致", { if case .commandFailed("codesign", _) = $0 { return true }; return false }) {
    _ = try Updater.stage(zip: tamperedZip, sha256: Updater.fileSHA256(tamperedZip), version: newVersion, replacing: installed)
}

try Updater.checkReplaceable(installed)
checkThrows("書き込めない場所", { if case .notReplaceable = $0 { return true }; return false }) {
    try Updater.checkReplaceable(URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
}

// MARK: - 入れ替え

let broken = try Updater.stage(zip: zip, sha256: sha, version: newVersion, replacing: installed)
try fm.removeItem(at: broken.app)
checkThrows("入れ替え失敗", { if case .replaceFailed = $0 { return true }; return false }) {
    try Updater.install(broken, over: installed)
}
check("失敗したら元のアプリに戻る", versionText(installed) == "1.0.0")

let staged = try Updater.stage(zip: zip, sha256: sha, version: newVersion, replacing: installed)
try Updater.install(staged, over: installed)
check("新しい版に入れ替わる", versionText(installed).flatMap { AppVersion($0) } == newVersion)
try shell("/usr/bin/codesign", "--verify", "--deep", "--strict", installed.path)

let running = Process()
running.executableURL = URL(fileURLWithPath: "/bin/sleep")
running.arguments = ["2"]
try running.run()
try Updater.finishAfterExit(pid: running.processIdentifier, app: installed, workDir: staged.workDir, relaunch: false)
Thread.sleep(forTimeInterval: 0.8)
check("終了するまで古いアプリを残す", fm.fileExists(atPath: staged.workDir.path))
running.waitUntilExit()
Thread.sleep(forTimeInterval: 1.5)
check("終了後に作業フォルダを削除する", !fm.fileExists(atPath: staged.workDir.path))

try? fm.removeItem(at: root)
print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
