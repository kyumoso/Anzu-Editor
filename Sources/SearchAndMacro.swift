import Cocoa

enum SearchMatchMode: Int, CaseIterable, Codable {
    case normal = 0
    case wholeWord = 1
    case regex = 2
    case fuzzyWidth = 3

    var title: String {
        switch self {
        case .normal: return "通常検索"
        case .wholeWord: return "単語のみ検索"
        case .regex: return "正規表現"
        case .fuzzyWidth: return "あいまい (全半角・濁点同一視)"
        }
    }
}

enum ReplaceTargetStyle: Int, CaseIterable {
    case matchedPart = 0
    case insertBefore = 1
    case insertAfter = 2
    case entireLine = 3

    var title: String {
        switch self {
        case .matchedPart: return "選択文字 (一致箇所を置換)"
        case .insertBefore: return "挿入 (一致箇所の直前へ)"
        case .insertAfter: return "追加 (一致箇所の直後へ)"
        case .entireLine: return "該当行全体を上書き"
        }
    }
}

enum GrepOutputStyle: Int, CaseIterable {
    case matchingLines = 0
    case matchedPartsOnly = 1
    case fileNamesOnly = 2

    var title: String {
        switch self {
        case .matchingLines: return "該当行 (パス・行番号・内容)"
        case .matchedPartsOnly: return "該当部分のみ"
        case .fileNamesOnly: return "該当ファイル名のみ"
        }
    }
}

struct SearchConfiguration {
    var query: String = ""
    var replacement: String = ""
    var matchMode: SearchMatchMode = .normal
    var caseSensitive: Bool = false
    var unescapeSequences: Bool = false
    var wrapAround: Bool = true
    var highlightAll: Bool = true
    var notifyNotFound: Bool = true
    var closeAfterSearch: Bool = false

    var selectionOnly: Bool = false
    var replaceStyle: ReplaceTargetStyle = .matchedPart

    var grepFolderPath: String = NSHomeDirectory()
    var grepFileMask: String = "*.txt;*.md;*.csv;*.html;*.json;*.log;*.swift"
    var grepExcludeDirs: String = ".git,node_modules,build,.Trash"
    var grepIncludeSubfolders: Bool = true
    var grepEncoding: TextEncodingOption = .autoDetect
    var grepOutputStyle: GrepOutputStyle = .matchingLines
    var grepBackupOnReplace: Bool = true
    var grepSkipBinary: Bool = true
}

final class SearchState {
    static let shared = SearchState()
    var config = SearchConfiguration()
    private init() {
        config.grepExcludeDirs = PreferencesManager.shared.prefs.grepExcludeDirs
        config.grepSkipBinary = PreferencesManager.shared.grepSkipBinary
    }
}

// MARK: - Multi-Stage Binary File Detector for Safe & Fast Grep
enum GrepBinaryClassifier {
    static let maxFileSizeBytes: Int = 20_000_000 // 20 MB
    static let headerProbeBytes: Int = 8_192      // 8 KB pre-check before reading whole file

    static let skipBundleDirectoryExtensions: Set<String> = [
        "app", "framework", "dsym", "xcarchive", "photoslibrary", "bundle", "plugin", "kext", "qlgenerator", "spotlight-v100", "fseventsd"
    ]

    /// Unambiguous binary extensions skipped without disk read when grepSkipBinary == true (unless explicitly listed in file mask).
    /// Note: .dat / .log / .out are intentionally NOT here so fixed-width/legacy text files are judged by actual byte content.
    static let knownBinaryExtensions: Set<String> = [
        // Images & Design
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "ico", "icns", "psd", "ai",
        // Archives & Disk Images
        "zip", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "tar", "dmg", "pkg", "iso", "jar", "war", "ear", "whl",
        // PDF & Office Binary Containers
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        // Audio & Video
        "mp3", "mp4", "m4a", "mov", "wav", "flac", "ogg", "aac", "avi", "mkv", "webm",
        // Compiled Binaries, Databases & Fonts
        "o", "a", "dylib", "so", "dll", "exe", "class", "pyc", "pyo", "wasm", "nib", "car", "omo",
        "sqlite", "sqlite3", "db3", "realm", "ttf", "otf", "woff", "woff2", "eot"
    ]

