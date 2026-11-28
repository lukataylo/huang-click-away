"""Records the Click Away demo: a person enters two supplier invoices from email into a legacy
Windows VM, Click Away notices the routine and offers to take over, and an H agent finishes the batch.

Plays the person with scripted mouse and keyboard, captures the screen, and writes the timings of
each beat to marks.json for the edit. Run from the project root with the app already running:

    sidecar/.venv/bin/python video/record_demo.py
"""
import json
import os
import signal
import subprocess
import sys
import time
import urllib.request

import pyautogui
import Quartz

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "video", "work")
B = "http://127.0.0.1:48765"
pyautogui.PAUSE = 0.12


def get(path):
    return json.loads(urllib.request.urlopen(B + path, timeout=5).read())


def post(path, body):
    request = urllib.request.Request(B + path, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(request, timeout=10).read()


def windows(owner, layer=None):
    found = []
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
        if w.get("kCGWindowOwnerName") == owner and (layer is None or w.get("kCGWindowLayer") == layer):
            b = w["kCGWindowBounds"]
            found.append((w.get("kCGWindowName") or "", b["X"], b["Y"], b["Width"], b["Height"]))
    return found


def under(x, y):
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly | Quartz.kCGWindowListExcludeDesktopElements, 0):
        b = w["kCGWindowBounds"]
        if w.get("kCGWindowLayer") == 0 and b["X"] <= x <= b["X"] + b["Width"] and b["Y"] <= y <= b["Y"] + b["Height"]:
            return w.get("kCGWindowName") or ""
    return ""


def chrome(script):
    subprocess.run(["osascript", "-e", 'tell application "Google Chrome"', *sum((["-e", line] for line in script), []), "-e", "end tell"], capture_output=True)


def origin(prefix):
    for name, x, y, _, _ in windows("Google Chrome", 0):
        if name.startswith(prefix):
            return x, y
    sys.exit("Missing window: " + prefix)


def click(x, y, expect, move=0.45):
    """Move like a person, then click, but only if the intended window really is under the pointer."""
    # Bring the window forward first: a first click on a background window only activates it.
    chrome([f'set index of (first window whose title starts with "{expect}") to 1'])
    pyautogui.moveTo(x, y, duration=move)
    here = under(x, y)
    if not here.startswith(expect):
        sys.exit(f"Stopped: expected {expect!r} under the pointer but found {here!r}. Nothing was clicked.")
    pyautogui.click()


def titles():
    return [name for name, *_ in windows("Google Chrome", 0) if name.startswith(("Mail — Supplier", "WinXP"))]


marks = {}
start = None


def stop_recording():
    """ffmpeg finishes and saves the file when it reads q."""
    try:
        recorder.stdin.write(b"q")
        recorder.stdin.flush()
        recorder.wait(timeout=30)
    except Exception:
        recorder.terminate()


def mark(name):
    marks[name] = round(time.time() - start, 2)
    print(f"{marks[name]:7.2f}s  {name}", flush=True)


# -- stage: fresh pages, in front
for prefix in ("Mail — Supplier", "WinXP"):
    chrome([f'tell active tab of (first window whose title starts with "{prefix}") to reload'])
time.sleep(1.5)
chrome(['set index of (first window whose title starts with "Stage") to 1', 'set index of (first window whose title starts with "Mail — Supplier") to 1',
        'set index of (first window whose title starts with "WinXP") to 1', "activate"])
time.sleep(1.0)
print("stage:", titles())
shelf = windows("ClickAway", 101)
if not shelf:
    sys.exit("Open the Click Away shelf first (click its menu bar icon).")
_, SX, SY, SW, SH = shelf[0]
mx, my = origin("Mail — Supplier")
vx, vy = origin("WinXP")
pyautogui.moveTo(900, 560, duration=0.2)

