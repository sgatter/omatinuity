#!/usr/bin/env python3
"""The paste path against Quickshell's real process handling.

Quickshell stops a process by sending it a signal and reports the exit later;
a start asked for meanwhile is held back until then. A text must never reach
any request but the one it was fetched for, whatever the helper does. This
runs the plugin's own Service.qml and PasteGuard.qml in a Quickshell of its
own (tests/harness/shell.qml), with tests/harness/fake_helper.py in place of
backend.py: its first helper answers and then refuses to stop. A second,
short run (tests/harness/nostart.qml) has a helper that cannot be started.

It opens no window and touches neither tetherd nor the clipboard, and that
Quickshell gets a runtime folder of its own, so it leaves nothing behind. Needs
Quickshell and a Wayland session to start in; skipped without them. It works
with real timers (a paste is given up after 1.5 s here, its helper killed 1 s
later) and takes about ten seconds. On a machine too loaded to start a Python
process within half a second it can fail without anything being wrong, and it
is skipped when the clock jumped while it ran (the machine slept).

Run from the plugin folder:  python3 -m unittest discover -s tests"""
import json
import os
import pathlib
import queue
import shutil
import subprocess
import tempfile
import threading
import time
import unittest

TESTS = pathlib.Path(__file__).resolve().parent
ROOT = TESTS.parent
QUICKSHELL = shutil.which("qs") or shutil.which("quickshell")
# The session's Wayland socket, by its full path: the scene's Quickshell is
# given another runtime folder and could not find it by name.
WAYLAND = os.environ.get("WAYLAND_DISPLAY", "")
if WAYLAND and not os.path.isabs(WAYLAND):
    WAYLAND = os.path.join(os.environ["XDG_RUNTIME_DIR"], WAYLAND) if os.environ.get("XDG_RUNTIME_DIR") else ""

GAVE_UP = "Could not paste"
NOT_YET = "Try pasting again in a moment"


def requests_running_under(pid, helper):
    """Command lines of `helper request` processes whose parent is `pid`."""
    found = []
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            with open("/proc/%s/stat" % entry) as f:
                parent = int(f.read().rsplit(")", 1)[1].split()[1])
            with open("/proc/%s/cmdline" % entry, "rb") as f:
                argv = f.read().decode("utf-8", "replace").split("\0")
        except (OSError, ValueError, IndexError):
            continue
        if parent == pid and helper in argv and "request" in argv:
            found.append(" ".join(argv).strip())
    return found


class Run:
    """One run of a scene from tests/harness in a Quickshell of its own, with
    the plugin's Service.qml and PasteGuard.qml beside it and the stand-in
    helper as backend.py. `service`, if given, is applied to the text of
    Service.qml first. `result` is what the scene printed, or None;
    `left_running` the request helpers found under that Quickshell right
    after, while it was still up; `clock_jumped` whether the wall clock and
    the steady one disagree about how long this took; `stubborn_answered`
    whether the stand-in's stubborn search got as far as answering."""

    def __init__(self, scene, service=None):
        self.output, self.result, self.left_running, self.stubborn_answered = [], None, None, False
        top = tempfile.mkdtemp(prefix="omatinuity-paste-race-")
        try:
            # Two folders: the scene, and a runtime folder for its Quickshell,
            # which keeps its instance files, log and socket there. Both go
            # when the run is over.
            folder, runtime = os.path.join(top, "scene"), os.path.join(top, "runtime")
            os.mkdir(folder)
            os.mkdir(runtime, 0o700)
            source = (ROOT / "Service.qml").read_text()
            pathlib.Path(folder, "Service.qml").write_text(service(source) if service else source)
            shutil.copy(ROOT / "PasteGuard.qml", folder)
            shutil.copy(TESTS / "harness" / scene, os.path.join(folder, "shell.qml"))
            helper = os.path.join(folder, "backend.py")
            shutil.copy(TESTS / "harness" / "fake_helper.py", helper)
            env = dict(os.environ, XDG_RUNTIME_DIR=runtime, WAYLAND_DISPLAY=WAYLAND, QML_DISABLE_DISK_CACHE="1")

            wall, steady = time.time(), time.monotonic()
            shell = subprocess.Popen([QUICKSHELL, "-p", folder], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     text=True, env=env)
            lines = queue.Queue()
            reader = threading.Thread(target=lambda: [lines.put(line) for line in shell.stdout], daemon=True)
            reader.start()
            try:
                while self.result is None:
                    try:
                        line = lines.get(timeout=150)
                    except queue.Empty:
                        break
                    self.output.append(line)
                    if "HARNESS " in line:
                        self.result = json.loads(line.split("HARNESS ", 1)[1])
                self.clock_jumped = abs((time.time() - wall) - (time.monotonic() - steady)) > 0.25
                if self.result is not None and shell.poll() is None:
                    # The scene is through and its Quickshell still up: any
                    # request helper alive now, the service failed to stop.
                    self.left_running = requests_running_under(shell.pid, helper)
            finally:
                shell.terminate()
                try:
                    shell.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    shell.kill()
                    shell.wait(timeout=10)
                reader.join(timeout=10)
                shell.stdout.close()
            self.stubborn_answered = os.path.exists(os.path.join(folder, "stubborn-answered"))
        finally:
            shutil.rmtree(top, ignore_errors=True)

    def tail(self):
        return "".join(self.output)[-3000:]