    static func isBinaryHeaderSample(_ sample: Data) -> Bool {
        guard !sample.isEmpty else { return false }

        // Allow valid UTF-16LE / UTF-16BE BOM text files (which legitimately contain 0x00 bytes)
        if sample.count >= 2 {
            let b0 = sample[sample.startIndex]
            let b1 = sample[sample.startIndex + 1]
            if b0 == 0xFF && b1 == 0xFE {
                // UTF-32LE starts with FF FE 00 00 -> treat as binary
                if sample.count >= 4 && sample[sample.startIndex + 2] == 0x00 && sample[sample.startIndex + 3] == 0x00 {
                    return true
                }
                let evenLen = ((sample.count - 2) / 2) * 2
                if evenLen == 0 { return false }
                let slice = sample.subdata(in: (sample.startIndex + 2)..<(sample.startIndex + 2 + evenLen))
                return String(data: slice, encoding: .utf16LittleEndian) == nil
            }
            if b0 == 0xFE && b1 == 0xFF {
                let evenLen = ((sample.count - 2) / 2) * 2
                if evenLen == 0 { return false }
                let slice = sample.subdata(in: (sample.startIndex + 2)..<(sample.startIndex + 2 + evenLen))
                return String(data: slice, encoding: .utf16BigEndian) == nil
            }
        }

        // Known binary magic signatures (even if first 512 bytes have no NUL, e.g. %PDF-1.7)
        if sample.starts(with: [0x25, 0x50, 0x44, 0x46, 0x2D]) { return true } // %PDF-
        if sample.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return true } // PNG
        if sample.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return true } // ZIP / Office / JAR
        if sample.starts(with: [0x1F, 0x8B]) { return true } // GZIP
        if sample.starts(with: [0xFF, 0xD8, 0xFF]) { return true } // JPEG
        if sample.starts(with: [0x47, 0x49, 0x46, 0x38]) { return true } // GIF8
        if sample.starts(with: [0x7F, 0x45, 0x4C, 0x46]) { return true } // ELF
        if sample.count >= 4 {
            let m0 = sample[sample.startIndex], m1 = sample[sample.startIndex + 1]
            let m2 = sample[sample.startIndex + 2], m3 = sample[sample.startIndex + 3]
            let magic32 = (UInt32(m0) << 24) | (UInt32(m1) << 16) | (UInt32(m2) << 8) | UInt32(m3)
            // Mach-O 32/64 & Universal Fat binary magic numbers
            if [0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA].contains(magic32) {
                return true
            }
        }

        var suspiciousControls = 0
        for byte in sample {
            if byte == 0x00 {
                return true
            }
            // Allow TAB(0x09), LF(0x0A), FF(0x0C), CR(0x0D), and ESC(0x1B for ISO-2022-JP JIS)
            if byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0C && byte != 0x0D && byte != 0x1B {
                suspiciousControls += 1
            } else if byte == 0x7F {
                suspiciousControls += 1
            }
        }
        // > 2% non-text control bytes indicates binary stream
        if suspiciousControls * 50 > sample.count {
            return true
        }
        return false
    }

    /// Counts matches inside a binary file safely in memory without emitting raw binary garbage lines.
    static func countBinaryMatches(in data: Data, config: SearchConfiguration) -> Int {
        let lossyText = String(decoding: data, as: UTF8.self)
        return SearchEngine.allMatches(in: lossyText, config: config).count
    }

    /// Truncates ultra-long single lines (e.g. minified JS/JSON) around the match so Grep result tabs stay snappy.
    static func formatDisplayLine(_ line: String, firstMatchLocation: Int) -> String {
        let ns = line as NSString
        guard ns.length > 600 else { return line }
        let halfWindow = 220
        let start = max(0, min(firstMatchLocation, ns.length) - halfWindow)
        let end = min(ns.length, start + 520)
        let prefix = start > 0 ? "...(前略)... " : ""
        let suffix = end < ns.length ? " ...(後略)" : ""
        let safeRange = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: max(0, end - start)))
        return prefix + ns.substring(with: safeRange) + suffix
    }
}

enum SearchEngine {
    static func expandEscapes(_ raw: String) -> String {
        var out = ""
        var iter = raw.makeIterator()
        while let ch = iter.next() {
            if ch == "\\", let next = iter.next() {
                switch next {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                default: out.append("\\"); out.append(next)
                }
            } else {
                out.append(ch)
            }
        }
        return out
    }

    static func effectiveQuery(for config: SearchConfiguration) -> String {
        if config.matchMode != .regex && config.unescapeSequences {
            return expandEscapes(config.query)
        }
        return config.query
    }

    static func effectiveReplacement(for config: SearchConfiguration) -> String {
        return config.unescapeSequences ? expandEscapes(config.replacement) : config.replacement
    }

