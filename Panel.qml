import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The Nightscout popup, and the owner of the reading itself.
//
// Data lives here rather than in BarWidget.qml because the panel is loaded
// for the whole session (BarWidget keeps its Loader active), so one poll
// feeds both surfaces, the same split the first-party weather widget uses.
//
// scripts/nightscout.py does the fetching, the threshold lookup, and the
// sensor-expiry derivation; everything below is presentation.
Panel {
  id: root
  moduleName: "vulturetone.omascout"
  ipcTarget: "vulturetone.omascout"
  manageIpc: false

  property var anchorItem: null

  // The bar tracks the widget mounted in its slot (BarWidget.qml), not this
  // nested panel. Everything the bar identifies a panel by has to be that
  // widget: the popout coordinator (and with it the open-panel dot under the
  // pill) compares against `slot.activeItem`, and switchPanelFrom looks the
  // slot up the same way.
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  // ---- Reading state. `payload` is the script's last JSON object, kept on
  //      failure so a dropped poll leaves the previous number on the bar
  //      rather than blanking it.
  property var payload: null
  property bool refreshing: false

  // ---- Demo mode. Cycles the pill and this panel through every state the
  //      script can emit, by standing in for its payload rather than by
  //      duplicating any rendering. What you see is exactly what a real
  //      reading of that shape would paint, so a custom palette in
  //      shell.json is exercised here the way it will actually look.
  //
  //      Polling stops while it runs: the script's data is not used, and
  //      cannot land mid-cycle and fight the preview for the bar.
  property bool demoMode: false
  property int demoIndex: 0

  readonly property var shownPayload: demoMode && demoIndex < demoScenarios.length
                                        ? demoScenarios[demoIndex].payload
                                        : payload

  readonly property string demoLabel: demoMode && demoIndex < demoScenarios.length
                                        ? String(demoScenarios[demoIndex].label)
                                        : ""

  function demoStep(direction) {
    var count = demoScenarios.length
    demoIndex = (demoIndex + direction + count) % count
    if (demoMode) demoTimer.restart()
  }

  // Opens the popup and starts demo mode. Closing the popup ends it.
  function startDemo() {
    open()
    setDemoMode(true)
  }

  function setDemoMode(on) {
    demoIndex = 0
    demoMode = on
    if (on) {
      demoTimer.restart()
    } else {
      demoTimer.stop()
      // Nothing was polled while the preview ran, so the reading on the bar
      // is as old as the demo was long. Catch up the moment it ends.
      refresh()
    }
  }

  // Demo readings are written in mg/dL and shown in whatever unit the live
  // site displays, so the preview uses the numbers you actually read.
  readonly property bool demoMmol: {
    if (!payload || !payload.glucose) return false
    var shown = Number(payload.glucose.shown)
    var mgdl = Number(payload.glucose.mgdl)
    return isFinite(shown) && isFinite(mgdl) && shown > 0 && (mgdl / shown) > 10
  }

  function demoValue(mgdl) {
    return demoMmol ? (mgdl / 18.0).toFixed(1) : String(Math.round(mgdl))
  }

  // Mirrors human_dur() in the script so demo labels read like real ones.
  function demoDur(secs) {
    secs = Math.round(secs / 60) * 60
    var d = Math.floor(secs / 86400)
    var h = Math.floor((secs % 86400) / 3600)
    var m = Math.floor((secs % 3600) / 60)
    if (d > 0) return d + "d " + h + "h"
    if (h > 0) return h + "h"
    return m + "m"
  }

  // `leftSecs` below zero is an overdue sensor, the same as in the script.
  function demoSensor(leftSecs) {
    var days = 15
    var wearMs = days * 86400000
    var now = Date.now()
    var expiry = now + leftSecs * 1000
    var start = expiry - wearMs
    return {
      "tracked": true, "serial": "DEMO123456", "known": true, "days": days,
      "startMs": start, "expiryMs": expiry,
      "ageLabel": demoDur((now - start) / 1000),
      "leftSecs": leftSecs, "leftLabel": demoDur(Math.abs(leftSecs)),
      "fraction": Math.min(1, Math.max(0, (now - start) / wearMs))
    }
  }

  // Assembled the way main() assembles the real thing, including the way the
  // sensor suffix is appended to the pill text rather than replacing it.
  function demoReading(cls, mgdl, arrow, deltaMgdl, ageMins, sensor, insecure) {
    var text = (demoValue(mgdl) + " " + arrow).trim()
    var classes = [cls]
    if (sensor && sensor.known) {
      if (sensor.leftSecs <= 0) {
        classes.push("sensor-expired")
        text += "   expired"
      } else if (sensor.leftSecs <= 24 * 3600) {
        classes.push("sensor-expiring")
        text += "   " + demoDur(sensor.leftSecs)
      }
    }
    return {
      "state": "ok", "text": text, "classes": classes, "url": root.browseUrl,
      "glucose": {
        "shown": demoValue(mgdl), "mgdl": mgdl, "arrow": arrow,
        "delta": (deltaMgdl >= 0 ? "+" : "-") + demoValue(Math.abs(deltaMgdl)),
        "ageMins": ageMins,
        "ageLabel": ageMins < 1 ? "just now" : ageMins + " min ago"
      },
      "sensor": sensor || { "tracked": false, "serial": "", "known": false, "days": 0 },
      "insecureAuth": insecure === true
    }
  }

  readonly property var demoScenarios: [
    { "label": "In range",     "payload": demoReading("in-range",    140, "→",  10, 0, null) },
    { "label": "High",         "payload": demoReading("high",        200, "↗",  25, 1, null) },
    { "label": "Urgent high",  "payload": demoReading("urgent-high", 290, "↑",  40, 0, null) },
    { "label": "Low",          "payload": demoReading("low",          65, "↘", -20, 1, null) },
    { "label": "Urgent low",   "payload": demoReading("urgent-low",   48, "↓", -35, 0, null) },
    { "label": "Stale feed",   "payload": demoReading("stale",       120, "→",   0, 27, null) },
    // Sensor life is additive, so the pair below is the one that matters: the
    // reading keeps its own colour while the outline carries the warning.
    { "label": "Sensor fresh",    "payload": demoReading("in-range",  140, "→",   5, 0, demoSensor(9 * 86400)) },
    { "label": "Sensor expiring", "payload": demoReading("in-range",  130, "→",   5, 0, demoSensor(3 * 3600)) },
    { "label": "Sensor expired",  "payload": demoReading("urgent-low", 50, "↓", -25, 0, demoSensor(-2 * 3600)) },
    { "label": "Sensor age unknown", "payload": demoReading("in-range", 140, "→", 5, 0,
        { "tracked": true, "serial": "unknown", "known": false, "days": 15 }) },
    { "label": "No readings", "payload": {
        "state": "error", "text": "⚠️ Readings", "classes": ["error"],
        "title": "No recent readings",
        "detail": "Nightscout returned no glucose entries" } },
    { "label": "No URL set", "payload": {
        "state": "unconfigured", "text": "⚠️ URL Missing", "classes": ["error"],
        "title": "No Nightscout URL",
        "detail": "Set `url` on this widget's entry in ~/.config/omarchy/shell.json." } },
    { "label": "Insecure auth allowed", "payload":
        demoReading("in-range", 140, "→", 5, 0, null, true) },
    { "label": "Insecure URL", "payload": {
        "state": "unconfigured", "text": "⚠️ Insecure", "classes": ["error"],
        "title": "Insecure Nightscout URL",
        "detail": "The read-only token would go to mysite.example.com in clear text over plain http, exposing it and your glucose data to anyone on the network. Use an https:// URL, or -- only on a network you trust -- set \"allowInsecureAuth\": true on this widget's entry in ~/.config/omarchy/shell.json." } },
    { "label": "Site unreachable", "payload": {
        "state": "error", "text": "⚠️ Nightscout unreachable", "classes": ["error"],
        "title": "Nightscout unreachable",
        "detail": "TimeoutError: timed out" } },
    { "label": "First load", "payload": null }
  ]

  // Everything below renders `shownPayload`, which is the live reading unless
  // demo mode is standing in for it.
  readonly property bool ok: !!shownPayload && shownPayload.state === "ok"
  readonly property bool unconfigured: !!shownPayload && shownPayload.state === "unconfigured"
  readonly property var glucose: ok && shownPayload.glucose ? shownPayload.glucose : null
  readonly property var sensor: ok && shownPayload.sensor ? shownPayload.sensor : null
  // Insulin on board as Nightscout reports it; absent when its iob plugin is
  // off. Tied to showTreatments, the setting for dose information.
  readonly property var iob: ok && showTreatments && shownPayload.iob ? shownPayload.iob : null
  readonly property var classes: shownPayload && shownPayload.classes ? shownPayload.classes : []

  readonly property string pillText: shownPayload ? String(shownPayload.text || "") : ""
  readonly property string glucoseClass: classes.length > 0 ? String(classes[0]) : ""
  readonly property bool sensorExpired: classes.indexOf("sensor-expired") !== -1
  readonly property bool sensorExpiring: classes.indexOf("sensor-expiring") !== -1
  readonly property bool stale: glucoseClass === "stale"
  readonly property bool urgent: glucoseClass === "urgent-low" || glucoseClass === "urgent-high"
  readonly property bool sensorTracked: !!sensor && sensor.tracked === true
  readonly property bool sensorKnown: sensorTracked && sensor.known === true

  // Reported by the script, not inferred from the setting here: allowInsecureAuth
  // is inert without a token or over https, and warning about an inert flag
  // would teach the user to ignore the warning that matters.
  readonly property bool insecureAuth: !!shownPayload && shownPayload.insecureAuth === true

  // ---- Palette. Defaults come from the current Omarchy theme, so the pill
  //      follows theme switches live. Urgent, accent and the foreground are
  //      the shell's own roles (Commons.Color.urgent and friends). Green, orange and
  //      magenta are not shell roles, so they are read from the theme's
  //      colors.toml: the named key when the theme has one, else the Base24
  //      slot. A theme's "green" can be teal or cyan; that is the theme's
  //      choice and the reading follows it. Each colour is still overridable
  //      from shell.json; empty or missing means "use the theme".
  WatchedFile {
    id: themeColorsFile
    path: Commons.Color.currentThemePath + "/colors.toml"
  }

  readonly property var themePalette: {
    var named = {}
    var lines = themeColorsFile.text.split("\n")
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})["']?\s*(?:#.*)?$/)
      if (m) named[m[1]] = m[2]
    }
    return named
  }

  function themed(key, themeFallback) {
    var value = String(setting(key, "")).trim()
    return value !== "" ? value : themeFallback
  }

  readonly property color colorInRange: themed("colorInRange", themePalette.green || themePalette.color2 || "#95d58f")
  readonly property color colorHigh:    themed("colorHigh",    Commons.Color.warning)
  readonly property color colorLow:     themed("colorLow",     themePalette.orange || themePalette.color9 || "#ffba75")
  readonly property color colorUrgent:  themed("colorUrgent",  Commons.Color.urgent)
  readonly property color colorStale:   themed("colorStale",   Commons.Color.accent)
  readonly property color colorError:   themed("colorError",   themePalette.magenta || themePalette.color5 || "#feb6fb")

  readonly property color glucoseColor: {
    switch (glucoseClass) {
      case "in-range":     return colorInRange
      case "high":         return colorHigh
      case "low":          return colorLow
      case "urgent-high":
      case "urgent-low":   return colorUrgent
      case "stale":        return colorStale
      default:             return colorError
    }
  }

  // In range is the common case: readable, but quiet, with no fill at all. Out of
  // range tints, and both urgent states shout. Alphas carried over from the
  // waybar stylesheet so the visual weight ordering is unchanged.
  readonly property color pillFill: {
    if (urgent) return Util.alpha(colorUrgent, 0.30)
    if (glucoseClass === "high") return Util.alpha(colorHigh, 0.20)
    if (glucoseClass === "low") return Util.alpha(colorLow, 0.22)
    return "transparent"
  }

  // Sensor life runs alongside the glucose classes above, so it must not set
  // the text color: a low reading has to keep its own. An outline instead.
  readonly property color pillBorder: {
    if (sensorExpired) return Util.alpha(colorUrgent, 0.75)
    if (sensorExpiring) return Util.alpha(colorHigh, 0.55)
    return "transparent"
  }

  readonly property color sensorColor: sensorExpired ? colorUrgent : (sensorExpiring ? colorHigh : contentForeground)

  // Guarded so the panel renders before the bar is injected (the bar-widget
  // contract instantiates it bare).
  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- Polling. The script is cheap on a cache hit (one properties call);
  //      the expensive full-history scan happens once per sensor.
  //
  // Every knob is passed on the command line rather than read from a config
  // file by the script, so the widget's shell.json entry is the single place
  // a site is described, and so the script stays runnable by hand.
  readonly property int intervalSec: Math.max(15, parseInt(setting("intervalSec", 60), 10) || 60)
  readonly property string configuredUrl: String(setting("url", "")).trim()
  readonly property string scriptPath: String(Qt.resolvedUrl("scripts/nightscout.py")).replace(/^file:\/\//, "")

  function numericArg(flag, key, fallback) {
    var value = Number(setting(key, fallback))
    return isFinite(value) ? [flag, String(value)] : []
  }

  readonly property var scriptCommand: {
    var command = ["python3", scriptPath]
    if (configuredUrl !== "") command = command.concat(["--url", configuredUrl])

    var tokenFile = String(setting("tokenFile", "")).trim()
    if (tokenFile !== "") command = command.concat(["--token-file", tokenFile])

    // Opt-in only, and passed through rather than interpreted here: the script
    // owns the rule about which transports may carry the token, so running it
    // by hand behaves the same as the widget does. Matched strictly against
    // true, the way the other settings are coerced rather than trusted -- a
    // typo here must fall back to not sending the token, never to sending it.
    var insecure = setting("allowInsecureAuth", false)
    if (insecure === true || String(insecure).toLowerCase() === "true")
      command = command.concat(["--allow-insecure-auth"])

    return command
      .concat(numericArg("--sensor-days", "sensorDays", 0))
      .concat(numericArg("--warmup-mins", "warmupMins", 60))
      .concat(numericArg("--warn-hours", "warnHours", 24))
      .concat(numericArg("--stale-mins", "staleMins", 5))
      .concat(numericArg("--timeout", "timeoutSec", 4))
  }

  // Whatever the script actually talked to, so the open action and the
  // reading can never point at different sites.
  readonly property string browseUrl: payload && payload.url ? String(payload.url) : configuredUrl

  readonly property string expiryLine: {
    if (!sensorKnown) return ""
    var when = Qt.formatDateTime(new Date(sensor.expiryMs), "ddd d MMM HH:mm")
    if (sensor.leftSecs <= 0) return "Expired " + sensor.leftLabel + " ago · " + when
    return "Expires " + when + " · " + sensor.leftLabel + " left"
  }

  // The bar injects settings a beat after constructing the widget
  onScriptCommandChanged: settleTimer.restart()

  function applyOutput(raw) {
    refreshing = false
    var text = String(raw || "").trim()
    if (text === "") return
    try {
      root.payload = JSON.parse(text)
    } catch (e) {
      // Keep the last good reading rather than blanking the bar on a
      // half-written or garbled line.
    }
  }

  function refresh() {
    if (readingProc.running || demoMode) return
    refreshing = true
    readingProc.running = true
    if (opened) refreshHistory()
  }

  // ---- History graph. Fetched by its own process, and only while the popup
  //      is open, so the bar never pays for it. `history` is the script's last
  //      good answer; a failed fetch leaves the previous graph on screen.
  readonly property var graphRanges: [1, 3, 6]
  // The graph grows from the popup's width to a larger chart on click.
  property bool graphExpanded: false
  readonly property bool hasBolus: historyTreatments.some(function(d) { return d[1] > 0 && d[3] !== 1 })
  readonly property bool hasBasal: historyTreatments.some(function(d) { return d[1] > 0 && d[3] === 1 })
  readonly property bool hasCarbs: historyTreatments.some(function(d) { return d[2] > 0 })
  property int historyHours: {
    var wanted = Number(setting("graphHours", 3))
    return graphRanges.indexOf(wanted) !== -1 ? wanted : 3
  }
  property var history: null

  // Wall clock for ageing the graph, ticked only while the popup is open.
  property real clockMs: Date.now()
  readonly property bool historyStale: history !== null
    && clockMs - history.toMs > Math.max(150000, intervalSec * 2000)
  readonly property string historyUpdatedText: {
    if (!history) return ""
    var loc = Qt.locale(I18n.formatLocale)
    return "History last updated " + loc.toString(new Date(history.toMs), loc.timeFormat(Locale.ShortFormat))
  }

  Timer {
    interval: 30000
    running: root.opened
    repeat: true
    onTriggered: root.clockMs = Date.now()
  }
  readonly property var historyPoints: history && history.points ? history.points : []
  readonly property var historyThresholds: history ? history.thresholds : null
  readonly property var historyTreatments: history && history.treatments ? history.treatments : []

  // Recorded insulin and carbs under the graph. On by default; off for anyone
  // who would rather not have doses on screen.
  readonly property bool showTreatments: {
    var v = setting("showTreatments", true)
    return !(v === false || String(v).toLowerCase() === "false")
  }

  // The graph's labels are set a step below the shell's caption size so the
  // axes stay quiet next to the readings; scales with the display text size.
  readonly property int graphFontSize: Math.max(7, Math.round(Style.font.caption * 0.8))

  // Typeface for the graph's own labels (axes, doses, hover): Liberation Sans,
  // a proportional face whose plain digits stay legible at small sizes and
  // which ships with Omarchy. graphFont overrides it, and an empty value
  // follows the system font like the rest of the popup.
  readonly property string graphFontFamily: {
    var f = String(setting("graphFont", "Liberation Sans")).trim()
    return f !== "" ? f : contentFontFamily
  }

  function units(value) {
    return I18n.formatNumber(value, value % 1 === 0 ? 0 : 1)
  }

  // Everything that decides what the history request returns. When it
  // changes the old graph belongs to something else, so it is dropped.
  readonly property string historySource: scriptCommand.join("\u0001") + "|" + historyHours + "|" + showTreatments
  property string historyRequestSource: ""
  onHistorySourceChanged: {
    history = null
    if (opened) refreshHistory()
  }

  function setHistoryHours(hours) {
    historyHours = hours
  }

  function refreshHistory() {
    if (historyProc.running || demoMode || !configuredUrl) return
    historyRequestSource = historySource
    historyProc.running = true
  }

  // Bounds on what a history answer may make the widget hold or draw. The
  // script enforces the same limits; these are the second line, since the
  // JSON is untrusted once it crosses the process boundary.
  readonly property int maxHistoryPoints: 2000
  readonly property int maxHistoryTreatments: 500
  readonly property int maxHistoryBytes: 1048576

  function cleanHistory(h) {
    var from = Number(h.fromMs), to = Number(h.toMs), hours = Number(h.hours)
    if (!isFinite(from) || !isFinite(to) || !isFinite(hours) || to <= from) return null

    var th = {}
    var keys = ["bgLow", "bgTargetBottom", "bgTargetTop", "bgHigh"]
    for (var k = 0; k < keys.length; k++) {
      var limit = Number(h.thresholds ? h.thresholds[keys[k]] : NaN)
      if (!isFinite(limit) || limit <= 0 || limit > 1000) return null
      th[keys[k]] = limit
    }

    var points = []
    var src = Array.isArray(h.points) ? h.points : []
    for (var i = 0; i < src.length && points.length < maxHistoryPoints; i++) {
      var p = src[i]
      if (!Array.isArray(p)) continue
      var ms = Number(p[0]), v = Number(p[1])
      if (isFinite(ms) && isFinite(v) && v > 0 && v < 1000 && ms >= from && ms <= to + 60000)
        points.push([ms, v])
    }

    var doses = []
    var tsrc = Array.isArray(h.treatments) ? h.treatments : []
    for (var j = 0; j < tsrc.length && doses.length < maxHistoryTreatments; j++) {
      var d = tsrc[j]
      if (!Array.isArray(d)) continue
      var dms = Number(d[0]), units = Number(d[1]), grams = Number(d[2])
      if (isFinite(dms) && isFinite(units) && isFinite(grams) && dms >= from && dms <= to + 60000
          && units >= 0 && units <= 100 && grams >= 0 && grams < 1000)
        doses.push([dms, units, grams, d[3] === 1 ? 1 : 0])
    }

    return { "hours": hours, "fromMs": from, "toMs": to, "points": points,
             "thresholds": th, "treatments": doses }
  }

  function applyHistory(raw) {
    var text = String(raw || "").trim()
    if (text.length > maxHistoryBytes) return
    try {
      var parsed = JSON.parse(text)
      if (parsed.state !== "ok" || !parsed.history) return
      // An answer for another site, token, range or setting than the one now
      // selected is dropped rather than shown under the new one's label.
      if (historyRequestSource !== historySource) return
      var clean = cleanHistory(parsed.history)
      if (clean && clean.hours === root.historyHours) root.history = clean
    } catch (e) {
      // Keep the last good graph on a garbled or failed fetch; it ages, and
      // the graph says so (historyStale).
    }
  }

  Process {
    id: historyProc
    command: root.scriptCommand.concat(["--history-hours", String(root.historyHours)],
                                       root.showTreatments ? ["--treatments"] : [])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyHistory(text)
    }
    // A range picked while a fetch was in flight leaves the answer for the
    // old range (dropped by applyHistory); ask again for the new one.
    onExited: if (root.opened && !root.history) root.refreshHistory()
  }

  Timer {
    interval: root.intervalSec * 1000
    running: root.opened && !root.demoMode
    repeat: true
    onTriggered: root.refreshHistory()
  }

  function openSite() {
    if (root.bar && browseUrl !== "") root.bar.run("xdg-open " + Util.shellQuote(browseUrl))
  }

  function open() {
    root.controller.show()
    refresh()
  }

  function openFromHotkey() {
    root.controller.show()
    refresh()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  Process {
    id: readingProc
    command: root.scriptCommand
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyOutput(text)
    }
    onExited: root.refreshing = false
  }

  Timer {
    id: settleTimer
    interval: 150
    running: true
    repeat: false
    onTriggered: root.refresh()
  }

  Timer {
    interval: root.intervalSec * 1000
    running: !root.demoMode
    repeat: true
    onTriggered: if (!readingProc.running) readingProc.running = true
  }

  // Driven explicitly rather than by a `running:` binding, because demoStep
  // restarts it to keep a manual step from being cut short, and an imperative
  // restart() would break that binding and leave it ticking after demo ends.
  Timer {
    id: demoTimer
    interval: 1500
    repeat: true
    onTriggered: root.demoStep(1)
  }

  // Fake glucose must never outlive the panel that explains it. Closing the
  // popup ends the preview, so a demo reading cannot be left sitting on the
  // bar to be mistaken for the real one.
  onOpenedChanged: {
    if (opened) refreshHistory()
    else {
      graphExpanded = false
      if (demoMode) setDemoMode(false)
    }
  }

  // No IpcHandler here: BarWidget.qml owns the `vulturetone.omascout` target, so
  // that a call reaches every screen's instance through its broadcast rather
  // than whichever panel happened to register first. `manageIpc: false` keeps
  // the base class from claiming the target too.

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    // Anchored under the pill rather than centered on the bar: centering is
    // for center-section widgets (the clock, the weather), and this one lives
    // among the status widgets on the right.
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(root.graphExpanded ? 560 : 340))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onReturnRequested: root.refresh()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(14)

        // ---- Hero: the reading itself, sized to be read from across the
        //      room, with the delta and the reading age stacked beside it.
        Item {
          width: parent.width
          height: Math.max(heroLeft.height, heroRight.height)
          visible: root.ok

          Row {
            id: heroLeft
            anchors.left: parent.left
            anchors.leftMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.glucose ? root.glucose.shown : "!?!"
              color: root.glucoseColor
              font.family: root.contentFontFamily
              // Hero read-out, deliberately outside the Style.font.* scale.
              font.pixelSize: 46
              font.bold: root.urgent
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              anchors.verticalCenterOffset: Style.space(3)
              text: root.glucose ? root.glucose.arrow : ""
              color: root.glucoseColor
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.displayLarge
            }
          }

          Column {
            id: heroRight
            anchors.right: parent.right
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            Text {
              anchors.right: parent.right
              text: root.glucose ? root.glucose.delta : ""
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.title
            }

            // Nightscout's own figure, shown as computed by the server.
            Text {
              anchors.right: parent.right
              visible: root.iob !== null
              text: root.iob ? "IOB " + root.iob.display + " U" : ""
              color: Qt.darker(root.contentForeground, 1.5)
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              anchors.right: parent.right
              text: root.glucose ? root.glucose.ageLabel : ""
              color: root.stale ? root.colorStale : Qt.darker(root.contentForeground, 1.5)
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        // ---- Stale feed. The number above is still the last real reading,
        //      so it stays on screen; this says why it has stopped moving.
        Text {
          visible: root.stale
          width: parent.width
          text: "Feed is stale. Is Juggluco uploading?"
          color: root.colorStale
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.bodySmall
          font.italic: true
          wrapMode: Text.WordWrap
        }
        Text {
          visible: root.insecureAuth
          horizontalAlignment: Text.AlignRight
          text: "⚠ Your token is being sent over plain HTTP"
          elide: Text.ElideMiddle
          color: root.colorHigh
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.bodySmall
          font.italic: true
          wrapMode: Text.Wrap
        }

        // ---- Error. Replaces the hero rather than sitting under it: there
        //      is no reading to show.
        Column {
          visible: !!root.shownPayload && !root.ok
          width: parent.width
          spacing: Style.space(6)

          Text {
            text: root.shownPayload ? String(root.shownPayload.title || "Nightscout error") : ""
            // A missing URL is a setup step, not an alarm; a site that went
            // away while you were wearing a sensor is.
            color: root.unconfigured ? root.colorHigh : root.colorUrgent
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.heading
          }

          Text {
            width: parent.width
            text: root.shownPayload ? String(root.shownPayload.detail || "") : ""
            color: Qt.darker(root.contentForeground, 1.5)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }
        }

        Text {
          visible: !root.shownPayload
          text: "Reading…"
          color: Qt.darker(root.contentForeground, 1.5)
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.bodySmall
          font.italic: true
        }

        // ---- History graph. Real readings only: demo mode hides it, since
        //      its fake scenarios have no matching history to draw.
        Column {
          visible: root.ok && !root.demoMode
          width: parent.width
          spacing: Style.space(8)

          Row {
            spacing: Style.spacing.controlGap

            Repeater {
              model: root.graphRanges

              Button {
                required property int modelData
                text: modelData + "h"
                bordered: true
                selected: root.historyHours === modelData
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                onClicked: root.setHistoryHours(modelData)
              }
            }

              Button {
                text: root.graphExpanded ? "Smaller" : "Larger"
                bordered: true
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                onClicked: root.graphExpanded = !root.graphExpanded
              }
          }

          Item {
            width: parent.width
            // Taller when dose labels need a band above the plot.
            height: Style.space(root.graphExpanded ? 300 : 150)
                    + (root.showTreatments && root.historyTreatments.length > 0 ? Style.space(26) : 0)

            Canvas {
              id: graph
              anchors.fill: parent
              visible: root.historyPoints.length > 1

              property real hoverX: -1
              readonly property real padLeft: Style.space(36)
              readonly property real padRight: Style.space(6)
              readonly property real padTop: Style.space(6)
              readonly property real padBottom: Style.space(20)

              Connections {
                target: root
                function onHistoryChanged() { graph.requestPaint() }
                function onContentForegroundChanged() { graph.requestPaint() }
                function onContentFontFamilyChanged() { graph.requestPaint() }
                function onDemoMmolChanged() { graph.requestPaint() }
                function onColorInRangeChanged() { graph.requestPaint() }
                function onColorHighChanged() { graph.requestPaint() }
                function onColorLowChanged() { graph.requestPaint() }
                function onColorUrgentChanged() { graph.requestPaint() }
                function onShowTreatmentsChanged() { graph.requestPaint() }
                function onGraphExpandedChanged() { graph.requestPaint() }
                function onHistoryStaleChanged() { graph.requestPaint() }
              }
              onWidthChanged: requestPaint()
              onHeightChanged: requestPaint()
              onVisibleChanged: requestPaint()
              onHoverXChanged: requestPaint()

              onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                var padTop = graph.padTop
                var pts = root.historyPoints
                var th = root.historyThresholds
                if (pts.length < 2 || !th) return

                var big = root.graphExpanded
                var from = root.history.fromMs
                var to = root.history.toMs
                var fg = root.contentForeground
                var loc = Qt.locale(I18n.formatLocale)
                var timeFmt = loc.timeFormat(Locale.ShortFormat)
                function rgba(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

                var lo = th.bgTargetBottom, hi = th.bgTargetTop
                for (var i = 0; i < pts.length; i++) {
                  lo = Math.min(lo, pts[i][1])
                  hi = Math.max(hi, pts[i][1])
                }
                lo = Math.max(0, lo - 10)
                hi = hi + 10

                var w = width - padLeft - padRight
                function xOf(ms) { return padLeft + (ms - from) / (to - from) * w }

                // Dose labels first, because how many rows they need decides
                // where the plot starts. Lane 0 is bolus, 1 basal, 2 carbs; a
                // label that would touch the previous one in its lane drops to
                // a second row (at most three) instead of drawing over it.
                // A canvas font is a CSS string, so a family with spaces in
                // its name has to be quoted or the whole value is ignored.
                var canvasFont = root.graphFontSize + "px '" + root.graphFontFamily.replace(/'/g, "") + "'"
                ctx.font = canvasFont
                var labelRowH = root.graphFontSize + Style.space(2)
                var doseLabels = []
                var laneRight = [[], [], []]
                var laneRows = [0, 0, 0]
                if (root.showTreatments) {
                  var dsrc = root.historyTreatments
                  for (var u = 0; u < dsrc.length; u++) {
                    var lx = xOf(dsrc[u][0])
                    if (lx < padLeft || lx > padLeft + w) continue
                    var basalDose = dsrc[u][3] === 1
                    var parts = []
                    if (dsrc[u][1] > 0)
                      parts.push({ lane: basalDose ? 1 : 0, text: root.units(dsrc[u][1]),
                                   color: basalDose ? rgba(fg, 0.85) : Commons.Color.accent })
                    if (dsrc[u][2] > 0)
                      parts.push({ lane: 2, text: root.units(dsrc[u][2]) + "g", color: root.colorHigh })
                    for (var pi = 0; pi < parts.length; pi++) {
                      var part = parts[pi]
                      var tw = ctx.measureText(part.text).width
                      var right = lx > padLeft + w - Style.space(16)
                      var left = right ? lx - tw : lx - tw / 2
                      var sub = 0
                      while (sub < 2 && laneRight[part.lane][sub] !== undefined
                             && laneRight[part.lane][sub] > left - Style.space(3)) sub++
                      laneRight[part.lane][sub] = left + tw
                      laneRows[part.lane] = Math.max(laneRows[part.lane], sub + 1)
                      doseLabels.push({ x: lx, text: part.text, color: part.color,
                                        lane: part.lane, sub: sub, right: right })
                    }
                  }
                }
                var laneStart = [0, laneRows[0], laneRows[0] + laneRows[1]]
                var labelRows = laneRows[0] + laneRows[1] + laneRows[2]
                padTop = graph.padTop + (labelRows > 0 ? labelRows * labelRowH + Style.space(3) : 0)

                var h = height - padTop - padBottom
                function yOf(v) { return padTop + (1 - (v - lo) / (hi - lo)) * h }

                // Target band, the one thing the eye should compare against.
                var yTop = yOf(th.bgTargetTop), yBot = yOf(th.bgTargetBottom)
                ctx.fillStyle = rgba(root.colorInRange, 0.10)
                ctx.fillRect(padLeft, yTop, w, yBot - yTop)

                ctx.font = canvasFont
                ctx.lineWidth = 1

                // Time axis on clock times, with a faint line at each label.
                // The step is the smallest that keeps the labels from touching.
                var spanMin = (to - from) / 60000
                var maxLabels = Math.max(2, Math.floor(w / Style.space(big ? 56 : 62)))
                var steps = [5, 10, 15, 30, 60, 120]
                var stepMin = 120
                for (var s = 0; s < steps.length; s++) {
                  if (spanMin / steps[s] <= maxLabels) { stepMin = steps[s]; break }
                }
                var stepMs = stepMin * 60000
                var tzMs = -new Date(from).getTimezoneOffset() * 60000
                var baseY = height - Style.space(4)
                ctx.textBaseline = "alphabetic"
                ctx.textAlign = "center"
                for (var t = Math.ceil((from + tzMs) / stepMs) * stepMs - tzMs; t <= to; t += stepMs) {
                  var tx = xOf(t)
                  ctx.strokeStyle = rgba(fg, big ? 0.12 : 0.08)
                  ctx.beginPath()
                  ctx.moveTo(tx, padTop)
                  ctx.lineTo(tx, padTop + h)
                  ctx.stroke()
                  var tlabel = loc.toString(new Date(t), timeFmt)
                  var thalf = ctx.measureText(tlabel).width / 2
                  // Only a label that fits wholly inside the plot is drawn, so
                  // the last one can never run past the edge or into the next.
                  if (tx - thalf >= padLeft && tx + thalf <= padLeft + w) {
                    ctx.fillStyle = rgba(fg, 0.7)
                    ctx.fillText(tlabel, tx, baseY)
                  }
                }

                // Value axis: the target bounds always; the big chart adds
                // round-number lines between them.
                ctx.textBaseline = "middle"
                ctx.textAlign = "right"
                if (big) {
                  var vstep = root.demoMmol ? 36 : 50
                  for (var gv = Math.ceil(lo / vstep) * vstep; gv < hi; gv += vstep) {
                    var gy = yOf(gv)
                    if (Math.abs(gy - yTop) < 9 || Math.abs(gy - yBot) < 9) continue
                    ctx.strokeStyle = rgba(fg, 0.08)
                    ctx.beginPath()
                    ctx.moveTo(padLeft, gy)
                    ctx.lineTo(padLeft + w, gy)
                    ctx.stroke()
                    ctx.fillStyle = rgba(fg, 0.5)
                    ctx.fillText(root.demoValue(gv), padLeft - Style.space(4), gy)
                  }
                }
                ctx.strokeStyle = rgba(fg, 0.25)
                ctx.fillStyle = rgba(fg, 0.7)
                ctx.setLineDash([3, 3])
                var marks = [th.bgTargetTop, th.bgTargetBottom]
                for (var m = 0; m < marks.length; m++) {
                  var y = yOf(marks[m])
                  ctx.beginPath()
                  ctx.moveTo(padLeft, y)
                  ctx.lineTo(padLeft + w, y)
                  ctx.stroke()
                  ctx.fillText(root.demoValue(marks[m]), padLeft - Style.space(4), y)
                }
                ctx.setLineDash([])

                // Recorded doses, as the uploader posted them: a dotted line at
                // the moment, running the height of the plot, with its number in
                // the label band above. Bolus, basal and carbs each have a lane
                // of their own there so they never draw over one another, and
                // differ by colour and dash. Nothing here is calculated.
                if (root.showTreatments) {
                  var doses = root.historyTreatments
                  ctx.lineWidth = 1.5
                  for (var q = 0; q < doses.length; q++) {
                    var dx = xOf(doses[q][0])
                    if (dx < padLeft || dx > padLeft + w) continue
                    var isBasal = doses[q][3] === 1
                    ctx.strokeStyle = doses[q][1] > 0 ? (isBasal ? rgba(fg, 0.85) : Commons.Color.accent) : root.colorHigh
                    ctx.setLineDash(isBasal ? [7, 3] : [2, 3])
                    ctx.beginPath()
                    ctx.moveTo(dx, padTop)
                    ctx.lineTo(dx, padTop + h)
                    ctx.stroke()
                  }
                  ctx.setLineDash([])
                  ctx.lineWidth = 1

                  ctx.textBaseline = "alphabetic"
                  for (var lb = 0; lb < doseLabels.length; lb++) {
                    var dl = doseLabels[lb]
                    ctx.fillStyle = dl.color
                    ctx.textAlign = dl.right ? "right" : "center"
                    ctx.fillText(dl.text, dl.x, graph.padTop + (laneStart[dl.lane] + dl.sub) * labelRowH + root.graphFontSize)
                  }
                }

                // Readings, coloured by the same classes as the pill.
                var r = big ? 2.4 : (pts.length > 200 ? 1.6 : 2.2)
                for (var p = 0; p < pts.length; p++) {
                  var v = pts[p][1]
                  var c
                  if (v < th.bgLow || v >= th.bgHigh) c = root.colorUrgent
                  else if (v < th.bgTargetBottom) c = root.colorLow
                  else if (v >= th.bgTargetTop) c = root.colorHigh
                  else c = root.colorInRange
                  ctx.fillStyle = c
                  ctx.beginPath()
                  ctx.arc(xOf(pts[p][0]), yOf(v), r, 0, Math.PI * 2)
                  ctx.fill()
                }

                // Hover readout: the reading nearest the pointer, with its time.
                if (hoverX >= padLeft && hoverX <= padLeft + w) {
                  var best = 0
                  for (var n = 1; n < pts.length; n++) {
                    if (Math.abs(xOf(pts[n][0]) - hoverX) < Math.abs(xOf(pts[best][0]) - hoverX)) best = n
                  }
                  var hx = xOf(pts[best][0]), hy = yOf(pts[best][1])
                  ctx.strokeStyle = rgba(fg, 0.45)
                  ctx.beginPath()
                  ctx.moveTo(hx, padTop)
                  ctx.lineTo(hx, padTop + h)
                  ctx.stroke()
                  ctx.strokeStyle = fg
                  ctx.beginPath()
                  ctx.arc(hx, hy, r + 2, 0, Math.PI * 2)
                  ctx.stroke()

                  var label = root.demoValue(pts[best][1]) + "  " + loc.toString(new Date(pts[best][0]), timeFmt)
                  var bw = ctx.measureText(label).width + Style.space(10)
                  var bx = Math.min(Math.max(hx - bw / 2, padLeft), padLeft + w - bw)
                  var by = hy < padTop + h / 2 ? padTop + h - Style.space(20) : padTop + Style.space(2)
                  ctx.fillStyle = rgba(Commons.Color.background, 0.92)
                  ctx.fillRect(bx, by, bw, Style.space(18))
                  ctx.strokeStyle = rgba(fg, 0.3)
                  ctx.strokeRect(bx + 0.5, by + 0.5, bw - 1, Style.space(18) - 1)
                  ctx.fillStyle = fg
                  ctx.textAlign = "center"
                  ctx.textBaseline = "middle"
                  ctx.fillText(label, bx + bw / 2, by + Style.space(9))
                }
              }
            }

            // Click toggles the larger chart; hovering reads off a value.
            MouseArea {
              anchors.fill: parent
              enabled: root.historyPoints.length > 1
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.graphExpanded = !root.graphExpanded
              onPositionChanged: function(mouse) { graph.hoverX = mouse.x }
              onExited: graph.hoverX = -1
            }

            Text {
              anchors.centerIn: parent
              visible: root.historyPoints.length <= 1
              text: root.history ? "No readings in this window" : "Loading history…"
              color: Qt.darker(root.contentForeground, 1.5)
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              font.italic: true
            }
          }

          // Legend for the dose lines, only for the kinds actually drawn.
          Row {
            visible: root.showTreatments && root.historyTreatments.length > 0
            spacing: Style.space(12)

            Text {
              visible: root.hasBolus
              text: "┊ bolus"
              color: Commons.Color.accent
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              visible: root.hasBasal
              text: "┊ basal"
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              visible: root.hasCarbs
              text: "┊ carbs"
              color: root.colorHigh
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // The right edge reads "now" only while the data is fresh. After a
          // run of failed refreshes the graph is old, and this says how old.
          Text {
            visible: root.historyStale
            width: parent.width
            text: root.historyUpdatedText
            color: root.colorStale
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            font.italic: true
            wrapMode: Text.WordWrap
          }
        }

        PanelSeparator {
          visible: root.ok && root.sensorTracked
          foreground: root.contentForeground
        }

        // ---- Sensor life. Derived, not reported. See the script's header
        //      for why the first reading carrying a serial dates it. The whole
        //      block is absent unless a wear time is configured.
        Column {
          visible: root.ok && root.sensorTracked
          width: parent.width
          spacing: Style.space(8)

          Item {
            width: parent.width
            height: Math.max(sensorHeader.implicitHeight, sensorAge.implicitHeight)

            PanelSectionHeader {
              id: sensorHeader
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              foreground: root.contentForeground
              text: root.sensor ? "SENSOR " + root.sensor.serial : "SENSOR"
            }

            Text {
              id: sensorAge
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: root.sensorKnown
              text: root.sensorKnown ? root.sensor.ageLabel + " of " + root.sensor.days + "d" : ""
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // Wear rail: fills as the sensor ages, and takes the warning color
          // once it is close to done.
          Rectangle {
            visible: root.sensorKnown
            width: parent.width
            height: Style.space(6)
            radius: Style.cornerRadius > 0 ? height / 2 : 0
            color: Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b, 0.12)

            Rectangle {
              width: Math.round(parent.width * (root.sensorKnown ? root.sensor.fraction : 0))
              height: parent.height
              radius: parent.radius
              color: root.sensorColor

              Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            }
          }

          Text {
            width: parent.width
            text: root.sensorKnown ? root.expiryLine : "Age unknown, no history for this serial"
            color: root.sensorKnown && (root.sensorExpired || root.sensorExpiring)
              ? root.sensorColor
              : Qt.darker(root.contentForeground, 1.5)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            font.italic: !root.sensorKnown
            wrapMode: Text.WordWrap
          }
        }

        PanelSeparator {
          foreground: root.contentForeground
        }

        Row {
          width: parent.width
          spacing: Style.spacing.controlGap

          Button {
            text: "Refresh"
            iconText: "󰑐"
            iconSpinning: root.refreshing
            bordered: true
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onClicked: root.refresh()
          }

          Button {
            text: "Open Nightscout"
            iconText: "󰖟"
            bordered: true
            enabled: root.browseUrl !== ""
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onClicked: {
              root.openSite()
              root.close()
            }
          }
        }

        // ---- Demo steppers. Demo mode is started over IPC
        //      (`omarchy-shell vulturetone.omascout demo`) and ends when the
        //      popup closes; while it runs these step through every state so
        //      the whole palette can be checked against a live bar.
        Row {
          width: parent.width
          spacing: Style.spacing.controlGap
          visible: root.demoMode
          Button {
            visible: root.demoMode
            text: "‹"
            bordered: true
            tooltipText: "Previous state"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onClicked: root.demoStep(-1)
          }

          Button {
            visible: root.demoMode
            text: "›"
            bordered: true
            tooltipText: "Next state"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            onClicked: root.demoStep(1)
          }
        }

        Text {
          visible: root.demoMode
          width: parent.width
          text: (root.demoIndex + 1) + " / " + root.demoScenarios.length + " · " + root.demoLabel
          color: Qt.darker(root.contentForeground, 1.5)
          font.family: root.contentFontFamily
          font.pixelSize: Style.font.bodySmall
          font.italic: true
          wrapMode: Text.WordWrap
        }

       
      }
    }
  }
}
