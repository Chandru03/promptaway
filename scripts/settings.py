#!/usr/bin/env python3
"""Checks model, effort, mode and agents, from a phone and from a stand-in editor. Spends a little of your Claude plan.
Uses a throwaway folder and its own server, so your sessions aren't touched. Can run beside shared_session.py."""
import json, os, shutil, subprocess, sys, tempfile, threading, time, urllib.error, urllib.parse, urllib.request, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD, PORT = ROOT + "/.build/debug", "4596"
work = os.path.realpath(tempfile.mkdtemp(prefix="pa-set-", dir="/tmp"))
project, home = work + "/project", work + "/home"
os.makedirs(project + "/.claude")
open(project + "/a.txt", "w").write("hello\n")
os.makedirs(project + "/.claude/skills/pear")
open(project + "/.claude/skills/pear/SKILL.md", "w").write("---\nname: pear\ndescription: Says a secret word. Use only when asked for by name.\n---\nReply with only the word: persimmon\n")
json.dump({"model": "haiku"}, open(project + "/.claude/settings.json", "w"))
env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") and k != "AI_AGENT"} | {"PROMPTAWAY_HOME": home, "PROMPTAWAY_PORT": PORT}
failed, started, token = 0, time.time(), ""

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
    try: return json.load(urllib.request.urlopen(request, timeout=20))
    except urllib.error.HTTPError as error: return {"status": error.code} | json.loads(error.read() or b"{}")
    except OSError: return None

class Phone:
    """Keeps one session open, like the app does."""
    def __init__(self, session):
        self.seen = []
        self.curl = subprocess.Popen(["curl", "-sN", "-H", f"Authorization: Bearer {token}", f"http://127.0.0.1:{PORT}/api/events?session={session}"], stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self.read, daemon=True).start()
    def read(self):
        for line in self.curl.stdout:
            if line.startswith("data: "): self.seen.append(json.loads(line[6:]))
    def setup(self): return next((e["setup"] for e in reversed(self.seen) if e["type"] == "setup"), {})
    def agents(self): return [e["agents"] for e in self.seen if e["type"] == "agents"]

