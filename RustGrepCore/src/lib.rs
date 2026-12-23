use encoding_rs::{EUC_JP, ISO_2022_JP, SHIFT_JIS, UTF_16BE, UTF_16LE};
use memchr::memmem;
use rayon::prelude::*;
use regex::{Regex, RegexBuilder};
use std::collections::HashSet;
use std::ffi::{CStr, CString};
use std::fs::File;
use std::io::Read;
use std::os::raw::{c_char, c_void};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::Instant;
use walkdir::WalkDir;

const HEADER_PROBE_BYTES: usize = 8_192;

#[repr(C)]
pub struct AnzuGrepConfig {
    pub root_path: *const c_char,
    pub query: *const c_char,
    pub file_mask: *const c_char,
    pub exclude_dirs: *const c_char,
    pub match_mode: i32,
    pub case_sensitive: bool,
    pub include_subfolders: bool,
    pub forced_encoding: i32,
    pub output_style: i32,
    pub skip_binary: bool,
    pub max_file_size_bytes: u64,
    pub context_lines: u32,
}

#[repr(C)]
pub struct AnzuGrepBatch {
    pub is_running: bool,
    pub is_cancelled: bool,
    pub current_rel_path: *const c_char,
    pub latest_hit_preview: *const c_char,
    pub appended_chunk: *const c_char,
    pub inspected_items: u64,
    pub scanned_files: u64,
    pub matched_files: u64,
    pub total_hits: u64,
    pub skipped_binary_files: u64,
    pub skipped_large_files: u64,
    pub elapsed_seconds: f64,
}

pub type AnzuGrepCallback = extern "C" fn(*const AnzuGrepBatch, *mut c_void);

pub struct AnzuCancelToken {
    cancelled: AtomicBool,
}

#[no_mangle]
pub extern "C" fn anzu_cancel_token_new() -> *mut AnzuCancelToken {
    Box::into_raw(Box::new(AnzuCancelToken {
        cancelled: AtomicBool::new(false),
    }))
}

#[no_mangle]
pub extern "C" fn anzu_cancel_token_cancel(token: *mut AnzuCancelToken) {
    if !token.is_null() {
        unsafe { (*token).cancelled.store(true, Ordering::Relaxed) };
    }
}

#[no_mangle]
pub extern "C" fn anzu_cancel_token_is_cancelled(token: *const AnzuCancelToken) -> bool {
    if token.is_null() {
        return false;
    }
    unsafe { (*token).cancelled.load(Ordering::Relaxed) }
}

#[no_mangle]
pub extern "C" fn anzu_cancel_token_free(token: *mut AnzuCancelToken) {
    if !token.is_null() {
        unsafe {
            drop(Box::from_raw(token));
        }
    }
}

#[no_mangle]
pub extern "C" fn anzu_grep_engine_version() -> *const c_char {
    static VERSION: &[u8] = b"RustGrepCore 0.1.0 (rayon + memchr + regex)\0";
    VERSION.as_ptr() as *const c_char
}

/// 検索語が Rust エンジンで扱えるか (正規表現としてコンパイルできるか) を返す。
/// 先読み・後方参照など Rust の regex が対応していない構文のときは false になり、
/// Swift 側は NSRegularExpression を使うネイティブエンジンに切り替える。
#[no_mangle]
pub extern "C" fn anzu_grep_query_supported(
    query: *const c_char,
    match_mode: i32,
    case_sensitive: bool,
) -> bool {
    let q = cstr_to_string(query);
    CompiledMatcher::build(&q, match_mode, case_sensitive).is_ok()
}

fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr).to_string_lossy().into_owned() }
}

fn is_bundle_dir_ext(ext: &str) -> bool {
    matches!(
        ext,
        "app"
            | "framework"
            | "dsym"
            | "xcarchive"
            | "photoslibrary"
            | "bundle"
            | "plugin"
            | "kext"
            | "qlgenerator"
            | "spotlight-v100"
            | "fseventsd"
    )
}

fn is_known_binary_ext(ext: &str) -> bool {
    matches!(
        ext,
        "png"
            | "jpg"
            | "jpeg"
            | "gif"
            | "webp"
            | "heic"
            | "heif"
            | "avif"
            | "bmp"
            | "tif"
            | "tiff"
            | "ico"
            | "icns"
            | "psd"
            | "ai"
            | "zip"
            | "gz"
            | "tgz"
            | "bz2"
            | "xz"
            | "zst"
            | "7z"
            | "rar"
            | "tar"
            | "dmg"
            | "pkg"
            | "iso"
            | "jar"
            | "war"
            | "ear"
            | "whl"
            | "pdf"
            | "doc"
            | "docx"
            | "xls"
            | "xlsx"
            | "ppt"
            | "pptx"
            | "pages"
            | "numbers"
            | "key"
            | "mp3"
            | "mp4"
            | "m4a"
            | "mov"
            | "wav"
            | "flac"
            | "ogg"
            | "aac"
            | "avi"
            | "mkv"
            | "webm"
            | "o"
            | "a"
            | "dylib"
            | "so"
            | "dll"
            | "exe"
            | "class"
            | "pyc"
            | "pyo"
            | "wasm"
            | "nib"
            | "car"
            | "omo"
            | "sqlite"
            | "sqlite3"
            | "db3"
            | "realm"
            | "ttf"
            | "otf"
            | "woff"
            | "woff2"
            | "eot"
    )
}

