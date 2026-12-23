# 一時的: 実際にキー入力して強制終了・復元・通常終了ダイアログを確認する
import subprocess, time, os, pathlib, json, sys
app = pathlib.Path("dist/Anzu Editor.app").resolve()
out = pathlib.Path("shots"); out.mkdir(exist_ok=True)
home = pathlib.Path("/tmp/uihome"); (home/"Library").mkdir(parents=True)
S = home/"Library/Application Support/Anzu Editor/Session"
doc = home/"a.txt"; doc.write_text("disk\n")
def osa(s):
    r = subprocess.run(["osascript","-e",s],capture_output=True,text=True,timeout=60); print("osa",s[:90],"->",r.stdout.strip(),r.stderr.strip(),flush=True); return r.stdout.strip()
def launch(*a):
    p=subprocess.Popen([app/"Contents/MacOS/AnzuEditor",*a],env=os.environ|{"CFFIXED_USER_HOME":str(home)}); time.sleep(6); return p
def shot(n): subprocess.run(["screencapture","-x",str(out/(n+".png"))]); 
def key(s): osa(f'tell application "System Events" to {s}'); time.sleep(0.7)
def state():
    d=json.loads((S/"session.json").read_text()); print(json.dumps([[t["title"],t["isDirty"],t["isActive"],(S/t["backup"]).read_text() if t.get("backup") else None] for w in d["windows"] for t in w["tabs"]],ensure_ascii=False),"clean=",d["endedCleanly"],flush=True)
p=launch(); shot("1-first")
key('keystroke "unsaved memo"'); key('keystroke "t" using command down'); key('keystroke "second"')
time.sleep(5); state(); shot("2-typed"); p.kill(); p.wait()
doc_app=subprocess.Popen(["true"])
p=launch(); shot("3-restored-notice"); key('key code 36'); time.sleep(2); shot("4-restored")
key('keystroke " more"'); time.sleep(5); state()
# ファイルを開く → 編集 → 強制終了 → 外部変更 → 復元
subprocess.run(["open","-a",str(app),str(doc)]); time.sleep(4); key('keystroke "EDIT "'); time.sleep(5); state(); shot("5-file")
p.kill(); p.wait(); time.sleep(1); doc.write_text("changed outside\n")
p=launch(); shot("6-notice"); key('key code 36'); time.sleep(2); shot("7-external"); key('key code 36'); time.sleep(5); state(); shot("8-kept")
print("disk:",doc.read_text())
# 終了 → 各タブ「保存しない」
osa('ignoring application responses\ntell application "System Events" to keystroke "q" using command down\nend ignoring'); time.sleep(2); shot("9-quit")
for i in range(3):
    osa('tell application "System Events" to tell process "AnzuEditor" to click button "保存しない" of window 1'); time.sleep(1.5); shot(f"10-quit-{i}")
time.sleep(2); print("exit",p.poll()); state(); print(list(S.iterdir()))
p=launch(); shot("11-relaunch-clean"); state()
# 最後のウィンドウを閉じてから終了
key('keystroke "w" using command down'); time.sleep(2); state(); osa(f'tell application "{app}" to quit'); time.sleep(3); print("exit",p.poll()); state()
if p.poll() is None: p.kill()
