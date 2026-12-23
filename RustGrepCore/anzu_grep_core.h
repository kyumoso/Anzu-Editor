#ifndef ANZU_GREP_CORE_H
#define ANZU_GREP_CORE_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *root_path;
    const char *query;
    const char *file_mask;
    const char *exclude_dirs;
    int32_t match_mode;           // 0=normal, 1=wholeWord, 2=regex
    bool case_sensitive;
    bool include_subfolders;
    int32_t forced_encoding;      // 0=autoDetect, 1=utf8, 2=utf8BOM, 3=shiftJIS, 4=eucJP, 5=iso2022JP, 6=utf16LE, 7=utf16BE
    int32_t output_style;         // 0=matchingLines, 1=matchedPartsOnly, 2=fileNamesOnly
    bool skip_binary;
    uint64_t max_file_size_bytes;
    uint32_t context_lines;       // 一致行の前後に表示する行数 (output_style=0 のときだけ有効、0=なし)
} AnzuGrepConfig;

typedef struct {
    bool is_running;
    bool is_cancelled;
    const char *current_rel_path;
    const char *latest_hit_preview;
    const char *appended_chunk;
    uint64_t inspected_items;
    uint64_t scanned_files;
    uint64_t matched_files;
    uint64_t total_hits;
    uint64_t skipped_binary_files;
    uint64_t skipped_large_files;
    double elapsed_seconds;
} AnzuGrepBatch;

typedef void (*AnzuGrepCallback)(const AnzuGrepBatch *batch, void *user_ctx);

typedef struct AnzuCancelToken AnzuCancelToken;

AnzuCancelToken *anzu_cancel_token_new(void);
void anzu_cancel_token_cancel(AnzuCancelToken *token);
bool anzu_cancel_token_is_cancelled(const AnzuCancelToken *token);
void anzu_cancel_token_free(AnzuCancelToken *token);

int32_t anzu_grep_run_streaming(
    const AnzuGrepConfig *config,
    const AnzuCancelToken *cancel_token,
    AnzuGrepCallback callback,
    void *user_ctx
);

const char *anzu_grep_engine_version(void);

/* 検索語が Rust エンジンで扱える (正規表現としてコンパイルできる) とき true */
bool anzu_grep_query_supported(const char *query, int32_t match_mode, bool case_sensitive);

#ifdef __cplusplus
}
#endif

#endif
