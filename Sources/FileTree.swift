import Foundation

// v3.28.0: フォルダのファイル一覧の中身。画面に依存しないので、Tests/FileTreeTests で確かめる。

/// フォルダの中の 1 項目。子は、開かれたときに初めて読む (大きなフォルダでも一覧をすぐ出すため)
final class FileNode {
    let url: URL
    let isDirectory: Bool
    private(set) weak var parent: FileNode?
    private(set) var loadedChildren: [FileNode]?

    /// 一覧に出さないもの
    private static let hiddenNames: Set<String> = [".git", ".DS_Store", ".svn", ".hg"]

    init(url: URL, isDirectory: Bool, parent: FileNode? = nil) {
        self.url = url
        self.isDirectory = isDirectory
        self.parent = parent
    }

    var name: String { url.lastPathComponent }

    var children: [FileNode] {
        if let loaded = loadedChildren { return loaded }
        let list = readChildren(reusing: [])
        loadedChildren = list
        return list
    }

    /// 読み込み済みのフォルダだけをディスクの状態に合わせる。変わりがあれば true。
    /// 残っている項目は同じ FileNode のままなので、画面側の開閉や選択も保たれる
    @discardableResult
    func refresh() -> Bool {
        guard let old = loadedChildren else { return false }
        let new = readChildren(reusing: old)
        var changed = new.count != old.count || !zip(new, old).allSatisfy { $0 === $1 }
        loadedChildren = new
        for child in new where child.refresh() { changed = true }
        return changed
    }

    private func readChildren(reusing old: [FileNode]) -> [FileNode] {
        guard isDirectory else { return [] }
        let known = Dictionary(old.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        var nodes: [FileNode] = []
        for name in names where !Self.hiddenNames.contains(name) {
            let child = url.appendingPathComponent(name)
            // リンクの先がフォルダなら、フォルダとして扱う
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir)
            let isDirectory = exists && isDir.boolValue
            if let same = known[name], same.isDirectory == isDirectory {
                nodes.append(same)
            } else {
                nodes.append(FileNode(url: child, isDirectory: isDirectory, parent: self))
            }
        }
        // フォルダを先に、名前は Finder と同じ順 (file2 が file10 より前)
        return nodes.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
        }
    }

    /// target までの道筋 (自分は含まない)。このフォルダの中になければ nil
    func path(to target: URL) -> [FileNode]? {
        let base = url.standardizedFileURL.pathComponents
        let goal = target.standardizedFileURL.pathComponents
        guard goal.count > base.count, Array(goal.prefix(base.count)) == base else { return nil }
        var result: [FileNode] = []
        var current = self
        for name in goal.dropFirst(base.count) {
            guard let next = current.children.first(where: { $0.name == name }) else { return nil }
            result.append(next)
            current = next
        }
        return result
    }
}

enum BinaryCheck {
    /// 先頭に NUL があり、UTF-16 の印もなければ、画像や実行ファイルなどテキストでないものとみなす
    static func looksBinary(_ head: Data) -> Bool {
        if head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) { return false }
        return head.contains(0)
    }

    static func looksBinary(fileAt url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return looksBinary(handle.readData(ofLength: 8192))
    }
}
