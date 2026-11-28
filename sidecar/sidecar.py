"""Click Away agent runner.

A small localhost server between the menu bar app and the H Agents API. The app posts
"run this agent on this window"; this process starts the H session, drives the desktop
through the SDK's local bridge, and streams plain-language progress back to the app.

Run with CLICKAWAY_MOCK=1 (or without HAI_API_KEY) to get scripted sessions for UI work.
"""
import json
import os
import queue
import threading
import time
import traceback
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent.parent
PORT = int(os.environ.get("CLICKAWAY_PORT", "48765"))


def load_env():
    for name in (".env.local", ".env"):
        path = ROOT / name
        if not path.exists():
            continue
        for line in path.read_text().splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


load_env()
MOCK = os.environ.get("CLICKAWAY_MOCK") == "1" or not os.environ.get("HAI_API_KEY")
DESKTOP_MODEL = os.environ.get("CLICKAWAY_DESKTOP_MODEL", "")
CLOUD_AGENT = os.environ.get("CLICKAWAY_CLOUD_AGENT", "h/web-surfer-flash")

# The case file: what each specialist found or changed, shared with every agent that runs next.
CASE = []
CASE_LOCK = threading.Lock()


def case_add(agent, window, text):
    with CASE_LOCK:
        CASE.append({"agent": agent, "window": window, "text": short(text, 600), "at": time.strftime("%H:%M")})
        del CASE[:-20]


def case_text():
    with CASE_LOCK:
        return "\n".join(f"- [{n['at']}] {n['agent']} in {n['window']}: {n['text']}" for n in CASE)


# H allows one agent to drive a machine at a time, so desktop runs take turns.
desktop_turn = threading.Lock()
_client = None
_client_lock = threading.Lock()


def client():
    global _client
    with _client_lock:
        if _client is None:
            from hai_agents import Client
            _client = Client()
        return _client


def as_dict(value):
    if isinstance(value, dict):
        return value
    for name in ("model_dump", "dict"):
        fn = getattr(value, name, None)
        if callable(fn):
            try:
                return fn()
            except Exception:
                pass
    return getattr(value, "__dict__", {}) or {}