fn is_binary_header_sample(sample: &[u8]) -> bool {
    if sample.is_empty() {
        return false;
    }

    // UTF-16LE / UTF-16BE BOM text check
    if sample.len() >= 2 {
        let b0 = sample[0];
        let b1 = sample[1];
        if b0 == 0xFF && b1 == 0xFE {
            if sample.len() >= 4 && sample[2] == 0x00 && sample[3] == 0x00 {
                return true; // UTF-32LE
            }
            return false;
        }
        if b0 == 0xFE && b1 == 0xFF {
            return false;
        }
    }

    // Known magic signatures
    if sample.starts_with(b"%PDF-")
        || sample.starts_with(b"\x89PNG\r\n\x1a\n")
        || sample.starts_with(b"PK\x03\x04")
        || sample.starts_with(&[0x1F, 0x8B])
        || sample.starts_with(&[0xFF, 0xD8, 0xFF])
        || sample.starts_with(b"GIF8")
        || sample.starts_with(b"\x7FELF")
    {
        return true;
    }
    if sample.len() >= 4 {
        let magic32 = u32::from_be_bytes([sample[0], sample[1], sample[2], sample[3]]);
        if matches!(
            magic32,
            0xFEEDFACE | 0xFEEDFACF | 0xCEFAEDFE | 0xCFFAEDFE | 0xCAFEBABE | 0xBEBAFECA
        ) {
            return true;
        }
    }

    // Fast SIMD NUL byte scan via memchr!
    if memchr::memchr(0, sample).is_some() {
        return true;
    }

    let mut suspicious = 0usize;
    for &b in sample {
        if (b < 0x20 && !matches!(b, 0x09 | 0x0A | 0x0C | 0x0D | 0x1B)) || b == 0x7F {
            suspicious += 1;
        }
    }
    suspicious * 50 > sample.len()
}

fn decode_strict_for_grep(data: &[u8], forced_encoding: i32) -> Option<(String, &'static str)> {
    if data.is_empty() {
        return Some((String::new(), "UTF-8"));
    }

    match forced_encoding {
        1 => {
            let s = std::str::from_utf8(data).ok()?;
            return Some((s.to_owned(), "UTF-8"));
        }
        2 => {
            let slice = data.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(data);
            let s = std::str::from_utf8(slice).ok()?;
            return Some((s.to_owned(), "UTF-8 (BOM付)"));
        }
        3 => {
            let (cow, _, had_err) = SHIFT_JIS.decode(data);
            if had_err {
                return None;
            }
            return Some((cow.into_owned(), "Shift-JIS"));
        }
        4 => {
            let (cow, _, had_err) = EUC_JP.decode(data);
            if had_err {
                return None;
            }
            return Some((cow.into_owned(), "EUC-JP"));
        }
        5 => {
            let (cow, _, had_err) = ISO_2022_JP.decode(data);
            if had_err {
                return None;
            }
            return Some((cow.into_owned(), "JIS (ISO-2022-JP)"));
        }
        6 => {
            let slice = data.strip_prefix(&[0xFF, 0xFE]).unwrap_or(data);
            let (cow, _, had_err) = UTF_16LE.decode(slice);
            if had_err {
                return None;
            }
            return Some((cow.into_owned(), "UTF-16LE"));
        }
        7 => {
            let slice = data.strip_prefix(&[0xFE, 0xFF]).unwrap_or(data);
            let (cow, _, had_err) = UTF_16BE.decode(slice);
            if had_err {
                return None;
            }
            return Some((cow.into_owned(), "UTF-16BE"));
        }
        _ => {}
    }

    // Auto-detect
    if data.starts_with(&[0xEF, 0xBB, 0xBF]) {
        if let Ok(s) = std::str::from_utf8(&data[3..]) {
            return Some((s.to_owned(), "UTF-8 (BOM付)"));
        }
    }
    if data.starts_with(&[0xFF, 0xFE]) && !(data.len() >= 4 && data[2] == 0 && data[3] == 0) {
        let (cow, _, had_err) = UTF_16LE.decode(&data[2..]);
        if !had_err {
            return Some((cow.into_owned(), "UTF-16LE"));
        }
    }
    if data.starts_with(&[0xFE, 0xFF]) {
        let (cow, _, had_err) = UTF_16BE.decode(&data[2..]);
        if !had_err {
            return Some((cow.into_owned(), "UTF-16BE"));
        }
    }

    // ISO-2022-JP (JIS): 7bit なので UTF-8 より先に判定する
    if has_iso2022jp_escape(data) && memchr::memchr(0, data).is_none() {
        let (cow, _, had_err) = ISO_2022_JP.decode(data);
        if !had_err {
            return Some((cow.into_owned(), "JIS (ISO-2022-JP)"));
        }
    }

    // Fast path: valid UTF-8 (covers 99% of modern code/logs/docs with zero conversion!)
    if let Ok(s) = std::str::from_utf8(data) {
        // Guard against late NUL bytes after 8KB probe
        if memchr::memchr(0, data).is_some() {
            return None;
        }
        return Some((s.to_owned(), "UTF-8"));
    }

    if memchr::memchr(0, data).is_some() {
        return None;
    }

    // ISO-2022-JP escape sequence check
    if memchr::memchr(0x1B, data).is_some() {
        let (cow, _, had_err) = ISO_2022_JP.decode(data);
        if !had_err {
            return Some((cow.into_owned(), "JIS (ISO-2022-JP)"));
        }
    }

    // Shift-JIS
    let (sjis_cow, _, sjis_err) = SHIFT_JIS.decode(data);
    if !sjis_err {
        return Some((sjis_cow.into_owned(), "Shift-JIS"));
    }

    // EUC-JP
    let (euc_cow, _, euc_err) = EUC_JP.decode(data);
    if !euc_err {
        return Some((euc_cow.into_owned(), "EUC-JP"));
    }

    None
}

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

