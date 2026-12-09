import QtQuick
import QtTest
import ".."

// A paste comes back up to two seconds after it was asked for, and stopping
// its helper takes time too. PasteGuard hands a text only to the request it
// was fetched for, and only if the box is still for what it was for then.
// The same rules against the real process handling: tests/test_paste_race.py.
Item {
  id: scene
  width: 400
  height: 200

  // The panel's arrangement: one reply box for every conversation, its
  // context made of a number that only grows and the conversation's key.
  property int serial: 1
  property string thread: "tel:+12025550143"

  TextEntry { id: reply; width: 300; maxLength: 200; pasteContext: "reply " + scene.serial + " " + scene.thread }
  TextEntry { id: dial; y: 60; width: 300; maxLength: 64; pasteContext: "dial " + scene.serial }
  PasteGuard { id: guard }

  TestCase {
    name: "PasteGuard"
    when: windowShown

    // What the service does when the helper started for `id` has exited with
    // an answer carrying `answerId`.
    function exits(id, answerId, text) {
      var box = guard.finished(id, answerId)
      if (box) box.insertText(text)
      return box
    }

    function init() {
      guard.gone(guard.currentId)
      scene.serial += 1
      scene.thread = "tel:+12025550143"
      reply.text = ""; dial.text = ""
      reply.forceActiveFocus()
      verify(reply.activeFocus)
      verify(!guard.busy)
      compare(guard.currentId, 0)
    }

    function test_a_paste_reaches_the_box_that_asked() {
      var id = guard.ask(reply)
      verify(id > 0)
      verify(guard.busy)
      verify(guard.wanted)
      compare(guard.currentId, id)
      compare(exits(id, id, "for Maya"), reply)
      compare(reply.text, "for Maya")
      verify(!guard.busy)
    }

    function test_every_request_has_its_own_number() {
      var seen = []
      for (var i = 0; i < 5; i++) {
        var id = guard.ask(reply)
        verify(id > 0)
        verify(seen.indexOf(id) === -1)
        seen.push(id)
        guard.finished(id, id)
      }
    }

    // The reviewer's case. The first paste takes too long and is given up; its
    // helper does not stop at once, and exits later with a good answer already
    // written. A second paste must neither start meanwhile nor get that text.
    function test_given_up_is_not_given_back() {
      var first = guard.ask(reply)
      guard.abandon(first)                               // timed out
      verify(guard.busy)
      verify(!guard.wanted)
      compare(guard.ask(reply), 0)                       // the old helper still exists
      compare(guard.ask(dial), 0)
      compare(exits(first, first, "old text"), null)     // it exits, late, with a good answer
      compare(reply.text, "")
      verify(!guard.busy)
      var second = guard.ask(reply)
      verify(second > 0 && second !== first)
      compare(exits(second, second, "new text"), reply)
      compare(reply.text, "new text")
    }

    // Should an exit ever be reported for another request than the one under
    // way, it changes nothing: not the text, not the guard.
    function test_an_event_for_another_request_is_ignored() {
      var first = guard.ask(reply)
      guard.finished(first, first)
      var second = guard.ask(reply)
      compare(exits(first, first, "old text"), null)
      compare(reply.text, "")
      verify(guard.busy)
      compare(guard.currentId, second)
      guard.abandon(first)
      verify(guard.wanted)
      verify(!guard.gone(first))
      verify(guard.busy)
      compare(exits(second, second, "new text"), reply)
      compare(reply.text, "new text")
    }

    // The exit is this request's, but the text in the pipe is not: it carries
    // another number, or none (a helper that was killed says nothing).
    function test_an_answer_with_another_number_is_thrown_away() {
      var id = guard.ask(reply)
      compare(exits(id, id - 1, "someone else's"), null)
      compare(reply.text, "")
      verify(!guard.busy)
      id = guard.ask(reply)
      compare(exits(id, 0, "unnumbered"), null)
      compare(reply.text, "")
      verify(!guard.busy)
    }

    function test_a_helper_that_never_started_gives_the_guard_back() {
      var id = guard.ask(reply)
      verify(guard.gone(id))                             // an answer was still wanted
      verify(!guard.busy)
      id = guard.ask(reply)
      guard.abandon(id)
      verify(!guard.gone(id))                            // nobody was waiting for it
      verify(!guard.busy)
      verify(!guard.gone(0))
    }

    function test_switching_conversation_discards_it() {
      var id = guard.ask(reply)
      scene.serial += 1
      scene.thread = "tel:+12025550117"                  // the same box, now for someone else
      verify(reply.activeFocus)
      compare(exits(id, id, "for Maya"), null)
      compare(reply.text, "")
    }

    function test_leaving_and_coming_back_discards_it() {
      var before = reply.pasteContext
      var id = guard.ask(reply)
      scene.thread = ""                                  // closed
      scene.serial += 1
      scene.thread = "tel:+12025550143"                  // opened again
      scene.serial += 1
      verify(reply.pasteContext !== before)
      compare(exits(id, id, "for Maya"), null)
      compare(reply.text, "")
    }

    function test_navigation_gives_it_up_and_still_blocks() {
      var id = guard.ask(reply)
      guard.abandon(id)                                  // what the panel does on every change of view
      guard.abandon(id)                                  // and again: no harm
      compare(guard.ask(reply), 0)
      compare(exits(id, id, "late"), null)
      compare(reply.text, "")
      verify(guard.ask(reply) > 0)
    }

    function test_one_at_a_time() {
      var id = guard.ask(reply)
      compare(guard.ask(dial), 0)
      compare(guard.ask(reply), 0)
      compare(exits(id, id, "one"), reply)
    }

    function test_a_box_that_lost_focus_gets_nothing() {
      var id = guard.ask(reply)
      dial.forceActiveFocus()
      compare(exits(id, id, "x"), null)
      compare(reply.text, "")
      compare(dial.text, "")
    }

    function test_the_dialer_is_tied_to_its_opening() {
      dial.forceActiveFocus()
      var id = guard.ask(dial)
      scene.serial += 1                                  // dialer left and opened again
      compare(exits(id, id, "+12025550199"), null)
      compare(dial.text, "")
      id = guard.ask(dial)
      compare(exits(id, id, "+12025550199"), dial)
      compare(dial.text, "+12025550199")
    }

    function test_numbers_start_over_before_they_run_out_and_never_at_zero() {
      guard._last = 1999999999
      var id = guard.ask(reply)
      compare(id, 2000000000)
      compare(exits(id, id, "a"), reply)
      id = guard.ask(reply)
      compare(id, 1)
      compare(exits(id, id, "b"), reply)
      compare(reply.text, "ab")
    }

    function test_a_box_that_no_longer_exists_gets_nothing_and_frees_the_guard() {
      var box = Qt.createQmlObject('import QtQuick; QtObject { property bool activeFocus: true; '
                                   + 'property string pasteContext: "gone soon"; function insertText(t) {} }', scene)
      var id = guard.ask(box)
      verify(id > 0)
      box.destroy()
      wait(50)
      compare(guard.finished(id, id), null)
      verify(!guard.busy)
    }

    function test_nothing_under_way_is_nothing() {
      compare(guard.finished(1, 1), null)
      compare(guard.finished(0, 0), null)
      verify(!guard.gone(1))
      guard.abandon(1)
      compare(guard.ask(null), 0)
      verify(!guard.busy)
    }
  }
}
