# Click Away

**Support specialists that live in your menu bar. Drag one onto any window and it fixes the problem there.**

A support engineer's day is spread across an identity console, a CRM, a billing portal and a help desk. Each ticket means the same clicks in four tools while the customer waits. Click Away puts a team of specialist computer-use agents in the macOS menu bar. Drop a robot on the window where the problem is, say what needs fixing, and it works inside that window while you watch, steer, approve or stop it.

Built on the [H Agents API](https://hub.hcompany.ai/agents-api/overview) for the Computer Use Agents Hackathon, London.

## The agents

| Robot | What it does that a generic agent gets wrong | Runs |
| - | - | - |
| **Triage** | Splits a messy ticket into separate issues with their identifiers, and plans who fixes what. Read-only. | In the window |
| **Access** | Tells similar names apart, diagnoses why an account is locked, refuses to unlock deliberate suspensions. | In the window |
| **Billing** | Reconciles charges before refunding, refunds the later duplicate only, never refunds twice. | In the window |
| **Records** | Surveys the whole list first, merges only on evidence, fills gaps only from what is on screen. | In the window |
| **Reply** | Writes the customer reply from what the team actually did, with real reference codes. Never sends unasked. | In the window |
| **Audit** | Re-reads the screen to confirm each claimed change. Read-only. | In the window |
| **Lookup** | Researches the fix in its own cloud browser, in parallel. | H cloud browser |

**Shared case file.** Every specialist saves what it found and changed (customer identity, reference codes, verdicts) and every later specialist reads it. That is how Reply can quote the refund reference Billing got in a different window. Right-click the shelf to start a new case.

**Every agent is one Markdown skill file.** Double-click a robot to open its skill in a native editor; edits apply to the next run.

## Watch: it notices your routine and takes over

Press the eye and carry on working. Click Away watches clicks, typing and which window they land in. The menu bar icon turns red while it watches. When you have done the same routine twice, for example reading an order email and typing it into a spreadsheet, the shelf offers: "You've done this twice: Mail → Tally. Take over?"

One click and it:

1. sends the recorded actions and a few screenshots to a Holo vision model, which writes a skill (where things are, the field mapping, the procedure, checks, guardrails);
2. adds a new robot to the shelf with that skill, editable like any other;
3. drops it on the window where the routine starts and lets it finish the remaining items with H computer use, skipping what you already did.

Each run card has an **H ↗** button that opens the same session on the H platform, where every screenshot and action can be replayed.

Try it with `demo/orders/inbox.html` and `demo/orders/sheet.html` side by side: do two orders by hand, accept the offer, watch it do the rest.

## How it works

```
Menu bar app (Swift)                      Agent runner (Python)                 H platform
drop robot on a window  ── localhost ──►  start_session(agent, task, tools) ─►  Agents API (Holo)
live steps, approvals   ◄──────────────   event stream, local desktop bridge
steer / pause / stop    ──────────────►   send_message / pause / cancel
```

- **Scoped to the window.** The agent is told which application, title, address and screen region it was dropped on, and to stay inside it. The window is brought to the front and outlined in the agent's colour while it works.
- **You stay in control.** Two custom tools, `request_approval` and `ask_user`, surface on the card beside the window. Nothing irreversible happens without Approve. You can redirect the agent mid-run, pause it or stop it.
- **One pair of hands, many heads.** H allows one agent to drive a machine at a time, so desktop agents take turns and show "Queued". Lookup runs in a cloud browser, so research continues in parallel.
- **Fails safe.** If the app goes away, the runner cancels its sessions.

## Run it

Requirements: macOS 14+, the Swift toolchain, [`uv`](https://docs.astral.sh/uv/), and an H API key from [platform.hcompany.ai](https://platform.hcompany.ai).

```bash
cp .env.example .env.local      # then paste your key
./run.sh                        # builds, starts the runner and the app
./demo/open.sh                  # optional: four practice consoles in Chrome
```

Run `./run.sh` from a terminal that has **Screen Recording** and **Accessibility** permission (System Settings → Privacy & Security); the desktop agent sees and clicks through that process. Without a key the app runs in demo mode with scripted steps, which is handy for working on the interface.

## Try this

Open the practice consoles, then:

1. Drop **Triage** on *Frontdesk*: "Break this ticket into issues and plan the fix."
2. Drop **Access** on *Northgate Identity*: "Fix the sign-in issue from the case file."
3. Drop **Billing** on *Ledgerline Billing*: "Fix the charge issue from the case file."
4. Drop **Reply** on *Frontdesk*: "Draft the reply covering both issues. Don't send."
5. Drop **Audit** on *Ledgerline Billing*: "Verify what the team changed here."
6. Any time: drop **Records** on *Relay CRM* ("Merge duplicates and fill gaps from the notes") or **Lookup** on an error page.

## Demo video

`video/click-away-demo-voiced.mp4` (about 70 seconds) shows the full loop on a simulated 2003 finance app running in a VM window: a person enters two supplier invoices from email, Click Away notices and offers, a new agent is written and finishes the batch with H computer use.

To make it again:

```bash
open -na "Google Chrome" --args --app="file://$PWD/demo/legacy/stage.html"   # then inbox.html#reset and vm.html#reset the same way
sidecar/.venv/bin/python video/record_demo.py   # plays the person, records the screen, lets the live agent take over
video/build.sh                                  # GSAP title cards + captioned footage
video/work/tts-venv/bin/python video/voiceover.py   # local Qwen3-TTS narration
```

## Layout

- `App/` — the menu bar app: robots, drag and drop, window tracking, task field, run card
- `sidecar/sidecar.py` — the agent runner: H sessions, custom tools, event translation
- `demo/` — practice systems: support consoles, an orders inbox and spreadsheet, and a legacy finance app in a simulated Windows VM
- `video/` — the scripted demo recording, title cards and voiceover