    static func buildRegex(for config: SearchConfiguration) throws -> NSRegularExpression? {
        let q = effectiveQuery(for: config)
        guard !q.isEmpty else { return nil }
        let pattern: String
        switch config.matchMode {
        case .normal: pattern = NSRegularExpression.escapedPattern(for: q)
        case .wholeWord: pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: q) + "(?!\\w)"
        case .regex: pattern = q
        case .fuzzyWidth: return nil
        }
        var opts: NSRegularExpression.Options = [.anchorsMatchLines]
        if !config.caseSensitive { opts.insert(.caseInsensitive) }
        return try NSRegularExpression(pattern: pattern, options: opts)
    }

    static func allMatches(in text: String, range searchRange: NSRange? = nil, config: SearchConfiguration) -> [NSRange] {
        let ns = text as NSString
        let targetRange = searchRange ?? NSRange(location: 0, length: ns.length)
        let q = effectiveQuery(for: config)
        guard !q.isEmpty, targetRange.length > 0 else { return [] }

        if config.matchMode == .fuzzyWidth {
            var compareOpts: NSString.CompareOptions = [.widthInsensitive, .diacriticInsensitive]
            if !config.caseSensitive { compareOpts.insert(.caseInsensitive) }
            var results: [NSRange] = []
            var curLoc = targetRange.location
            let maxLoc = NSMaxRange(targetRange)
            while curLoc < maxLoc {
                let found = ns.range(of: q, options: compareOpts, range: NSRange(location: curLoc, length: maxLoc - curLoc))
                if found.location == NSNotFound || found.length == 0 { break }
                results.append(found)
                curLoc = NSMaxRange(found)
            }
            return results
        }
        guard let rx = try? buildRegex(for: config) else { return [] }
        return rx.matches(in: text, options: [], range: targetRange).map { $0.range }
    }

    static func matchingLineNumbers(in text: String, config: SearchConfiguration) -> Set<Int> {
        let ns = text as NSString
        let matches = allMatches(in: text, config: config)
        var lineSet = Set<Int>()
        var lineNo = 1
        var scanPos = 0
        for m in matches {
            while scanPos < m.location && scanPos < ns.length {
                if ns.character(at: scanPos) == 0x0A { lineNo += 1 }
                scanPos += 1
            }
            lineSet.insert(lineNo)
        }
        return lineSet
    }

    static func findNext(in text: String, from currentSelection: NSRange, forward: Bool, config: SearchConfiguration) -> NSRange? {
        let matches = allMatches(in: text, config: config)
        guard !matches.isEmpty else { return nil }
        if forward {
            let startPos = NSMaxRange(currentSelection)
            if let next = matches.first(where: { $0.location >= startPos }) { return next }
            return config.wrapAround ? matches.first : nil
        } else {
            let limitPos = currentSelection.location
            if let prev = matches.last(where: { $0.location < limitPos }) { return prev }
            return config.wrapAround ? matches.last : nil
        }
    }

    static func replaceAll(in text: String, targetRange: NSRange? = nil, config: SearchConfiguration) -> (newText: String, count: Int) {
        let ns = text as NSString
        let workRange = targetRange ?? NSRange(location: 0, length: ns.length)
        let repStr = effectiveReplacement(for: config)

        if config.replaceStyle == .entireLine {
            let matches = allMatches(in: text, range: workRange, config: config)
            guard !matches.isEmpty else { return (text, 0) }
            var lineRanges: [NSRange] = []
            for m in matches {
                let lr = ns.lineRange(for: m)
                if lineRanges.last != lr { lineRanges.append(lr) }
            }
            let mutable = NSMutableString(string: text)
            for lr in lineRanges.reversed() {
                let existing = ns.substring(with: lr)
                let ending = existing.hasSuffix("\r\n") ? "\r\n" : (existing.hasSuffix("\n") ? "\n" : "")
                mutable.replaceCharacters(in: lr, with: repStr + ending)
            }
            return (mutable as String, lineRanges.count)
        }

        if config.matchMode == .regex && config.replaceStyle == .matchedPart {
            guard let rx = try? buildRegex(for: config) else { return (text, 0) }
            let mutable = NSMutableString(string: text)
            let count = rx.replaceMatches(in: mutable, options: [], range: workRange, withTemplate: repStr)
            return (mutable as String, count)
        }

        let matches = allMatches(in: text, range: workRange, config: config)
        guard !matches.isEmpty else { return (text, 0) }
        let mutable = NSMutableString(string: text)
        for m in matches.reversed() {
            let orig = mutable.substring(with: m)
            switch config.replaceStyle {
            case .matchedPart: mutable.replaceCharacters(in: m, with: repStr)
            case .insertBefore: mutable.replaceCharacters(in: m, with: repStr + orig)
            case .insertAfter: mutable.replaceCharacters(in: m, with: orig + repStr)
            case .entireLine: break
            }
        }
        return (mutable as String, matches.count)
    }

    static func makeGrepHeader(config: SearchConfiguration, doReplace: Bool) -> String {
        let folderURL = URL(fileURLWithPath: (config.grepFolderPath as NSString).expandingTildeInPath)
        let binPolicy = doReplace ? "自動除外 (一括置換時は常時保護)" : (config.grepSkipBinary ? "自動除外 (grep -I 相当)" : "一致ファイル名のみ通知")
        let useRust = !doReplace && config.matchMode != .fuzzyWidth
        let engineLabel = useRust ? "Rust 並列エンジン (rayon + memchr + regex)" : "Swift ネイティブエンジン"
        var report: [String] = []
        report.append("□■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■")
        report.append(doReplace ? "  【Grep一括置換結果】" : "  【Grep検索結果】")
        report.append("  検索条件   \"\(config.query)\"")
        if doReplace { report.append("  置換後     \"\(config.replacement)\"") }
        report.append("  フォルダ   \(folderURL.path)")
        report.append("  対象       \(config.grepFileMask)  (サブフォルダ: \(config.grepIncludeSubfolders ? "ON" : "OFF"))")
        report.append("  検索方式   \(config.matchMode.title) / 英大小区別:\(config.caseSensitive ? "ON" : "OFF") / 文字コード:\(config.grepEncoding.rawValue)")
        report.append("  エンジン   \(engineLabel)")
        report.append("  バイナリ   \(binPolicy)")
        report.append("  ※行をダブルクリック (または F12) で該当ファイルの指定行へジャンプ")
        report.append("■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■■□\n\n")
        return report.joined(separator: "\n")
    }

    private static func rustEncodingCode(for enc: TextEncodingOption) -> Int32 {
        switch enc {
        case .autoDetect: return 0
        case .utf8: return 1
        case .utf8BOM: return 2
        case .shiftJIS: return 3
        case .eucJP: return 4
        case .iso2022JP: return 5
        case .utf16LE: return 6
        case .utf16BE: return 7
        }
    }

    private final class RustGrepCallbackBox {
        let query: String
        let rootPath: String
        let onBatchUpdate: (_ appendedText: String, _ snapshot: GrepProgressSnapshot) -> Void
        init(query: String, rootPath: String, onBatchUpdate: @escaping (_ appendedText: String, _ snapshot: GrepProgressSnapshot) -> Void) {
            self.query = query
            self.rootPath = rootPath
            self.onBatchUpdate = onBatchUpdate
        }
    }

    private static func runRustGrepStreaming(
        config: SearchConfiguration,
        rootPath: String,
        token: GrepJobToken,
        onBatchUpdate: @escaping (_ appendedText: String, _ snapshot: GrepProgressSnapshot) -> Void
    ) {
        let queryStr = effectiveQuery(for: config)
        let matchMode = Int32(config.matchMode.rawValue)
        let forcedEnc = rustEncodingCode(for: config.grepEncoding)
        let outStyle = Int32(config.grepOutputStyle.rawValue)
        let maxSize = UInt64(GrepBinaryClassifier.maxFileSizeBytes)

        DispatchQueue.global(qos: .userInitiated).async {
            let box = RustGrepCallbackBox(query: config.query, rootPath: rootPath, onBatchUpdate: onBatchUpdate)
            let boxPtr = Unmanaged.passRetained(box).toOpaque()
            defer { Unmanaged<RustGrepCallbackBox>.fromOpaque(boxPtr).release() }

            let cCallback: AnzuGrepCallback = { batchPtr, ctxPtr in
                guard let batch = batchPtr?.pointee, let ctx = ctxPtr else { return }
                let b = Unmanaged<RustGrepCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
                let rel = batch.current_rel_path.map { String(cString: $0) } ?? ""
                let prev = batch.latest_hit_preview.map { String(cString: $0) } ?? ""
                let chunk = batch.appended_chunk.map { String(cString: $0) } ?? ""
                let snap = GrepProgressSnapshot(
                    isRunning: batch.is_running,
                    isCancelled: batch.is_cancelled,
                    doReplace: false,
                    query: b.query,
                    rootFolder: b.rootPath,
                    currentRelPath: rel,
                    latestHitPreview: prev,
                    inspectedItems: Int(batch.inspected_items),
                    scannedFiles: Int(batch.scanned_files),
                    matchedFiles: Int(batch.matched_files),
                    totalHits: Int(batch.total_hits),
                    elapsedSeconds: batch.elapsed_seconds,
                    skippedBinaryFiles: Int(batch.skipped_binary_files),
                    skippedLargeFiles: Int(batch.skipped_large_files)
                )
                DispatchQueue.main.async {
                    b.onBatchUpdate(chunk, snap)
                }
            }

            rootPath.withCString { cRoot in
                queryStr.withCString { cQuery in
                    config.grepFileMask.withCString { cMask in
                        config.grepExcludeDirs.withCString { cExclude in
                            var cCfg = AnzuGrepConfig(
                                root_path: cRoot,
                                query: cQuery,
                                file_mask: cMask,
                                exclude_dirs: cExclude,
                                match_mode: matchMode,
                                case_sensitive: config.caseSensitive,
                                include_subfolders: config.grepIncludeSubfolders,
                                forced_encoding: forcedEnc,
                                output_style: outStyle,
                                skip_binary: config.grepSkipBinary,
                                max_file_size_bytes: maxSize
                            )
                            _ = anzu_grep_run_streaming(&cCfg, token.rustToken, cCallback, boxPtr)
                        }
                    }
                }
            }
        }
    }

    static func runGrepStreaming(
        config: SearchConfiguration,
        doReplace: Bool,
        token: GrepJobToken,
        onBatchUpdate: @escaping (_ appendedText: String, _ snapshot: GrepProgressSnapshot) -> Void
    ) {
        let folderURL = URL(fileURLWithPath: (config.grepFolderPath as NSString).expandingTildeInPath)
        let rootPath = folderURL.standardizedFileURL.path

        if !doReplace && config.matchMode != .fuzzyWidth {
            runRustGrepStreaming(config: config, rootPath: rootPath, token: token, onBatchUpdate: onBatchUpdate)
            return
        }

        if config.matchMode == .regex, (try? buildRegex(for: config)) == nil {
            let errSnap = GrepProgressSnapshot(
                isRunning: false,
                isCancelled: false,
                doReplace: doReplace,
                query: config.query,
                rootFolder: rootPath,
                currentRelPath: "正規表現構文エラー",
                latestHitPreview: "",
                inspectedItems: 0,
                scannedFiles: 0,
                matchedFiles: 0,
                totalHits: 0,
                elapsedSeconds: 0
            )
            DispatchQueue.main.async {
                onBatchUpdate("■ Grepエラー: 正規表現の構文が不正です -> \(config.query)\n", errSnap)
            }
            return
        }

        let excludeSet = Set(
            config.grepExcludeDirs.replacingOccurrences(of: ";", with: ",")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        )
        let allowedExts: Set<String> = Set(
            config.grepFileMask.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "*.", with: "")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != "*" }
        )

        DispatchQueue.global(qos: .userInitiated).async {
            let startTime = CFAbsoluteTimeGetCurrent()
            var lastFlushTime = startTime
            let fm = FileManager()

            var inspectedItems = 0
            var scannedFiles = 0
            var matchedFiles = 0
            var totalHits = 0
            var skippedBinaryFiles = 0
            var skippedLargeFiles = 0
            var currentRelPath = rootPath
            var latestHitPreview = ""
            var pendingLines: [String] = []
            pendingLines.reserveCapacity(64)

            func makeRelPath(for url: URL) -> String {
                let p = url.standardizedFileURL.path
                if p.hasPrefix(rootPath + "/") {
                    return String(p.dropFirst(rootPath.count + 1))
                }
                return url.lastPathComponent
            }

            func flushProgress(force: Bool, isRunning: Bool, cancelled: Bool, extraFooter: String? = nil) {
                let now = CFAbsoluteTimeGetCurrent()
                if !force && (now - lastFlushTime) < 0.035 { return }
                lastFlushTime = now

                var chunk = ""
                if !pendingLines.isEmpty {
                    chunk = pendingLines.joined(separator: "\n") + "\n"
                    pendingLines.removeAll(keepingCapacity: true)
                }
                if let footer = extraFooter {
                    chunk += footer
                }

                let snap = GrepProgressSnapshot(
                    isRunning: isRunning,
                    isCancelled: cancelled,
                    doReplace: doReplace,
                    query: config.query,
                    rootFolder: rootPath,
                    currentRelPath: currentRelPath,
                    latestHitPreview: latestHitPreview,
                    inspectedItems: inspectedItems,
                    scannedFiles: scannedFiles,
                    matchedFiles: matchedFiles,
                    totalHits: totalHits,
                    elapsedSeconds: max(0, now - startTime),
                    skippedBinaryFiles: skippedBinaryFiles,
                    skippedLargeFiles: skippedLargeFiles
                )
                DispatchQueue.main.async {
                    onBatchUpdate(chunk, snap)
                }
            }

            var isDirCheck: ObjCBool = false
            guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDirCheck), isDirCheck.boolValue else {
                currentRelPath = "指定フォルダが存在しません"
                flushProgress(
                    force: true,
                    isRunning: false,
                    cancelled: false,
                    extraFooter: "■ エラー: 検索対象フォルダが見つかりません (\(folderURL.path))\n"
                )
                return
            }

            var enumOpts: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
            if !config.grepIncludeSubfolders { enumOpts.insert(.skipsSubdirectoryDescendants) }
            let resKeys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]

            if let enumerator = fm.enumerator(at: folderURL, includingPropertiesForKeys: resKeys, options: enumOpts) {
                for case let fileURL as URL in enumerator {
                    if token.isCancelled { break }

                    let name = fileURL.lastPathComponent
                    let ext = fileURL.pathExtension.lowercased()
                    if excludeSet.contains(name) {
                        enumerator.skipDescendants()
                        continue
                    }

                    inspectedItems += 1
                    let rv = try? fileURL.resourceValues(forKeys: Set(resKeys))
                    if rv?.isSymbolicLink == true {
                        // Avoid symlink directory cycles or broken symlinks
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }
                    if rv?.isDirectory == true {
                        if GrepBinaryClassifier.skipBundleDirectoryExtensions.contains(ext) && !allowedExts.contains(ext) {
                            enumerator.skipDescendants()
                            continue
                        }
                        currentRelPath = makeRelPath(for: fileURL) + "/"
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }
                    // Skip FIFOs, sockets, and device nodes
                    guard rv?.isRegularFile != false else { continue }

                    if ext == "bak" { continue }
                    let rel = makeRelPath(for: fileURL)
                    currentRelPath = rel

                    if !allowedExts.isEmpty && !allowedExts.contains(ext) {
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    // Stage 1: Fast extension skip when binary exclusion is ON (unless user explicitly requested that extension)
                    let skipBin = config.grepSkipBinary || doReplace
                    if skipBin && !ext.isEmpty && GrepBinaryClassifier.knownBinaryExtensions.contains(ext) && !allowedExts.contains(ext) {
                        skippedBinaryFiles += 1
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    // Stage 2: Check file size BEFORE allocating memory (prevents reading multi-GB .dmg/.mp4/.zip into RAM)
                    let fileSize = rv?.fileSize ?? 0
                    if fileSize > GrepBinaryClassifier.maxFileSizeBytes {
                        skippedLargeFiles += 1
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    // Stage 3: Read only first 8 KB to classify binary vs text before reading remainder
                    guard let fh = try? FileHandle(forReadingFrom: fileURL) else {
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }
                    let probeData = fh.readData(ofLength: GrepBinaryClassifier.headerProbeBytes)
                    let headerIsBinary = GrepBinaryClassifier.isBinaryHeaderSample(probeData)

                    if headerIsBinary {
                        if skipBin {
                            try? fh.close()
                            skippedBinaryFiles += 1
                            flushProgress(force: false, isRunning: true, cancelled: false)
                            continue
                        } else {
                            // Match-notice-only mode for binaries (never dumps raw binary lines or touches files)
                            var fullBinData = probeData
                            if fileSize > probeData.count {
                                fullBinData.append(fh.readDataToEndOfFile())
                            }
                            try? fh.close()
                            scannedFiles += 1
                            let binHits = GrepBinaryClassifier.countBinaryMatches(in: fullBinData, config: config)
                            if binHits > 0 {
                                matchedFiles += 1
                                totalHits += binHits
                                latestHitPreview = "\(rel) [バイナリ一致: \(binHits)箇所]"
                                pendingLines.append("\(fileURL.path)(1,1)  [BINARY]: バイナリファイル内に一致あり (\(binHits)箇所)")
                            }
                            flushProgress(force: false, isRunning: true, cancelled: false)
                            continue
                        }
                    }

                    var data = probeData
                    if fileSize > probeData.count || fileSize == 0 {
                        let rest = fh.readDataToEndOfFile()
                        if !rest.isEmpty { data.append(rest) }
                    }
                    try? fh.close()
                    if data.count > GrepBinaryClassifier.maxFileSizeBytes {
                        skippedLargeFiles += 1
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    // Stage 4: Strict lossless text decode (catches PDFs/hybrids whose binary stream starts after byte 8192)
                    guard let (decoded, detectedEnc) = TextEncodingOption.decodeStrictForGrep(data: data, forced: config.grepEncoding) else {
                        if skipBin {
                            skippedBinaryFiles += 1
                        } else {
                            scannedFiles += 1
                            let binHits = GrepBinaryClassifier.countBinaryMatches(in: data, config: config)
                            if binHits > 0 {
                                matchedFiles += 1
                                totalHits += binHits
                                latestHitPreview = "\(rel) [バイナリ一致: \(binHits)箇所]"
                                pendingLines.append("\(fileURL.path)(1,1)  [BINARY]: バイナリファイル内に一致あり (\(binHits)箇所)")
                            }
                        }
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    scannedFiles += 1
                    if token.isCancelled { break }

                    if doReplace {
                        let (replacedText, cnt) = replaceAll(in: decoded, config: config)
                        if cnt > 0 {
                            if config.grepBackupOnReplace {
                                let bakURL = fileURL.appendingPathExtension("bak")
                                try? fm.removeItem(at: bakURL)
                                try? data.write(to: bakURL)
                            }
                            if let outData = detectedEnc.encode(string: replacedText) {
                                try? outData.write(to: fileURL)
                                pendingLines.append("\(fileURL.path)(1,1)  [\(detectedEnc.rawValue)]: \(cnt)箇所を置換しました")
                                latestHitPreview = "\(rel): \(cnt)箇所を置換"
                                totalHits += cnt
                                matchedFiles += 1
                            }
                        }
                        flushProgress(force: false, isRunning: true, cancelled: false)
                        continue
                    }

                    let lines = decoded.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
                    var fileHit = false
                    for (lineIdx, line) in lines.enumerated() {
                        if (lineIdx & 2047) == 2047 && token.isCancelled { break }
                        let matches = allMatches(in: line, config: config)
                        if !matches.isEmpty {
                            fileHit = true
                            totalHits += matches.count
                            let colPos = matches[0].location + 1
                            let trimmedSnippet = line.trimmingCharacters(in: .whitespaces)
                            latestHitPreview = "\(rel)(\(lineIdx + 1)): \(String(trimmedSnippet.prefix(80)))"
                            switch config.grepOutputStyle {
                            case .matchingLines:
                                let safeDisp = GrepBinaryClassifier.formatDisplayLine(line, firstMatchLocation: matches[0].location)
                                pendingLines.append("\(fileURL.path)(\(lineIdx + 1),\(colPos))  [\(detectedEnc.rawValue)]: \(safeDisp)")
                            case .matchedPartsOnly:
                                let nsLine = line as NSString
                                for m in matches {
                                    pendingLines.append("\(fileURL.path)(\(lineIdx + 1),\(m.location + 1))  [\(detectedEnc.rawValue)]: \(nsLine.substring(with: m))")
                                }
                            case .fileNamesOnly:
                                break
                            }
                        }
                    }
                    if fileHit {
                        matchedFiles += 1
                        if config.grepOutputStyle == .fileNamesOnly {
                            pendingLines.append("\(fileURL.path)(1,1)  [\(detectedEnc.rawValue)]")
                        }
                    }

                    flushProgress(force: false, isRunning: true, cancelled: false)
                }
            }

            let wasCancelled = token.isCancelled
            let elapsedStr = String(format: "%.2f", max(0, CFAbsoluteTimeGetCurrent() - startTime))
            let verb = doReplace ? "置換" : "検索"
            var skipNotes: [String] = []
            if skippedBinaryFiles > 0 { skipNotes.append("バイナリ除外 \(skippedBinaryFiles) 件") }
            if skippedLargeFiles > 0 { skipNotes.append("20MB超スキップ \(skippedLargeFiles) 件") }
            let skipSuffix = skipNotes.isEmpty ? "" : " / " + skipNotes.joined(separator: " · ")
            let footer: String
            if wasCancelled {
                footer = "\n[Grep中断] \(totalHits) 個が\(verb)されました。(\(matchedFiles) ファイル一致 / \(scannedFiles) テキスト走査\(skipSuffix) · \(elapsedStr)秒)\n"
            } else {
                footer = "\n\(totalHits) 個が\(verb)されました。(\(matchedFiles) ファイル一致 / \(scannedFiles) テキスト走査\(skipSuffix) · \(elapsedStr)秒)\n"
            }
            flushProgress(force: true, isRunning: false, cancelled: wasCancelled, extraFooter: footer)
        }
    }

    static func runGrep(config: SearchConfiguration, doReplace: Bool) -> String {
        let folderURL = URL(fileURLWithPath: (config.grepFolderPath as NSString).expandingTildeInPath)
        let fm = FileManager.default
        let excludeSet = Set(
            config.grepExcludeDirs.replacingOccurrences(of: ";", with: ",")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        )
        let allowedExts: Set<String> = Set(
            config.grepFileMask.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "*.", with: "")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != "*" }
        )

        if config.matchMode == .regex, (try? buildRegex(for: config)) == nil {
            return "■ Grepエラー: 正規表現の構文が不正です -> \(config.query)\n"
        }

        var report: [String] = [makeGrepHeader(config: config, doReplace: doReplace).trimmingCharacters(in: .newlines) + "\n"]

        var totalHits = 0
        var matchedFiles = 0
        var enumOpts: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        if !config.grepIncludeSubfolders { enumOpts.insert(.skipsSubdirectoryDescendants) }

        if let enumerator = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey], options: enumOpts) {
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if excludeSet.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                if ((try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) { continue }
                if !allowedExts.isEmpty && !allowedExts.contains(fileURL.pathExtension.lowercased()) { continue }
                if fileURL.pathExtension.lowercased() == "bak" { continue }

                guard let data = try? Data(contentsOf: fileURL), data.count < 20_000_000 else { continue }
                if data.prefix(512).contains(0) { continue }

                let (decoded, detectedEnc) = TextEncodingOption.decode(data: data, forced: config.grepEncoding)
                if doReplace {
                    let (replacedText, cnt) = replaceAll(in: decoded, config: config)
                    if cnt > 0 {
                        if config.grepBackupOnReplace {
                            let bakURL = fileURL.appendingPathExtension("bak")
                            try? fm.removeItem(at: bakURL)
                            try? data.write(to: bakURL)
                        }
                        if let outData = detectedEnc.encode(string: replacedText) {
                            try? outData.write(to: fileURL)
                            report.append("\(fileURL.path)(1,1)  [\(detectedEnc.rawValue)]: \(cnt)箇所を置換しました")
                            totalHits += cnt
                            matchedFiles += 1
                        }
                    }
                    continue
                }

                let lines = decoded.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
                var fileHit = false
                for (lineIdx, line) in lines.enumerated() {
                    let matches = allMatches(in: line, config: config)
                    if !matches.isEmpty {
                        fileHit = true
                        totalHits += matches.count
                        let colPos = matches[0].location + 1
                        switch config.grepOutputStyle {
                        case .matchingLines:
                            report.append("\(fileURL.path)(\(lineIdx + 1),\(colPos))  [\(detectedEnc.rawValue)]: \(line)")
                        case .matchedPartsOnly:
                            let nsLine = line as NSString
                            for m in matches {
                                report.append("\(fileURL.path)(\(lineIdx + 1),\(m.location + 1))  [\(detectedEnc.rawValue)]: \(nsLine.substring(with: m))")
                            }
                        case .fileNamesOnly:
                            break
                        }
                    }
                }
                if fileHit {
                    matchedFiles += 1
                    if config.grepOutputStyle == .fileNamesOnly {
                        report.append("\(fileURL.path)(1,1)  [\(detectedEnc.rawValue)]")
                    }
                }
            }
        }

        report.append("\n\(totalHits) 個が検索されました。(\(matchedFiles) ファイル)")
        return report.joined(separator: "\n")
    }
}