def short(text, limit=140):
    text = " ".join(str(text or "").split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


ACTION_LABELS = {
    "click_desktop": "Click", "double_click_desktop": "Double-click", "write_at_desktop": "Type",
    "write_desktop": "Type", "hotkey_desktop": "Press", "scroll_desktop": "Scroll", "move_to_desktop": "Hover",
    "drag_and_drop": "Drag", "zoom_desktop": "Look closer", "wait_desktop": "Wait",
}


def describe_action(req):
    req = as_dict(req)
    name = req.get("tool_name") or ""
    args = as_dict(req.get("args") or {})
    if name in ("ask_user", "request_approval", "save_to_case") or "answer" in name:
        return None
    label = ACTION_LABELS.get(name) or name.replace("_", " ").strip().capitalize() or "Act"
    detail = ""
    for key in ("text", "content", "keys", "key", "element", "target", "description", "url", "query", "direction"):
        if args.get(key):
            value = args[key]
            detail = "+".join(map(str, value)) if isinstance(value, (list, tuple)) else str(value)
            break
    return short(f"{label} “{detail}”" if detail else label, 90)


class Run:
    def __init__(self, spec):
        self.id = uuid.uuid4().hex[:12]
        self.spec = spec
        self.events = []
        self.cond = threading.Condition()
        self.done = False
        self.cancelled = False
        self.handle = None
        self.replies = {}
        self.last_poll = time.time()
        self.thread = threading.Thread(target=self.main, daemon=True)

    # -- events to the app
    def emit(self, kind, text="", call_id=""):
        with self.cond:
            self.events.append({"kind": kind, "text": text, "call_id": call_id})
            self.cond.notify_all()

    def finish(self):
        with self.cond:
            self.done = True
            self.cond.notify_all()

    def read(self, start, wait):
        deadline = time.time() + wait
        self.last_poll = deadline
        with self.cond:
            while len(self.events) <= start and not self.done:
                remaining = deadline - time.time()
                if remaining <= 0:
                    break
                self.cond.wait(remaining)
            batch = self.events[start:]
            return {"events": batch, "next": start + len(batch), "done": self.done and start + len(batch) >= len(self.events)}

    # -- human in the loop
    def wait_reply(self, kind, text):
        call_id = uuid.uuid4().hex[:8]
        box = queue.Queue()
        self.replies[call_id] = box
        self.emit(kind, text, call_id)
        while True:
            if self.cancelled:
                return "The user stopped the task. Stop now."
            try:
                answer = box.get(timeout=0.5)
                self.emit("resolved", "", call_id)
                return answer
            except queue.Empty:
                continue

    def tools(self):
        run = self

        def ask_user(question: str) -> str:
            """Ask the human support agent a question when information you need is missing or ambiguous. Returns their answer."""
            return run.wait_reply("question", question)

        def request_approval(action: str) -> str:
            """Ask the human for approval BEFORE any change that is hard to undo or reaches a customer: submit, send, save, delete, merge, refund, unlock, reset, cancel. Describe exactly what will happen. Returns 'approved' or 'denied' with a reason."""
            return run.wait_reply("approval", action)

        def save_to_case(note: str) -> str:
            """Save a short factual note to the shared case file so the other specialists can use it: customer identity, what you found, what you changed, reference codes."""
            run.note(note)
            return "saved"

        return [ask_user, request_approval, save_to_case]

    def note(self, text):
        w = self.spec.get("window", {})
        case_add(self.spec.get("name", "Agent"), w.get("app", "a window"), text)
        self.emit("step", "Saved to case file: " + short(text, 90))

    # -- prompt
    def instructions(self):
        s, w = self.spec, self.spec.get("window", {})
        lines = [s.get("skill", "").strip(), ""]
        where = f"{w.get('app', 'an application')}" + (f", titled “{w.get('title')}”" if w.get("title") else "")
        if s.get("backend") == "cloud":
            lines.append(f"Context: the user dropped you on a window of {where}." + (f" It shows {w['url']}." if w.get("url") else ""))
            lines.append("You work in your own cloud browser, not on the user's machine.")
        else:
            sw, sh = max(1.0, float(w.get("screen_w", 1))), max(1.0, float(w.get("screen_h", 1)))
            x0, y0 = float(w.get("x", 0)) / sw * 100, float(w.get("y", 0)) / sh * 100
            x1, y1 = (float(w.get("x", 0)) + float(w.get("w", sw))) / sw * 100, (float(w.get("y", 0)) + float(w.get("h", sh))) / sh * 100
            lines += [
                f"Scope: you were dropped on one window of {where}." + (f" It shows {w['url']}." if w.get("url") else ""),
                f"That window spans about {x0:.0f}%–{x1:.0f}% of the screen width and {y0:.0f}%–{y1:.0f}% of its height, measured from the top-left.",
                "Work ONLY inside that window. Do not open, switch to or close other applications or windows.",
                "A small floating panel and robot icon labelled Click Away may sit next to the window: that is your own status display, never click it.",
                "If the window does not contain what the task needs, call ask_user instead of going elsewhere.",
            ]
        notes = case_text()
        lines.append("Case file (facts from your teammates on this case; trust it over guesses):\n" + notes if notes else "Case file: empty so far.")
        lines.append("Always call request_approval before irreversible or customer-facing changes. Use ask_user when you need missing information.")
        return "\n".join(lines)

    def agent(self):
        s, w = self.spec, self.spec.get("window", {})
        if s.get("backend") == "cloud":
            env = {"id": "browser", "kind": "web"}
            if w.get("url"):
                env["start_url"] = w["url"]
        else:
            env = {"id": "this-mac", "kind": "desktop", "mode": {"type": "visual", "settle_s": 0.3}, "screenshot_max_width": 1280}
        agent = {"name": f"clickaway-{s.get('agent_id', 'agent')}", "description": f"{s.get('name', 'Agent')} support agent",
                 "instructions": self.instructions(), "environments": [env]}
        if s.get("backend") != "cloud" and DESKTOP_MODEL:
            agent["model"] = DESKTOP_MODEL
        return agent

    # -- lifecycle
    def main(self):
        desktop = self.spec.get("backend") != "cloud"
        held = False
        try:
            if desktop:
                if not desktop_turn.acquire(blocking=False):
                    self.emit("status", "Queued · another agent is using this Mac")
                    while not desktop_turn.acquire(timeout=0.5):
                        if self.cancelled:
                            return
                held = True
            if self.cancelled:
                return
            self.emit("status", "Starting")
            (self.run_mock if MOCK else self.run_live)()
        except Exception as error:  # surfaced on the card, never a silent stop
            traceback.print_exc()
            if not self.cancelled:
                self.emit("error", short(f"{type(error).__name__}: {error}", 300))
        finally:
            if held:
                desktop_turn.release()
            if self.cancelled:
                self.emit("status", "Stopped")
            self.finish()

    def run_live(self):
        tools = self.tools()
        self.handle = client().start_session(agent=self.agent(), messages=self.spec.get("task", ""), tools=tools)
        self.emit("status", "Working")
        for event in self.handle.stream(tools=tools):
            if self.cancelled:
                break
            self.translate(as_dict(event))
        if self.cancelled:
            return
        result = self.handle.wait_for_completion()
        status = str(getattr(result, "status", "") or "")
        answer = getattr(result, "answer", None)
        if answer:
            self.note("Result: " + (answer if isinstance(answer, str) else json.dumps(answer, default=str)))
            self.emit("answer", answer if isinstance(answer, str) else json.dumps(answer, indent=2, default=str))
        finished = "complete" in status or "idle" in status
        if not answer and not finished:
            self.emit("error", f"The session ended as {status or 'unknown'} without an answer.")
        self.emit("status", "Done" if finished or answer else status.replace("_", " ").capitalize() or "Done")

    def translate(self, event):
        kind, data = event.get("type"), as_dict(event.get("data") or {})
        if kind == "AgentEvent":
            step = data.get("kind")
            if step == "policy_event":
                actions = [a for a in (describe_action(r) for r in data.get("tool_reqs") or []) if a]
                thought = short(data.get("content") or data.get("reasoning_content") or "", 120)
                text = " · ".join(actions) if actions else thought
                if text:
                    self.emit("step", text)
            elif step == "error_event":
                self.emit("step", "Retrying: " + short(data.get("error"), 100))
        elif kind == "AgentRunStatusChangeEvent":
            self.emit("status", str(data.get("status", "")).capitalize())
        elif kind == "ToolApprovalRequestedEvent":
            request = as_dict(data.get("request") or {})
            call = as_dict(request.get("tool_req") or request)
            self.emit("approval", describe_action(call) or "Run a held action", "h:" + str(call.get("id", "")))
        elif kind == "AgentErrorEvent":
            self.emit("error", short(data.get("error"), 300))

    def run_mock(self):
        name, task = self.spec.get("name", "Agent"), self.spec.get("task", "")
        self.emit("status", "Working")
        script = ["Look at the window", "Click “Search”", f"Type “{short(task, 40)}”", "Open the matching record", "Check its current state"]
        for line in script:
            if self.sleep(1.1):
                return
            self.emit("step", line)
        verdict = self.wait_reply("approval", f"Apply the fix for: {short(task, 80)}")
        if self.cancelled:
            return
        if not verdict.startswith("approved"):
            self.emit("answer", "Stopped before changing anything, as you asked.")
            self.emit("status", "Done")
            return
        for line in ("Click “Save”", "Confirm the change went through"):
            if self.sleep(1.1):
                return
            self.emit("step", line)
        self.emit("answer", f"**{name} finished (demo mode).** Task: {task}\n\nNo real actions were taken because no H API key is set.")
        self.emit("status", "Done")

    def sleep(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if self.cancelled:
                return True
            time.sleep(0.1)
        return False

    # -- controls from the app
    def control(self, action, body):
        handle = self.handle
        if action == "reply":
            call_id, text = body.get("call_id", ""), body.get("text", "")
            if call_id.startswith("h:") and handle:
                (handle.approve(call_id[2:]) if text.startswith("approved") else handle.deny(call_id[2:], text))
                self.emit("resolved", "", call_id)
            elif call_id in self.replies:
                self.replies[call_id].put(text)
        elif action == "message" and handle:
            handle.send_message(body.get("text", ""))
            self.emit("step", "You: " + short(body.get("text"), 100))
        elif action == "pause" and handle:
            handle.pause()
        elif action == "resume" and handle:
            handle.resume()
        elif action == "cancel":
            self.cancelled = True
            if handle:
                try:
                    handle.cancel()
                except Exception:
                    traceback.print_exc()
        elif MOCK and action in ("pause", "resume", "message"):
            self.emit("status", {"pause": "Paused", "resume": "Working"}.get(action, "Working"))


RUNS = {}


def reap_orphans():
    """Stop runs whose app went away, so a closed app never leaves an agent acting or holding the desktop."""
    while True:
        time.sleep(3)
        for run in list(RUNS.values()):
            if not run.done and not run.cancelled and time.time() - run.last_poll > 20:
                print(f"run {run.id}: app stopped listening, cancelling", flush=True)
                try:
                    run.control("cancel", {})
                except Exception:
                    traceback.print_exc()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, code, payload):
        data = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        parts = [p for p in url.path.split("/") if p]
        if parts == ["health"]:
            return self.reply(200, {"ok": True, "mode": "mock" if MOCK else "live", "case": len(CASE)})
        if len(parts) == 3 and parts[0] == "sessions" and parts[2] == "events" and parts[1] in RUNS:
            query = parse_qs(url.query)
            start = int(query.get("from", ["0"])[0])
            wait = min(25.0, float(query.get("wait", ["20"])[0]))
            return self.reply(200, RUNS[parts[1]].read(start, wait))
        self.reply(404, {"error": "Not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            return self.reply(400, {"error": "Invalid JSON"})
        parts = [p for p in urlparse(self.path).path.split("/") if p]
        if parts == ["case", "clear"]:
            with CASE_LOCK:
                CASE.clear()
            return self.reply(200, {"ok": True})
        if parts == ["sessions"]:
            if not str(body.get("task", "")).strip():
                return self.reply(400, {"error": "Give the agent a task."})
            run = Run(body)
            RUNS[run.id] = run
            run.thread.start()
            return self.reply(200, {"id": run.id})
        if len(parts) == 3 and parts[0] == "sessions" and parts[1] in RUNS:
            try:
                RUNS[parts[1]].control(parts[2], body)
            except Exception as error:
                traceback.print_exc()
                return self.reply(500, {"error": short(str(error), 200)})
            return self.reply(200, {"ok": True})
        self.reply(404, {"error": "Not found"})


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    server.daemon_threads = True
    threading.Thread(target=reap_orphans, daemon=True).start()
    print(f"Click Away agent runner on http://127.0.0.1:{PORT} ({'MOCK — set HAI_API_KEY for live agents' if MOCK else 'live'})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
