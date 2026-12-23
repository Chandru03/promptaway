#!/usr/bin/env python3
"""Checks that a phone and an editor can share one Claude conversation. Spends a little of your Claude plan.
Uses a stand-in editor, a throwaway folder and its own copy of the server, so your sessions aren't touched."""
import json, os, queue, shutil, socket, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD, PORT = ROOT + "/.build/debug", "4597"
work = os.path.realpath(tempfile.mkdtemp(prefix="pa-share-", dir="/tmp"))
project, home = work + "/project", work + "/home"
os.makedirs(project + "/.claude")
json.dump({"model": "haiku"}, open(project + "/.claude/settings.json", "w"))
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
            "--permission-prompt-tool=stdio", "--permission-mode=default", "--include-partial-messages", "--replay-user-messages", *more],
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

server, code = serve()
editor = Editor()
try:
    token = call("/api/pair", {"code": code, "name": "Test", "wantsToken": True})["token"]
    editor.prompt("Reply with only the word: walnut")
    ok("editor works through the bridge", bool(until(lambda: "walnut" in "".join(editor.results()).lower())))
    session = until(lambda: (mine() or {}).get("promptMode") == "direct" and mine())
    ok("phone can use the editor's session", bool(session))
    id = session["id"]
    live = subprocess.Popen(["curl", "-sN", "-H", f"Authorization: Bearer {token}", f"http://127.0.0.1:{PORT}/api/events?session={id}"], stdout=subprocess.PIPE, text=True)
    heard = []
    threading.Thread(target=lambda: [heard.append(l) for l in live.stdout], daemon=True).start()
    time.sleep(0.5)

    sent = say(id, "What single word did you just reply with? Answer with that word only.")
    ok("prompt stays in the same session", sent == {"session": id})
    ok("editor sees the phone's prompt", bool(until(lambda: any("What single word" in json.dumps(r) and r.get("isReplay") for r in editor.of("user")))))
    ok("same conversation, same memory", bool(until(lambda: len(editor.results()) == 2)) and "walnut" in editor.results()[1].lower())
    ok("phone gets live text and the saved reply", bool(until(lambda: any('"draft"' in l and "alnut" in l for l in heard) and any('"items"' in l and "alnut" in l for l in heard), 5)))

    say(id, "Use Bash to run exactly: touch phone.txt")
    ask = until(lambda: (approvals() or [None])[0])
    ok("phone is asked, and so is the editor", bool(ask) and "touch phone.txt" in ask["detail"] and len(editor.asks()) == 1)
    ok("nothing runs before an answer", not os.path.exists(project + "/phone.txt"))
    call(f"/api/approvals/{ask['id']}", {"allow": True})
    request = editor.asks()[0]["request_id"]
    ok("editor's box is closed when the phone answers", bool(until(lambda: any(r["request_id"] == request for r in editor.of("control_cancel_request")), 5)))
    editor.answer(request, {"behavior": "deny", "message": "late"})
    ok("first answer wins", bool(until(lambda: len(editor.results()) == 3)) and os.path.exists(project + "/phone.txt"))

    editor.prompt("Use Bash to run exactly: touch editor.txt")
    ask = until(lambda: (approvals() or [None])[0])
    row = editor.asks()[1]
    editor.answer(row["request_id"], {"behavior": "allow", "updatedInput": row["request"]["input"]})
    ok("phone's request goes away when the editor answers", bool(ask) and bool(until(lambda: not approvals(), 5)))
    ok("a late answer from the phone is refused", call(f"/api/approvals/{ask['id']}", {"allow": False}).get("status") == 409)
    ok("editor's answer counted", bool(until(lambda: len(editor.results()) == 4)) and os.path.exists(project + "/editor.txt"))

    # Promptaway closes and returns while Claude is waiting for an answer.
    editor.prompt("Use Bash to run exactly: touch after.txt")
    until(lambda: len(editor.asks()) == 3)
    server.kill(); server.wait()
    memory = subprocess.run(["footprint", str(editor.process.pid)], capture_output=True, text=True).stdout.split("Footprint: ")[-1].split(" (")[0]
    server, _ = serve()
    ask = until(lambda: (approvals() or [None])[0])
    ok("a waiting request survives Promptaway restarting", bool(ask) and "after.txt" in ask["detail"])
    call(f"/api/approvals/{ask['id']}", {"allow": True})
    ok("and can still be answered", bool(until(lambda: len(editor.results()) == 5)) and os.path.exists(project + "/after.txt"))

    say(id, "Write a 900 word story about a lighthouse. No tools.")
    until(lambda: mine()["status"] == "working", 5); time.sleep(2.5)
    ok("phone can stop it", call(f"/api/sessions/{id}/stop", {}) == {"ok": True} and bool(until(lambda: len(editor.results()) == 6, 10)))
    ok("stopping isn't shown as an error", bool(until(lambda: mine()["status"] == "idle", 5)) and not mine().get("error"))
    ok("editor never sees Promptaway's own replies", not any("promptaway-" in json.dumps(r) for r in editor.of("control_response")))

    # Anything else on this Mac, such as a command Claude runs, must not be able to join.
    path = f"{home}/bridges/" + os.listdir(home + "/bridges")[0]
    intruder = socket.socket(socket.AF_UNIX); intruder.settimeout(3); intruder.connect(path)
    try: data = intruder.recv(100)
    except ConnectionError: data = b""
    ok("other programs can't join", data == b"")
    ok("no copies were made", len([s for s in call("/api/state")["sessions"] if s["path"].endswith(work.split("/")[-1] + "/project")]) == 1)

    server.terminate(); server.wait()
    editor.prompt("Reply with only the word: solo")
    ok("editor carries on without Promptaway", bool(until(lambda: len(editor.results()) == 7)) and "solo" in editor.results()[6].lower())
    editor.process.stdin.close()
    ok("closing the editor closes Claude cleanly", editor.process.wait(15) == 0 and os.listdir(home + "/bridges") == [])
    print("bridge memory:", memory)

    # Everyone went home and VS Code was closed. The phone carries on with the same conversation.
    server, _ = serve()
    live = subprocess.Popen(["curl", "-sN", "-H", f"Authorization: Bearer {token}", f"http://127.0.0.1:{PORT}/api/events"], stdout=subprocess.DEVNULL)
    ok("a closed session is listed", bool(until(lambda: (mine() or {}).get("closed") and mine()["id"] == id, 20)))
    ok("and can be read", "solo" in json.dumps(call(f"/api/sessions/{id}/messages")))
    text = lambda: json.dumps(call(f"/api/sessions/{id}/messages")["items"][-1:]).lower()
    ok("a prompt opens the same conversation", say(id, "What was the very first word I asked you to reply with? Answer with that word only.") == {"session": id})
    ok("with its memory", bool(until(lambda: mine()["status"] == "idle" and "walnut" in text())))
    ours = lambda: subprocess.run(["pgrep", "-P", str(server.pid), "-f", id], capture_output=True, text=True).stdout.split()
    held = bool(ours())
    editor = Editor("--resume", id)
    editor.prompt("Reply with only the word: back")
    ok("the editor can open it again", bool(until(lambda: "back" in "".join(editor.results()).lower())))
    ok("Promptaway steps aside", held and bool(until(lambda: not ours(), 15)))
    ok("and it's shared once more", bool(until(lambda: (mine() or {}).get("promptMode") == "direct" and not mine().get("closed"), 15)) and say(id, "Reply with only the word: again") == {"session": id}
       and bool(until(lambda: "again" in "".join(editor.results()).lower())))

    # From here on the phone must never be told it can't prompt this session, whatever happens to the connection.
    seen, twice, watching = [], [], True
    def watch():
        while watching:
            state = call("/api/state")
            if state is not None:                   # None: the server is down, because we just stopped it
                row = next((s for s in state.get("sessions", []) if s["id"] == id), None)
                seen.append(row["promptMode"] if row else "missing")
            time.sleep(0.05)
    def count():
        while watching:
            lines = subprocess.run(["pgrep", "-f", f"claude .*{id}"], capture_output=True, text=True).stdout.split()
            real = [p for p in lines if "PromptawayBridge" not in subprocess.run(["ps", "-o", "command=", "-p", p], capture_output=True, text=True).stdout]
            if len(real) > 1: twice.append(real)
            time.sleep(0.1)
    threads = [threading.Thread(target=t, daemon=True) for t in (watch, count)]
    [t.start() for t in threads]
    sock = f"{home}/bridges/" + os.listdir(home + "/bridges")[0]
    cut = lambda: subprocess.run([BUILD + "/PromptawayChecks", "interrupt", sock]).returncode == 0
    cuts = all([cut() for _ in range(5)])
    before = len(editor.results())
    ok("a prompt right after the connection drops still arrives", cuts and say(id, "Reply with only the word: mango") == {"session": id}
       and bool(until(lambda: "mango" in "".join(editor.results()[before:]).lower())))
    time.sleep(1)
    ok("and only once", len(editor.results()) == before + 1)
    server.kill(); server.wait(); server, _ = serve()
    ok("a prompt right after a crash still arrives", say(id, "Reply with only the word: papaya") == {"session": id}
       and bool(until(lambda: "papaya" in "".join(editor.results()).lower())))
    editor.process.stdin.close(); editor.process.wait(15)
    ok("the phone carries on when the editor closes", say(id, "Reply with only the word: guava") == {"session": id} and bool(until(lambda: mine()["status"] == "idle" and "guava" in text())))
    for how in ("kill", "terminate"):
        getattr(server, how)(); server.wait(); server, _ = serve()
        word = "lychee" if how == "kill" else "cherry"
        ok(f"and after Promptaway restarts ({how})", say(id, f"Reply with only the word: {word}") == {"session": id} and bool(until(lambda: mine()["status"] == "idle" and word in text())))
    watching = False; [t.join() for t in threads]
    ok("the phone could prompt it all along", len(seen) > 50 and set(seen) == {"direct"})
    if set(seen) != {"direct"}: print("  saw:", {m: seen.count(m) for m in set(seen)})
    ok("never two Claude processes in one conversation", not twice)
    live.kill()
finally:
    for process in (server, editor.process):
        if process.poll() is None: process.terminate()
        process.wait(15)
    shutil.rmtree(work, ignore_errors=True)
print("All checks passed" if not failed else f"{failed} failed")
sys.exit(bool(failed))
