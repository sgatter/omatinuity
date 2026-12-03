import QtQuick

// The text of one message: read-only, and selectable without Qt ever putting
// it on the clipboard or the primary selection itself (TextShield.qml says
// why that matters). The mouse goes through the shield; the copy keys and a
// click with another button raise copyRequested(), which the panel answers
// with wl-copy, a separate process.
Item {
  id: root

  property alias text: edit.text
  property alias font: edit.font
  property alias color: edit.color
  property alias selectionColor: edit.selectionColor
  property alias selectedTextColor: edit.selectedTextColor
  readonly property alias contentHeight: edit.contentHeight
  readonly property alias selectedText: edit.selectedText

  // The selection for the copy keys, the whole message for a click.
  signal copyRequested(string text)

  implicitWidth: edit.implicitWidth
  implicitHeight: edit.implicitHeight

  TextEdit {
    id: edit
    objectName: "edit"
    anchors.fill: parent
    textFormat: TextEdit.PlainText
    wrapMode: TextEdit.Wrap
    readOnly: true
    selectByMouse: false
    selectByKeyboard: false
    activeFocusOnPress: false
    persistentSelection: false

    // Before TextEdit's own handling, which would copy or select and publish.
    // Every other key it ignores, being read-only.
    Keys.onPressed: function(event) {
      var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
      if (event.matches(StandardKey.Copy) || event.key === Qt.Key_Copy
          || (ctrl && (event.key === Qt.Key_C || event.key === Qt.Key_Insert))) {
        root.copyRequested(edit.selectedText !== "" ? edit.selectedText : edit.text)
        event.accepted = true
      } else if (event.matches(StandardKey.SelectAll) || (ctrl && event.key === Qt.Key_A)) {
        edit.select(0, edit.length)
        event.accepted = true
      } else if (event.matches(StandardKey.Cut) || event.matches(StandardKey.Paste)) {
        event.accepted = true
      }
    }
  }

  TextShield {
    objectName: "shield"
    anchors.fill: parent
    editor: edit
    onOtherClicked: root.copyRequested(edit.text)
  }
}
