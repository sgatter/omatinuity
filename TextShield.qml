import QtQuick

// The only way a pointer reaches a TextEdit in this plugin. It lies on top of
// the editor, takes every button, and passes nothing on. The editor never
// sees a press, so it never holds the pointer and never sees a release.
//
// Left to itself, a TextEdit does two things with the mouse that put the
// shell's GUI thread in someone else's hands:
//
//  - On a middle-button release a writable TextEdit pastes the primary
//    selection itself, reading all of it with no limit on size or time.
//  - On a selection made with the mouse, any TextEdit publishes the selected
//    text as the primary selection itself. The shell then has to write it to
//    whoever asks, and waits when that reader does not read.
//
// Here the cursor is placed and text is selected through TextEdit's own
// functions (positionAt, moveCursorSelection, selectWord, select), which touch
// neither the clipboard nor the selection, and a middle click is only
// reported, for the owner to fetch the text through the bounded helper.
MouseArea {
  id: shield

  // The TextEdit this lies on.
  required property TextEdit editor

  // The middle button was clicked; the cursor is already where it was.
  signal middleClicked()
  // Another button, neither left nor middle, was clicked.
  signal otherClicked()

  property bool _selecting: false
  property double _doubleClickAt: 0

  acceptedButtons: Qt.AllButtons
  cursorShape: Qt.IBeamCursor
  // While the mouse selects, a Flickable above must not take the drag for a
  // scroll. A finger may still scroll: it never starts a selection.
  preventStealing: _selecting

  function _at(mouse) {
    var p = mapToItem(editor, mouse.x, mouse.y)
    return editor.positionAt(p.x, p.y)
  }

  onPressed: function(mouse) {
    editor.forceActiveFocus(Qt.MouseFocusReason)
    if (mouse.button !== Qt.LeftButton) return
    if (mouse.source !== Qt.MouseEventNotSynthesized) {
      editor.cursorPosition = _at(mouse)
      return
    }
    if (Date.now() - _doubleClickAt < 400) {
      // The third click: everything.
      editor.select(0, editor.length)
      return
    }
    if (mouse.modifiers & Qt.ShiftModifier) editor.moveCursorSelection(_at(mouse), TextEdit.SelectCharacters)
    else editor.cursorPosition = _at(mouse)
    _selecting = true
  }

  onPositionChanged: function(mouse) {
    if (_selecting && (mouse.buttons & Qt.LeftButton)) editor.moveCursorSelection(_at(mouse), TextEdit.SelectCharacters)
  }

  onReleased: function(mouse) {
    if (mouse.button === Qt.LeftButton) _selecting = false
  }

  onCanceled: _selecting = false

  onDoubleClicked: function(mouse) {
    if (mouse.button !== Qt.LeftButton) return
    _selecting = false
    editor.cursorPosition = _at(mouse)
    editor.selectWord()
    _doubleClickAt = Date.now()
  }

  onClicked: function(mouse) {
    if (mouse.button === Qt.MiddleButton) {
      editor.cursorPosition = _at(mouse)
      shield.middleClicked()
    } else if (mouse.button !== Qt.LeftButton) {
      shield.otherClicked()
    }
  }
}
