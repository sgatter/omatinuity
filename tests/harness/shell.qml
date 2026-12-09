import QtQuick
import Quickshell

// Drives the plugin's real Service.qml and PasteGuard.qml in a Quickshell of
// its own, against tests/harness/fake_helper.py, and prints what each text
// box received. No window is opened. See tests/test_paste_race.py.
//
// The service gives a paste up after 1.5 s here and kills its helper 1 s after
// asking it to stop. Requests are numbered from 1 in the order they were
// taken; a refused one gets no number.
ShellRoot {
  id: harness

  component Box: QtObject {
    property bool activeFocus: true
    property string pasteContext: "box"
    property string text: ""
    function insertText(t) { text += t }
  }

  property Box a: Box {}   // 1: answered, then its helper lingers; given up for taking too long
  property Box b: Box {}   // 2: asked for again and again while that helper is still there
  property Box c: Box {}   // 3: answered, then its helper lingers; cancelled by navigation a moment later
  property Box d: Box {}   // 4: asked for again and again after that
  property Box e: Box {}   // 5: nothing special
  property Box f: Box {}   // 6: the box is for something else by the time the text arrives
  property Box g: Box {}   // 7: takes too long, but its helper stops when asked
  property Box h: Box {}   // 8: asked for again and again meanwhile
  property Box i: Box {}   // 9: cancelled in the same breath, before its helper has got anywhere
  property Box j: Box {}   // 10: asked for again and again after that
  property Box k: Box {}   // 11: its helper ends without a word

  // `messages` holds [step, text] for every change of the service's message
  // line to a message (the same message again while it is up is no change), and
  // `searchesShown` [search, name of the contact shown] every time the
  // contacts shown were said to answer another search, in order.
  property var seen: ({ refusedWhileFirstLingered: 0, refusedAfterCancel: 0, messages: [], searchesShown: [] })
  property double startedAt: 0
  property double markAt: 0
  property int ticks: 0
  property int step: 0
  readonly property int done: 99

  Service {
    id: svc
    pasteTimeoutMs: 1500
    pasteKillMs: 1000
  }

  Connections {
    target: svc
    function onActionStatusChanged() {
      if (svc.actionStatus !== "") harness.seen.messages.push([harness.step, svc.actionStatus])
    }
    function onContactQueryChanged() {
      if (svc.contactQuery === "") return
      harness.seen.searchesShown.push([svc.contactQuery,
                                       svc.contactResults.length === 1 ? String(svc.contactResults[0].name) : ""])
    }
  }

  // On to step `n`, with the message line wiped, so that a message shown
  // again in the next step counts as shown there.
  function go(n) {
    step = n
    svc.actionStatus = ""
  }

  // Printed once; this Quickshell then stays up until the test stops it, so
  // that the test can look at what is still running under it.
  function finish() {
    step = done
    console.log("HARNESS " + JSON.stringify({ a: a.text, b: b.text, c: c.text, d: d.text, e: e.text, f: f.text,
                                              g: g.text, h: h.text, i: i.text, j: j.text, k: k.text, seen: seen }))
  }

  Timer {
    interval: 25
    repeat: true
    running: true
    onTriggered: {
      if (harness.step === harness.done) return
      // Stuck somewhere: give up after 2400 ticks, a minute or more. Counted
      // in ticks, so that a clock that jumps cannot set it off.
      harness.ticks += 1
      if (harness.ticks > 2400) {
        harness.seen.stuckAtStep = harness.step
        harness.finish()
        return
      }
      var now = Date.now()

      if (harness.step === 0) {
        harness.startedAt = now
        harness.seen.firstAccepted = svc.paste(harness.a, false)
        harness.go(1)
      } else if (harness.step === 1) {
        // It may only be taken once the first helper has really gone, which
        // takes its being killed: 1.5 s to give up, 1 s more to kill.
        if (svc.paste(harness.b, false)) {
          harness.seen.secondAcceptedAfterMs = now - harness.startedAt
          harness.go(2)
        } else if (now - harness.startedAt > 1700) {
          harness.seen.refusedWhileFirstLingered += 1      // given up already, and still refused
        }
      } else if (harness.step === 2 && !svc.pasteBusy) {
        harness.seen.thirdAccepted = svc.paste(harness.c, false)
        harness.markAt = now
        harness.go(3)
      } else if (harness.step === 3 && now - harness.markAt >= 600) {
        // By now its helper has answered and will not stop when asked. The
        // user moves on, well before the paste would be given up for time.
        svc.cancelPaste()
        harness.seen.busyRightAfterCancel = svc.pasteBusy
        harness.markAt = now
        harness.go(4)
      } else if (harness.step === 4) {
        if (svc.paste(harness.d, false)) {
          harness.seen.fourthAcceptedAfterCancelMs = now - harness.markAt
          harness.go(5)
        } else {
          harness.seen.refusedAfterCancel += 1
        }
      } else if (harness.step === 5 && !svc.pasteBusy) {
        harness.seen.fifthAccepted = svc.paste(harness.e, false)
        harness.go(6)
      } else if (harness.step === 6 && !svc.pasteBusy) {
        harness.seen.sixthAccepted = svc.paste(harness.f, false)
        harness.f.pasteContext = "box, later"                // the same box, now for something else
        harness.go(7)
      } else if (harness.step === 7 && !svc.pasteBusy) {
        harness.seen.seventhAccepted = svc.paste(harness.g, false)
        harness.markAt = now
        harness.go(8)
      } else if (harness.step === 8) {
        if (svc.paste(harness.h, false)) {
          harness.seen.eighthAcceptedAfterMs = now - harness.markAt
          harness.go(9)
        }
      } else if (harness.step === 9 && !svc.pasteBusy) {
        harness.seen.ninthAccepted = svc.paste(harness.i, false)
        svc.cancelPaste()                                    // in the same breath
        harness.seen.busyRightAfterInstantCancel = svc.pasteBusy
        harness.go(10)
      } else if (harness.step === 10) {
        if (svc.paste(harness.j, false)) harness.go(11)
      } else if (harness.step === 11 && !svc.pasteBusy) {
        harness.seen.eleventhAccepted = svc.paste(harness.k, false)
        harness.go(12)
      } else if (harness.step === 12 && !svc.pasteBusy) {
        // Two contact searches in one breath: only the second may be shown.
        svc.searchContacts("first")
        svc.searchContacts("second")
        harness.go(13)
      } else if (harness.step === 13 && svc.contactQuery === "second") {
        // A search that takes three seconds, and 300 ms into it another.
        svc.searchContacts("slow")
        harness.markAt = now
        harness.go(14)
      } else if (harness.step === 14 && now - harness.markAt >= 300) {
        svc.searchContacts("quick")
        harness.markAt = now
        harness.go(15)
      } else if (harness.step === 15 && svc.contactQuery === "quick") {
        harness.seen.quickShownAfterMs = now - harness.markAt
        // A search whose helper will not stop and answers anyway, 0.6 s in;
        // and 200 ms into it another, which has to wait for that helper.
        svc.searchContacts("stubborn")
        harness.markAt = now
        harness.go(16)
      } else if (harness.step === 16 && now - harness.markAt >= 200) {
        svc.searchContacts("after")
        harness.go(17)
      } else if (harness.step === 17 && svc.contactQuery === "after") {
        harness.finish()
      }
    }
  }
}