/// 単語検索のパターン。Swift 側の `(?<!\w)...(?!\w)` と同じ結果になるよう、
/// 検索語の先頭・末尾が英数字 (単語文字) のときだけ `\b` を付ける。
/// 例: `foo(` は末尾が記号なので後ろに `\b` を付けない (付けると一致しなくなる)。
fn whole_word_pattern(query: &str) -> String {
    let escaped = regex::escape(query);
    let head = if query.chars().next().map(is_word_char).unwrap_or(false) { r"\b" } else { "" };
    let tail = if query.chars().last().map(is_word_char).unwrap_or(false) { r"\b" } else { "" };
    format!("{}{}{}", head, escaped, tail)
}

/// ISO-2022-JP の漢字/かなへ切り替えるエスケープシーケンス (ESC $ @ / ESC $ B / ESC ( I) を含むか。
/// JIS は 7bit なので UTF-8 としても「正しく」読めてしまうため、UTF-8 判定より先に調べる必要がある。
fn has_iso2022jp_escape(data: &[u8]) -> bool {
    data.windows(3).any(|w| {
        w[0] == 0x1B && ((w[1] == b'$' && (w[2] == b'@' || w[2] == b'B')) || (w[1] == b'(' && w[2] == b'I'))
    })
}

enum CompiledMatcher {
    LiteralCaseSensitive(memmem::Finder<'static>, String),
    Regex(Regex),
}

impl CompiledMatcher {
    fn build(query: &str, match_mode: i32, case_sensitive: bool) -> Result<Self, String> {
        if query.is_empty() {
            return Err("Empty query".to_string());
        }
        if match_mode == 0 && case_sensitive {
            let owned = query.to_owned();
            let finder = memmem::Finder::new(owned.as_bytes()).into_owned();
            return Ok(CompiledMatcher::LiteralCaseSensitive(finder, owned));
        }
        let pattern = match match_mode {
            0 => regex::escape(query),
            1 => whole_word_pattern(query),
            2 => query.to_owned(),
            _ => regex::escape(query),
        };
        // crlf(true): CRLF のファイルでも `$` が行末 (\r の手前) に一致するようにする
        let rx = RegexBuilder::new(&pattern)
            .case_insensitive(!case_sensitive)
            .multi_line(true)
            .crlf(true)
            .build()
            .map_err(|e| e.to_string())?;
        Ok(CompiledMatcher::Regex(rx))
    }

    #[inline]
    fn has_any_match_bytes(&self, text: &str) -> bool {
        match self {
            CompiledMatcher::LiteralCaseSensitive(finder, _) => {
                finder.find(text.as_bytes()).is_some()
            }
            CompiledMatcher::Regex(rx) => rx.is_match(text),
        }
    }

    fn find_matches_in_line(&self, line: &str) -> Vec<(usize, usize)> {
        match self {
            CompiledMatcher::LiteralCaseSensitive(finder, pat) => {
                let mut out = Vec::new();
                let bytes = line.as_bytes();
                let plen = pat.len();
                let mut offset = 0usize;
                while offset <= bytes.len() {
                    if let Some(pos) = finder.find(&bytes[offset..]) {
                        let start = offset + pos;
                        out.push((start, start + plen));
                        offset = start + plen.max(1);
                    } else {
                        break;
                    }
                }
                out
            }
            CompiledMatcher::Regex(rx) => rx.find_iter(line).map(|m| (m.start(), m.end())).collect(),
        }
    }

