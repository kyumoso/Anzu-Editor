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
launch(doc); time.sleep(1); key('keystroke "EDIT "'); time.sleep(4); state("1 編集"); kill(); doc.write_text("changed outside\n")
launch(); dialog("2 復元"); key('key code 36',2); dialog("2 外部変更"); key('key code 36',2); dialog("2 閉じた後"); time.sleep(4); state("2 Return で編集を維持"); kill(); doc.write_text("changed again\n")
launch(); key('key code 36',2); dialog("3 外部変更"); click("再読み込み"); time.sleep(4); state("3 再読み込み")
osa('tell application "Finder" to activate'); doc.write_text("third\n"); time.sleep(1); subprocess.run(["open","-a",app]); time.sleep(2); dialog("4 アプリに戻ったとき"); click("再読み込み"); time.sleep(4); state("4 再読み込み"); kill()