final class GrepJobToken {
    private let lock = NSLock()
    private var cancelledFlag: Bool = false
    let rustToken: OpaquePointer?

    init() {
        self.rustToken = anzu_cancel_token_new()
    }

    deinit {
        if let rt = rustToken {
            anzu_cancel_token_free(rt)
        }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
        if let rt = rustToken {
            anzu_cancel_token_cancel(rt)
        }
    }
}

struct GrepProgressSnapshot {
    var isRunning: Bool
    var isCancelled: Bool
    var doReplace: Bool
    var query: String
    var rootFolder: String
    var currentRelPath: String
    var latestHitPreview: String
    var inspectedItems: Int
    var scannedFiles: Int
    var matchedFiles: Int
    var totalHits: Int
    var elapsedSeconds: Double
    var skippedBinaryFiles: Int = 0
    var skippedLargeFiles: Int = 0
}

// MARK: - Key Macro Recorder & Outline Parser & Text Transform
enum MacroStep: Codable {
    case insertText(String)
    case deleteBackward
    case deleteForward
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case moveLineStart
    case moveLineEnd
    case newline
    case tab
    case toUpper
    case toLower
    case toHalfWidth
    case toFullWidth
}

final class KeyMacroEngine {
    static let shared = KeyMacroEngine()
    private(set) var isRecording: Bool = false
    private(set) var steps: [MacroStep] = []