@unittest.skipUnless(QUICKSHELL, "needs Quickshell")
@unittest.skipUnless(WAYLAND, "needs a Wayland session for Quickshell to start in")
class PasteRace(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.run_ = Run("shell.qml")

    def setUp(self):
        if self.run_.clock_jumped:
            self.skipTest("the clock jumped while the scene ran, and it measures with it; run it again")
        self.result = self.run_.result
        self.assertIsNotNone(self.result, "the scene printed no result:\n" + self.run_.tail())
        self.seen = self.result["seen"]
        self.assertNotIn("stuckAtStep", self.seen, self.result)

    def messages(self, *steps):
        return [text for step, text in self.seen["messages"] if step in steps]

    def test_a_helper_that_lingers_keeps_the_guard(self):
        # Given up after 1.5 s, asked to stop, killed 1 s later. No second
        # paste is taken before that, however often it is asked for; and it
        # is taken soon after, which only the kill can explain: left alone,
        # that helper stays for a minute.
        self.assertTrue(self.seen["firstAccepted"])
        self.assertGreaterEqual(self.seen["refusedWhileFirstLingered"], 3, self.result)
        self.assertGreaterEqual(self.seen["secondAcceptedAfterMs"], 2300, self.result)
        self.assertLess(self.seen["secondAcceptedAfterMs"], 4500, self.result)

    def test_its_late_answer_reaches_nobody(self):
        # The first helper had answered before it was given up. Its answer is
        # in the pipe when it finally exits, and must go nowhere.
        self.assertEqual(self.result["a"], "")
        self.assertEqual(self.result["b"], "text-2")

    def test_a_paste_given_up_for_time_says_so_and_only_then_is_asking_again_answered(self):
        # While the first paste was still wanted, asking again said nothing.
        # Then it was given up, which is said; and from then until its helper
        # had gone, asking again is told to try in a moment.
        self.assertEqual(self.messages(1), [GAVE_UP, NOT_YET], self.result)

    def test_a_cancelled_paste_keeps_the_guard_until_its_helper_is_gone(self):
        # Cancelled 0.6 s in, when its helper has answered and will not stop:
        # nothing is taken until that helper has been killed, 1 s later, and
        # its good answer goes nowhere.
        self.assertTrue(self.seen["thirdAccepted"])
        self.assertTrue(self.seen["busyRightAfterCancel"])
        self.assertGreaterEqual(self.seen["refusedAfterCancel"], 3, self.result)
        self.assertGreaterEqual(self.seen["fourthAcceptedAfterCancelMs"], 900, self.result)
        self.assertLess(self.seen["fourthAcceptedAfterCancelMs"], 3000, self.result)
        self.assertEqual(self.result["c"], "")
        self.assertEqual(self.result["d"], "text-4")

    def test_a_cancelled_paste_is_not_called_a_failure(self):
        # Steps 3 to 5: pasted, cancelled, asked again until taken, answered.
        self.assertEqual(self.messages(3), [], self.result)
        self.assertEqual(self.messages(4), [NOT_YET], self.result)
        self.assertEqual(self.messages(5), [], self.result)
        # Steps 9 to 11: the paste cancelled in the same breath (both in
        # step 9), asked again until taken, answered.
        self.assertNotIn(GAVE_UP, self.messages(9, 10, 11), self.result)

    def test_an_ordinary_paste_arrives(self):
        self.assertTrue(self.seen["fifthAccepted"])
        self.assertEqual(self.result["e"], "text-5")
        self.assertEqual(self.messages(6), [], self.result)

    def test_a_box_that_changed_its_purpose_gets_nothing(self):
        # And nothing is said: the paste did not fail, its place is gone.
        self.assertTrue(self.seen["sixthAccepted"])
        self.assertEqual(self.result["f"], "")
        self.assertEqual(self.messages(7), [], self.result)

    def test_a_slow_helper_that_stops_when_asked_frees_the_guard_without_the_kill(self):
        # Given up after 1.5 s; it stops at once, so the next paste is taken
        # then and not a second later, when the kill would have come.
        self.assertTrue(self.seen["seventhAccepted"])
        self.assertEqual(self.result["g"], "")
        self.assertEqual(self.result["h"], "text-8")
        self.assertGreaterEqual(self.seen["eighthAcceptedAfterMs"], 1400, self.result)
        self.assertLess(self.seen["eighthAcceptedAfterMs"], 2200, self.result)
        self.assertEqual(self.messages(8)[:1], [GAVE_UP], self.result)

    def test_a_paste_cancelled_in_the_same_breath_keeps_the_guard_and_the_next_gets_its_own_text(self):
        # Whether that helper got as far as answering is a matter of timing;
        # either way the cancelled box gets nothing and the next paste, taken
        # once the helper is gone, is answered for itself.
        self.assertTrue(self.seen["ninthAccepted"])
        self.assertTrue(self.seen["busyRightAfterInstantCancel"])
        self.assertEqual(self.result["i"], "")
        self.assertEqual(self.result["j"], "text-10")

    def test_a_helper_that_ends_without_a_word_is_a_paste_that_failed(self):
        self.assertTrue(self.seen["eleventhAccepted"])
        self.assertEqual(self.result["k"], "")
        self.assertEqual(self.messages(12), [GAVE_UP], self.result)

    def test_of_two_searches_asked_in_one_breath_only_the_second_is_shown(self):
        self.assertEqual(self.seen["searchesShown"][:1], [["second", "second"]], self.result)

    def test_a_search_does_not_wait_for_the_one_it_replaces(self):
        # The search before it would have taken three seconds. Its helper is
        # stopped, and its answer is never shown.
        self.assertEqual(self.seen["searchesShown"][1:2], [["quick", "quick"]], self.result)
        self.assertLess(self.seen["quickShownAfterMs"], 1500, self.result)

    def test_the_answer_to_a_replaced_search_is_never_shown_for_the_next(self):
        # The third pair: a search whose helper would not stop and answered
        # while the next one waited. Every search shown is shown with its own
        # contact, and the replaced ones ("first", "slow", "stubborn") never.
        self.assertEqual(self.seen["searchesShown"],
                         [["second", "second"], ["quick", "quick"], ["after", "after"]], self.result)
        if not self.run_.stubborn_answered:
            self.skipTest("the stand-in was stopped before it could refuse to be, so no late answer "
                          "came to be thrown away; this machine is too busy for that part")

    def test_no_helper_is_left_running(self):
        # Looked at while the scene's Quickshell was still up.
        self.assertEqual(self.run_.left_running, [])


@unittest.skipUnless(QUICKSHELL, "needs Quickshell")
@unittest.skipUnless(WAYLAND, "needs a Wayland session for Quickshell to start in")
class HelperCannotStart(unittest.TestCase):
    INTERPRETER = '"/usr/bin/python3"'

    @classmethod
    def setUpClass(cls):
        def without_an_interpreter(source):
            assert source.count(cls.INTERPRETER) == 1, "Service.qml names its interpreter once"
            return source.replace(cls.INTERPRETER, '"/nonexistent/omatinuity-test/python3"')
        cls.run_ = Run("nostart.qml", service=without_an_interpreter)

    def setUp(self):
        self.result = self.run_.result
        self.assertIsNotNone(self.result, "the scene printed no result:\n" + self.run_.tail())
        self.seen = self.result["seen"]

    def test_the_paste_fails_aloud_and_gives_the_guard_back(self):
        # Without the guard given back the scene never gets past its first
        # paste and reports where it stuck.
        self.assertNotIn("stuckAtStep", self.seen, self.result)
        self.assertTrue(self.seen["firstAccepted"])
        self.assertEqual(self.seen["afterFirst"], [GAVE_UP])
        self.assertEqual(self.result["a"], "")

    def test_the_next_paste_is_taken_and_fails_the_same_way(self):
        self.assertNotIn("stuckAtStep", self.seen, self.result)
        self.assertTrue(self.seen["secondAccepted"])
        self.assertEqual(self.seen["afterSecond"], [GAVE_UP])
        self.assertEqual(self.result["b"], "")

    def test_a_search_that_waited_for_a_helper_that_never_started_does_not_wait_for_ever(self):
        self.assertNotIn("stuckAtStep", self.seen, self.result)
        self.assertFalse(self.seen["searchWaitsASecondLater"], self.result)
        if not self.seen["searchWaitedRightAfter"]:
            self.skipTest("this Qt said at once that the helper did not start, so no search had to wait")


if __name__ == "__main__":
    unittest.main()
