import QtQuick
import Quickshell

// The helper cannot be started at all. tests/test_paste_race.py runs this
// with a copy of Service.qml in which the interpreter's path is one that does
// not exist. A paste then has to say that it failed and give the guard back,
// or no paste would ever be taken again; and a contact search that waited
// for a helper has to be started when that helper turns out not to start.
ShellRoot {
  id: harness

  component Box: QtObject {
    property bool activeFocus: true
    property string pasteContext: "box"
    property string text: ""
    function insertText(t) { text += t }
  }

  property Box a: Box {}
  property Box b: Box {}
  property var seen: ({ afterFirst: [], afterSecond: [] })
  property int markTick: 0
  property var shown: []
  property int ticks: 0
  property int step: 0
  readonly property int done: 99

  Service { id: svc }

  Connections {
    target: svc
    function onActionStatusChanged() {
      if (svc.actionStatus !== "") harness.shown.push(svc.actionStatus)
    }
  }

  function finish() {
    step = done
    console.log("HARNESS " + JSON.stringify({ a: a.text, b: b.text, seen: seen }))
  }

  Timer {
    interval: 25
    repeat: true
    running: true
    onTriggered: {
      if (harness.step === harness.done) return
      harness.ticks += 1
      if (harness.ticks > 800) {
        harness.seen.stuckAtStep = harness.step
        harness.finish()
        return
      }
      if (harness.step === 0) {
        harness.seen.firstAccepted = svc.paste(harness.a, false)
        harness.step = 1
      } else if (harness.step === 1 && !svc.pasteBusy) {
        harness.seen.afterFirst = harness.shown
        harness.shown = []
        svc.actionStatus = ""
        harness.seen.secondAccepted = svc.paste(harness.b, false)
        harness.step = 2
      } else if (harness.step === 2 && !svc.pasteBusy) {
        harness.seen.afterSecond = harness.shown
        // Two searches in one breath. Whether the second has to wait depends
        // on how soon Qt reports that the first helper did not start.
        svc.searchContacts("one")
        svc.searchContacts("two")
        harness.seen.searchWaitedRightAfter = svc._contactWaiting
        harness.markTick = harness.ticks
        harness.step = 3
      } else if (harness.step === 3 && harness.ticks - harness.markTick >= 40) {
        harness.seen.searchWaitsASecondLater = svc._contactWaiting
        harness.finish()
      }
    }
  }
}