recorder = subprocess.Popen(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "avfoundation", "-framerate", "30", "-capture_cursor", "1",
                             "-pixel_format", "bgr0", "-i", "4:none", "-vf", "scale=1920:-2", "-c:v", "libx264", "-preset", "ultrafast", "-crf", "18",
                             "-pix_fmt", "yuv420p", os.path.join(WORK, "raw.mp4")], stdin=subprocess.PIPE)
time.sleep(1.8)
start = time.time()
mark("start")
time.sleep(1.6)

# -- beat 1: the person turns the eye on and works as usual
pyautogui.moveTo(SX + SW - 50, SY + 40, duration=0.8)
pyautogui.click()
mark("watch_on")
time.sleep(1.6)
invoices = [(112, ["Throne Supply Co", "INV-88421", "24 Nov 2026", "2490.00", "5010"], True),
            (193, ["Brightwave Cleaning", "INV-0312", "25 Nov 2026", "318.50", "6120"], False)]
for index, (mail_y, fields, mark_entered) in enumerate(invoices):
    click(mx + 93, my + mail_y, "Mail — Supplier")
    mark(f"email_{index + 1}")
    time.sleep(1.3)
    click(vx + 329, vy + 192, "WinXP")
    time.sleep(0.3)
    for position, value in enumerate(fields):
        pyautogui.write(value, interval=0.045)
        if position < 4:
            pyautogui.press("tab")
        time.sleep(0.18)
    time.sleep(0.4)
    click(vx + 277, vy + 374, "WinXP", move=0.35)
    mark(f"posted_{index + 1}")
    time.sleep(1.0)
    if mark_entered:
        click(mx + 318, my + 478, "Mail — Supplier")
        time.sleep(0.9)

# -- beat 2: it notices, and offers
deadline = time.time() + 15
while time.time() < deadline and not (get("/health").get("watch") or {}).get("suggest"):
    time.sleep(0.3)
if not (get("/health").get("watch") or {}).get("suggest"):
    stop_recording()
    sys.exit("No takeover offer appeared: " + str(get("/health").get("watch")))
time.sleep(1.2)
mark("offer")
time.sleep(3.2)
shelf_now = windows("ClickAway", 101)[0]
known = {s["id"] for s in get("/sessions")["sessions"]}
pyautogui.moveTo(shelf_now[1] + shelf_now[3] - 64, shelf_now[2] + shelf_now[4] - 53, duration=0.9)   # the Take over button
time.sleep(0.5)
pyautogui.click()
mark("take_over")
pyautogui.moveTo(1180, 1040, duration=0.6)   # get the pointer out of the agent's way

# -- beat 3: a new agent is written and takes over
run = None
deadline = time.time() + 90
while time.time() < deadline and not run:
    time.sleep(0.5)
    fresh = [s for s in get("/sessions")["sessions"] if s["id"] not in known]
    run = fresh[0]["id"] if fresh else None
if not run:
    stop_recording()
    sys.exit("The new agent did not start.")
mark("agent_started")
seen, steps = 0, []
deadline = time.time() + 330
while time.time() < deadline:
    time.sleep(1.5)
    batch = get(f"/sessions/{run}/events?from={seen}&wait=1")
    for event in batch["events"]:
        stamp = round(time.time() - start, 2)
        steps.append({"t": stamp, "kind": event["kind"], "text": event["text"][:140]})
        print(f"{stamp:7.2f}s  {event['kind']}: {event['text'][:110]}", flush=True)
        if event["kind"] in ("approval", "question"):
            marks.setdefault("approval", stamp)
            time.sleep(3.5)   # leave the request on screen long enough to read
            post(f"/sessions/{run}/reply", {"call_id": event["call_id"], "text": "approved" if event["kind"] == "approval" else "Use exactly what the email says."})
            marks.setdefault("approved", round(time.time() - start, 2))
    seen = batch["next"]
    if batch["done"]:
        break
mark("agent_done")
time.sleep(4.0)
mark("end")
stop_recording()
print("after:", titles())
json.dump({"marks": marks, "steps": steps, "titles": titles()}, open(os.path.join(WORK, "marks.json"), "w"), indent=1)
