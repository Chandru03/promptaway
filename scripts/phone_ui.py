#!/usr/bin/env python3
"""Drives the phone page in mobile WebKit with the real server and the real `claude`, including an outage.

Needs `pip install playwright && playwright install webkit`, and `swift build` first.
Screenshots go to dist/phone. They can include titles of your own open sessions, so never commit them.
"""
import os,subprocess,json,time,tempfile,shutil,signal
from playwright.sync_api import sync_playwright
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); S=R+"/dist/phone"; os.makedirs(S,exist_ok=True)
work=os.path.realpath(tempfile.mkdtemp(prefix="pa-ui-")); proj=work+"/weather-app"; os.makedirs(proj+"/.claude")
json.dump({"model":"haiku"},open(proj+"/.claude/settings.json","w"))
clean={k:v for k,v in os.environ.items() if not k.startswith("CLAUDE") and k!="AI_AGENT"}
def serve():
    p=subprocess.Popen([R+"/.build/debug/PromptawayChecks","serve"],cwd=R,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,env={**clean,"PROMPTAWAY_HOME":work+"/home","PROMPTAWAY_PORT":"4598"})
    return p,p.stdout.readline().split()[1]
orig=subprocess.Popen(["claude","-p","--input-format","stream-json","--output-format","stream-json","--verbose","--name","Weather app cleanup"],cwd=proj,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,env=clean)
orig.stdin.write(json.dumps({"type":"user","message":{"role":"user","content":"Without using tools, reply with a short markdown demo: one sentence with **bold** and `code`, a 3 item list, a 2x2 table, and a 3 line swift code block."}})+"\n"); orig.stdin.flush()
sid=None
for l in orig.stdout:
    e=json.loads(l); sid=e.get("session_id",sid)
    if e["type"]=="result": break
srv,code=serve(); base="http://127.0.0.1:4598"
try:
  with sync_playwright() as p:
    b=p.webkit.launch(); c=b.new_context(**p.devices["iPhone 15"]); g=c.new_page()
    logs=[]; g.on("console",lambda m:logs.append(m.text) if m.type=="error" else None); g.on("pageerror",lambda e:logs.append("PAGEERROR "+str(e)))
    for _ in range(40):
        try: g.goto(f"{base}/pair#pair={code}"); break
        except Exception: time.sleep(.25)
    g.get_by_role("button",name="Pair phone").wait_for(); g.screenshot(path=S+"/1-pair.png"); g.get_by_role("button",name="Pair phone").click()
    row=g.locator(".row",has_text="weather-app").first; row.wait_for(timeout=20000); g.screenshot(path=S+"/2-home.png")
    print("rows",g.locator(".row").count()); row.click(); g.locator(".claude table").wait_for(); g.wait_for_timeout(300); g.screenshot(path=S+"/3-chat.png")
    print("no text field before moving",not g.locator(".field").is_visible()); g.screenshot(path=S+"/3b-move.png")
    g.get_by_role("button",name="Continue on this phone").click(); g.locator(".field").wait_for(timeout=15000)
    box=g.get_by_label("Prompt",exact=True); box.fill("Use Bash to run exactly: echo hello > greeting.txt"); g.get_by_label("Send prompt").click()
    g.locator(".ask").wait_for(timeout=40000); g.wait_for_timeout(500); g.screenshot(path=S+"/4-ask.png")
    g.get_by_role("button",name="Allow once").click(); g.locator("#halt").wait_for(state="hidden",timeout=40000)
    print("file",os.path.exists(proj+"/greeting.txt"),"one user bubble:",g.locator(".me",has_text="greeting.txt").count()); g.wait_for_timeout(300); g.screenshot(path=S+"/5-done.png")
    # Prompts written while Claude works
    box.fill("Without tools, write a 500 word story about a lighthouse"); g.get_by_label("Send prompt").click(); g.locator("#halt").wait_for(timeout=20000)
    for word in ("mango","guava"): box.fill("Reply with only the word: "+word); g.get_by_label("Queue prompt").click(); g.locator(".unsent",has_text=word).get_by_text("Waiting for Claude").wait_for(timeout=8000)
    g.screenshot(path=S+"/5b-queue.png"); g.locator(".unsent",has_text="guava").get_by_role("button",name="Remove").click(); g.locator(".unsent",has_text="guava").wait_for(state="detached",timeout=8000)
    g.get_by_label("Send waiting prompt now").click(); g.locator(".claude",has_text="mango").wait_for(timeout=20000); g.locator("#halt").wait_for(state="hidden",timeout=20000); print("pushed through, guava gone:",g.locator(".me",has_text="guava").count()==0,"mango bubbles",g.locator(".me",has_text="mango").count())
    # Mac disappears, prompt is queued, Mac returns
    srv.send_signal(signal.SIGKILL); srv.wait(); g.locator("#banner").wait_for(timeout=10000)
    box.fill("Reply with only the word: pineapple"); g.get_by_label("Send prompt").click(); g.wait_for_timeout(700); g.screenshot(path=S+"/6-offline.png")
    t=time.time(); srv,_=serve(); g.locator("#banner").wait_for(state="hidden",timeout=30000); print("reconnected after %.1fs"%(time.time()-t))
    g.locator(".claude",has_text="pineapple").wait_for(timeout=40000); print("queued prompt answered; bubbles",g.locator(".me",has_text="pineapple").count())
    g.screenshot(path=S+"/7-back.png"); print("overflow",g.evaluate("document.documentElement.scrollWidth>innerWidth"))
    d=b.new_context(**{**p.devices["iPhone 15"],"color_scheme":"dark"},storage_state=c.storage_state()).new_page(); d.goto(base); d.locator(".row").first.wait_for(); d.screenshot(path=S+"/8-dark.png")
    d.get_by_role("button",name="New session").click(); d.wait_for_timeout(500); d.screenshot(path=S+"/9-new.png")
    print("errors",[l for l in logs if not any(x in l for x in ("Could not connect","Failed to load","interactive-widget","apply a stylesheet"))][:6]); b.close()
finally:
    srv.terminate(); orig.stdin.close(); orig.wait(10); shutil.rmtree(work,ignore_errors=True)
