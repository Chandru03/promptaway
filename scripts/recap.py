#!/usr/bin/env python3
"""Checks that a phone learns when work is done, and what was done. Spends a little of your Claude plan.
Uses a stand-in editor, a throwaway folder and its own copy of the server, so your sessions aren't touched."""
import json, os, queue, shutil, socket, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD, PORT = ROOT + "/.build/debug", "4593"
work = os.path.realpath(tempfile.mkdtemp(prefix="pa-done-", dir="/tmp"))
project, home = work + "/project", work + "/home"
os.makedirs(project + "/.claude")
json.dump({"model": "haiku", "permissions": {"defaultMode": "acceptEdits", "allow": ["Bash", "Write", "Edit"]}}, open(project + "/.claude/settings.json", "w"))
env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") and k != "AI_AGENT"} | {"PROMPTAWAY_HOME": home, "PROMPTAWAY_PORT": PORT}
failed, started = 0, time.time()

def ok(name, passed):
    global failed
    failed += not passed
    print(f"{'ok     ' if passed else 'FAILED '} {name}  ({time.time() - started:.0f}s)", flush=True)

def until(test, seconds=30):
    end = time.time() + seconds
    while time.time() < end:
        value = test()
        if value: return value
        time.sleep(0.1)

def serve():
    server = subprocess.Popen([BUILD + "/PromptawayChecks", "serve"], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    code = server.stdout.readline().split()[1]
    until(lambda: call("/api/state") is not None)
    return server, code

token = ""
def call(path, body=None):
    request = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", None if body is None else json.dumps(body).encode(),
                                     {"Content-Type": "application/json", "Authorization": f"Bearer {token}"})
    try: return json.load(urllib.request.urlopen(request, timeout=10))
    except urllib.error.HTTPError as error: return {"status": error.code} | json.loads(error.read() or b"{}")
    except OSError: return None

class Editor:
    """Does what the VS Code extension does: starts Claude through the wrapper and talks over pipes."""
    def __init__(self, *more):
        claude = shutil.which("claude")
        self.process = subprocess.Popen([BUILD + "/PromptawayBridge", claude, "--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
            "--permission-prompt-tool=stdio", "--permission-mode=acceptEdits", "--include-partial-messages", "--replay-user-messages", *more],
            cwd=project, env=env | {"CLAUDE_CODE_ENTRYPOINT": "claude-vscode"}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.rows = []
        threading.Thread(target=self.read, daemon=True).start()
        self.send({"type": "control_request", "request_id": "e-init", "request": {"subtype": "initialize", "hooks": {}}})
    def read(self):
        for line in self.process.stdout: self.rows.append(json.loads(line))
    def send(self, row): self.process.stdin.write(json.dumps(row) + "\n"); self.process.stdin.flush()
    def prompt(self, text): self.send({"type": "user", "uuid": str(uuid.uuid4()), "session_id": "", "parent_tool_use_id": None, "message": {"role": "user", "content": text}})
    def answer(self, id, response): self.send({"type": "control_response", "response": {"subtype": "success", "request_id": id, "response": response}})
    def of(self, kind): return [r for r in self.rows if r["type"] == kind]
    def results(self): return [str(r.get("result")) for r in self.of("result")]
    def asks(self): return [r for r in self.of("control_request") if r["request"]["subtype"] == "can_use_tool"]

def mine(): return next((s for s in (call("/api/state") or {}).get("sessions", []) if s["path"].endswith(work.split("/")[-1] + "/project")), None)
def approvals(): return [a for a in call("/api/state")["approvals"] if a["project"] == "project"]
def say(session, text, **more): return call(f"/api/sessions/{session}/prompt", {"id": str(uuid.uuid4()), "text": text, **more})

open(project + "/Makefile", "w").write("test:\n\t@echo 3 tests passed\n")
server, code = serve()
editor = Editor()
try:
    token = call("/api/pair", {"code": code, "name": "Test", "wantsToken": True})["token"]
    quiet = subprocess.Popen(["curl", "-sN", "-H", f"Authorization: Bearer {token}", f"http://127.0.0.1:{PORT}/api/events?quiet=1"], stdout=subprocess.PIPE, text=True)
    everyone, id = [], None
    def heard(): return [s for s in everyone if s["id"] == id]
    def listen():
        for line in quiet.stdout:
            if line.startswith("data: ") and '"state"' in line:
                everyone.extend(json.loads(line[6:])["state"]["sessions"])       # also other tests' sessions, so pick by id
    threading.Thread(target=listen, daemon=True).start()
    def allow():
        for ask in (call("/api/state") or {}).get("approvals", []):
            if ask["project"] == "project" and "make test" in ask["detail"]: call(f"/api/approvals/{ask['id']}", {"allow": True})
    editor.prompt("Do exactly this, without anything else: 1. Create one.txt containing 1 with the Write tool. 2. Create two.txt containing 2 with the Write tool. "
                  "3. Run with Bash exactly: make test   4. End with only this sentence: Shall I commit this?")
    ok("it says since when it works", bool(until(lambda: (mine() or {}).get("workingSince"))))
    id = mine()["id"]
    ok("no recap while it works", call(f"/api/sessions/{id}/recap").get("status") == 409)
    done = until(lambda: allow() or (mine() or {}).get("finishedAt") and mine(), 45)
    if not done: sys.exit(f"Never finished: {mine()} {editor.results()}")
    ok("then when it was done, and how", bool(done) and done.get("outcome") == "done" and not done.get("workingSince"))
    recap = call(f"/api/sessions/{id}/recap").get("recap", {})
    print("   ", recap)
    ok("the recap lists the files", recap.get("files") == ["one.txt", "two.txt"])
    ok("and the tests", recap.get("tests") == {"command": "make test", "result": "passed", "editsAfter": False})
    ok("and its question", recap.get("question") == "Shall I commit this?")
    until(lambda: heard() and heard()[-1].get("finishedAt"), 5)
    ok("a phone in a pocket hears it too", bool(heard()) and heard()[-1].get("outcome") == "done" and any(h.get("workingSince") for h in heard()))

    say(id, "Reply with only the word: walnut")
    say(id, "Now reply with only the word: pecan")
    second = until(lambda: (mine() or {}).get("finishedAt", 0) > done["finishedAt"] and mine(), 30)
    ends = {h["finishedAt"] for h in heard() if h.get("finishedAt")}
    ok("waiting prompts belong to the same run", bool(second) and "pecan" in "".join(editor.results()).lower() and len(ends | {second["finishedAt"]}) == 2)
    recap = call(f"/api/sessions/{id}/recap").get("recap", {})
    ok("a new recap forgets the old run", recap.get("files") == [] and "tests" not in recap and "question" not in recap)

    say(id, "Write a 900 word story about a lighthouse. No tools.")
    until(lambda: mine()["status"] == "working", 5); time.sleep(2.5)
    sock = f"{home}/bridges/" + os.listdir(home + "/bridges")[0]
    before = mine()["workingSince"]
    subprocess.run([BUILD + "/PromptawayChecks", "interrupt", sock]); time.sleep(3)
    ok("a dropped connection isn't the end", (mine() or {}).get("workingSince") == before)
    call(f"/api/sessions/{id}/stop", {})
    ok("stopping it isn't called done", bool(until(lambda: mine().get("outcome") == "stopped", 15)))
    quiet.kill()
finally:
    editor.process.stdin.close()
    for process in (server, editor.process):
        if process.poll() is None: process.terminate()
        process.wait(15)
    shutil.rmtree(work, ignore_errors=True)
print("All checks passed" if not failed else f"{failed} failed")
sys.exit(bool(failed))
