import Foundation

// FileTree.swift の単体テスト。
//   swiftc Sources/FileTree.swift Tests/FileTreeTests/main.swift -o /tmp/file_tree_tests && /tmp/file_tree_tests

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got == want { print("ok   \(name)") } else { print("FAIL \(name)\n  期待: \(want)\n  結果: \(got)"); failures += 1 }
}

let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent("anzu_tree_\(UUID().uuidString)")
func write(_ path: String, _ data: Data = Data("a".utf8)) {
    let url = base.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}
for p in ["file10.txt", "file2.txt", ".gitignore", ".DS_Store", ".git/config", "src/main/A.java", "lib/x.jar"] { write(p) }

let root = FileNode(url: base, isDirectory: true)
check("順番と除外", root.children.map(\.name), ["lib", "src", ".gitignore", "file2.txt", "file10.txt"])
check("道筋", root.path(to: base.appendingPathComponent("src/main/A.java"))?.map(\.name), ["src", "main", "A.java"])
check("道筋: 外のファイル", root.path(to: URL(fileURLWithPath: base.path + "2/a.txt"))?.count, nil)
check("道筋: ないファイル", root.path(to: base.appendingPathComponent("none.txt"))?.count, nil)
check("道筋: 自分自身", root.path(to: base)?.count, nil)

check("変わりなし", root.refresh(), false)
let src = root.children[1]
write("src/main/B.java")
check("深い場所の追加", root.refresh(), true)
check("追加後の中身", src.children[0].children.map(\.name), ["A.java", "B.java"])
check("残った項目は同じもの", root.children[1] === src, true)
try! fm.removeItem(at: base.appendingPathComponent("lib"))
write("lib")
check("フォルダがファイルに変わった", root.refresh(), true)
check("変わった後", root.children.first { $0.name == "lib" }?.isDirectory, false)
try! fm.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: base.appendingPathComponent("src"))
root.refresh()
check("フォルダへのリンク", root.children.first { $0.name == "link" }?.children.map(\.name), ["main"])
try! fm.removeItem(at: base)
check("フォルダがなくなった", root.refresh(), true)
check("なくなった後", root.children.count, 0)

check("テキスト", BinaryCheck.looksBinary(Data("日本語".utf8)), false)
check("UTF-16", BinaryCheck.looksBinary(Data([0xFF, 0xFE, 0x41, 0x00])), false)
check("バイナリ", BinaryCheck.looksBinary(Data([0x89, 0x50, 0x00, 0x01])), true)

print(failures == 0 ? "すべて成功" : "\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