    func toggleRecording() -> Bool {
        if isRecording {
            isRecording = false
        } else {
            steps.removeAll()
            isRecording = true
        }
        return isRecording
    }

    func record(_ step: MacroStep) {
        guard isRecording else { return }
        steps.append(step)
    }

    func saveMacro(to url: URL) throws {
        let data = try JSONEncoder().encode(steps)
        try data.write(to: url)
    }

    func loadMacro(from url: URL) throws {
        let data = try Data(contentsOf: url)
        steps = try JSONDecoder().decode([MacroStep].self, from: data)
    }
}

struct OutlineItem {
    var lineNumber: Int
    var level: Int
    var title: String
}

enum OutlineAnalyzer {
    static func parse(text: String, fileExtension: String) -> [OutlineItem] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var items: [OutlineItem] = []

        for (i, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                if hashes >= 1 && hashes <= 6 {
                    items.append(OutlineItem(lineNumber: i + 1, level: hashes - 1, title: trimmed))
                    continue
                }
            }
            // Japanese document headings (■, ◆, ●, 【...】, 第N章/節)
            if let first = trimmed.first, ["■", "◆", "●", "▼", "◎"].contains(first) {
                items.append(OutlineItem(lineNumber: i + 1, level: 0, title: String(trimmed.prefix(64))))
                continue
            }
            if trimmed.hasPrefix("【") && trimmed.contains("】") {
                items.append(OutlineItem(lineNumber: i + 1, level: 1, title: String(trimmed.prefix(64))))
                continue
            }
            if trimmed.range(of: "^(第[0-9０-９一二三四五六七八九十]+[章節条項]|[0-9]+\\.[0-9]*\\s+)", options: .regularExpression) != nil {
                items.append(OutlineItem(lineNumber: i + 1, level: 1, title: String(trimmed.prefix(64))))
                continue
            }
            // Code / HTML landmarks
            if ["swift", "js", "ts", "py", "sql", "sh", "html", "htm"].contains(fileExtension.lowercased()) {
                if trimmed.range(of: "^(func |class |struct |enum |def |SELECT |CREATE |<h[1-4])", options: [.regularExpression, .caseInsensitive]) != nil {
                    items.append(OutlineItem(lineNumber: i + 1, level: 1, title: String(trimmed.prefix(64))))
                }
            }
        }
        return items
    }
}

