#!/usr/bin/env python3
"""Tests the real server with the real `claude`, using a throwaway folder and short prompts.

Uses a little of your Claude plan. Run `swift build` first.
"""
import http.client, json, os, shutil, subprocess, sys, tempfile, threading, time, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = 4599
work = os.path.realpath(tempfile.mkdtemp(prefix="promptaway-it-"))
project = os.path.join(work, "project"); os.mkdir(project)
os.mkdir(os.path.join(project, ".claude"))
json.dump({"model": "haiku"}, open(os.path.join(project, ".claude", "settings.json"), "w"))
clean = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") and k != "AI_AGENT"}
failed = []

def check(name, ok, extra=""):
    print(("ok      " if ok else "FAILED  ") + name + ("" if ok else f"  {extra}"), flush=True)
    if not ok: failed.append(name)

def start():
    p = subprocess.Popen([os.path.join(ROOT, ".build/debug/PromptawayChecks"), "serve"], cwd=ROOT, stdout=subprocess.PIPE, text=True,
                         env={**clean, "PROMPTAWAY_HOME": os.path.join(work, "home"), "PROMPTAWAY_PORT": str(PORT)})
    codes = [p.stdout.readline().split()[1] for _ in range(2)]
    wait(lambda: api("GET", "/api/state", auth=False)[0] == 401, 10)
    return p, codes

def api(method, path, body=None, auth=True, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=20)
    h = {"Content-Type": "application/json", **({"Cookie": cookie} if auth else {}), **(headers or {})}
    try:
        c.request(method, path, None if body is None else json.dumps(body), h)
        r = c.getresponse(); data = r.read()
        api.headers = r.headers
        return r.status, json.loads(data) if "json" in (r.headers["Content-Type"] or "") else data
    except OSError as e: return 0, str(e)
    finally: c.close()

