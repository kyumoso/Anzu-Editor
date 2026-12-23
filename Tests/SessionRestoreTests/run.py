#!/usr/bin/env python3
"""実際のアプリを起動し、強制終了をはさんでも未保存の内容とタブが残ることを確かめる。

    python3 Tests/SessionRestoreTests/run.py "<出力先>/Anzu Editor.app"

一時的なホームフォルダを使うため、普段使っている Anzu Editor の記録には触れない。
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

app = pathlib.Path(sys.argv[1]).resolve()
home = pathlib.Path(tempfile.mkdtemp(prefix="anzu-session-home-")).resolve()
root = home / "Library/Application Support/Anzu Editor"
session = root / "Session"
index = session / "session.json"
failures = 0


def check(name, ok):
    global failures
    print(("ok   " if ok else "FAIL ") + name, flush=True)
    failures += not ok


def tab(title, path=None, backup=None, active=False, **extra):
    return dict(title=title, path=path and str(path), backup=backup, isDirty=backup is not None, isActive=active,
                isGrepResult=False, isPartialContent=False, isTailFollowEnabled=False, encoding="UTF-8",
                encodingChosenByUser=False, lineEnding="LF", bookmarkedLines=[], selectionLocation=0,
                selectionLength=0, scrollX=0, scrollY=0) | extra


def seed(tabs, ended_cleanly):
    session.mkdir(parents=True, exist_ok=True)
    window = dict(frame="{{100, 100}, {900, 600}}", isActive=True, tabs=tabs)
    index.write_text(json.dumps(dict(endedCleanly=ended_cleanly, windows=[window])))


def launch():
    """起動し、復元後の最初の自動保存で一覧が書き直されるまで待つ"""
    before = index.stat().st_ino  # 書き直すたびに別のファイルに置き換わる
    p = subprocess.Popen([app / "Contents/MacOS/AnzuEditor"], env=os.environ | {"CFFIXED_USER_HOME": str(home)})
    for _ in range(60):
        time.sleep(0.5)
        if index.exists() and index.stat().st_ino != before and not (root / "restoring").exists():
            return p
    p.kill()
    sys.exit("FAIL 自動保存が始まらない")


def saved_tabs():
    data = json.loads(index.read_text())
    return data, {t["title"]: t for w in data["windows"] for t in w["tabs"]}


def body(record):
    return (session / record["backup"]).read_bytes().decode()


docs = home / "docs"
docs.mkdir()
clean, edited, sjis = docs / "clean.txt", docs / "edited.txt", docs / "sjis.txt"
clean.write_text("変更なし\n")
edited.write_text("保存済み\n")
sjis.write_bytes("日本語\r\n".encode("cp932"))
untitled_text, edited_text = "書きかけのメモ😀\r\n2行目", "保存済み\n書き足した行\n"

# 1. 異常終了の後: 未保存の内容とタブを復元する
seed([
    tab("(無題1)", backup="u.txt", active=True, lineEnding="CRLF", selectionLocation=3),
    tab("clean.txt", clean),
    tab("edited.txt", edited, backup="e.txt"),
    tab("sjis.txt", sjis),
    tab("missing.txt", docs / "missing.txt"),
], ended_cleanly=False)
(session / "u.txt").write_bytes(untitled_text.encode())
(session / "e.txt").write_bytes(edited_text.encode())

for round_name in ("復元", "強制終了してもう一度復元"):
    p = launch()
    data, tabs = saved_tabs()
    check(f"{round_name}: 見つからないファイル以外が元の順に並ぶ", list(tabs) == ["(無題1)", "clean.txt", "edited.txt", "sjis.txt"])
    check(f"{round_name}: 無題タブの本文", body(tabs["(無題1)"]) == untitled_text)
    check(f"{round_name}: 表示中のタブとカーソル", tabs["(無題1)"]["isActive"] and tabs["(無題1)"]["selectionLocation"] == 3)
    check(f"{round_name}: 編集中のファイルの本文", body(tabs["edited.txt"]) == edited_text and tabs["edited.txt"]["isDirty"])
    check(f"{round_name}: 元のファイルを書き換えない", edited.read_text() == "保存済み\n")
    check(f"{round_name}: 変更のないファイルは控えを作らない", not tabs["clean.txt"].get("backup"))
    check(f"{round_name}: SJIS を判別する", tabs["sjis.txt"]["encoding"] == "SJIS (CP932)")
    check(f"{round_name}: 異常終了に備えた印のまま", data["endedCleanly"] is False)
    p.kill()
    p.wait()

# 2. 通常の終了: タブだけを記録する
seed([tab("clean.txt", clean), tab("sjis.txt", sjis, active=True)], ended_cleanly=True)
p = launch()
subprocess.run(["osascript", "-e", f'tell application "{app}" to quit'], check=True, timeout=60)
p.wait(timeout=30)
data, tabs = saved_tabs()
check("通常の終了を記録する", data["endedCleanly"] is True and list(tabs) == ["clean.txt", "sjis.txt"])
check("控えが残らない", not list(session.glob("*.txt")))

# 3. 壊れた記録: 消さずに退避して起動する
index.write_text("{broken")
p = launch()
aside = list(root.glob("Session-*/session.json"))
check("壊れた記録を退避する", len(aside) == 1 and aside[0].read_text() == "{broken")
p.kill()
p.wait()

print("すべて成功" if failures == 0 else f"{failures} 件失敗")
sys.exit(failures != 0)