enum TextTransformTools {
    static func sortLines(_ text: String, ascending: Bool) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return lines.sorted { ascending ? ($0 < $1) : ($0 > $1) }.joined(separator: "\n")
    }

    static func removeDuplicateLines(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var seen = Set<String>()
        var out: [String] = []
        for l in lines where !seen.contains(l) {
            seen.insert(l)
            out.append(l)
        }
        return out.joined(separator: "\n")
    }

    static func trimTrailingSpaces(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return lines.map { line in
            var s = line
            while let last = s.last, last == " " || last == "\t" || last == "　" {
                s.removeLast()
            }
            return s
        }.joined(separator: "\n")
    }

    static func toHalfWidth(_ text: String) -> String {
        return text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
    }

    static func toFullWidth(_ text: String) -> String {
        return text.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? text
    }

    static func formatJSON(_ text: String, pretty: Bool) -> Result<String, Error> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            return .failure(NSError(domain: "JSON", code: 1, userInfo: [NSLocalizedDescriptionKey: "UTF-8変換に失敗しました"]))
        }
        do {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            var opts: JSONSerialization.WritingOptions = [.sortedKeys]
            if pretty { opts.insert(.prettyPrinted) }
            if #available(macOS 10.15, *) { opts.insert(.withoutEscapingSlashes) }
            let outData = try JSONSerialization.data(withJSONObject: obj, options: opts)
            return .success(String(decoding: outData, as: UTF8.self))
        } catch {
            return .failure(error)
        }
    }

    static func urlEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func urlDecode(_ text: String) -> String {
        let plusRestored = text.replacingOccurrences(of: "+", with: "%20")
        return plusRestored.removingPercentEncoding ?? text
    }

    static func base64Encode(_ text: String) -> String {
        return Data(text.utf8).base64EncodedString()
    }

    static func base64Decode(_ text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]),
              let decoded = String(data: data, encoding: .utf8) else {
            return nil
        }
        return decoded
    }

    // MARK: - CSV / TSV Column Vertical Alignment (v3.17)
    static func detectDelimiter(in text: String, fileExtension: String = "") -> Character {
        let ext = fileExtension.lowercased()
        if ext == "tsv" { return "\t" }
        if ext == "csv" { return "," }
        let sampleLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").prefix(20)
        var tabCount = 0
        var commaCount = 0
        for line in sampleLines where !line.isEmpty {
            tabCount += line.filter { $0 == "\t" }.count
            commaCount += line.filter { $0 == "," }.count
        }
        return (tabCount > 0 && tabCount >= commaCount) ? "\t" : ","
    }

    private static func splitDelimitedRow(_ line: String, delimiter: Character) -> [String] {
        var cells: [String] = []
        var cur = ""
        var inQuotes = false
        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
                cur.append(ch)
            } else if ch == delimiter && !inQuotes {
                cells.append(cur.trimmingCharacters(in: CharacterSet(charactersIn: " \t")))
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        cells.append(cur.trimmingCharacters(in: CharacterSet(charactersIn: " \t")))
        return cells
    }

    static func alignDelimitedColumns(_ text: String, delimiter: Character, useTabs: Bool, tabWidth: Int = 4) -> String {
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let safeTabW = max(2, tabWidth)

        var parsedRows: [[String]?] = []
        var maxCols = 0
        for line in rawLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                parsedRows.append(nil)
            } else {
                let row = splitDelimitedRow(line, delimiter: delimiter)
                if row.count > maxCols { maxCols = row.count }
                parsedRows.append(row)
            }
        }
        guard maxCols > 1 else { return rawLines.joined(separator: "\n") }

        var maxColWidths = Array(repeating: 0, count: maxCols)
        for maybeRow in parsedRows {
            guard let row = maybeRow else { continue }
            for (cIdx, cell) in row.enumerated() {
                let w = EastAsianWidth.visualColumn(in: cell, upToCharOffset: cell.count)
                if w > maxColWidths[cIdx] { maxColWidths[cIdx] = w }
            }
        }

        var outLines: [String] = []
        for (rIdx, maybeRow) in parsedRows.enumerated() {
            guard let row = maybeRow else {
                outLines.append(rawLines[rIdx])
                continue
            }
            var built = ""
            for (cIdx, cell) in row.enumerated() {
                let isLast = (cIdx == row.count - 1)
                if isLast {
                    built += cell
                } else if useTabs {
                    let cellWithDelim = (delimiter == ",") ? (cell + ",") : cell
                    let curW = EastAsianWidth.visualColumn(in: cellWithDelim, upToCharOffset: cellWithDelim.count)
                    let baseMax = maxColWidths[cIdx] + ((delimiter == ",") ? 1 : 0)
                    let targetStop = ((baseMax / safeTabW) + 1) * safeTabW
                    let neededCols = max(1, targetStop - curW)
                    let tabsCount = max(1, Int(ceil(Double(neededCols) / Double(safeTabW))))
                    built += cellWithDelim + String(repeating: "\t", count: tabsCount)
                } else {
                    let curW = EastAsianWidth.visualColumn(in: cell, upToCharOffset: cell.count)
                    let padSpaces = String(repeating: " ", count: max(0, maxColWidths[cIdx] - curW))
                    if delimiter == "," {
                        built += cell + padSpaces + ", "
                    } else {
                        built += cell + padSpaces + "  "
                    }
                }
            }
            outLines.append(built)
        }
        return outLines.joined(separator: "\n")
    }

    static func compactDelimitedColumns(_ text: String, delimiter: Character) -> String {
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let sep = String(delimiter)
        return rawLines.map { line in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
            return splitDelimitedRow(line, delimiter: delimiter).joined(separator: sep)
        }.joined(separator: "\n")
    }
}

