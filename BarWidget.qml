import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "lobbyboy.lid-awake"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string unitName: "lobbyboy-lid-awake.service"
  readonly property string configPath: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/lid-awake.json"
  }

  // Only the first live widget instance drives systemd, persistence, and notifications
  // so multi-monitor bars never race or duplicate notifications.
  readonly property bool isPrimaryInstance: {
    var items = bar && typeof bar.moduleWidgets === "function"
      ? bar.moduleWidgets(moduleName) : [root]
    return !items || items.length === 0 || items[0] === root
  }

  property bool inhibiting: false
  property bool busy: false
  property bool statusKnown: false
  property bool popupOpen: false

  // User modes & smart rules (persisted in configPath)
  property bool manualActive: false
  property bool autoSnoozed: false
  property bool autoBluetoothMedia: true
  property bool batteryGuardEnabled: true
  property int batteryGuardThreshold: 20

  // Countdown timer state (0 = no timer)
  property real timerEndsAtMs: 0
  property int timerPresetMinutes: 0
  property int timerRemainingMinutes: 0

  // Live reactive sensor states
  property bool rawBluetoothMediaPlaying: false
  property bool bluetoothMediaPlaying: false
  property string activeReason: "off"
  property bool batteryGuardNotified: false

  property bool _applyingStatus: false
  property bool _externalOverride: false
  property bool _configLoaded: false
  property string _notifyTitle: ""
  property string _notifyBody: ""

  readonly property var displayBattery: UPower.displayDevice
  readonly property int batteryPercent: Model.batteryPercent(displayBattery)
  readonly property bool batteryDischarging: !!(displayBattery && displayBattery.isPresent && displayBattery.state === UPowerDeviceState.Discharging)
  readonly property var defaultSink: Pipewire.defaultAudioSink
  readonly property bool bluetoothOutputActive: Model.isBluetoothSinkName(defaultSink ? defaultSink.name : "")
  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []

  readonly property color popupForeground: Commons.Color.popups.text
  readonly property color popupMuted: Qt.darker(popupForeground, 1.45)

  function close() { popupOpen = false }

  onInhibitingChanged: {
    if (!_applyingStatus) _externalOverride = true
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  PwObjectTracker {
    objects: root.defaultSink ? [root.defaultSink] : []
  }

  // Track MPRIS players reactively without polling.
  Instantiator {
    model: root.mprisPlayers
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() { root.recomputeBluetoothMedia() }
    }
  }

  onMprisPlayersChanged: recomputeBluetoothMedia()
  onBluetoothOutputActiveChanged: recomputeBluetoothMedia()
  onBatteryPercentChanged: handleBatteryChange()
  onBatteryDischargingChanged: handleBatteryChange()

  FileView {
    id: configFile
    path: root.configPath
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  function loadConfig() {
    var cfg = Model.parseConfig(configFile.text())
    autoBluetoothMedia = cfg.autoBluetoothMedia
    batteryGuardEnabled = cfg.batteryGuardEnabled
    batteryGuardThreshold = cfg.batteryGuardThreshold
    _configLoaded = true
  }

  function saveConfig() {
    if (!isPrimaryInstance || !_configLoaded) return
    configFile.setText(Model.serializeConfig({
      autoBluetoothMedia: autoBluetoothMedia,
      batteryGuardEnabled: batteryGuardEnabled,
      batteryGuardThreshold: batteryGuardThreshold
    }))
  }

  function primaryWidget() {
    var items = bar && typeof bar.moduleWidgets === "function"
      ? bar.moduleWidgets(moduleName) : [root]
    return (items && items.length > 0 && items[0]) ? items[0] : root
  }

  function syncFromPrimary() {
    var p = primaryWidget()
    if (!p || p === root) return
    _applyingStatus = true
    inhibiting = p.inhibiting
    busy = p.busy
    statusKnown = p.statusKnown
    manualActive = p.manualActive
    autoSnoozed = p.autoSnoozed
    autoBluetoothMedia = p.autoBluetoothMedia
    batteryGuardEnabled = p.batteryGuardEnabled
    batteryGuardThreshold = p.batteryGuardThreshold
    timerEndsAtMs = p.timerEndsAtMs
    timerPresetMinutes = p.timerPresetMinutes
    timerRemainingMinutes = p.timerRemainingMinutes
    bluetoothMediaPlaying = p.bluetoothMediaPlaying
    activeReason = p.activeReason
    _applyingStatus = false
  }

  function notifyPeers() {
    root.broadcast("syncFromPrimary")
  }

  function sendNotification(title, body) {
    if (!isPrimaryInstance || notifyProc.running) return
    _notifyTitle = String(title || "")
    _notifyBody = String(body || "")
    if (_notifyTitle === "") return
    notifyProc.running = true
  }

  function recomputeBluetoothMedia() {
    var anyPlaying = false
    var list = root.mprisPlayers || []
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].isPlaying) {
        anyPlaying = true
        break
      }
    }
    var activeNow = root.bluetoothOutputActive && anyPlaying
    if (activeNow === root.rawBluetoothMediaPlaying) return
    root.rawBluetoothMediaPlaying = activeNow

    if (activeNow) {
      bluetoothReleaseDebounce.stop()
      if (!root.bluetoothMediaPlaying) {
        root.bluetoothMediaPlaying = true
        root.reconcile()
      }
    } else if (root.bluetoothMediaPlaying) {
      bluetoothReleaseDebounce.restart()
    }
  }

  function handleBatteryChange() {
    if (!Model.isBatteryLow(batteryPercent, batteryDischarging, batteryGuardEnabled, batteryGuardThreshold)) {
      batteryGuardNotified = false
    }
    reconcile()
  }

  function clearTimer() {
    timerEndsAtMs = 0
    timerPresetMinutes = 0
    timerRemainingMinutes = 0
  }

  function reconcile() {
    if (!isPrimaryInstance || _externalOverride) return

    var decision = Model.evaluateState({
      batteryPercent: batteryPercent,
      discharging: batteryDischarging,
      batteryGuardEnabled: batteryGuardEnabled,
      batteryGuardThreshold: batteryGuardThreshold,
      manualActive: manualActive,
      timerActive: timerEndsAtMs > 0,
      autoBluetoothMedia: autoBluetoothMedia,
      bluetoothMediaPlaying: bluetoothMediaPlaying,
      autoSnoozed: autoSnoozed,
      wasInhibiting: inhibiting
    })

    activeReason = decision.reason

    if (decision.reason === "battery-guard" && decision.blockedByBattery) {
      var hadActiveIntent = manualActive || timerEndsAtMs > 0 || inhibiting
      manualActive = false
      clearTimer()
      if (hadActiveIntent && !batteryGuardNotified) {
        batteryGuardNotified = true
        sendNotification(
          strings.t("notify.batteryGuard.title"),
          strings.t("notify.batteryGuard.body")
            .arg(Commons.I18n.formatNumber(batteryPercent))
            .arg(Commons.I18n.formatNumber(batteryGuardThreshold))
        )
      }
    }

    applyInhibitor(decision.shouldInhibit)
    notifyPeers()
  }

  function applyInhibitor(want) {
    if (!isPrimaryInstance) return
    if (statusKnown && want === inhibiting && !busy) return
    if (startProc.running || stopProc.running) return

    busy = true
    if (want) {
      startProc.running = true
    } else {
      stopProc.running = true
    }
  }

  function refresh() {
    if (!isPrimaryInstance) {
      syncFromPrimary()
      return
    }
    if (statusProc.running) return
    statusProc.running = true
  }

  function setManual(nextValue) {
    var p = primaryWidget()
    if (p !== root) { p.setManual(nextValue); return }

    var want = !!nextValue
    _externalOverride = false

    if (want) {
      if (Model.isBatteryLow(batteryPercent, batteryDischarging, batteryGuardEnabled, batteryGuardThreshold)) {
        sendNotification(
          strings.t("notify.batteryBlocked.title"),
          strings.t("notify.batteryBlocked.body")
            .arg(Commons.I18n.formatNumber(batteryPercent))
            .arg(Commons.I18n.formatNumber(batteryGuardThreshold))
        )
        reconcile()
        return
      }
      autoSnoozed = false
      manualActive = true
    } else {
      manualActive = false
      clearTimer()
      if (autoBluetoothMedia && bluetoothMediaPlaying) {
        autoSnoozed = true
      }
    }
    reconcile()
  }

  function toggle() {
    var p = primaryWidget()
    if (p !== root) { p.toggle(); return }
    setManual(!inhibiting)
  }

  function setTimer(minutes) {
    var p = primaryWidget()
    if (p !== root) { p.setTimer(minutes); return }

    var mins = Model.sanitizeTimerMinutes(minutes)
    _externalOverride = false

    if (mins === 0) {
      var hadTimer = timerEndsAtMs > 0
      clearTimer()
      if (hadTimer) manualActive = true
      reconcile()
      return
    }

    if (Model.isBatteryLow(batteryPercent, batteryDischarging, batteryGuardEnabled, batteryGuardThreshold)) {
      sendNotification(
        strings.t("notify.batteryBlocked.title"),
        strings.t("notify.batteryBlocked.body")
          .arg(Commons.I18n.formatNumber(batteryPercent))
          .arg(Commons.I18n.formatNumber(batteryGuardThreshold))
      )
      reconcile()
      return
    }

    autoSnoozed = false
    manualActive = false
    timerPresetMinutes = mins
    timerEndsAtMs = Date.now() + mins * 60000
    timerRemainingMinutes = mins
    reconcile()
  }

  function setAutoBluetoothMedia(enabledValue) {
    var p = primaryWidget()
    if (p !== root) { p.setAutoBluetoothMedia(enabledValue); return }

    autoBluetoothMedia = !!enabledValue
    if (!autoBluetoothMedia) autoSnoozed = false
    saveConfig()
    reconcile()
  }

  function setBatteryGuardEnabled(enabledValue) {
    var p = primaryWidget()
    if (p !== root) { p.setBatteryGuardEnabled(enabledValue); return }

    batteryGuardEnabled = !!enabledValue
    if (!batteryGuardEnabled) batteryGuardNotified = false
    saveConfig()
    reconcile()
  }

  function setBatteryGuardThreshold(value) {
    var p = primaryWidget()
    if (p !== root) { p.setBatteryGuardThreshold(value); return }

    batteryGuardThreshold = Model.sanitizeThreshold(value)
    batteryGuardNotified = false
    saveConfig()
    reconcile()
  }

  function statusSummary() {
    if (activeReason === "timer" && timerRemainingMinutes > 0) {
      return strings.t("status.timer").arg(Model.formatDurationMinutes(timerRemainingMinutes))
    }
    if (activeReason === "bluetooth") return strings.t("status.bluetooth")
    if (activeReason === "manual") return strings.t("status.manual")
    if (activeReason === "battery-guard" && batteryPercent >= 0) {
      return strings.t("status.batteryGuard")
        .arg(Commons.I18n.formatNumber(batteryPercent))
        .arg(Commons.I18n.formatNumber(batteryGuardThreshold))
    }
    return strings.t("status.off")
  }

  function tooltipSummary() {
    if (inhibiting) {
      return strings.t("tooltip.active").arg(statusSummary())
    }
    if (activeReason === "battery-guard") {
      return strings.t("tooltip.batteryGuard").arg(statusSummary())
    }
    return strings.t("tooltip.inactive")
  }

  Component.onCompleted: {
    loadConfig()
    recomputeBluetoothMedia()
    if (!inhibiting) refresh()
  }

  // Runs only during the 5-second pause debounce after Bluetooth playback stops.
  Timer {
    id: bluetoothReleaseDebounce
    interval: 5000
    repeat: false
    onTriggered: {
      if (!root.rawBluetoothMediaPlaying) {
        root.bluetoothMediaPlaying = false
        root.autoSnoozed = false
        root.reconcile()
      }
    }
  }

  // Runs only while a countdown timer is active; idle widget runs zero timers.
  Timer {
    id: countdownTimer
    interval: 15000
    repeat: true
    running: root.isPrimaryInstance && root.timerEndsAtMs > 0
    onTriggered: {
      var left = Model.remainingMinutes(root.timerEndsAtMs, Date.now())
      if (left <= 0) {
        root.clearTimer()
        root.manualActive = false
        if (root.autoBluetoothMedia && root.bluetoothMediaPlaying) {
          root.autoSnoozed = true
        }
        root.sendNotification(strings.t("notify.timerDone.title"), strings.t("notify.timerDone.body"))
        root.reconcile()
      } else if (left !== root.timerRemainingMinutes) {
        root.timerRemainingMinutes = left
        root.notifyPeers()
      }
    }
  }

  ShellIpc {
    target: "lobbyboy.lid-awake"

    function status(): string {
      return JSON.stringify({
        inhibiting: root.inhibiting,
        reason: root.activeReason,
        manualActive: root.manualActive,
        timerRemainingMinutes: root.timerRemainingMinutes,
        autoBluetoothMedia: root.autoBluetoothMedia,
        bluetoothMediaPlaying: root.bluetoothMediaPlaying,
        batteryGuardEnabled: root.batteryGuardEnabled,
        batteryGuardThreshold: root.batteryGuardThreshold,
        batteryPercent: root.batteryPercent
      })
    }

    function toggle(): void {
      root.toggle()
    }

    function enable(): void {
      root.setManual(true)
    }

    function disable(): void {
      root.setManual(false)
    }

    function setTimer(minutes: string): void {
      root.setTimer(Number(minutes))
    }

    function togglePopup(): void {
      root.popupOpen = !root.popupOpen
    }

    function refresh(): void {
      root.broadcast("refresh")
    }
  }

  Process {
    id: statusProc
    command: ["systemctl", "--user", "is-active", "--quiet", root.unitName]
    onExited: function(exitCode) {
      var activeUnit = (exitCode === 0)
      var initialProbe = !root.statusKnown
      if (!root._externalOverride) {
        root._applyingStatus = true
        root.inhibiting = activeUnit
        root._applyingStatus = false
      }
      root.statusKnown = true
      root.busy = false

      if (initialProbe && activeUnit && !root.manualActive && root.timerEndsAtMs === 0
          && !(root.autoBluetoothMedia && root.bluetoothMediaPlaying)) {
        root.manualActive = true
        root.activeReason = "manual"
      }

      if (!root._externalOverride) {
        var desired = Model.evaluateState({
          batteryPercent: root.batteryPercent,
          discharging: root.batteryDischarging,
          batteryGuardEnabled: root.batteryGuardEnabled,
          batteryGuardThreshold: root.batteryGuardThreshold,
          manualActive: root.manualActive,
          timerActive: root.timerEndsAtMs > 0,
          autoBluetoothMedia: root.autoBluetoothMedia,
          bluetoothMediaPlaying: root.bluetoothMediaPlaying,
          autoSnoozed: root.autoSnoozed,
          wasInhibiting: activeUnit
        })
        root.activeReason = desired.reason
        if (desired.shouldInhibit !== activeUnit) {
          root.applyInhibitor(desired.shouldInhibit)
        }
      }
      root.notifyPeers()
    }
  }

  Process {
    id: startProc
    command: [
      "systemd-run", "--user", "--quiet", "--collect",
      "--unit=" + root.unitName,
      "--description=Keep laptop awake with lid closed",
      "--property=PartOf=graphical-session.target",
      "systemd-inhibit", "--no-ask-password",
      "--what=handle-lid-switch",
      "--mode=block",
      "--who=Lid Awake",
      "--why=Keep laptop awake with lid closed",
      "sleep", "infinity"
    ]
    onExited: function() {
      root.refresh()
    }
  }

  Process {
    id: stopProc
    command: ["systemctl", "--user", "stop", root.unitName]
    onExited: function() {
      root.refresh()
    }
  }

  Process {
    id: notifyProc
    command: ["omarchy-notification-send", root._notifyTitle, root._notifyBody]
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.statusSlot
    text: root.inhibiting ? "󰌢" : "󰛧"
    active: root.inhibiting
    dimmed: !root.inhibiting
    useActiveColor: true
    tooltipText: root.tooltipSummary()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.popupOpen = !root.popupOpen
      } else if (mouseButton === Qt.LeftButton) {
        root.toggle()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(310))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.spacing.md

      Row {
        width: parent.width
        spacing: Style.spacing.md

        Column {
          width: parent.width - mainSwitch.width - parent.spacing
          spacing: Style.spacing.xs
          anchors.verticalCenter: parent.verticalCenter

          Text {
            textFormat: Text.PlainText
            text: strings.t("card.title")
            color: root.popupForeground
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
            width: parent.width
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            text: root.statusSummary()
            color: root.inhibiting ? Commons.Color.urgent : root.popupMuted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            width: parent.width
            elide: Text.ElideRight
          }
        }

        ToggleSwitch {
          id: mainSwitch
          anchors.verticalCenter: parent.verticalCenter
          checked: root.inhibiting
          busy: root.busy
          foreground: root.popupForeground
          onToggled: root.toggle()
        }
      }

      PanelSeparator {
        foreground: root.popupForeground
      }

      Column {
        width: parent.width
        spacing: Style.spacing.sm

        PanelSectionHeader {
          text: strings.t("section.timer")
          foreground: root.popupForeground
        }

        ButtonGroup {
          width: parent.width
          foreground: root.popupForeground
          value: String(root.timerPresetMinutes)
          options: [
            { value: "0", label: strings.t("timer.unlimited") },
            { value: "30", label: "30m" },
            { value: "60", label: "1h" },
            { value: "120", label: "2h" }
          ]
          onChanged: function(val) {
            root.setTimer(Number(val))
          }
        }
      }

      PanelSeparator {
        foreground: root.popupForeground
      }

      Column {
        width: parent.width
        spacing: Style.spacing.sm

        PanelSectionHeader {
          text: strings.t("section.rules")
          foreground: root.popupForeground
        }

        Toggle {
          width: parent.width
          foreground: root.popupForeground
          label: strings.t("rule.bluetooth.title")
          description: root.bluetoothMediaPlaying
            ? strings.t("rule.bluetooth.playing")
            : strings.t("rule.bluetooth.desc")
          checked: root.autoBluetoothMedia
          onClicked: root.setAutoBluetoothMedia(!root.autoBluetoothMedia)
        }

        Toggle {
          width: parent.width
          foreground: root.popupForeground
          label: strings.t("rule.battery.title")
          description: root.batteryPercent >= 0
            ? strings.t("rule.battery.descWithLevel")
                .arg(Commons.I18n.formatNumber(root.batteryGuardThreshold))
                .arg(Commons.I18n.formatNumber(root.batteryPercent))
            : strings.t("rule.battery.desc")
                .arg(Commons.I18n.formatNumber(root.batteryGuardThreshold))
          checked: root.batteryGuardEnabled
          onClicked: root.setBatteryGuardEnabled(!root.batteryGuardEnabled)
        }

        ButtonGroup {
          visible: root.batteryGuardEnabled
          width: parent.width
          foreground: root.popupForeground
          value: String(root.batteryGuardThreshold)
          options: [
            { value: "15", label: "15%" },
            { value: "20", label: "20%" },
            { value: "30", label: "30%" }
          ]
          onChanged: function(val) {
            root.setBatteryGuardThreshold(Number(val))
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("card.hint")
        color: root.popupMuted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        width: parent.width
        wrapMode: Text.WordWrap
      }
    }
  }
}
