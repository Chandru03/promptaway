#!/usr/bin/env python3
"""Checks that photos, PDFs and CSV files from a phone reach Claude. Spends a little of your Claude plan.
Uses a stand-in editor, throwaway folders and its own copy of the server, so your sessions aren't touched."""
import json, os, shutil, struct, subprocess, sys, tempfile, threading, time, urllib.error, urllib.parse, urllib.request, uuid, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD, PORT = ROOT + "/.build/debug", "4593"
work = os.path.realpath(tempfile.mkdtemp(prefix="pa-files-", dir="/tmp"))
project, home = work + "/project", work + "/home"
os.makedirs(project + "/.claude")
json.dump({"model": "haiku"}, open(project + "/.claude/settings.json", "w"))
env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") and k != "AI_AGENT"} | {"PROMPTAWAY_HOME": home, "PROMPTAWAY_PORT": PORT}
failed, started = 0, time.time()

def ok(name, passed, detail=""):
    global failed
    failed += not passed
    print(f"{'ok     ' if passed else 'FAILED '} {name}  ({time.time() - started:.0f}s){'' if passed else '  ' + str(detail)[:300]}", flush=True)

def until(test, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        value = test()
        if value: return value
        time.sleep(0.1)

token = ""
def call(path, body=None, raw=None, **more):
    data = raw if raw is not None else None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", data, {"Content-Type": "application/octet-stream" if raw is not None else "application/json", "Authorization": f"Bearer {token}"} | more)
    try: return json.load(urllib.request.urlopen(request, timeout=20))
    except urllib.error.HTTPError as error: return {"status": error.code} | json.loads(error.read() or b"{}")
    except OSError: return None

def upload(name, data, id=None):
    id = id or str(uuid.uuid4())
    return id, call(f"/api/files/{id}?name={urllib.parse.quote(name)}", raw=data)

def png(r, g, b, size=64):
    rows = b"".join(b"\0" + bytes((r, g, b)) * size for _ in range(size))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")

def pdf(text, padding=0):
    """One page with a line of text, and something heavy that isn't shown."""
    draw = f"BT /F1 28 Tf 60 700 Td ({text}) Tj ET".encode()
    parts = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
             b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
             b"<< /Length %d >>\nstream\n" % len(draw) + draw + b"\nendstream", b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    if padding: parts.append(b"<< /Length %d >>\nstream\n" % padding + os.urandom(padding) + b"\nendstream")
    out, places = b"%PDF-1.4\n", []
    for n, part in enumerate(parts, 1): places.append(len(out)); out += b"%d 0 obj\n" % n + part + b"\nendobj\n"
    table = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(parts) + 1) + b"".join(b"%010d 00000 n \n" % p for p in places)
    return out + b"trailer << /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF" % (len(parts) + 1, table)

