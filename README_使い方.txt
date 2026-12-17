============================================================
  Anzu Editor (v3.18) & MacMerge (v2.0) セットアップ・整理手順
============================================================

1. ビルド・更新方法
  - Anzu Editor の更新: 「build_anzu.command」をダブルクリック
  - MacMerge の更新   : 「build_macmerge.command」をダブルクリック
  ※ Finder から実行すると自動的に /Applications 直下へ上書き配置
     （/Applications/Anzu Editor.app と /Applications/MacMerge.app）され、
     旧名の AnzuEditor.app やこのフォルダ内の重複 .app は自動削除されます。

2. 増えた重複アプリ・旧名アプリの一括削除・一本化
  - 「cleanup_duplicate_apps.command」をダブルクリックすると、
    最新版を /Applications/Anzu Editor.app と /Applications/MacMerge.app に
    一本化した上で、旧名の /Applications/AnzuEditor.app や Downloads / Desktop /
    一時領域に残っている古い重複 .app を自動整理します。

3. Anzu Editor (v3.18) 主な機能
  - CSV / TSV ビューアー (⌃⌘G またはツールバーの表アイコン):
    ・.csv / .tsv を開くと自動でテーブル表示（上部チェックで自動表示ON/OFF切替可）
    ・区切り文字の自動判別 / 手動切替（カンマ・TSV・セミコロン・パイプ）
    ・1行目見出し固定、カラム色分け、リアルタイム行絞り込み（列名:値 にも対応）
    ・列ヘッダクリックで数値認識ソート（昇順 ▲ / 降順 ▼ / 元の順序）
    ・セルのダブルクリック直接編集（⌘Z 元に戻す連動）、行・列の追加/削除
    ・左端「#」行番号ダブルクリック（または「テキスト表示」ボタン）で該当行へ即ジャンプ
  - 矩形選択（Option+ドラッグ / ⌘B）、同一ファイル上下2分割（⌘\）、ログ追従 tail -f（⌃⌘T）
  - 検索・置換・Grep一括置換（⌘F / ⌘R / ⌘G）、アウトライン（F1）、MD/HTMLプレビュー（F4）

4. MacMerge (v2.0) 主な機能（完全独立アプリ）
  - WinMerge 互換の2ペイン/3ペイン ファイル比較・マージ、フォルダ階層再帰比較
  - 空白・大文字小文字・改行差無視、正規表現行フィルタ、置換フィルタ、パッチ生成、HTMLレポート出力
============================================================