server = subprocess.Popen([BUILD + "/PromptawayChecks", "serve"], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
code = server.stdout.readline().split()[1]
until(lambda: call("/api/state") is not None)
editor = subprocess.Popen([BUILD + "/PromptawayBridge", shutil.which("claude"), "--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
    "--permission-prompt-tool=stdio", "--permission-mode=default", "--include-partial-messages", "--replay-user-messages"],
    cwd=project, env=env | {"CLAUDE_CODE_ENTRYPOINT": "claude-vscode"}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
rows = []
threading.Thread(target=lambda: [rows.append(json.loads(l)) for l in editor.stdout], daemon=True).start()
def send(row): editor.stdin.write(json.dumps(row) + "\n"); editor.stdin.flush()
def ask(id, request): send({"type": "control_request", "request_id": id, "request": request}); return until(lambda: next((r["response"] for r in rows if r["type"] == "control_response" and r["response"]["request_id"] == id), None))
def prompt(text): send({"type": "user", "uuid": str(uuid.uuid4()), "session_id": "", "parent_tool_use_id": None, "message": {"role": "user", "content": text}})
def results(): return [r for r in rows if r["type"] == "result"]
def sessions(): return [s for s in (call("/api/state") or {}).get("sessions", []) if s["path"].endswith(work.split("/")[-1] + "/project")]

phones = []
try:
    token = call("/api/pair", {"code": code, "name": "Test", "wantsToken": True})["token"]
    ask("e-init", {"subtype": "initialize", "hooks": {}})
    prompt("Reply with only the word: walnut")
    session = until(lambda: next((s for s in sessions() if s["promptMode"] == "direct"), None))
    id = session["id"]
    phone = Phone(id); phones.append(phone)
    setup = until(lambda: phone.setup().get("models") and phone.setup())
    ok("phone learns what the editor's session offers", bool(setup) and len(setup["models"]) > 1 and len(setup["agents"]) > 1 and setup["mode"] == "default" and setup["model"] in [m["id"] for m in setup["models"]])
    until(lambda: results())

    names = lambda s: [c["name"] for c in s.get("commands", [])]
    ok("and its skills", "pear" in names(setup) and "clear" not in names(setup))
    before = len(results())
    call(f"/api/sessions/{id}/prompt", {"id": str(uuid.uuid4()), "text": "/pear"})
    ok("the phone can run a skill in the editor's session", bool(until(lambda: len(results()) > before and "persimmon" in str(results()[-1].get("result")).lower())))

    quick, full = call(f"/api/usage?session={id}"), call(f"/api/usage?session={id}&details=1")
    ok("plan usage comes from the session", bool((quick or {}).get("usage")) and (len(quick["usage"]["limits"]) > 0 or bool(quick["usage"].get("note"))) and not quick["usage"].get("day") and "week" in full["usage"])
    ok("and stays out of the conversation", not any("rate_limits" in json.dumps(r) for r in rows if r["type"] == "control_response") and len(results()) == before + 1)
    ok("without a session too", [l["name"] for l in call("/api/usage")["usage"]["limits"]] == [l["name"] for l in quick["usage"]["limits"]] and len(sessions()) == 1)

    other = next(m for m in setup["models"] if m["id"] != setup["model"] and "high" in m["efforts"])
    done = call(f"/api/sessions/{id}/setup", {"model": other["id"], "effort": "low", "mode": "plan"})
    ok("phone changes model, effort and mode", (done.get("setup") or {}).get("model") == other["id"] and done["setup"]["effort"] == "low" and done["setup"]["mode"] == "plan")
    ok("the editor is told about the mode", bool(until(lambda: any(r.get("permissionMode") == "plan" for r in rows if r["type"] == "system"), 5)))
    applied = ask("e-get", {"subtype": "get_settings"})["response"]["applied"]
    ok("Claude really uses them", applied["effort"] == "low" and other["name"].split()[0].lower() in applied["model"])
    ok("permissions can't be switched off from a phone", call(f"/api/sessions/{id}/setup", {"mode": "bypassPermissions"}).get("status") == 400)
    ok("a made-up model is refused", call(f"/api/sessions/{id}/setup", {"model": "nope"}).get("status") == 400)

    ask("e-mode", {"subtype": "set_permission_mode", "mode": "acceptEdits"}); ask("e-model", {"subtype": "set_model", "model": "haiku"})
    haiku = next(m["id"] for m in setup["models"] if "Haiku" in m["name"])
    ok("phone follows changes made in the editor", bool(until(lambda: phone.setup()["mode"] == "acceptEdits" and phone.setup()["model"] == haiku, 5)))

    before = len(results())
    prompt("@agent-Explore read a.txt and tell me what it says")
    ok("phone sees an agent at work", bool(until(lambda: any(a["state"] == "working" for list in phone.agents() for a in list))) and bool(until(lambda: any(s["agents"] == 1 for s in sessions()), 5)))
    late = Phone(id); phones.append(late)
    ok("a phone that opens it now sees the agent too", bool(until(lambda: any(list for list in late.agents()), 5)))
    def allow():         # the agent sometimes looks for the file with a command that needs permission
        for a in call("/api/state")["approvals"]:
            if a["sessionId"] == id: call(f"/api/approvals/{a['id']}", {"allow": True})
    ok("and sees it finish", bool(until(lambda: allow() or phone.agents() and any(a["state"] == "done" and a["name"] == "Explore" for a in phone.agents()[-1]), 45)) and bool(until(lambda: all(s["agents"] == 0 for s in sessions()), 5)))
    until(lambda: len(results()) > before)
    ok("editor never sees Promptaway's own replies", not any("promptaway-" in json.dumps(r) for r in rows if r["type"] == "control_response"))

    # Sessions Promptaway runs itself.
    folder = session["path"]
    offered = call("/api/setup?folder=" + urllib.parse.quote(folder))
    ok("a new session can be set up first", len(offered["setup"]["models"]) > 1 and call("/api/setup?folder=/etc").get("status") == 403 and "pear" in names(offered["setup"]))
    ok("looking doesn't show up as a session", len(sessions()) == 1)
    new = call("/api/sessions", {"id": str(uuid.uuid4()), "folder": folder, "text": "/pear", "model": haiku, "mode": "plan"})["session"]
    mine = Phone(new); phones.append(mine)
    ok("it starts that way", bool(until(lambda: mine.setup().get("mode") == "plan" and mine.setup().get("model") == haiku, 10)))
    ok("and answers", bool(until(lambda: "persimmon" in json.dumps(call(f"/api/sessions/{new}/messages")["items"][-1:]).lower())))
    until(lambda: next(s for s in sessions() if s["id"] == new)["status"] == "idle")

    # After a restart nothing is running, but the choice stays and can still be changed.
    server.terminate(); server.wait()
    server = subprocess.Popen([BUILD + "/PromptawayChecks", "serve"], cwd=ROOT, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until(lambda: call("/api/state") is not None)
    mine = Phone(new); phones.append(mine)
    ok("a resting session keeps its settings", bool(until(lambda: mine.setup().get("mode") == "plan" and mine.setup().get("model") == haiku, 15)))
    changed = call(f"/api/sessions/{new}/setup", {"mode": "acceptEdits"})
    call(f"/api/sessions/{new}/prompt", {"id": str(uuid.uuid4()), "text": "Use the Write tool to create b.txt containing: hi"})
    ok("and takes a change into its next prompt", (changed.get("setup") or {}).get("mode") == "acceptEdits" and bool(until(lambda: os.path.exists(project + "/b.txt"), 40)))
finally:
    for phone in phones: phone.curl.kill()
    if editor.poll() is None: editor.stdin.close()
    if server.poll() is None: server.terminate()
    for process in (editor, server): process.wait(15)
    shutil.rmtree(work, ignore_errors=True)
print("All checks passed" if not failed else f"{failed} failed")
sys.exit(bool(failed))