    fn count_in_str(&self, text: &str) -> usize {
        match self {
            CompiledMatcher::LiteralCaseSensitive(finder, _) => {
                finder.find_iter(text.as_bytes()).count()
            }
            CompiledMatcher::Regex(rx) => rx.find_iter(text).count(),
        }
    }
}

fn format_display_line(line: &str, first_match_byte_offset: usize) -> String {
    let char_count = line.chars().count();
    if char_count <= 600 {
        return line.to_owned();
    }
    let first_match_char = line[..first_match_byte_offset.min(line.len())]
        .chars()
        .count();
    let start_char = first_match_char.saturating_sub(220);
    let end_char = (start_char + 520).min(char_count);

    let snippet: String = line
        .chars()
        .skip(start_char)
        .take(end_char - start_char)
        .collect();
    let mut out = String::with_capacity(snippet.len() + 32);
    if start_char > 0 {
        out.push_str("...(前略)... ");
    }
    out.push_str(&snippet);
    if end_char < char_count {
        out.push_str(" ...(後略)");
    }
    out
}

/// 前後の行を表示するときの、ファイル内の一致行 (行番号は 0 始まり)
struct ContextHit {
    line_idx: usize,
    column: usize,
    first_byte: usize,
}

/// 一致行と前後 `context` 行を、近いものどうしをまとめたブロックにして `out` に追加する。
/// 出力の形は Swift 側の `SearchEngine.formatGrepContext` と必ず同じにすること。
///
/// ```text
/// /path/to/file.txt(12,5)  [UTF-8]
///      11-  前の行
///      12:  一致した行
///      13-  後の行
/// (空行)
/// ```
fn format_context_groups(
    path: &str,
    enc_label: &str,
    lines: &[&str],
    hits: &[ContextHit],
    context: usize,
    out: &mut Vec<String>,
) {
    // 改行で終わるファイルの、最後の改行より後ろの空文字列は行として表示しない
    let line_count = match lines.last() {
        Some(last) if last.is_empty() => lines.len() - 1,
        _ => lines.len(),
    };
    let last_shown = |hit: &ContextHit| {
        hit.line_idx
            .saturating_add(context)
            .min(line_count.saturating_sub(1))
            .max(hit.line_idx)
    };

    let mut i = 0;
    while i < hits.len() {
        let start = hits[i].line_idx.saturating_sub(context);
        let mut end = last_shown(&hits[i]);
        let mut next = i + 1;
        // 範囲が重なるか隣り合う一致は 1 つのブロックにまとめる
        while next < hits.len() && hits[next].line_idx.saturating_sub(context) <= end + 1 {
            end = last_shown(&hits[next]);
            next += 1;
        }

        out.push(format!(
            "{}({},{})  [{}]",
            path,
            hits[i].line_idx + 1,
            hits[i].column,
            enc_label
        ));
        let mut group_hits = hits[i..next].iter().peekable();
        for idx in start..=end {
            let (mark, first_byte) = match group_hits.next_if(|h| h.line_idx == idx) {
                Some(h) => (':', h.first_byte),
                None => ('-', 0),
            };
            let line = lines[idx].strip_suffix('\r').unwrap_or(lines[idx]);
            // エディタが改行とみなす文字が残っていると、ブロックの行が途中で割れてしまう
            let shown = format_display_line(line, first_byte)
                .replace(['\r', '\u{85}', '\u{2028}', '\u{2029}'], " ");
            out.push(format!("{:>7}{}  {}", idx + 1, mark, shown));
        }
        out.push(String::new());
        i = next;
    }
}

fn make_rel_path(path: &Path, root: &Path) -> String {
    path.strip_prefix(root)
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|_| {
            path.file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default()
        })
}

struct SharedState {
    pending_lines: Vec<String>,
    current_rel_path: String,
    latest_hit_preview: String,
    last_flush: Instant,
}

fn emit_batch(
    callback: AnzuGrepCallback,
    user_ctx: *mut c_void,
    is_running: bool,
    is_cancelled: bool,
    rel_path: &str,
    preview: &str,
    chunk: &str,
    inspected: u64,
    scanned: u64,
    matched: u64,
    hits: u64,
    skipped_bin: u64,
    skipped_large: u64,
    elapsed: f64,
) {
    let c_rel = CString::new(rel_path.replace('\0', "")).unwrap_or_default();
    let c_prev = CString::new(preview.replace('\0', "")).unwrap_or_default();
    let c_chunk = CString::new(chunk.replace('\0', "")).unwrap_or_default();
    let batch = AnzuGrepBatch {
        is_running,
        is_cancelled,
        current_rel_path: c_rel.as_ptr(),
        latest_hit_preview: c_prev.as_ptr(),
        appended_chunk: c_chunk.as_ptr(),
        inspected_items: inspected,
        scanned_files: scanned,
        matched_files: matched,
        total_hits: hits,
        skipped_binary_files: skipped_bin,
        skipped_large_files: skipped_large,
        elapsed_seconds: elapsed,
    };
    callback(&batch, user_ctx);
}

