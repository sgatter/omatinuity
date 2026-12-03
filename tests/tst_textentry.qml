import QtQuick
import QtTest
import ".."

// TextEntry and MessageText never let Qt read or publish the clipboard or the
// primary selection. Run by tests/test_textentry.py through qmltestrunner: on
// the offscreen platform, and on an X server when one is offered, because
// only there does Qt have a primary selection to paste from and publish to.
Item {
  id: scene
  width: 480
  height: 520

  // Ordinary TextEdits. `source` puts SENTINEL on the clipboard and the
  // primary selection the way Qt does it natively; `plain` shows what is on
  // them by pasting natively.
  TextEdit { id: source; text: "SENTINEL"; width: 300; height: 24 }
  TextEdit { id: plain; y: 30; width: 300; height: 24 }

  TextEntry {
    id: entry
    x: 40; y: 120
    width: 320
    maxLength: 40
    leftPadding: 12; rightPadding: 12; topPadding: 8; bottomPadding: 8
  }

  TextEntry {
    id: wide
    x: 40; y: 200
    width: 320
    maxLines: 3
    maxLength: 400
  }

  MessageText {
    id: message
    x: 40; y: 320
    width: 320
    text: "a message from the phone"
  }

  SignalSpy { id: pasteSpy; target: entry; signalName: "pasteRequested" }
  SignalSpy { id: copySpy; target: entry; signalName: "copyRequested" }
  SignalSpy { id: acceptSpy; target: entry; signalName: "accepted" }
  SignalSpy { id: cancelSpy; target: entry; signalName: "cancelled" }
  SignalSpy { id: downSpy; target: entry; signalName: "downRequested" }
  SignalSpy { id: messageCopySpy; target: message; signalName: "copyRequested" }

  function typesIn(item, found) {
    found.push(String(item))
    for (var i = 0; i < item.children.length; i++) typesIn(item.children[i], found)
    return found
  }

  TestCase {
    id: test
    name: "TextEntry"
    when: windowShown

    property bool hasPrimary: false
    readonly property var all: [Qt.LeftButton, Qt.MiddleButton, Qt.RightButton]

    // ── helpers ────────────────────────────────────────────────────────
    function own() {
      source.forceActiveFocus()
      keySequence(StandardKey.SelectAll)   // native: selects and publishes the primary selection
      source.copy()                        // native: the clipboard
    }
    function clipboardNow() {
      plain.text = ""
      plain.forceActiveFocus()
      keySequence(StandardKey.Paste)
      return plain.text
    }
    function primaryNow() {
      plain.text = ""
      plain.forceActiveFocus()
      mouseClick(plain, 10, 10, Qt.MiddleButton)
      return plain.text
    }
    // Still Qt-owned by `source`, i.e. nothing under test took them over.
    function verifyUntouched(what) {
      compare(clipboardNow(), "SENTINEL", what + ": clipboard")
      if (hasPrimary) compare(primaryNow(), "SENTINEL", what + ": primary selection")
    }
    function letGo() {
      for (var i = 0; i < all.length; i++) mouseRelease(scene, 2, scene.height - 2, all[i])
    }
    // A point in scene coordinates over character `index` of a box's text.
    function over(box, index) {
      var edit = findChild(box, "edit")
      var r = edit.positionToRectangle(index)
      return edit.mapToItem(scene, r.x + 1, r.y + r.height / 2)
    }
    function down(p, button, modifiers) { mousePress(scene, p.x, p.y, button, modifiers || Qt.NoModifier) }
    function up(p, button) { mouseRelease(scene, p.x, p.y, button) }
    function drag(p, buttons) { mouseMove(scene, p.x, p.y, -1, buttons) }
    function click(p, button, modifiers) { mouseClick(scene, p.x, p.y, button, modifiers || Qt.NoModifier) }

    function initTestCase() {
      own()
      hasPrimary = primaryNow() === "SENTINEL"
      compare(clipboardNow(), "SENTINEL")
    }

    function init() {
      letGo()
      entry.text = ""
      wide.text = ""
      plain.text = ""
      findChild(message, "edit").deselect()
      pasteSpy.clear(); copySpy.clear(); acceptSpy.clear(); cancelSpy.clear(); downSpy.clear(); messageCopySpy.clear()
      own()
      entry.forceActiveFocus()
      verify(entry.activeFocus)
    }

    // ── what it is made of ─────────────────────────────────────────────
    function test_no_text_input_inside() {
      var types = scene.typesIn(entry, [])
      for (var i = 0; i < types.length; i++)
        verify(types[i].indexOf("QQuickTextInput") === -1 && types[i].indexOf("QQuickTextField") === -1, types[i])
      verify(types.join(" ").indexOf("QQuickTextEdit") !== -1)
    }

    function test_the_control_experiment_works() {
      // An ordinary TextEdit does paste natively, so "nothing was pasted"
      // and "still SENTINEL" below mean something.
      compare(clipboardNow(), "SENTINEL")
      if (hasPrimary) compare(primaryNow(), "SENTINEL")
    }

    function test_the_platform_has_a_primary_selection() {
      if (Qt.platform.pluginName !== "xcb" && Qt.platform.pluginName !== "wayland") skip("no primary selection without a display server")
      verify(hasPrimary)
    }

    // ── typing ─────────────────────────────────────────────────────────
    function test_typing() {
      keyClick(Qt.Key_H); keyClick(Qt.Key_I)
      compare(entry.text, "hi")
      keyClick(Qt.Key_Backspace)
      compare(entry.text, "h")
      keyClick(Qt.Key_Left); keyClick(Qt.Key_A)
      compare(entry.text, "ah")
    }

    function test_enter_escape_down_tab() {
      keyClick(Qt.Key_A)
      keyClick(Qt.Key_Return); keyClick(Qt.Key_Enter)
      keyClick(Qt.Key_Return, Qt.ShiftModifier)
      keyClick(Qt.Key_Escape)
      keyClick(Qt.Key_Down)
      keyClick(Qt.Key_Tab); keyClick(Qt.Key_Backtab)
      compare(entry.text, "a")
      compare(acceptSpy.count, 3)
      compare(cancelSpy.count, 1)
      compare(downSpy.count, 1)
      verify(entry.activeFocus)
    }

    // ── paste ──────────────────────────────────────────────────────────
    function test_paste_keys_never_paste_natively() {
      keyClick(Qt.Key_A)
      keySequence(StandardKey.Paste)
      keyClick(Qt.Key_V, Qt.ControlModifier)
      keyClick(Qt.Key_V, Qt.ControlModifier | Qt.ShiftModifier)
      keyClick(Qt.Key_Insert, Qt.ShiftModifier)
      keyClick(Qt.Key_Insert, Qt.ShiftModifier | Qt.ControlModifier)
      compare(entry.text, "a")
      compare(pasteSpy.count, 5)
      for (var i = 0; i < pasteSpy.count; i++) compare(pasteSpy.signalArguments[i][0], false)
    }

    function test_a_middle_click_asks_instead_of_pasting() {
      entry.text = "hello brave world"
      click(over(entry, 6), Qt.MiddleButton)
      compare(entry.text, "hello brave world")
      compare(pasteSpy.count, 1)
      compare(pasteSpy.signalArguments[0][0], true)
      compare(entry.cursorPosition, 6)
    }

    // Every press lands on the shield, whatever is already held and wherever
    // in the box it is; so the editor never holds the pointer, and a release
    // can never reach it.
    function test_every_press_is_the_shields() {
      var shield = findChild(entry, "shield")
      var spots = [over(entry, 0), Qt.point(entry.x + 3, entry.y + 3),
                   Qt.point(entry.x + entry.width - 3, entry.y + entry.height - 3)]
      for (var s = 0; s < spots.length; s++) {
        for (var first = 0; first < all.length; first++) {
          for (var second = 0; second < all.length; second++) {
            if (second === first) continue
            letGo()
            compare(shield.pressedButtons, Qt.NoButton)
            down(spots[s], all[first])
            compare(shield.pressedButtons, all[first])
            down(spots[s], all[second])
            compare(shield.pressedButtons, all[first] | all[second])
          }
        }
      }
    }

    function test_no_gesture_pastes_natively() {
      var inside = over(entry, 0)
      var pad = Qt.point(entry.x + 3, entry.y + 3)
      var away = Qt.point(entry.x + 60, entry.y - 50)
      var L = Qt.LeftButton, M = Qt.MiddleButton, R = Qt.RightButton
      var gestures = {
        "middle click": function() { click(inside, M) },
        "left held, middle click": function() { down(inside, L); down(inside, M); up(inside, M); up(inside, L) },
        "middle held, left click": function() { down(inside, M); down(inside, L); up(inside, L); up(inside, M) },
        "middle held, left down, middle up": function() { down(inside, M); down(inside, L); up(inside, M); up(inside, L) },
        "right held, middle click": function() { down(inside, R); down(inside, M); up(inside, M); up(inside, R) },
        "left dragged out, middle clicked twice": function() {
          down(inside, L); drag(away, L); down(away, M); up(away, M); down(away, M); up(away, M); up(away, L) },
        "left dragged out, middle down, back in, middle up": function() {
          down(inside, L); drag(away, L); down(away, M); drag(inside, L | M); up(inside, M); up(inside, L) },
        "middle down outside, up inside": function() { down(away, M); drag(inside, M); up(inside, M) },
        "middle down inside, up outside": function() { down(inside, M); drag(away, M); up(away, M) },
        "middle double click": function() { mouseDoubleClickSequence(scene, inside.x, inside.y, M) },
        "middle click on the padding": function() { click(pad, M) },
        "left held on the padding, middle click": function() { down(pad, L); down(pad, M); up(pad, M); up(pad, L) },
        "left double click, middle click": function() { mouseDoubleClickSequence(scene, inside.x, inside.y, L); click(inside, M) },
        "shift and control with middle click": function() { click(inside, M, Qt.ShiftModifier); click(inside, M, Qt.ControlModifier) },
        "all three, released in turn": function() { down(inside, L); down(inside, R); down(inside, M); up(inside, L); up(inside, M); up(inside, R) }
      }
      for (var name in gestures) {
        letGo()
        own()
        entry.text = "draft"
        entry.forceActiveFocus()
        gestures[name]()
        compare(entry.text, "draft", name)
      }
    }

    // ── selecting, without Qt publishing it ────────────────────────────
    function test_mouse_selection() {
      entry.text = "hello brave world"
      down(over(entry, 6), Qt.LeftButton); drag(over(entry, 11), Qt.LeftButton); up(over(entry, 11), Qt.LeftButton)
      compare(entry.selectedText, "brave")
      click(over(entry, 2), Qt.LeftButton)
      compare(entry.selectedText, "")
      compare(entry.cursorPosition, 2)
      click(over(entry, 5), Qt.LeftButton, Qt.ShiftModifier)
      compare(entry.selectedText, "llo")
      mouseDoubleClickSequence(scene, over(entry, 8).x, over(entry, 8).y, Qt.LeftButton)
      compare(entry.selectedText, "brave")
      click(over(entry, 8), Qt.LeftButton)        // the third click
      compare(entry.selectedText, "hello brave world")
      verifyUntouched("mouse selection")
    }

    function test_a_click_on_the_padding_focuses() {
      plain.forceActiveFocus()
      verify(!entry.activeFocus)
      click(Qt.point(entry.x + 3, entry.y + 3), Qt.LeftButton)
      verify(entry.activeFocus)
    }

    function test_keyboard_selection() {
      entry.text = "hello brave world"
      click(over(entry, 11), Qt.LeftButton)
      keyClick(Qt.Key_Left, Qt.ShiftModifier); keyClick(Qt.Key_Left, Qt.ShiftModifier)
      compare(entry.selectedText, "ve")
      keyClick(Qt.Key_Right, Qt.ShiftModifier)
      compare(entry.selectedText, "e")
      keyClick(Qt.Key_Left, Qt.ShiftModifier | Qt.ControlModifier)
      compare(entry.selectedText, "brave")
      keyClick(Qt.Key_Home, Qt.ShiftModifier)
      compare(entry.selectedText, "hello brave")
      keyClick(Qt.Key_End, Qt.ShiftModifier)
      compare(entry.selectedText, " world")
      keySequence(StandardKey.SelectAll)
      compare(entry.selectedText, "hello brave world")
      keyClick(Qt.Key_A, Qt.ControlModifier)
      compare(entry.selectedText, "hello brave world")
      verifyUntouched("keyboard selection")
    }

    function test_keyboard_selection_across_lines() {
      wide.forceActiveFocus()
      wide.text = "word ".repeat(30).trim()
      var edit = findChild(wide, "edit")
      verify(edit.lineCount >= 2)
      edit.cursorPosition = 3
      keyClick(Qt.Key_Down, Qt.ShiftModifier)
      verify(wide.selectedText.length > 20)
      keyClick(Qt.Key_Up, Qt.ShiftModifier)
      compare(wide.selectedText, "")
      keyClick(Qt.Key_End, Qt.ShiftModifier)
      verify(wide.selectedText.length > 10 && wide.selectedText.length < wide.length - 10)
      keyClick(Qt.Key_End, Qt.ShiftModifier | Qt.ControlModifier)
      compare(wide.selectedText.length, wide.length - 3)
      keyClick(Qt.Key_PageUp, Qt.ShiftModifier)
      compare(wide.selectedText, "wor")
    }

    // No key is left to TextEdit while text is selected, so its own
    // "publish what is selected" after a handled key never has anything.
    function test_no_key_leaves_a_selection_for_qt_to_publish() {
      var keys = [[Qt.Key_Left, 0], [Qt.Key_Right, 0], [Qt.Key_Up, 0], [Qt.Key_Home, 0], [Qt.Key_End, 0],
                  [Qt.Key_Left, Qt.ControlModifier], [Qt.Key_End, Qt.ControlModifier],
                  [Qt.Key_PageUp, 0], [Qt.Key_PageDown, 0],
                  [Qt.Key_Z, Qt.ControlModifier], [Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier], [Qt.Key_Y, Qt.ControlModifier],
                  [Qt.Key_Direction_L, 0], [Qt.Key_Direction_R, 0], [Qt.Key_F5, 0], [Qt.Key_Insert, 0],
                  [Qt.Key_Backspace, 0], [Qt.Key_Delete, 0], [Qt.Key_Backspace, Qt.ControlModifier],
                  [Qt.Key_Delete, Qt.ControlModifier], [Qt.Key_K, Qt.ControlModifier], [Qt.Key_X, 0],
                  [Qt.Key_Shift, 0], [Qt.Key_Control, 0], [Qt.Key_Alt, 0]]
      for (var i = 0; i < keys.length; i++) {
        own()
        entry.text = "hello brave world"
        entry.forceActiveFocus()
        findChild(entry, "edit").select(6, 11)
        keyClick(keys[i][0], keys[i][1])
        verifyUntouched("key " + keys[i][0] + " with modifiers " + keys[i][1])
      }
    }

    function test_selection_is_used_up_or_dropped() {
      var edit = findChild(entry, "edit")
      entry.text = "hello brave world"; edit.select(6, 11); keyClick(Qt.Key_X)
      compare(entry.text, "hello x world")
      entry.text = "hello brave world"; edit.select(6, 11); keyClick(Qt.Key_Backspace)
      compare(entry.text, "hello  world")
      entry.text = "hello brave world"; edit.select(6, 11); keyClick(Qt.Key_Delete)
      compare(entry.text, "hello  world")
      entry.text = "hello brave world"; edit.select(6, 11); keyClick(Qt.Key_Right)
      compare(entry.text, "hello brave world")
      compare(entry.selectedText, "")
      // A held modifier does not drop it: Ctrl has to come before C.
      edit.select(6, 11); keyClick(Qt.Key_Control); keyClick(Qt.Key_Shift)
      compare(entry.selectedText, "brave")
    }

    function test_undo_and_redo_still_work() {
      keyClick(Qt.Key_A); keyClick(Qt.Key_B)
      compare(entry.text, "ab")
      keySequence(StandardKey.Undo)
      verify(entry.text.length < 2)
      keySequence(StandardKey.Redo)
      compare(entry.text, "ab")
    }

    // ── copy and cut ───────────────────────────────────────────────────
    function test_copy_and_cut_ask_instead_of_using_qt() {
      var edit = findChild(entry, "edit")
      entry.text = "hello brave world"
      keySequence(StandardKey.Copy); keySequence(StandardKey.Cut)
      compare(copySpy.count, 0)                    // nothing selected, nothing to hand over
      edit.select(6, 11)
      keySequence(StandardKey.Copy)
      keyClick(Qt.Key_C, Qt.ControlModifier)
      keyClick(Qt.Key_Insert, Qt.ControlModifier)
      compare(copySpy.count, 3)
      compare(copySpy.signalArguments[2][0], "brave")
      compare(entry.text, "hello brave world")
      keySequence(StandardKey.Cut)
      compare(copySpy.count, 4)
      compare(copySpy.signalArguments[3][0], "brave")
      compare(entry.text, "hello  world")
      edit.select(0, 5)
      keyClick(Qt.Key_Delete, Qt.ShiftModifier)
      compare(copySpy.signalArguments[4][0], "hello")
      compare(entry.text, "  world")
      edit.select(0, 2)
      keyClick(Qt.Key_X, Qt.ControlModifier)
      compare(entry.text, "world")
      verifyUntouched("copy and cut")
    }

    // ── limits ─────────────────────────────────────────────────────────
    function test_insert_text_is_one_bounded_paragraph() {
      entry.maxLength = 12
      entry.insertText("one\ntwo\r\n\tthree and far too long")
      compare(entry.text, "one two thre")
      compare(entry.length, 12)
      entry.insertText("more")
      compare(entry.text, "one two thre")
      entry.maxLength = 40
    }

    function test_insert_text_replaces_the_selection_at_the_cursor() {
      wide.forceActiveFocus()
      wide.text = "hello world"
      findChild(wide, "edit").select(0, 5)
      wide.insertText("bye")
      compare(wide.text, "bye world")
      compare(wide.cursorPosition, 3)
    }

    function test_never_ends_inside_a_surrogate_pair() {
      entry.maxLength = 12
      entry.text = "12345678901"
      entry.insertText("😀")
      compare(entry.text, "12345678901")
      compare(entry.fitted("ab😀", 3), "ab")
      compare(entry.fitted("ab😀", 4), "ab😀")
      entry.maxLength = 40
      entry.text = "a😀b"
      findChild(entry, "edit").cursorPosition = 3
      keyClick(Qt.Key_Left, Qt.ShiftModifier)
      compare(entry.selectedText, "😀")
    }

    function test_typing_and_assignment_respect_the_limits() {
      for (var i = 0; i < 60; i++) keyClick(Qt.Key_X)
      compare(entry.length, 40)
      entry.text = "a\nb"
      compare(entry.text, "a b")
    }

    function test_grows_to_max_lines_then_stops() {
      var one = wide.implicitHeight
      wide.text = "word ".repeat(70)
      verify(wide.implicitHeight > one * 2.5)
      verify(wide.implicitHeight <= one * 3 + 2)
    }

    // ── a message ──────────────────────────────────────────────────────
    function test_message_text_selects_and_copies_without_qt() {
      var edit = findChild(message, "edit")
      down(over(message, 2), Qt.LeftButton); drag(over(message, 9), Qt.LeftButton); up(over(message, 9), Qt.LeftButton)
      compare(message.selectedText, "message")
      verify(edit.activeFocus)
      keySequence(StandardKey.Copy)
      keyClick(Qt.Key_Insert, Qt.ControlModifier)
      compare(messageCopySpy.count, 2)
      compare(messageCopySpy.signalArguments[1][0], "message")
      mouseDoubleClickSequence(scene, over(message, 12).x, over(message, 12).y, Qt.LeftButton)
      compare(message.selectedText, "from")
      keySequence(StandardKey.SelectAll)
      compare(message.selectedText, "a message from the phone")
      click(over(message, 3), Qt.RightButton)
      compare(messageCopySpy.signalArguments[2][0], "a message from the phone")
      verifyUntouched("message text")
    }

    function test_message_text_cannot_be_changed() {
      var edit = findChild(message, "edit")
      click(over(message, 3), Qt.LeftButton)
      verify(edit.activeFocus)
      keyClick(Qt.Key_X); keyClick(Qt.Key_Backspace); keyClick(Qt.Key_Delete)
      keySequence(StandardKey.Paste); keySequence(StandardKey.Cut)
      click(over(message, 3), Qt.MiddleButton)
      down(over(message, 3), Qt.LeftButton); down(over(message, 3), Qt.MiddleButton)
      up(over(message, 3), Qt.MiddleButton); up(over(message, 3), Qt.LeftButton)
      compare(message.text, "a message from the phone")
      verifyUntouched("message keys and clicks")
    }
  }
}
