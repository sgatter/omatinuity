import QtQuick

// A paste is fetched by the helper and can take two seconds to come back. By
// then the box that asked may be for something else: the reply box is one box
// for every conversation, so the text could land in a draft to another person.
//
// This ties a paste to what the box was for when it asked (its pasteContext,
// which the panel changes whenever a conversation or the dialer is opened,
// left or closed). The text is handed over only if the box is still focused
// and still for that; otherwise it is thrown away. Nothing new is asked while
// one is on its way, cancelled or not, so an answer is never taken for the
// answer to a later question.
QtObject {
  id: guard

  property var _asked: null

  // A paste is on its way, or was cancelled and has not come back yet.
  readonly property bool busy: _asked !== null

  // A box asks. False, and nothing to fetch, while another is on its way.
  function ask(target) {
    if (!target || _asked !== null) return false
    _asked = { target: target, context: String(target.pasteContext), cancelled: false }
    return true
  }

  // What is on its way is no longer wanted, whatever comes back.
  function cancel() {
    if (_asked !== null) _asked.cancelled = true
  }

  // It has come back, or failed, or timed out: the box to give the text to,
  // or null when the text must be thrown away.
  function settle() {
    var asked = _asked
    _asked = null
    if (asked === null || asked.cancelled || !asked.target) return null
    if (!asked.target.activeFocus) return null
    if (String(asked.target.pasteContext) !== asked.context) return null
    return asked.target
  }
}