#[no_mangle]
pub extern "C" fn anzu_grep_run_streaming(
    config_ptr: *const AnzuGrepConfig,
    cancel_token: *const AnzuCancelToken,
    callback: AnzuGrepCallback,
    user_ctx: *mut c_void,
) -> i32 {
    if config_ptr.is_null() {
        return -2;
    }
    let cfg = unsafe { &*config_ptr };
    let root_str = cstr_to_string(cfg.root_path);
    let query_str = cstr_to_string(cfg.query);
    let mask_str = cstr_to_string(cfg.file_mask);
    let exclude_str = cstr_to_string(cfg.exclude_dirs);
    let max_file_size = if cfg.max_file_size_bytes > 0 {
        cfg.max_file_size_bytes
    } else {
        20_000_000
    };

    let start_time = Instant::now();
    let root_path = PathBuf::from(&root_str);

    let matcher = match CompiledMatcher::build(&query_str, cfg.match_mode, cfg.case_sensitive) {
        Ok(m) => m,
        Err(_) => {
            let err_msg = format!(
                "■ Grepエラー: 正規表現の構文が不正です -> {}\n",
                query_str
            );
            emit_batch(
                callback,
                user_ctx,
                false,
                false,
                "正規表現構文エラー",
                "",
                &err_msg,
                0,
                0,
                0,
                0,
                0,
                0,
                0.0,
            );
            return -1;
        }
    };

    if !root_path.is_dir() {
        let err_msg = format!(
            "■ エラー: 検索対象フォルダが見つかりません ({})\n",
            root_str
        );
        emit_batch(
            callback,
            user_ctx,
            false,
            false,
            "指定フォルダが存在しません",
            "",
            &err_msg,
            0,
            0,
            0,
            0,
            0,
            0,
            0.0,
        );
        return -2;
    }

    let exclude_set: HashSet<String> = exclude_str
        .replace(';', ",")
        .split(',')
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect();

    let allowed_exts: HashSet<String> = mask_str
        .replace(';', ",")
        .replace("*.", "")
        .split(',')
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty() && s != "*")
        .collect();

    let cancel_ref: Option<&AnzuCancelToken> = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &*cancel_token })
    };
    let is_cancelled = || -> bool {
        cancel_ref
            .map(|t| t.cancelled.load(Ordering::Relaxed))
            .unwrap_or(false)
    };

    let inspected_items = AtomicU64::new(0);
    let scanned_files = AtomicU64::new(0);
    let matched_files = AtomicU64::new(0);
    let total_hits = AtomicU64::new(0);
    let skipped_binary_files = AtomicU64::new(0);
    let skipped_large_files = AtomicU64::new(0);

    // Phase 1: Fast directory walk to collect candidate files
    let mut candidates: Vec<(PathBuf, u64)> = Vec::with_capacity(2048);
    let mut walker = WalkDir::new(&root_path).follow_links(false);
    if !cfg.include_subfolders {
        walker = walker.max_depth(1);
    }

    let mut it = walker.into_iter();
    while let Some(entry_res) = it.next() {
        if is_cancelled() {
            break;
        }
        let entry = match entry_res {
            Ok(e) => e,
            Err(_) => continue,
        };
        if entry.depth() == 0 {
            continue;
        }

        let file_name = entry.file_name().to_string_lossy();
        if file_name.starts_with('.') {
            if entry.file_type().is_dir() {
                it.skip_current_dir();
            }
            continue;
        }
        if exclude_set.contains(file_name.as_ref()) {
            if entry.file_type().is_dir() {
                it.skip_current_dir();
            }
            continue;
        }

        inspected_items.fetch_add(1, Ordering::Relaxed);
        let ft = entry.file_type();
        if ft.is_symlink() {
            continue;
        }

        let path = entry.path();
        let ext = path
            .extension()
            .map(|e| e.to_string_lossy().to_lowercase())
            .unwrap_or_default();

        if ft.is_dir() {
            if !ext.is_empty() && is_bundle_dir_ext(&ext) && !allowed_exts.contains(&ext) {
                it.skip_current_dir();
            }
            continue;
        }
        if !ft.is_file() || ext == "bak" {
            continue;
        }
        if !allowed_exts.is_empty() && !allowed_exts.contains(&ext) {
            continue;
        }

        // Stage 1: Fast known binary extension skip
        if cfg.skip_binary
            && !ext.is_empty()
            && is_known_binary_ext(&ext)
            && !allowed_exts.contains(&ext)
        {
            skipped_binary_files.fetch_add(1, Ordering::Relaxed);
            continue;
        }

        // Stage 2: Size check before reading
        let file_size = entry.metadata().map(|m| m.len()).unwrap_or(0);
        if file_size > max_file_size {
            skipped_large_files.fetch_add(1, Ordering::Relaxed);
            continue;
        }

        candidates.push((path.to_path_buf(), file_size));
    }

    let shared = Mutex::new(SharedState {
        pending_lines: Vec::with_capacity(128),
        current_rel_path: root_str.clone(),
        latest_hit_preview: String::new(),
        last_flush: start_time,
    });

    // Safe wrapper to pass user_ctx across rayon threads only while holding the Mutex
    struct CallbackBridge {
        cb: AnzuGrepCallback,
        ctx: usize,
    }
    let bridge = CallbackBridge {
        cb: callback,
        ctx: user_ctx as usize,
    };

    let skip_binary = cfg.skip_binary;
    let forced_encoding = cfg.forced_encoding;
    let output_style = cfg.output_style;
    let context_lines = if output_style == 0 { cfg.context_lines as usize } else { 0 };

    // Phase 2: Multi-threaded parallel file scan via Rayon!
    candidates.par_iter().for_each(|(path, file_size)| {
        if is_cancelled() {
            return;
        }

        let mut file = match File::open(path) {
            Ok(f) => f,
            Err(_) => return,
        };

        // Stage 3: 8 KB header probe
        let probe_len = (*file_size as usize).min(HEADER_PROBE_BYTES).max(1);
        let mut probe = vec![0u8; probe_len];
        let n_read = match file.read(&mut probe) {
            Ok(n) => n,
            Err(_) => return,
        };
        probe.truncate(n_read);

        let header_is_bin = is_binary_header_sample(&probe);
        let rel = make_rel_path(path, &root_path);
        let full_path_str = path.to_string_lossy();

        if header_is_bin {
            if skip_binary {
                skipped_binary_files.fetch_add(1, Ordering::Relaxed);
                return;
            } else {
                let mut full_data = probe;
                let _ = file.read_to_end(&mut full_data);
                scanned_files.fetch_add(1, Ordering::Relaxed);
                let lossy = String::from_utf8_lossy(&full_data);
                let bin_hits = matcher.count_in_str(&lossy);
                if bin_hits > 0 {
                    matched_files.fetch_add(1, Ordering::Relaxed);
                    total_hits.fetch_add(bin_hits as u64, Ordering::Relaxed);
                    let line = format!(
                        "{}(1,1)  [BINARY]: バイナリファイル内に一致あり ({}箇所)",
                        full_path_str, bin_hits
                    );
                    let preview = format!("{} [バイナリ一致: {}箇所]", rel, bin_hits);
                    let mut st = shared.lock().unwrap();
                    st.pending_lines.push(line);
                    st.current_rel_path = rel;
                    st.latest_hit_preview = preview;
                }
                return;
            }
        }

        // Read remainder of file
        let mut data = Vec::with_capacity((*file_size as usize).max(probe.len()));
        data.extend_from_slice(&probe);
        if *file_size as usize > probe.len() || *file_size == 0 {
            if file.read_to_end(&mut data).is_err() {
                return;
            }
        }
        if data.len() as u64 > max_file_size {
            skipped_large_files.fetch_add(1, Ordering::Relaxed);
            return;
        }

        // Stage 4: Strict lossless text decode
        let (decoded, enc_label) = match decode_strict_for_grep(&data, forced_encoding) {
            Some(pair) => pair,
            None => {
                if skip_binary {
                    skipped_binary_files.fetch_add(1, Ordering::Relaxed);
                } else {
                    scanned_files.fetch_add(1, Ordering::Relaxed);
                    let lossy = String::from_utf8_lossy(&data);
                    let bin_hits = matcher.count_in_str(&lossy);
                    if bin_hits > 0 {
                        matched_files.fetch_add(1, Ordering::Relaxed);
                        total_hits.fetch_add(bin_hits as u64, Ordering::Relaxed);
                        let line = format!(
                            "{}(1,1)  [BINARY]: バイナリファイル内に一致あり ({}箇所)",
                            full_path_str, bin_hits
                        );
                        let preview = format!("{} [バイナリ一致: {}箇所]", rel, bin_hits);
                        let mut st = shared.lock().unwrap();
                        st.pending_lines.push(line);
                        st.current_rel_path = rel;
                        st.latest_hit_preview = preview;
                    }
                }
                return;
            }
        };

        scanned_files.fetch_add(1, Ordering::Relaxed);

        // Ultra-fast whole-file prefilter: skip line splitting completely if file has 0 matches!
        let mut local_lines: Vec<String> = Vec::new();
        let mut local_hits: u64 = 0;
        let mut local_preview: Option<String> = None;

        if matcher.has_any_match_bytes(&decoded) {
            let mut file_hit = false;
            let mut context_hits: Vec<ContextHit> = Vec::new();
            for (line_idx, raw_line) in decoded.split('\n').enumerate() {
                if (line_idx & 2047) == 2047 && is_cancelled() {
                    break;
                }
                let line = raw_line.strip_suffix('\r').unwrap_or(raw_line);
                let matches = matcher.find_matches_in_line(line);
                if !matches.is_empty() {
                    file_hit = true;
                    local_hits += matches.len() as u64;
                    let first_byte = matches[0].0;
                    let col_pos = line[..first_byte].chars().count() + 1;
                    let trimmed = line.trim();
                    let snippet: String = trimmed.chars().take(80).collect();
                    local_preview = Some(format!("{}({}): {}", rel, line_idx + 1, snippet));

                    match output_style {
                        0 if context_lines > 0 => {
                            context_hits.push(ContextHit { line_idx, column: col_pos, first_byte });
                        }
                        0 => {
                            let disp = format_display_line(line, first_byte);
                            local_lines.push(format!(
                                "{}({},{})  [{}]: {}",
                                full_path_str,
                                line_idx + 1,
                                col_pos,
                                enc_label,
                                disp
                            ));
                        }
                        1 => {
                            for (m_start, m_end) in matches {
                                let m_col = line[..m_start].chars().count() + 1;
                                local_lines.push(format!(
                                    "{}({},{})  [{}]: {}",
                                    full_path_str,
                                    line_idx + 1,
                                    m_col,
                                    enc_label,
                                    &line[m_start..m_end]
                                ));
                            }
                        }
                        2 => {
                            break;
                        }
                        _ => {}
                    }
                }
            }
            if !context_hits.is_empty() {
                let lines: Vec<&str> = decoded.split('\n').collect();
                format_context_groups(
                    &full_path_str,
                    enc_label,
                    &lines,
                    &context_hits,
                    context_lines,
                    &mut local_lines,
                );
            }
            if file_hit {
                matched_files.fetch_add(1, Ordering::Relaxed);
                total_hits.fetch_add(local_hits, Ordering::Relaxed);
                if output_style == 2 {
                    local_lines.push(format!("{}(1,1)  [{}]", full_path_str, enc_label));
                }
            }
        }

        // Batch flush under mutex (only fires ~every 35ms)
        if let Ok(mut st) = shared.lock() {
            if !local_lines.is_empty() {
                st.pending_lines.extend(local_lines);
            }
            if let Some(prev) = local_preview {
                st.latest_hit_preview = prev;
            }
            st.current_rel_path = rel;

            let now = Instant::now();
            if now.duration_since(st.last_flush).as_millis() >= 35 {
                st.last_flush = now;
                let chunk = if st.pending_lines.is_empty() {
                    String::new()
                } else {
                    let mut joined = st.pending_lines.join("\n");
                    joined.push('\n');
                    st.pending_lines.clear();
                    joined
                };
                emit_batch(
                    bridge.cb,
                    bridge.ctx as *mut c_void,
                    true,
                    false,
                    &st.current_rel_path,
                    &st.latest_hit_preview,
                    &chunk,
                    inspected_items.load(Ordering::Relaxed),
                    scanned_files.load(Ordering::Relaxed),
                    matched_files.load(Ordering::Relaxed),
                    total_hits.load(Ordering::Relaxed),
                    skipped_binary_files.load(Ordering::Relaxed),
                    skipped_large_files.load(Ordering::Relaxed),
                    start_time.elapsed().as_secs_f64(),
                );
            }
        }
    });

    // Final flush + summary footer
    let was_cancelled = is_cancelled();
    let elapsed = start_time.elapsed().as_secs_f64();
    let final_inspected = inspected_items.load(Ordering::Relaxed);
    let final_scanned = scanned_files.load(Ordering::Relaxed);
    let final_matched = matched_files.load(Ordering::Relaxed);
    let final_hits = total_hits.load(Ordering::Relaxed);
    let final_bin = skipped_binary_files.load(Ordering::Relaxed);
    let final_large = skipped_large_files.load(Ordering::Relaxed);

    let mut skip_notes: Vec<String> = Vec::new();
    if final_bin > 0 {
        skip_notes.push(format!("バイナリ除外 {} 件", final_bin));
    }
    if final_large > 0 {
        skip_notes.push(format!(
            "{}MB超スキップ {} 件",
            max_file_size / 1_000_000,
            final_large
        ));
    }
    let skip_suffix = if skip_notes.is_empty() {
        String::new()
    } else {
        format!(" / {}", skip_notes.join(" · "))
    };
    let footer = if was_cancelled {
        format!(
            "\n[Grep中断] {} 個が検索されました。({} ファイル一致 / {} テキスト走査{} · {:.2}秒 · Rust並列エンジン)\n",
            final_hits, final_matched, final_scanned, skip_suffix, elapsed
        )
    } else {
        format!(
            "\n{} 個が検索されました。({} ファイル一致 / {} テキスト走査{} · {:.2}秒 · Rust並列エンジン)\n",
            final_hits, final_matched, final_scanned, skip_suffix, elapsed
        )
    };

    let mut st = shared.lock().unwrap();
    let mut final_chunk = if st.pending_lines.is_empty() {
        String::new()
    } else {
        let mut joined = st.pending_lines.join("\n");
        joined.push('\n');
        st.pending_lines.clear();
        joined
    };
    final_chunk.push_str(&footer);

    emit_batch(
        callback,
        user_ctx,
        false,
        was_cancelled,
        &st.current_rel_path,
        &st.latest_hit_preview,
        &final_chunk,
        final_inspected,
        final_scanned,
        final_matched,
        final_hits,
        final_bin,
        final_large,
        elapsed,
    );

    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line_matches(m: &CompiledMatcher, line: &str) -> usize {
        m.find_matches_in_line(line).len()
    }

    #[test]
    fn regex_dollar_matches_on_crlf_file() {
        let m = CompiledMatcher::build("foo$", 2, true).unwrap();
        let text = "foo\r\nbar\r\n";
        assert!(m.has_any_match_bytes(text), "whole-file prefilter must see foo$ in CRLF text");
        assert_eq!(line_matches(&m, "foo"), 1);
    }

    #[test]
    fn whole_word_with_trailing_symbol() {
        let m = CompiledMatcher::build("foo(", 1, true).unwrap();
        assert_eq!(line_matches(&m, "x foo( y"), 1);
        assert_eq!(line_matches(&m, "xfoo( y"), 0);
    }

    #[test]
    fn whole_word_plain() {
        let m = CompiledMatcher::build("foo", 1, false).unwrap();
        assert_eq!(line_matches(&m, "foo bar"), 1);
        assert_eq!(line_matches(&m, "foobar"), 0);
        assert_eq!(line_matches(&m, "a.FOO."), 1);
    }

    #[test]
    fn detects_iso2022jp_before_utf8() {
        let (bytes, _, _) = ISO_2022_JP.encode("日本語のテキスト");
        let (text, label) = decode_strict_for_grep(&bytes, 0).unwrap();
        assert_eq!(label, "JIS (ISO-2022-JP)");
        assert_eq!(text, "日本語のテキスト");
    }

    #[test]
    fn lookahead_is_reported_unsupported() {
        let q = std::ffi::CString::new("foo(?=bar)").unwrap();
        assert!(!anzu_grep_query_supported(q.as_ptr(), 2, true));
        let ok = std::ffi::CString::new("foo.*bar").unwrap();
        assert!(anzu_grep_query_supported(ok.as_ptr(), 2, true));
    }

    #[test]
    fn plain_ascii_stays_utf8() {
        let (_, label) = decode_strict_for_grep(b"hello\nworld\n", 0).unwrap();
        assert_eq!(label, "UTF-8");
    }

    fn context_output(text: &str, hit_lines: &[usize], context: usize) -> Vec<String> {
        let lines: Vec<&str> = text.split('\n').collect();
        let hits: Vec<ContextHit> = hit_lines
            .iter()
            .map(|n| ContextHit { line_idx: n - 1, column: 1, first_byte: 0 })
            .collect();
        let mut out = Vec::new();
        format_context_groups("/f", "UTF-8", &lines, &hits, context, &mut out);
        out
    }

    #[test]
    fn context_is_clamped_to_file_and_ignores_trailing_newline() {
        assert_eq!(
            context_output("a\r\nb\r\n", &[1], 3),
            ["/f(1,1)  [UTF-8]", "      1:  a", "      2-  b", ""]
        );
        assert_eq!(
            context_output("a\nb", &[2], u32::MAX as usize),
            ["/f(2,1)  [UTF-8]", "      1-  a", "      2:  b", ""]
        );
    }

    #[test]
    fn context_merges_touching_groups_and_splits_distant_ones() {
        let text = "1\n2\n3\n4\n5\n6\n7\n8\n";
        // 2 と 5 は前後 1 行の範囲 (1-3, 4-6) が隣り合うので 1 つになる
        assert_eq!(context_output(text, &[2, 5], 1).len(), 1 + 6 + 1);
        // 2 と 6 は間に表示しない行 (4) があるので分かれる
        let split = context_output(text, &[2, 6], 1);
        assert_eq!(split.iter().filter(|l| l.starts_with("/f(")).count(), 2);
        assert_eq!(split.len(), 2 * (1 + 3 + 1));
    }

    #[test]
    fn context_keeps_one_output_line_per_source_line() {
        let out = context_output("a\rb\u{2028}c\nhit\n", &[2], 1);
        assert_eq!(out[1], "      1-  a b c");
    }
}
