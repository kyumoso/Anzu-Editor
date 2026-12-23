# 一時的: 実際のキー入力とダイアログ操作で確認する (マージ前に削除)
import subprocess, time, pathlib, json
app = str(pathlib.Path("dist/Anzu Editor.app").resolve())
home = pathlib.Path("/tmp/uihome"); (home/"Library").mkdir(parents=True)
S = home/"Library/Application Support/Anzu Editor/Session"
doc = home/"a.txt"; doc.write_text("disk\n"); doc2 = home/"b.txt"; doc2.write_text("second file\n")
def log(*a): print("##", *a, flush=True)
def osa(*lines):
    r = subprocess.run(["osascript"]+[x for l in lines for x in ("-e",l)],capture_output=True,text=True,timeout=60)
    if r.stderr.strip(): log("osa error", lines, r.stderr.strip())
    return r.stdout.strip()
def alive(): return subprocess.run(["pgrep","-x","AnzuEditor"],capture_output=True).returncode==0
def launch(*files):
    subprocess.run(["open","-a",app,"--env",f"CFFIXED_USER_HOME={home}",*map(str,files)],check=True); time.sleep(6)
def kill(): subprocess.run(["pkill","-9","-x","AnzuEditor"]); time.sleep(1.5)
def key(s,wait=0.8): osa(f'tell application "System Events" to {s}'); time.sleep(wait)
def dialog(label):
    out = osa('tell application "System Events" to tell process "AnzuEditor"','set r to ""','repeat with w in windows',
      'set t to (value of static texts of w) as text','if (count of static texts of w) < 6 then set r to r & " | " & t & " [" & ((name of buttons of w) as text) & "]"','end repeat','return r','end tell')
    log("dialog", label, repr(out))
def click(name):
    osa('tell application "System Events" to tell process "AnzuEditor"','repeat with w in windows',f'if exists button "{name}" of w then','click button "'+name+'" of w','exit repeat','end if','end repeat','end tell'); time.sleep(1.5)
def state(label):
    d=json.loads((S/"session.json").read_text()); log(label, json.dumps([[t["title"],"dirty" if t["isDirty"] else "clean","active" if t["isActive"] else "",(S/t["backup"]).read_bytes().decode() if t.get("backup") else None] for w in d["windows"] for t in w["tabs"]],ensure_ascii=False),"endedCleanly",d["endedCleanly"], "files",len(list(S.glob("*.txt"))))
kill()
launch(); key('keystroke "memo"'); key('keystroke "t" using command down'); key('keystroke "second"'); time.sleep(4); state("1 入力後"); kill()
launch(doc); dialog("2 ファイル指定で起動"); key('key code 36'); dialog("2 閉じた後"); time.sleep(3); state("2 復元+指定ファイル")
key('keystroke "EDIT "'); time.sleep(4); state("3 ファイル編集"); kill(); doc.write_text("changed outside\n")
launch(); dialog("4 復元"); key('key code 36',2); dialog("4 外部変更"); key('key code 36'); dialog("4 閉じた後"); time.sleep(4); state("4 Return で編集を維持"); log("disk", repr(doc.read_text()))
key('keystroke "s" using command down',2); time.sleep(4); state("5 保存後"); log("disk", repr(doc.read_text()))
key('keystroke "z" using command down'); time.sleep(4); state("6 保存後に取り消し"); key('keystroke "Z" using command down')
launch(doc2); state("7 起動中に2つ目を開く")
key('keystroke "q" using command down',2); dialog("8 終了確認"); click("キャンセル"); log("alive",alive()); time.sleep(4); state("8 キャンセル後")
key('keystroke "q" using command down',2)
for i in range(2): click("保存しない")
time.sleep(2); log("9 alive (False のはず)",alive()); state("9 保存しないで終了")
launch(); dialog("10 再起動"); time.sleep(3); state("10 タブだけ復元")
key('keystroke "w" using command down'); time.sleep(4); state("11 1つ閉じる"); key('keystroke "w" using command down',2); state("11 最後を閉じる"); log("alive",alive())
osa(f'tell application "{app}" to quit'); time.sleep(3); log("alive",alive()); state("12 ウィンドウなしで終了"); kill()
(S.parent/"restoring").touch(); launch(); dialog("13 復元中断の確認"); click("復元せずに起動"); time.sleep(1); dialog("13 通知"); key('key code 36'); time.sleep(4); state("13"); log([p.name for p in S.parent.iterdir()]); kill()
