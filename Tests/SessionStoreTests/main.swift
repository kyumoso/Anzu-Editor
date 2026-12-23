import Foundation

// SessionStore.swift の動作確認。
//   swiftc Sources/SessionStore.swift Tests/SessionStoreTests/main.swift -o /tmp/session_store_tests && /tmp/session_store_tests

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("anzu-session-tests-\(UUID().uuidString)", isDirectory: true)
let sessionDir = root.appendingPathComponent("Session")

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

func snapshot(_ backups: [String]) -> SessionSnapshot {
    let tabs = backups.map {
        SessionSnapshot.Tab(title: "(無題1)", path: nil, backup: $0, isDirty: true, isActive: true, isGrepResult: false,
                            isPartialContent: false, isTailFollowEnabled: false, encoding: "UTF-8", encodingChosenByUser: false,
                            lineEnding: "CRLF", bookmarkedLines: [1, 3], selectionLocation: 2, selectionLength: 1,
                            scrollX: 0, scrollY: 12.5, knownModDate: Date())
    }
    return SessionSnapshot(endedCleanly: false, windows: [.init(frame: "{{0, 0}, {800, 600}}", isActive: true, tabs: tabs)])
}

func files() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: sessionDir.path)) ?? []) }

let store = SessionStore(root: root)
check("最初のアプリはロックを取れる", try store.acquireLock())
check("2 つ目は取れない", try !SessionStore(root: root).acquireLock())
check("記録がなければ nil", try store.load() == nil)

let text = "日本語😀\r\n2行目\n\tタブ"
let first = snapshot(["a.txt", "b.txt"])
try store.save(first, backups: [.init(name: "a.txt", revision: 1, text: text), .init(name: "b.txt", revision: 1, text: "")])
check("一覧が往復する", try store.load() == first)
check("本文が改行コードも含めて往復する", try store.readBackup("a.txt") == text)
check("空の本文も往復する", try store.readBackup("b.txt") == "")
let mode = try (fm.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber)?.intValue
check("本人だけが読めるフォルダになる", mode == 0o700)

try store.save(snapshot(["a.txt"]), backups: [.init(name: "a.txt", revision: 1, text: "書き直されない")])
check("番号が同じ本文は書き直さない", try store.readBackup("a.txt") == text)
check("使わなくなった本文を消す", files() == ["session.json", "a.txt"])
try store.save(snapshot(["a.txt"]), backups: [.init(name: "a.txt", revision: 2, text: "更新")])
check("番号が変わった本文は書き直す", try store.readBackup("a.txt") == "更新")

try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sessionDir.path)
do {
    try store.save(snapshot(["c.txt"]), backups: [.init(name: "c.txt", revision: 1, text: "x")])
    check("書き込めないときはエラーになる", false)
} catch {
    check("書き込めないときはエラーになり、前の本文が残る", try store.readBackup("a.txt") == "更新")
}
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessionDir.path)

store.markRestoring(true)
check("復元中の目印が付く", store.wasInterruptedWhileRestoring)
store.markRestoring(false)
check("復元中の目印が外れる", !store.wasInterruptedWhileRestoring)

try Data("{壊れた".utf8).write(to: sessionDir.appendingPathComponent("session.json"))
check("壊れた一覧はエラーになる", (try? store.load()) == nil)
let aside = try store.setAside()
check("退避しても本文が残る", try String(contentsOf: aside.appendingPathComponent("a.txt"), encoding: .utf8) == "更新")
check("退避した後は記録なしに戻る", try store.load() == nil)
try store.save(snapshot(["a.txt"]), backups: [.init(name: "a.txt", revision: 2, text: "更新")])
check("退避した後も書き込める", try store.readBackup("a.txt") == "更新")

try? fm.removeItem(at: root)
print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
