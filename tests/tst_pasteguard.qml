import QtQuick
import QtTest
import ".."

// A paste comes back up to two seconds after it was asked for. PasteGuard
// hands its text over only if the box is still for what it was for then.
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

    // What the service does when the helper's answer arrives.
    function arrive(text) {
      var box = guard.settle()
      if (box) box.insertText(text)
      return box
    }

    function init() {
      guard.cancel(); guard.settle()
      scene.serial += 1
      scene.thread = "tel:+12025550143"
      reply.text = ""; dial.text = ""
      reply.forceActiveFocus()
      verify(reply.activeFocus)
      verify(!guard.busy)
    }

    function test_a_paste_reaches_the_box_that_asked() {
      verify(guard.ask(reply))
      verify(guard.busy)
      compare(arrive("for Maya"), reply)
      compare(reply.text, "for Maya")
      verify(!guard.busy)
    }

    function test_switching_conversation_discards_it() {
      verify(guard.ask(reply))
      scene.serial += 1
      scene.thread = "tel:+12025550117"            // the same box, now for someone else
      verify(reply.activeFocus)
      compare(arrive("for Maya"), null)
      compare(reply.text, "")
    }

    function test_leaving_and_coming_back_discards_it() {
      var before = reply.pasteContext
      verify(guard.ask(reply))
      scene.thread = ""                            // closed
      scene.serial += 1
      scene.thread = "tel:+12025550143"            // opened again
      scene.serial += 1
      verify(reply.pasteContext !== before)
      compare(arrive("for Maya"), null)
      compare(reply.text, "")
    }

    function test_the_same_thread_reopened_is_not_the_same_occasion() {
      verify(guard.ask(reply))
      scene.serial += 1                            // only the number moved
      compare(arrive("x"), null)
    }

    function test_cancelling_discards_it_and_blocks_until_it_is_back() {
      verify(guard.ask(reply))
      guard.cancel()
      verify(guard.busy)
      verify(!guard.ask(reply))                    // the old answer is still on its way
      compare(arrive("late"), null)
      compare(reply.text, "")
      verify(!guard.busy)
      verify(guard.ask(reply))                     // now a new one may be asked
      compare(arrive("fresh"), reply)
      compare(reply.text, "fresh")
    }

    function test_one_at_a_time() {
      verify(guard.ask(reply))
      verify(!guard.ask(dial))
      verify(!guard.ask(reply))
      compare(arrive("one"), reply)
    }

    function test_a_box_that_lost_focus_gets_nothing() {
      verify(guard.ask(reply))
      dial.forceActiveFocus()
      compare(arrive("x"), null)
      compare(reply.text, "")
      compare(dial.text, "")
    }

    function test_the_dialer_is_tied_to_its_opening() {
      dial.forceActiveFocus()
      verify(guard.ask(dial))
      scene.serial += 1                            // dialer left and opened again
      compare(arrive("+12025550199"), null)
      compare(dial.text, "")
      verify(guard.ask(dial))
      compare(arrive("+12025550199"), dial)
      compare(dial.text, "+12025550199")
    }

    function test_nothing_to_settle_is_nothing() {
      compare(guard.settle(), null)
      verify(!guard.ask(null))
    }
  }
}
