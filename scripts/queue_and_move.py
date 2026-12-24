#!/usr/bin/env python3
"""Checks prompts that wait for Claude, and moving a session the phone couldn't prompt. Spends a little of your Claude plan.
Uses throwaway folders and its own copy of the server, so your sessions aren't touched."""
import json, os, shutil, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD, PORT = ROOT + "/.build/debug", "4595"
work = os.path.realpath(tempfile.mkdtemp(prefix="pa-share-", dir="/tmp"))
home = work + "/home"
env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") and k != "AI_AGENT"} | {"PROMPTAWAY_HOME": home, "PROMPTAWAY_PORT": PORT}
failed, started, token, server, editors = 0, time.time(), "", None, []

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
def call(path, body=None):
    request = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", None if body is None else json.dumps(body).encode(),
                                     {"Content-Type": "application/json", "Authorization": f"Bearer {token}"})
    try: return json.load(urllib.request.urlopen(request, timeout=15))
    except urllib.error.HTTPError as error: return {"status": error.code} | json.loads(error.read() or b"{}")
    except OSError: return None
def serve():
    global server
    server = subprocess.Popen([BUILD + "/PromptawayChecks", "serve"], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    code = server.stdout.readline().split()[1]
    until(lambda: call("/api/state") is not None)
    return code
def listen(): return subprocess.Popen(["curl", "-sN", "-H", f"Authorization: Bearer {token}", f"http://127.0.0.1:{PORT}/api/events"], stdout=subprocess.DEVNULL)

class Case:
    """One conversation in its own folder, open in a stand-in for VS Code."""
    def __init__(self, name, bridge):
        self.name, self.folder = name, f"{work}/{name}"
        os.makedirs(self.folder + "/.claude")
        json.dump({"model": "haiku"}, open(self.folder + "/.claude/settings.json", "w"))
        command = [shutil.which("claude"), "--output-format", "stream-json", "--verbose", "--input-format", "stream-json", "--permission-prompt-tool=stdio", "--replay-user-messages"]
        self.process = subprocess.Popen(([BUILD + "/PromptawayBridge"] if bridge else []) + command, cwd=self.folder, env=env | {"CLAUDE_CODE_ENTRYPOINT": "claude-vscode"},
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        editors.append(self.process)
        threading.Thread(target=self.read, daemon=True).start()
        self.type("Reply with only the word: walnut")
    def read(self):
        # Outside Promptaway, the editor approves for itself.
        for line in self.process.stdout:
            row = json.loads(line)
            if row["type"] == "control_request": self.send({"type": "control_response", "response": {"subtype": "success", "request_id": row["request_id"], "response": {"behavior": "allow", "updatedInput": row["request"]["input"]}}})
    def send(self, row): self.process.stdin.write(json.dumps(row) + "\n"); self.process.stdin.flush()
    def type(self, text): self.send({"type": "user", "uuid": str(uuid.uuid4()), "session_id": "", "parent_tool_use_id": None, "message": {"role": "user", "content": text}})
    def row(self): return next((s for s in (call("/api/state") or {}).get("sessions", []) if s["path"] == self.folder), {})
    def post(self, what, body={}): return call(f"/api/sessions/{self.id}/{what}", body)
    def say(self, text): return self.post("prompt", {"id": str(uuid.uuid4()), "text": text}) == {"session": self.id}
    def said(self): return [i["text"].strip().lower() for i in (call(f"/api/sessions/{self.id}/messages") or {}).get("items", []) if i["kind"] == "assistant"]
    def asked(self, word): return len([i for i in call(f"/api/sessions/{self.id}/messages")["items"] if i["kind"] == "user" and word in i["text"]])
    def heard(self, word, seconds=30): return bool(until(lambda: any(word in t for t in self.said()), seconds))
    def idle(self, seconds=30): return bool(until(lambda: self.row().get("status") == "idle", seconds))
    def waiting(self): return [p["text"].split()[-1] for p in self.row().get("queue", [])]
    def item(self, word): return next(p for p in self.row()["queue"] if p["text"].endswith(word))
    def loop(self, seconds, file): return f"Use Bash once, in the foreground, to run exactly: for i in $(seq {seconds}); do date; sleep 1; done; touch {file} . Then reply with only the word: finished"
    def ready(self):
        # A brand-new session can be listed as closed until Claude Code reports it, and its first answer can take a few seconds.
        def here(row): return row.get("status") == "idle" and not row.get("closed") and row["id"]
        self.id = until(lambda: here(self.row()))
        return self.heard("walnut") and until(lambda: here(self.row()))
WORD = "Reply with only the word: "

def approve():
    while True:
        for a in (call("/api/state") or {}).get("approvals", []):
            if "for i in $(seq" in a["detail"]: call(f"/api/approvals/{a['id']}", {"allow": True})
        time.sleep(0.2)

def moving():
    case = Case("move", bridge=False)
    ok("move: an unconnected session offers to move", case.ready() and case.row()["move"] == "ready" and case.row()["promptMode"] == "copy")
    ok("move: it closes there and opens here", case.post("move") == {"ok": True} and case.process.wait(5) is not None and case.row()["promptMode"] == "direct")
    ok("move: same conversation, with its memory", case.say("Which single word did I first ask you to reply with? Answer with that word only.") and bool(until(lambda: len(case.said()) == 2 and "walnut" in case.said()[1])))

    busy = Case("busy", bridge=False); busy.ready()
    busy.type(busy.loop(9, "done.txt"))
    ok("move: while it works, it offers to wait", bool(until(lambda: busy.row().get("move") == "busy", 15)))
    ok("move: asked to wait, it does", busy.post("move") == {"ok": True} and busy.row()["move"] == "pending" and busy.process.poll() is None)
    ok("move: prompts can wait for it", busy.say(WORD + "papaya") and busy.waiting() == ["papaya"])
    ok("move: it moves when the turn ends, and answers", busy.heard("papaya", 45) and busy.process.poll() is not None)
    ok("move: the turn wasn't cut short", os.path.exists(busy.folder + "/done.txt"))

def queueing():
    case = Case("queue", bridge=False); case.ready(); case.post("move")
    case.say(case.loop(12, "one.txt")); until(lambda: case.row()["status"] == "working")
    case.say(WORD + "mango"); case.say(WORD + "guava"); case.say(WORD + "lychee")
    ok("queue: waiting prompts are listed in order", case.waiting() == ["mango", "guava", "lychee"])
    ok("queue: one can be removed", case.post(f"queue/{case.item('guava')['id']}/remove") == {"ok": True} and case.waiting() == ["mango", "lychee"])
    ok("queue: they're answered after the turn, in order", case.heard("lychee", 45) and [t for t in case.said()][-3:] == ["finished", "mango", "lychee"])
    ok("queue: each was sent once", case.asked("mango") == case.asked("lychee") == 1 and case.asked("guava") == 0 and not case.waiting())

    case.say(case.loop(60, "two.txt")); until(lambda: case.row()["status"] == "working"); time.sleep(8)
    case.say(WORD + "cherry"); case.say(WORD + "quince"); t = time.time()
    case.post(f"queue/{case.item('quince')['id']}/now")
    ok(f"queue: send now interrupts and goes first", case.heard("quince", 15) and not os.path.exists(case.folder + "/two.txt")); print(f"        after {time.time() - t:.1f}s")
    ok("queue: then the rest", case.heard("cherry", 15) and not case.row().get("error"))

    case.idle(); case.say(case.loop(60, "three.txt")); until(lambda: case.row()["status"] == "working"); time.sleep(3)
    case.say(WORD + "fig"); case.post("stop")
    ok("queue: Stop also holds what's waiting", case.idle(10) and case.item("fig")["held"].startswith("Not sent") and not (time.sleep(3) or case.heard("fig", 1)))
    ok("queue: until the person sends it", case.post(f"queue/{case.item('fig')['id']}/now") == {"ok": True} and case.heard("fig", 15))

def backgrounding():
    case = Case("back", bridge=True); case.ready()
    ok("background: not offered when idle", not case.row()["canBackground"])
    # Without the last sentence Claude sometimes keeps watching the command, and is then rightly busy.
    case.say(case.loop(25, "back.txt") + ". If the command is moved to the background, don't watch it or wait for it: reply with that word at once")
    ok("background: offered once a command is running", bool(until(lambda: case.row().get("canBackground"), 20)))
    case.say(WORD + "plum"); t = time.time(); case.post("background")
    ok("background: the waiting prompt is answered while it still runs", case.heard("plum", 20) and not os.path.exists(case.folder + "/back.txt")); print(f"        after {time.time() - t:.1f}s")
    ok("background: and the command finishes", bool(until(lambda: os.path.exists(case.folder + "/back.txt"), 40)))
    ok("background: the button is gone", case.idle(20) and not case.row()["canBackground"])

try:
    code = serve(); token = call("/api/pair", {"code": code, "name": "Test", "wantsToken": True})["token"]
    ears = listen()
    threading.Thread(target=approve, daemon=True).start()
    def run(test):
        try: test()
        except Exception as error: ok(f"{test.__name__} ran to its end: {error!r}", False)
    tests = [threading.Thread(target=run, args=(t,)) for t in (moving, queueing, backgrounding)]
    [t.start() for t in tests]; [t.join() for t in tests]

    # Promptaway goes away while a prompt is waiting.
    case = Case("restart", bridge=False); case.ready(); case.post("move")
    case.say(case.loop(6, "r.txt")); until(lambda: case.row().get("status") == "working"); case.say(WORD + "banana")
    server.kill(); server.wait(); serve(); ears = listen()
    ok("restart: a waiting prompt is kept, and sent once", case.waiting() == ["banana"] and case.heard("banana", 45) and case.asked("banana") == 1)
finally:
    server.terminate(); server.wait(10); ears.wait(5)
    for editor in editors:
        if editor.poll() is None: editor.stdin.close(); editor.wait(10)
    shutil.rmtree(work, ignore_errors=True)
print("All checks passed" if not failed else f"{failed} failed")
sys.exit(bool(failed))
