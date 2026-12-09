import QtQuick

// A paste is fetched by the helper and can take two seconds to come back. By
// then the box that asked may be for something else: the reply box is one box
// for every conversation, so the text could land in a draft to another person.
//
// Two rules keep a text from ever reaching anything but the request it was
// fetched for:
//
//  1. One at a time, until the helper is gone. The guard is taken when a box
//     asks and is given back only when the helper started for that request
//     has exited (or could not be started). Giving a paste up, because the
//     user moved on or because it took too long, does not give the guard
//     back: stopping a process takes time, and its answer may already be
//     written. No second helper is started while the first still exists.
//
//  2. Every text names its request. A request gets a number; the helper is
//     sent it and returns it with the answer, and an answer carrying another
//     number, or none, is thrown away. This does not rest on rule 1, nor on
//     anything the service keeps track of: the number travels with the text.
//
// The service also passes, with every event (given up, exited, gone), the
// number of the request it started the helper for, and an event for another
// request than the one under way changes nothing. That is a cross-check, not
// a second proof: the service knows which request an exit belongs to only
// because of rule 1.
//
// An answer that passes both is handed over only if the box is still focused
// and still for what it was for when it asked (its pasteContext, which the
// panel changes whenever a conversation or the dialer is opened, left or
// closed).
QtObject {
  id: guard

  // The request under way: { id, target, context, wanted }, or null.
  property var _run: null
  property int _last: 0

  // Taken: a helper was started and has not been seen to go.
  readonly property bool busy: _run !== null
  // The number of the request under way; 0 when there is none.
  readonly property int currentId: _run !== null ? _run.id : 0
  // Its answer is still wanted.
  readonly property bool wanted: _run !== null && _run.wanted

  // A box asks. Returns this request's number, never 0, for the helper to be
  // started with; or 0 when there is no box or the guard is taken, and then
  // nothing may be started.
  function ask(target) {
    if (!target || _run !== null) return 0
    _last = _last >= 2000000000 ? 1 : _last + 1
    _run = { id: _last, target: target, context: String(target.pasteContext), wanted: true }
    return _last
  }

  // Request `id` is given up: whatever comes back will not be used. The guard
  // stays taken until finished() or gone() says the helper is no more.
  function abandon(id) {
    if (_run === null || _run.id !== id) return
    _run = { id: _run.id, target: _run.target, context: _run.context, wanted: false }
  }

  // The helper started for request `id` has exited; `answerId` is the number
  // its output carried, 0 if it carried none. Gives the guard back, and
  // returns the box to hand the text to, or null when it must be thrown away.
  function finished(id, answerId) {
    if (_run === null || _run.id !== id) return null
    var run = _run
    _run = null
    if (!run.wanted || answerId !== run.id || !run.target) return null
    if (!run.target.activeFocus) return null
    if (String(run.target.pasteContext) !== run.context) return null
    return run.target
  }

  // The helper for request `id` is gone without an exit to report: it could
  // not be started. Gives the guard back. True if an answer was still wanted.
  function gone(id) {
    if (_run === null || _run.id !== id) return false
    var wasWanted = _run.wanted
    _run = null
    return wasWanted
  }
}