class Editor:
    """Does what the VS Code extension does: starts Claude through the wrapper and talks over pipes."""
    def __init__(self):
        self.process = subprocess.Popen([BUILD + "/PromptawayBridge", shutil.which("claude"), "--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
            "--permission-prompt-tool=stdio", "--permission-mode=default", "--include-partial-messages", "--replay-user-messages"],
            cwd=project, env=env | {"CLAUDE_CODE_ENTRYPOINT": "claude-vscode"}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.rows = []
        threading.Thread(target=lambda: [self.rows.append(json.loads(l)) for l in self.process.stdout], daemon=True).start()
        self.send({"type": "control_request", "request_id": "e-init", "request": {"subtype": "initialize", "hooks": {}}})
    def send(self, row): self.process.stdin.write(json.dumps(row) + "\n"); self.process.stdin.flush()
    def prompt(self, text): self.send({"type": "user", "uuid": str(uuid.uuid4()), "session_id": "", "parent_tool_use_id": None, "message": {"role": "user", "content": text}})

def sessions(): return [s for s in (call("/api/state") or {}).get("sessions", []) if s["path"].endswith(work.split("/")[-1] + "/project")]
def messages(id): return (call(f"/api/sessions/{id}/messages") or {}).get("items", [])
def said(id): return " ".join(i["text"] for i in messages(id) if i["kind"] == "assistant").lower()
def left(): return [f for f in os.listdir(home + "/files") if f.endswith(".json")] if os.path.exists(home + "/files") else []
def ask(where, text, files, **more): return call(where, {"id": str(uuid.uuid4()), "text": text, "files": files, **more})

server = subprocess.Popen([BUILD + "/PromptawayChecks", "serve"], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
code = server.stdout.readline().split()[1]
until(lambda: call("/api/state") is not None)
editor = Editor()
try:
    ok("a phone that isn't paired can't send files", upload("a.csv", b"a,b")[1].get("status") == 401)
    token = call("/api/pair", {"code": code, "name": "Test", "wantsToken": True})["token"]
    editor.prompt("Reply with only the word: walnut")
    session = until(lambda: next((s for s in sessions() if s["promptMode"] == "direct"), None))["id"]
    ok("the Mac says it takes files", call("/api/state").get("files") is True)

    photo, reply = upload("sky photo.png", png(20, 60, 230))
    ok("a photo is received", (reply.get("file") or {}).get("kind") == "photo", reply)
    ok("sending it again changes nothing", upload("other.png", png(1, 1, 1), photo)[1].get("file", {}).get("name") == "sky photo.png")
    ok("an Excel file is refused with a reason", upload("a.xlsx", b"PK\x03\x04\0\0")[1].get("status") == 415)
    ok("a prompt waits for its files", ask(f"/api/sessions/{session}/prompt", "x", [str(uuid.uuid4())]).get("status") == 410)
    ok("a web page can't send one", call(f"/api/files/{uuid.uuid4()}?name=a", raw=b"a", Origin="http://evil.example").get("status") == 403 and call(f"/api/files/{uuid.uuid4()}", {"a": 1}).get("status") == 403)

    # In the editor's session, through the bridge. The second prompt waits its turn on the Mac.
    until(lambda: any(r["type"] == "result" for r in editor.rows))
    costs, _ = upload("costs.csv", b"item,price\napples,41\npears,31\n")
    one = ask(f"/api/sessions/{session}/prompt", "What one colour fills this picture? One word. Then add up the prices in the table and give the total.", [photo, costs])
    ok("a photo and a CSV go into the editor's session", one == {"session": session}, one)
    heavy, reply = upload("report.pdf", pdf("The code word is PELICAN", 9_000_000))
    ok("a 9 MB PDF is received", (reply.get("file") or {}).get("size", 0) > 9_000_000, reply)
    two = ask(f"/api/sessions/{session}/prompt", "", [heavy])
    # Meanwhile, sessions of our own.
    small, _ = upload("letter.pdf", pdf("The secret animal is a WALRUS"))
    own = ask("/api/sessions", "Which animal does the PDF name? One word.", [small], folder=project).get("session")
    table, reply = upload("big table.csv", b"day,value\n" + b"".join(b"%d,%d\n" % (n, 777123 if n == 20000 else n % 9) for n in range(30000)))
    ok("a big table is kept beside the conversation", (reply.get("file") or {}).get("large") is True, reply)
    big = ask("/api/sessions", "In the attached table, which value belongs to day 20000? Use grep for the line starting with 20000, on the file's own path.", [table], folder=project).get("session")

    def allow():
        while server.poll() is None:
            for a in (call("/api/state") or {}).get("approvals", []):
                if a["sessionId"] == big: call(f"/api/approvals/{a['id']}", {"allow": True})
            time.sleep(0.3)
    threading.Thread(target=allow, daemon=True).start()

    ok("Claude sees the photo", bool(until(lambda: "blue" in said(session))), said(session))
    ok("and reads the CSV", bool(until(lambda: "72" in said(session))), said(session))
    ok("the editor shows both", any(r["type"] == "user" and r.get("isReplay") and "costs.csv" in json.dumps(r) and '"image"' in json.dumps(r) for r in editor.rows))
    ok("a waiting 9 MB PDF without any words arrives too", two == {"session": session} and bool(until(lambda: "pelican" in said(session))), said(session))
    ok("a new session starts with a PDF", bool(until(lambda: "walrus" in said(own))), own and said(own))
    ok("Claude finds a line in the big table", bool(until(lambda: "777123" in said(big).replace(",", ""))), big and said(big))
    notes = [i["text"] for i in messages(session) if i["kind"] == "note"]
    ok("the chat names what was attached", {"Image attached", "costs.csv attached", "report.pdf attached"} <= set(notes) and any("big table.csv attached" == i["text"] for i in messages(big)), notes)
    ok("the Mac keeps only the big table", len(left()) == 1 and left()[0].lower().startswith(table.lower()), left())
finally:
    server.terminate(); editor.process.terminate(); server.wait()
    shutil.rmtree(work, ignore_errors=True)
print("All checks passed" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
