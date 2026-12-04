import QtQuick

// The reply and dialer boxes. Built on TextEdit, not TextField/TextInput, and
// arranged so that Qt neither reads nor publishes the clipboard or the
// primary selection for it, by any key or any pointer gesture:
//
//  - A writable TextInput asks the clipboard for its whole text every time the
//    clipboard changes, just to keep canPaste current (Qt before the fix for
//    QTBUG-149610). That read runs on the shell's GUI thread with no size
//    limit, so a hostile clipboard owner could stall the shell while one of
//    these boxes exists. TextEdit only looks at which formats are offered.
//  - The pointer never reaches the TextEdit: TextShield takes every button
//    over the whole box, so there is no native middle-click paste and no
//    selection published by the mouse.
//  - The keys that would paste, copy, cut, or select and publish are handled
//    here before the TextEdit sees them, and no other key reaches it while
//    text is selected. Paste raises pasteRequested() and copy and cut raise
//    copyRequested(); the service fetches or hands over the text in separate
//    processes, bounded in size and time.
//
// Only QtQuick is imported so tests/tst_textentry.qml can load this file
// without the shell; Panel.qml adds the shell's look.
FocusScope {
  id: root

  property alias text: edit.text
  property alias font: edit.font
  property alias color: edit.color
  property alias selectionColor: edit.selectionColor
  property alias selectedTextColor: edit.selectedTextColor
  readonly property alias length: edit.length
  readonly property alias cursorPosition: edit.cursorPosition
  readonly property alias selectedText: edit.selectedText
  property string placeholderText: ""
  property color placeholderTextColor: Qt.darker(edit.color, 1.6)
  // 1 keeps the text on one line and scrolls sideways. More lets the box wrap
  // and grow to that many lines, then scroll.
  property int maxLines: 1
  property int maxLength: 256
  property real leftPadding: 0
  property real rightPadding: 0
  property real topPadding: 0
  property real bottomPadding: 0
  property Item background: null
  // What this box is for at the moment, in its owner's words. A paste asked
  // for under one value is thrown away under another; see PasteGuard.qml.
  property string pasteContext: ""
  readonly property bool hovered: hover.hovered

  signal accepted()
  signal cancelled()
  signal downRequested()
  // primary: the middle-click selection rather than the clipboard.
  signal pasteRequested(bool primary)
  // The selected text, for the clipboard.
  signal copyRequested(string text)

  property real _scrollX: 0
  property real _scrollY: 0
  property bool _enforcing: false

  // Line breaks of every kind, and tabs. The three beyond ASCII (next line,
  // line separator, paragraph separator) are added by code point so that this
  // file holds no invisible characters.
  readonly property var _breaks: new RegExp("[\\r\\n\\t\\x0b\\x0c" + String.fromCharCode(0x85, 0x2028, 0x2029) + "]+", "g")

  // One paragraph, no tabs: these are single messages and search terms.
  function singleLine(value) {
    return String(value === undefined || value === null ? "" : value).replace(_breaks, " ")
  }

  // The first `count` UTF-16 units of `value`, never ending inside a pair.
  function fitted(value, count) {
    if (value.length <= count) return value
    var cut = Math.max(0, count)
    var last = cut > 0 ? value.charCodeAt(cut - 1) : 0
    if (last >= 0xD800 && last <= 0xDBFF) cut -= 1
    return value.substring(0, cut)
  }

  // Text from outside the keyboard (a paste): replaces the selection, lands
  // at the cursor, and is cut to what still fits.
  function insertText(value) {
    var t = singleLine(value)
    _removeSelection()
    t = fitted(t, maxLength - edit.length)
    if (t !== "") edit.insert(edit.cursorPosition, t)
  }

  // Whatever put it there (typing, an input method, an assignment), the text
  // stays one paragraph within maxLength.
  function _enforce() {
    if (_enforcing) return
    var now = edit.text
    var want = fitted(singleLine(now), maxLength)
    if (want === now) return
    _enforcing = true
    var at = edit.cursorPosition
    edit.text = want
    edit.cursorPosition = Math.min(at, edit.length)
    _enforcing = false
  }

  function _follow() {
    var c = edit.cursorRectangle
    var x = _scrollX
    var y = _scrollY
    if (c.x < x) x = c.x
    else if (c.x + c.width > x + viewport.width) x = c.x + c.width - viewport.width
    if (c.y < y) y = c.y
    else if (c.y + c.height > y + viewport.height) y = c.y + c.height - viewport.height
    _scrollX = Math.max(0, Math.min(x, Math.max(0, edit.width - viewport.width)))
    _scrollY = Math.max(0, Math.min(y, Math.max(0, edit.height - viewport.height)))
  }

  function _hasSelection() { return edit.selectionStart !== edit.selectionEnd }

  function _removeSelection() {
    if (_hasSelection()) edit.remove(edit.selectionStart, edit.selectionEnd)
  }

  // ── Keys ──────────────────────────────────────────────────────────────
  //
  // TextEdit, after any key press it handles, publishes whatever is selected
  // as the primary selection, and its copy, cut and paste use the clipboard
  // directly. So: the keys that select, copy, cut, paste or might leave a
  // selection standing are done here with TextEdit's own functions, which
  // touch neither; and before any other key is left to TextEdit, a selection
  // is either used up (typing, Backspace, Delete) or dropped (moving on).
  // TextEdit therefore never handles a key while text is selected.

  readonly property var _movementKeys: [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down,
                                        Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown]
  readonly property var _selectKeys: [StandardKey.SelectNextChar, StandardKey.SelectPreviousChar,
    StandardKey.SelectNextWord, StandardKey.SelectPreviousWord, StandardKey.SelectNextLine,
    StandardKey.SelectPreviousLine, StandardKey.SelectStartOfLine, StandardKey.SelectEndOfLine,
    StandardKey.SelectStartOfBlock, StandardKey.SelectEndOfBlock, StandardKey.SelectStartOfDocument,
    StandardKey.SelectEndOfDocument, StandardKey.SelectNextPage, StandardKey.SelectPreviousPage]
  readonly property var _passiveKeys: [Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta, Qt.Key_AltGr,
    Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Hyper_L, Qt.Key_Hyper_R, Qt.Key_CapsLock, Qt.Key_NumLock,
    Qt.Key_ScrollLock, Qt.Key_unknown]

  function _isSelectKey(event) {
    if ((event.modifiers & Qt.ShiftModifier) && _movementKeys.indexOf(event.key) !== -1) return true
    for (var i = 0; i < _selectKeys.length; i++) if (event.matches(_selectKeys[i])) return true
    return false
  }

  // Composing keys (Multi_key, the dead keys and their neighbours): the text
  // they end in replaces the selection, so the selection stays for them.
  function _isComposing(key) { return key >= 0x01001120 && key <= 0x010012ff }

  function _isSpace(position) { return /\s/.test(edit.text.charAt(position)) }

  function _wordLeft(position) {
    var p = position
    while (p > 0 && _isSpace(p - 1)) p--
    while (p > 0 && !_isSpace(p - 1)) p--
    return p
  }

  function _wordRight(position) {
    var p = position
    var n = edit.length
    while (p < n && !_isSpace(p)) p++
    while (p < n && _isSpace(p)) p++
    return p
  }

  function _pairBefore(position) {
    var c = position > 1 ? edit.text.charCodeAt(position - 1) : 0
    return c >= 0xDC00 && c <= 0xDFFF
  }

  function _pairAt(position) {
    var c = position < edit.length - 1 ? edit.text.charCodeAt(position) : 0
    return c >= 0xD800 && c <= 0xDBFF
  }

  // Where a movement key takes the cursor, for extending the selection.
  function _target(key, wide) {
    var p = edit.cursorPosition
    var n = edit.length
    var c = edit.cursorRectangle
    var middle = c.y + c.height / 2
    if (key === Qt.Key_Left) return wide ? _wordLeft(p) : Math.max(0, p - (_pairBefore(p) ? 2 : 1))
    if (key === Qt.Key_Right) return wide ? _wordRight(p) : Math.min(n, p + (_pairAt(p) ? 2 : 1))
    if (key === Qt.Key_Home) return wide || maxLines <= 1 ? 0 : edit.positionAt(0, middle)
    if (key === Qt.Key_End) return wide || maxLines <= 1 ? n : edit.positionAt(edit.width, middle)
    if (key === Qt.Key_Up) return c.y - c.height < 0 ? 0 : edit.positionAt(c.x, middle - c.height)
    if (key === Qt.Key_Down) return c.y + 2 * c.height > edit.contentHeight ? n : edit.positionAt(c.x, middle + c.height)
    return key === Qt.Key_PageUp ? 0 : n
  }

  function _key(event) {
    var key = event.key
    var mods = event.modifiers
    var ctrl = (mods & Qt.ControlModifier) !== 0
    var shift = (mods & Qt.ShiftModifier) !== 0
    var handled = true

    if (event.matches(StandardKey.Paste) || key === Qt.Key_Paste || (ctrl && key === Qt.Key_V)
        || (shift && key === Qt.Key_Insert)) {
      root.pasteRequested(false)
    } else if (event.matches(StandardKey.Cut) || key === Qt.Key_Cut || (ctrl && key === Qt.Key_X)
               || (shift && key === Qt.Key_Delete)) {
      if (_hasSelection()) {
        root.copyRequested(edit.selectedText)
        _removeSelection()
      }
    } else if (event.matches(StandardKey.Copy) || key === Qt.Key_Copy
               || (ctrl && (key === Qt.Key_C || key === Qt.Key_Insert))) {
      if (_hasSelection()) root.copyRequested(edit.selectedText)
    } else if (event.matches(StandardKey.SelectAll) || (ctrl && key === Qt.Key_A)) {
      edit.select(0, edit.length)
    } else if (_isSelectKey(event)) {
      edit.moveCursorSelection(_target(key, ctrl), TextEdit.SelectCharacters)
    } else if (event.matches(StandardKey.Undo)) {
      edit.deselect()
      edit.undo()
    } else if (event.matches(StandardKey.Redo)) {
      edit.deselect()
      edit.redo()
    } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      root.accepted()
    } else if (key === Qt.Key_Escape) {
      root.cancelled()
    } else if (key === Qt.Key_Down && maxLines <= 1) {
      root.downRequested()
    } else if (key === Qt.Key_Tab || key === Qt.Key_Backtab || key === Qt.Key_Menu
               || key === Qt.Key_Direction_L || key === Qt.Key_Direction_R) {
      // Swallowed: no tab in the text, no menu, no change of direction.
    } else if ((key === Qt.Key_Backspace || key === Qt.Key_Delete) && _hasSelection()) {
      _removeSelection()
    } else {
      handled = false
      if (_hasSelection() && _passiveKeys.indexOf(key) === -1 && !_isComposing(key)) {
        var typed = event.text.length > 0 && event.text.charCodeAt(0) >= 0x20 && event.text.charCodeAt(0) !== 0x7f
                    && !(mods & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
        // Typing takes the selection's place; anything else lets go of it.
        if (typed) _removeSelection()
        else edit.deselect()
      }
    }
    event.accepted = handled
  }

  implicitWidth: 200
  implicitHeight: viewport.height + topPadding + bottomPadding

  onBackgroundChanged: {
    if (!background) return
    background.parent = root
    background.z = -1
    background.anchors.fill = root
  }

  FontMetrics {
    id: metrics
    font: edit.font
  }

  HoverHandler { id: hover }

  Item {
    id: viewport
    x: root.leftPadding
    y: root.topPadding
    width: Math.max(1, root.width - root.leftPadding - root.rightPadding)
    height: Math.ceil(Math.max(metrics.lineSpacing, Math.min(edit.implicitHeight, Math.max(1, root.maxLines) * metrics.lineSpacing)))
    clip: true
    onWidthChanged: root._follow()
    onHeightChanged: root._follow()

    TextEdit {
      id: edit
      objectName: "edit"
      x: -root._scrollX
      y: -root._scrollY
      width: root.maxLines <= 1 ? Math.max(viewport.width, implicitWidth) : viewport.width
      focus: true
      textFormat: TextEdit.PlainText
      wrapMode: root.maxLines <= 1 ? TextEdit.NoWrap : TextEdit.Wrap
      // The pointer is TextShield's; see there.
      selectByMouse: false
      activeFocusOnPress: false
      persistentSelection: false

      onTextChanged: root._enforce()
      onCursorRectangleChanged: root._follow()
      onWidthChanged: root._follow()
      onHeightChanged: root._follow()

      // Before TextEdit's own handling (Keys.BeforeItem is the default).
      Keys.onPressed: function(event) { root._key(event) }
    }

    Text {
      objectName: "placeholder"
      visible: edit.length === 0 && edit.preeditText === ""
      width: viewport.width
      textFormat: Text.PlainText
      text: root.placeholderText
      color: root.placeholderTextColor
      font: edit.font
      elide: Text.ElideRight
    }
  }

  // Over the whole box, padding included, and above everything in it.
  TextShield {
    objectName: "shield"
    anchors.fill: parent
    editor: edit
    onMiddleClicked: root.pasteRequested(true)
  }
}
