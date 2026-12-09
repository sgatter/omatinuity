#!/usr/bin/env python3
"""Runs tests/tst_*.qml in Qt's qmltestrunner (qt6-declarative): the panel's
text never lets Qt read or publish the clipboard or the primary selection, by
key or by pointer, and a paste never lands in another conversation than the
one it was asked for in.

It runs once on the offscreen platform, which opens no window anywhere. Qt has
no primary selection there, so it runs again on an X server when there is one
to use: under xvfb-run if that is installed, or on the display named in
OMATINUITY_TEST_DISPLAY. Name only an X server of its own there, never your
desktop's: the test replaces the clipboard and the selection of that server.

Run from the plugin folder:  python3 -m unittest discover -s tests"""
import os
import pathlib
import shutil
import subprocess
import unittest

TESTS = pathlib.Path(__file__).resolve().parent
RUNNER = next((p for p in ("/usr/lib/qt6/bin/qmltestrunner", shutil.which("qmltestrunner6"),
                           shutil.which("qmltestrunner")) if p and os.access(p, os.X_OK)), None)
XVFB = shutil.which("xvfb-run")
DISPLAY = os.environ.get("OMATINUITY_TEST_DISPLAY", "")

# The ones the security rules rest on; all of them must have run and passed.
MUST_PASS = (
    "TextEntry::test_no_text_input_inside",
    "TextEntry::test_paste_keys_never_paste_natively",
    "TextEntry::test_a_middle_click_asks_instead_of_pasting",
    "TextEntry::test_every_press_is_the_shields",
    "TextEntry::test_no_gesture_pastes_natively",
    "TextEntry::test_mouse_selection",
    "TextEntry::test_keyboard_selection",
    "TextEntry::test_no_key_leaves_a_selection_for_qt_to_publish",
    "TextEntry::test_copy_and_cut_ask_instead_of_using_qt",
    "TextEntry::test_message_text_selects_and_copies_without_qt",
    "TextEntry::test_message_text_cannot_be_changed",
    "PasteGuard::test_a_paste_reaches_the_box_that_asked",
    "PasteGuard::test_every_request_has_its_own_number",
    "PasteGuard::test_given_up_is_not_given_back",
    "PasteGuard::test_an_event_for_another_request_is_ignored",
    "PasteGuard::test_an_answer_with_another_number_is_thrown_away",
    "PasteGuard::test_a_helper_that_never_started_gives_the_guard_back",
    "PasteGuard::test_switching_conversation_discards_it",
    "PasteGuard::test_leaving_and_coming_back_discards_it",
    "PasteGuard::test_navigation_gives_it_up_and_still_blocks",
    "PasteGuard::test_one_at_a_time",
    "PasteGuard::test_a_box_that_lost_focus_gets_nothing",
    "PasteGuard::test_the_dialer_is_tied_to_its_opening",
    "PasteGuard::test_numbers_start_over_before_they_run_out_and_never_at_zero",
    "PasteGuard::test_a_box_that_no_longer_exists_gets_nothing_and_frees_the_guard",
    "PasteGuard::test_nothing_under_way_is_nothing",
)


@unittest.skipUnless(RUNNER, "needs qmltestrunner from qt6-declarative")
class TextEntry(unittest.TestCase):
    def run_qml(self, platform, prefix=(), display=None, skipped=0):
        # Nothing of the desktop this runs on: no display to connect to, and no
        # desktop theme plugin, which would want one.
        env = {k: v for k, v in os.environ.items()
               if k not in ("DISPLAY", "WAYLAND_DISPLAY", "QT_QPA_PLATFORMTHEME", "QT_STYLE_OVERRIDE")}
        env.update(QT_QPA_PLATFORM=platform, QT_QUICK_BACKEND="software")
        if display:
            env["DISPLAY"] = display
        r = subprocess.run([*prefix, RUNNER, "-input", str(TESTS)],
                           capture_output=True, text=True, timeout=300, env=env)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertRegex(r.stdout, r"Totals: \d+ passed, 0 failed, %d skipped" % skipped)
        for name in MUST_PASS:
            self.assertIn("PASS   : qmltestrunner::%s()" % name, r.stdout)
        return r.stdout

    def test_without_a_display(self):
        # One test is skipped here: the one that asks for a primary selection.
        self.run_qml("offscreen", skipped=1)

    @unittest.skipUnless(XVFB or DISPLAY, "needs xvfb-run, or OMATINUITY_TEST_DISPLAY naming an X server of its own")
    def test_with_a_primary_selection(self):
        if DISPLAY:
            out = self.run_qml("xcb", display=DISPLAY)
        else:
            out = self.run_qml("xcb", prefix=(XVFB, "-a"))
        self.assertIn("PASS   : qmltestrunner::TextEntry::test_the_platform_has_a_primary_selection()", out)


if __name__ == "__main__":
    unittest.main()