def wait(test, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        value = test()
        if value: return value
        time.sleep(0.25)

state = lambda: api("GET", "/api/state")[1]
find = lambda sid: next((s for s in state()["sessions"] if s["id"] == sid), None)
ask = lambda sid: next((a for a in state()["approvals"] if a["sessionId"] == sid), None)
texts = lambda sid, kind="assistant": " ".join(i["text"] for i in api("GET", f"/api/sessions/{sid}/messages")[1]["items"] if i["kind"] == kind)
receipt = lambda: uuid.uuid4().hex
cookie = ""

class Original:
    """Stands in for a session the person has open in an editor."""
    def __init__(self):
        self.p = subprocess.Popen(["claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
                                  cwd=project, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=clean)
        self.id = None
        self.say("Remember the word MANGO. Reply with only: ok")
    def say(self, text):
        self.p.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": text}}) + "\n"); self.p.stdin.flush()
        for line in self.p.stdout:
            e = json.loads(line); self.id = e.get("session_id", self.id)
            if e["type"] == "result": return e.get("result")

server, codes = start()
original = None
try:
    # Pairing and refusals
    check("unpaired phone is refused", api("GET", "/api/state", auth=False)[0] == 401)
    check("wrong code is refused", api("POST", "/api/pair", {"code": "nope"}, auth=False)[0] == 403)
    status, _ = api("POST", "/api/pair", {"code": codes[0], "name": "Test phone"}, auth=False)
    cookie = (api.headers["Set-Cookie"] or "").split(";")[0]
    check("pairing works", status == 200 and "HttpOnly" in api.headers["Set-Cookie"])
    check("used code is refused", api("POST", "/api/pair", {"code": codes[0]}, auth=False)[0] == 403)
    check("other hostnames are refused", api("GET", "/api/state", headers={"Host": "evil.example"})[0] == 403)
    check("other sites can't post", api("POST", "/api/sessions", {}, headers={"Origin": "http://evil.example"})[0] == 403)
    check("plain form posts are refused", api("POST", "/api/sessions", {}, headers={"Content-Type": "text/plain"})[0] == 403)
    check("files outside the web folder are refused", api("GET", "/../Package.swift")[0] == 404 and api("GET", "/%2e%2e%2fPackage.swift")[0] == 404)
    check("phone page is served", b"<title>Promptaway" in api("GET", "/", auth=False)[1])

    original = Original()
    row = wait(lambda: (find(original.id) or {}).get("status") == "idle" and find(original.id), 30)
    check("open session is listed", bool(row) and row["promptMode"] == "copy", row)
    check("its messages are readable", "MANGO" in texts(original.id, "user"))

    # Live updates
    events = []
    def listen(sid):
        c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=100)
        c.request("GET", f"/api/events?session={sid}", headers={"Cookie": cookie}); r = c.getresponse()
        try:
            while True:
                line = r.readline()
                if not line: break
                if line.startswith(b"data: "): events.append(json.loads(line[6:]))
        except OSError: pass

    # Continue in a copy, with an approval
    first = receipt()
    check("a copy is never made without asking", api("POST", f"/api/sessions/{original.id}/prompt", {"id": receipt(), "text": "hi"})[0] == 409)
    status, body = api("POST", f"/api/sessions/{original.id}/prompt", {"id": first, "copy": True, "text": "What word did I ask you to remember? Then use Bash to run exactly: touch allowed.txt"})
    copy = body.get("session")
    check("prompt continues in a copy", status == 200 and copy and copy != original.id, body)
    threading.Thread(target=listen, args=(copy,), daemon=True).start()
    wait(lambda: events, 5)
    check("repeating a prompt doesn't send it twice", api("POST", f"/api/sessions/{original.id}/prompt", {"id": first, "text": "again"})[1].get("session") == copy)
    a = wait(lambda: ask(copy))
    check("approval reaches the phone", bool(a) and a["tool"] == "Bash" and "touch allowed.txt" in a["detail"], a)
    check("session shows it needs you", find(copy)["status"] == "needsYou")
    check("nothing ran before approval", not os.path.exists(project + "/allowed.txt"))
    api("POST", f"/api/approvals/{a['id']}", {"allow": True})
    check("answering twice is refused", api("POST", f"/api/approvals/{a['id']}", {"allow": True})[0] == 409)
    check("turn finishes", bool(wait(lambda: find(copy)["status"] == "idle")))
    check("approved command ran", os.path.exists(project + "/allowed.txt"))
    check("copy kept the context", "MANGO" in texts(copy).upper())
    check("original is unchanged", "allowed.txt" not in texts(original.id, "user") and find(original.id)["status"] == "idle")
    kinds = {e["type"] for e in events}
    check("live updates arrived", {"state", "items", "draft"} <= kinds, kinds)

    # Deny, then question, then stop, in the same session
    api("POST", f"/api/sessions/{copy}/prompt", {"id": receipt(), "text": "Use Bash to run exactly: touch denied.txt"})
    a = wait(lambda: ask(copy)); api("POST", f"/api/approvals/{a['id']}", {"allow": False})
    wait(lambda: find(copy)["status"] == "idle")
    check("denied command didn't run", not os.path.exists(project + "/denied.txt"))

    api("POST", f"/api/sessions/{copy}/prompt", {"id": receipt(), "text": "Use the AskUserQuestion tool to ask me: tea or coffee? Then reply with only my answer."})
    a = wait(lambda: ask(copy))
    check("question reaches the phone", bool(a and a.get("questions")), a)
    check("empty answer is refused", api("POST", f"/api/approvals/{a['id']}", {"allow": True})[0] == 400)
    q = a["questions"][0]
    api("POST", f"/api/approvals/{a['id']}", {"allow": True, "answers": {q["question"]: q["options"][1]["label"]}})
    wait(lambda: find(copy)["status"] == "idle")
    check("answer reaches Claude", q["options"][1]["label"].lower() in texts(copy).lower())

    api("POST", f"/api/sessions/{copy}/prompt", {"id": receipt(), "text": "Use Bash to run exactly: touch stopped.txt"})
    wait(lambda: ask(copy)); check("stop is accepted", api("POST", f"/api/sessions/{copy}/stop", {})[0] == 200)
    check("stop ends the turn", bool(wait(lambda: find(copy)["status"] == "idle", 20)) and not ask(copy) and not os.path.exists(project + "/stopped.txt"))
    check("stopping isn't shown as an error", not find(copy).get("error"), find(copy))

    # New session, only in a known folder
    check("unknown folders are refused", api("POST", "/api/sessions", {"id": receipt(), "folder": "/etc", "text": "hi"})[0] == 403)
    status, body = api("POST", "/api/sessions", {"id": receipt(), "folder": project, "text": "Reply with only: hello"})
    check("new session starts", status == 200 and bool(wait(lambda: "hello" in texts(body["session"]).lower())), body)

    # Restart: pairing, sessions and context survive
    server.terminate(); server.wait(10)
    check("no Claude process is left behind", bool(wait(lambda: subprocess.run(["pgrep", "-f", copy], capture_output=True).returncode != 0, 8)))
    server, _ = start()
    check("phone stays paired after a restart", api("GET", "/api/state")[0] == 200)
    check("copy is still listed", bool(find(copy)))
    status, body = api("POST", f"/api/sessions/{copy}/prompt", {"id": receipt(), "text": "Once more, which fruit word? Reply with only the word."})
    check("copy continues after a restart", body.get("session") == copy and bool(wait(lambda: find(copy)["status"] == "idle" and texts(copy).upper().rstrip(". *").endswith("MANGO"))), body)
finally:
    server.terminate()
    if original:
        original.p.stdin.close()
        try: original.p.wait(10)
        except subprocess.TimeoutExpired: original.p.kill()       # it has nothing left to do, but newer versions don't always close by themselves
    shutil.rmtree(work, ignore_errors=True)
print("All integration checks passed" if not failed else f"{len(failed)} failed: {failed}")
sys.exit(bool(failed))
