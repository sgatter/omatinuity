import QtQuick
import Quickshell
import Quickshell.Io

// Headless state for the Tether widget. Polls backend.py, which reads
// tetherd's state_snapshot over its Unix socket, and runs actions (pairing,
// sending, clipboard) through the same helper. The daemon itself is owned by
// the tetherd.service user unit; the power switch starts and stops that unit.
Item {
  id: root

  property var settings: ({})

  readonly property string backendPath: String(Qt.resolvedUrl("backend.py")).replace(/^file:\/\//, "")
  // The system interpreter by absolute path and isolated (-I): no PATH lookup,
  // no PYTHON* environment, no user site-packages.
  readonly property var backend: ["/usr/bin/python3", "-I", backendPath]

  property bool installed: true
  property bool running: false
  property string unit: "unknown"
  property bool clipboardSync: false
  property bool mdns: false
  property var devices: []
  property var pending: []
  property var received: []
  property var bt: null
  property var threads: []
  property int unread: 0
  property var calls: []
  property bool loaded: false
  property string actionStatus: ""
  property string lastError: ""

  // -1 follows the real state; 0/1 while a start/stop is still settling, so
  // the switch throws the instant it is clicked.
  property int _desired: -1
  readonly property bool active: _desired === -1 ? running : (_desired === 1)

  readonly property var connectedDevices: devices.filter(function(d) { return d.connected })
  readonly property bool connected: connectedDevices.length > 0
  // The name set on the phone, from Bluetooth; the Wi-Fi pairing name otherwise.
  property string btPhoneName: ""
  readonly property string phoneName: btPhoneName !== "" ? btPhoneName
    : (connected ? String(connectedDevices[0].name) : (devices.length > 0 ? String(devices[0].name) : ""))
  readonly property bool busy: controlProcess.running || actionProcess.running

  // Bluetooth side: messages (MAP) and call control (HFP via BlueZ Telephony).
  readonly property bool messagesReady: !!bt && bt.messages === true
  readonly property bool callsReady: !!bt && bt.calls_ready === true
  readonly property var ringingCall: {
    for (var i = 0; i < calls.length; i++) if (calls[i].ringing && !calls[i].outgoing) return calls[i]
    return null
  }
  readonly property bool inCall: calls.length > 0
  readonly property bool ringing: ringingCall !== null
  readonly property bool hasPending: pending.length > 0
  // Reachable at all: over Wi-Fi (Tether app) or over Bluetooth (MAP/HFP).
  readonly property bool phoneHere: connected || (!!bt && bt.present === true)
  readonly property int battery: bt ? Number(bt.battery || 0) : 0

  // Open conversation and dialer state, filled on demand by the panel.
  property string openThread: ""
  property var conversation: []
  property bool conversationLoading: false
  property var contactResults: []
  property var history: []
  property string _ringingNotified: ""

  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 10, 3, 600)
  readonly property bool notifyPairing: setting("notifyPairing", true) !== false

  property var _notifiedPending: ({})
  property var _notifyQueue: []
  property string _statusOut: ""
  property string _actionOut: ""
  property string _controlErr: ""

  signal pendingArrived(var request)

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  function refresh() {
    if (statusProcess.running) return
    _statusOut = ""
    statusProcess.command = backend.concat(["status"])
    statusProcess.running = true
  }

  function applyStatus(raw) {
    var s
    try { s = JSON.parse(raw) } catch (e) { lastError = "Could not read Tether status"; return }
    // An error reply is not a status: taking it for one would read as
    // "Tether is not installed".
    if (!s || typeof s !== "object" || typeof s.installed !== "boolean") {
      lastError = "Could not read Tether status"
      return
    }
    installed = s.installed === true
    unit = String(s.unit || "unknown")
    running = s.running === true
    if (_desired !== -1 && running === (_desired === 1)) _desired = -1
    clipboardSync = s.clipboard === true
    mdns = s.mdns === true
    devices = s.devices || []
    received = s.received || []
    bt = s.bt || null
    threads = s.threads || []
    unread = Number(s.unread || 0)
    calls = s.calls || []
    btPhoneName = String(s.phone_name || "")
    lastError = String(s.error || "")

    var ring = ringingCall
    if (ring && _ringingNotified !== ring.path) {
      _ringingNotified = ring.path
      notifyIncomingCall(ring)
    } else if (!ring) {
      _ringingNotified = ""
      if (callNotifyProcess.running) callNotifyProcess.running = false
    }
    loaded = true

    var next = s.pending || []
    var seen = {}
    for (var i = 0; i < next.length; i++) {
      var fp = String(next[i].fingerprint || "")
      seen[fp] = true
      if (!_notifiedPending[fp]) pendingArrived(next[i])
    }
    _notifiedPending = seen
    pending = next
  }

  // A backend call that carries data. The request goes to the helper's stdin
  // as one JSON line, never into its arguments: /proc/<pid>/cmdline is
  // readable by other local accounts, and requests hold message text, phone
  // numbers and names.
  // `payload` is written when a process of this object starts, and a start
  // asked for while a process still exists is held back by Quickshell until
  // that one has gone. What is submitted therefore goes to whichever process
  // starts next. Paste and contact search, whose answers end up in what the
  // user types or picks, submit only when no process exists. The call
  // notification and the copy stop the helper before theirs and submit at
  // once; each comes from one event (a status poll, a key or a click), long
  // after that helper started, and a notification's answer names its call.
  component Request: Process {
    property string payload: ""
    stdinEnabled: true
    onStarted: {
      write(payload)
      payload = ""
      stdinEnabled = false
    }
  }

  function submit(process, request) {
    process.payload = JSON.stringify(request) + "\n"
    process.command = backend.concat(["request"])
    process.stdinEnabled = true
    process.running = true
  }

  // Thread keys also arrive over IPC (a clicked notification); take only what
  // a key can look like.
  function validThread(thread) {
    var t = String(thread || "")
    return t !== "" && t.length <= 256 && !/[\u0000-\u001f\u007f-\u009f]/.test(t)
  }

  // Notifications go through the backend onto the session bus. The bar creates
  // this widget once per monitor, so every copy asks; the backend lets one show.
  function notify(request) {
    _notifyQueue = _notifyQueue.concat([request]).slice(-8)
    pumpNotify()
  }

  function pumpNotify() {
    if (notifyProcess.running || _notifyQueue.length === 0) return
    var next = _notifyQueue[0]
    _notifyQueue = _notifyQueue.slice(1)
    submit(notifyProcess, next)
  }

  function runAction(request) {
    if (actionProcess.running) return false
    _actionOut = ""
    submit(actionProcess, request)
    return true
  }

  function accept(fingerprint) { return runAction({ cmd: "accept", fingerprint: String(fingerprint) }) }
  function forget(fingerprint) { return runAction({ cmd: "forget", fingerprint: String(fingerprint) }) }
  function sendClipboardText() { return runAction({ cmd: "clipboard" }) }
  function sendCopiedFiles() { return runAction({ cmd: "send-clipboard" }) }
  function sendScreenshot() { return runAction({ cmd: "send-screenshot" }) }
  function sendFiles(paths) { return runAction({ cmd: "send", paths: paths }) }

  // wl-copy rather than a TextEdit's own copy(): the panel is a layer surface,
  // and wl-copy keeps serving the selection after it closes. The text goes to
  // its stdin, not its arguments.
  function copy(text) {
    var t = String(text || "")
    if (t === "") return false
    copyProcess.running = false
    copyProcess.payload = t
    // A fixed type: left to guess, wl-copy inspects the text to pick one.
    copyProcess.command = ["wl-copy", "--type", "text/plain"]
    copyProcess.stdinEnabled = true
    copyProcess.running = true
    return true
  }

  // Pasting into the panel's text boxes. TextEntry never lets Qt read the
  // clipboard; the helper fetches the text instead, with a size and a time
  // limit and outside the shell's GUI thread, and the box takes what fits.
  //
  // That takes up to two seconds, and the box that asked may by then be for
  // something else: the reply box is one box for every conversation. So a
  // paste is tied to its request and to what the box was for (PasteGuard):
  //
  //  - Each request has a number. The helper is sent it and returns it with
  //    the text, and every step below names it.
  //  - Giving a paste up (the user moved on, or it took too long) asks the
  //    helper to stop and, if it does not, kills it. It does not free the
  //    guard: Quickshell stops a process by sending it a signal and tells us
  //    later that it has exited, and its answer may be in the pipe already.
  //  - The guard is free again only when that exit, or the news that the
  //    helper could not be started, has arrived. Until then no other paste
  //    is started, so there is never a second helper whose exit the first
  //    one's could be taken for.
  PasteGuard { id: pasteGuard }
  // A paste's helper has not gone yet. Nothing in the panel reads this; it is
  // for tests/harness/shell.qml, which has to wait for exactly that.
  readonly property bool pasteBusy: pasteGuard.busy

  // How long a paste may take before it is given up, and how long its helper
  // then has to stop when asked before it is killed.
  property int pasteTimeoutMs: 6000
  property int pasteKillMs: 3000

  function paste(target, primary) {
    var id = pasteGuard.ask(target)
    if (id === 0) {
      // Taken. A paste that is still wanted will arrive, say why not, or be
      // dropped because its box is no longer the place it was asked for;
      // asking again adds nothing. One that was given up leaves its helper a
      // moment to go (three seconds at the most) with nothing to show for
      // it, so that case is said.
      if (target && pasteGuard.busy && !pasteGuard.wanted) flash("Try pasting again in a moment")
      return false
    }
    pasteProcess.runId = id
    pasteTimeout.runId = id
    pasteTimeout.restart()
    submit(pasteProcess, { cmd: "paste", primary: primary === true, id: id })
    return true
  }

  // Request `id` is given up: its text will not be used, and its helper is
  // stopped. The guard stays taken until the helper has gone.
  function abandonPaste(id) {
    if (id === 0 || pasteGuard.currentId !== id) return
    pasteGuard.abandon(id)
    pasteTimeout.stop()
    if (pasteProcess.running) pasteProcess.running = false
    if (!pasteKill.running || pasteKill.runId !== id) {
      pasteKill.runId = id
      pasteKill.restart()
    }
  }

  function cancelPaste() {
    abandonPaste(pasteGuard.currentId)
  }

  Timer {
    // Too long: the helper itself gives up after two seconds.
    id: pasteTimeout
    property int runId: 0
    interval: root.pasteTimeoutMs
    onTriggered: {
      var waited = pasteGuard.wanted && pasteGuard.currentId === runId
      root.abandonPaste(runId)
      if (waited) root.flash("Could not paste")
    }
  }

  Timer {
    // Asked to stop and still there: SIGKILL, which cannot be ignored. Its
    // exit then arrives like any other and frees the guard.
    id: pasteKill
    property int runId: 0
    interval: root.pasteKillMs
    onTriggered: if (pasteGuard.currentId === runId && pasteProcess.running) pasteProcess.signal(9)
  }

  function callLabel(call) {
    if (!call) return ""
    if (call.name) return String(call.name)
    return call.withheld || !call.number ? "Unknown caller" : String(call.number)
  }

  function notifyIncomingCall(call) {
    if (callNotifyProcess.running) callNotifyProcess.running = false
    callNotifyProcess.callPath = String(call.path)
    submit(callNotifyProcess, { cmd: "notify", kind: "call", path: String(call.path),
      name: String(call.name || ""), number: String(call.number || ""), withheld: call.withheld === true })
  }

  function answer(path) { return runAction({ cmd: "answer", path: String(path || "") }) }
  function hangup(path) { return runAction({ cmd: "hangup", path: String(path || "") }) }
  function dial(number) {
    var n = String(number || "").trim()
    if (n === "") { flash("Enter a number"); return false }
    return runAction({ cmd: "dial", number: n })
  }

  // Messages are marked read on the iPhone when you open a conversation or
  // reply in it, not by the reloads that follow daemon events: a panel left
  // open (behind a lock screen, say) must not mark what nobody saw.
  property bool _markRead: false
  property string _conversationRaw: ""

  function openConversation(thread) {
    cancelPaste()
    openThread = validThread(thread) ? String(thread) : ""
    conversation = []
    _conversationRaw = ""
    _markRead = true
    loadConversation()
  }

  function closeConversation() {
    cancelPaste()
    openThread = ""
    conversation = []
    _conversationRaw = ""
    _markRead = false
  }

  function loadConversation() {
    if (openThread === "" || conversationProcess.running) return
    conversationLoading = true
    submit(conversationProcess, { cmd: "messages", thread: openThread, mark: _markRead })
    _markRead = false
  }

  function sendReply(body) {
    var text = String(body || "")
    if (openThread === "" || text.trim() === "") return false
    if (!runAction({ cmd: "reply", thread: openThread, body: text })) return false
    _markRead = true
    _conversationRaw = ""
    // Show it right away; the reload after the send replaces it with the real one.
    var next = conversation.slice()
    next.push({ body: text, outgoing: true, timestamp: Math.floor(Date.now() / 1000), pending: true })
    conversation = next
    return true
  }

  // Searches overlap while someone types. Each goes out with a number and
  // only the answer to the latest one is taken; `contactQuery` then says which
  // search the contacts shown answer, so the panel can keep a row from being
  // used while it still shows the answer to an earlier one.
  //
  // One helper at a time. A search asked for while one is under way stops
  // that helper, whose answer nobody wants any more, and waits; the search
  // asked for last is started when the helper has gone (it exited, or could
  // not be started). Nothing is submitted while a helper exists; see Request.
  property int _contactSerial: 0
  property string _contactAsked: ""
  property bool _contactWaiting: false
  property string contactQuery: ""

  function searchContacts(query) {
    _contactSerial += 1
    _contactAsked = String(query || "")
    if (contactProcess.running) {
      _contactWaiting = true
      contactProcess.running = false
    } else {
      startContactSearch()
    }
  }

  function startContactSearch() {
    _contactWaiting = false
    submit(contactProcess, { cmd: "contacts", query: _contactAsked, id: _contactSerial })
  }

  function clearContacts() {
    _contactSerial += 1
    _contactWaiting = false
    contactResults = []
    contactQuery = ""
  }

  function callAt(path) {
    for (var i = 0; i < calls.length; i++) if (calls[i].path === path) return calls[i]
    return null
  }

  function loadHistory() {
    if (historyProcess.running) return
    submit(historyProcess, { cmd: "history" })
  }

  function threadFor(thread) {
    for (var i = 0; i < threads.length; i++) if (threads[i].thread === thread) return threads[i]
    return null
  }

  function setRunning(on) {
    if (!installed || controlProcess.running) return
    _desired = on ? 1 : 0
    _controlErr = ""
    controlProcess.command = ["systemctl", "--user", on ? "start" : "stop", "tetherd.service"]
    controlProcess.running = true
  }

  function toggleRunning() { setRunning(!active) }

  function openFile(file) {
    if (!file || !file.path) return
    runAction({ cmd: "show-file", path: String(file.path) })
  }

  function openDownloads() {
    Quickshell.execDetached(["sh", "-c", "uwsm-app -- nautilus \"$(xdg-user-dir DOWNLOAD)\""])
  }

  function openApp() {
    Quickshell.execDetached(["uwsm-app", "--", "tether-gtk"])
  }

  function flash(text) {
    actionStatus = text
    actionStatusTimer.restart()
  }

  onPendingArrived: function(request) {
    if (notifyPairing)
      notify({ cmd: "notify", kind: "pairing", fingerprint: String(request.fingerprint || ""), name: String(request.name || "") })
  }

  Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    // A live call changes state (ringing → active → gone) without changing the
    // call count the daemon broadcasts on, so poll fast while one exists.
    interval: 1000
    repeat: true
    running: root.inCall
    onTriggered: root.refresh()
  }

  Timer {
    // Keep one subscriber attached to tetherd; it dies with the daemon.
    interval: 3000
    repeat: true
    running: root.running && !watchProcess.running
    triggeredOnStart: true
    onTriggered: watchProcess.running = true
  }

  Timer {
    // Coalesce bursts of events into one status read.
    id: eventRefresh
    interval: 250
    onTriggered: {
      root.refresh()
      if (root.openThread !== "") root.loadConversation()
    }
  }

  Process {
    id: watchProcess
    command: root.backend.concat(["watch"])
    stdout: SplitParser {
      onRead: function(line) {
        if (String(line) !== "ready") eventRefresh.restart()
      }
    }
  }

  Request {
    id: notifyProcess
    onExited: root.pumpNotify()
  }

  Request {
    id: copyProcess
  }

  Request {
    id: pasteProcess
    // The request this process was started for. A process is only ever
    // started while the guard is free, so this is also the one that exits.
    property int runId: 0
    stdout: StdioCollector { id: pasteStdout; waitForEnd: true }
    onExited: function() {
      pasteTimeout.stop()
      pasteKill.stop()
      var r = null
      try { r = JSON.parse(String(pasteStdout.text || "{}")) } catch (e) { r = null }
      if (r === null || typeof r !== "object") r = {}
      var answerId = typeof r.id === "number" ? r.id : 0
      var wanted = pasteGuard.wanted && pasteGuard.currentId === runId
      // The helper has exited: only now is the guard free again. The box is
      // returned only if this request was not given up, the text carries this
      // request's number, and the box is still focused and for the same
      // conversation or the same opening of the dialer.
      var target = pasteGuard.finished(runId, answerId)
      if (!target) {
        // Still wanted, and the helper left without an answer to this
        // request (it crashed, or said something unreadable): say so.
        if (wanted && answerId !== runId) root.flash("Could not paste")
        return
      }
      if (r.ok === true) target.insertText(String(r.text || ""))
      else root.flash(String(r.message || "Could not paste"))
    }
    // A helper that could not be started never exits; Quickshell only says
    // that nothing is running. After an exit this finds the guard free.
    onRunningChanged: {
      if (running) return
      pasteTimeout.stop()
      pasteKill.stop()
      if (pasteGuard.gone(runId)) root.flash("Could not paste")
    }
  }

  Request {
    id: callNotifyProcess
    property string callPath: ""
    stdout: SplitParser {
      onRead: function(line) {
        // "answer <call>" or "hangup <call>". The call is named so that a
        // choice made on an earlier call's notification, arriving late, is
        // never applied to the call that rings now.
        var parts = String(line).trim().split(" ")
        if (parts.length !== 2 || parts[1] !== callNotifyProcess.callPath || !root.callAt(parts[1])) return
        if (parts[0] === "answer") root.answer(parts[1])
        else if (parts[0] === "hangup") root.hangup(parts[1])
      }
    }
  }

  Request {
    id: conversationProcess
    stdout: StdioCollector { id: conversationStdout; waitForEnd: true }
    onExited: function(exitCode) {
      root.conversationLoading = false
      var raw = String(conversationStdout.text || "{}")
      var r = {}
      try { r = JSON.parse(raw) } catch (e) { r = {} }
      if (r.ok && r.thread === root.openThread) {
        // Unchanged since the last load: leave the bubbles as they are.
        if (raw !== root._conversationRaw) {
          root._conversationRaw = raw
          root.conversation = r.messages || []
        }
      } else if (r.ok) {
        // It answered for a conversation that has been left since. The one
        // open now was not asked for while this was running, so ask now.
        if (root.openThread !== "") root.loadConversation()
      } else root.flash(String(r.message || "Could not load the conversation"))
    }
  }

  Request {
    id: contactProcess
    stdout: StdioCollector { id: contactStdout; waitForEnd: true }
    onExited: function(exitCode) {
      var r = {}
      try { r = JSON.parse(String(contactStdout.text || "{}")) } catch (e) { r = {} }
      // Only the answer to the search asked last; an earlier one is dropped.
      if (r !== null && typeof r === "object" && r.ok === true && r.id === root._contactSerial) {
        root.contactResults = r.contacts || []
        root.contactQuery = root._contactAsked
      }
      // This helper has exited: now the search that waited for it may start.
      if (root._contactWaiting) root.startContactSearch()
    }
    // A helper that could not be started never exits. (After an exit, the
    // waiting search was started just above and this finds nothing to do.)
    onRunningChanged: if (!running && root._contactWaiting) root.startContactSearch()
  }

  Request {
    id: historyProcess
    stdout: StdioCollector { id: historyStdout; waitForEnd: true }
    onExited: function(exitCode) {
      var r = {}
      try { r = JSON.parse(String(historyStdout.text || "{}")) } catch (e) { r = {} }
      root.history = r.ok ? (r.calls || []) : []
    }
  }

  Timer {
    // tetherd takes a moment to open its socket after start (and to drop it
    // after stop), so re-poll a few times instead of waiting a full interval.
    id: settleTimer
    property int ticks: 0
    interval: 1000
    repeat: true
    onTriggered: {
      ticks += 1
      root.refresh()
      if (ticks >= 5 || root._desired === -1) {
        ticks = 0
        running = false
        root._desired = -1
      }
    }
  }

  Timer {
    id: actionStatusTimer
    interval: 2600
    onTriggered: root.actionStatus = ""
  }

  Process {
    id: statusProcess
    stdout: StdioCollector { id: statusStdout; waitForEnd: true; onStreamFinished: root._statusOut = text }
    onExited: function(exitCode) {
      var out = String(statusStdout.text || root._statusOut || "")
      if (exitCode === 0 && out !== "") root.applyStatus(out)
      else root.lastError = "Tether status helper failed"
    }
  }

  Request {
    id: actionProcess
    stdout: StdioCollector { id: actionStdout; waitForEnd: true; onStreamFinished: root._actionOut = text }
    onExited: function(exitCode) {
      var r = {}
      try { r = JSON.parse(String(actionStdout.text || root._actionOut || "{}")) } catch (e) { r = { ok: false, message: "Tether action failed" } }
      root.flash(String(r.message || (r.ok ? "Done" : "Failed")))
      root.refresh()
      if (root.openThread !== "") root.loadConversation()
    }
  }

  Process {
    id: controlProcess
    stderr: StdioCollector { id: controlStderr; waitForEnd: true; onStreamFinished: root._controlErr = text }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root._desired = -1
        root.flash(String(controlStderr.text || root._controlErr || "Could not change tetherd.service").trim())
      }
      settleTimer.ticks = 0
      settleTimer.restart()
    }
  }
}
