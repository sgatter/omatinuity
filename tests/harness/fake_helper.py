#!/usr/bin/env python3
"""Stand-in for backend.py in tests/test_paste_race.py. It touches nothing
but the folder it is in: no tetherd, no clipboard. A paste request is answered
with "text-<n>", n being the number the request came with, and that number. A
contact search is answered with one contact named after what was searched for.

Some requests are awkward on purpose, in step with tests/harness/shell.qml:
  paste 1 and 3   are answered at once, and then the helper ignores a polite
                  request to stop and stays around, so that its exit arrives
                  late with a good answer already in the pipe;
  paste 7         takes three seconds to answer, but stops when asked;
  paste 11        ends without a word;
  search "slow"   takes three seconds to answer, but stops when asked;
  search "stubborn"  ignores a polite request to stop and answers 0.6 s in,
                  leaving an empty file "stubborn-answered" beside this one
                  to say that it got that far."""
import json
import os
import signal
import sys
import time

LINGERING = (1, 3)
SLOW = (7,)
SILENT = (11,)
# How long a lingering helper stays if nobody kills it.
LINGER = float(os.environ.get("OMATINUITY_FAKE_LINGER", "60"))


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "status":
        print(json.dumps({"installed": True, "unit": "inactive", "running": False, "clipboard": False, "mdns": False,
                          "firewall": False, "devices": [], "pending": [], "received": [], "bt": None, "threads": [],
                          "unread": 0, "calls": [], "phone_name": "", "error": ""}))
        return 0
    if cmd == "watch":
        print("ready", flush=True)
        time.sleep(600)
        return 0
    if cmd != "request":
        return 2
    try:
        req = json.loads(sys.stdin.readline() or "{}")
    except ValueError:
        req = {}
    n = req.get("id", 0)
    if req.get("cmd") == "contacts":
        name = str(req.get("query", ""))
        if name == "stubborn":
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
        time.sleep({"slow": 3.0, "stubborn": 0.6}.get(name, 0.2))
        print(json.dumps({"ok": True, "id": n, "contacts": [
            {"name": name, "address": "tel:+12025550100", "label": "+12025550100", "number": "+12025550100"}]}),
              flush=True)
        if name == "stubborn":
            open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "stubborn-answered"), "w").close()
        return 0
    if req.get("cmd") != "paste":
        print(json.dumps({"ok": True, "message": "Done", "id": n}))
        return 0

    if n in SILENT:
        return 1
    if n in LINGERING:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
    if n in SLOW:
        time.sleep(3.0)
    print(json.dumps({"ok": True, "text": "text-%d" % n, "id": n}), flush=True)
    if n in LINGERING:
        time.sleep(LINGER)
    return 0


if __name__ == "__main__":
    sys.exit(main())
