import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "lobbyboy.lid-awake"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string unitName: "lobbyboy-lid-awake.service"
  property bool inhibiting: false
  property bool busy: false
  property bool statusKnown: false
  property bool _applyingStatus: false
  property bool _externalOverride: false

  onInhibitingChanged: {
    if (!_applyingStatus) _externalOverride = true
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function refresh() {
    if (statusProc.running) return
    statusProc.running = true
  }

  function setInhibiting(nextValue) {
    var want = !!nextValue
    if (busy) return
    _externalOverride = false
    if (statusKnown && want === inhibiting) return
    busy = true
    if (want) {
      startProc.running = true
    } else {
      stopProc.running = true
    }
  }

  function toggle() {
    setInhibiting(!inhibiting)
  }

  Component.onCompleted: {
    if (!inhibiting) refresh()
  }

  ShellIpc {
    target: "lobbyboy.lid-awake"

    function toggle(): void {
      root.toggle()
    }

    function enable(): void {
      root.setInhibiting(true)
    }

    function disable(): void {
      root.setInhibiting(false)
    }

    function refresh(): void {
      root.broadcast("refresh")
    }
  }

  Process {
    id: statusProc
    command: ["systemctl", "--user", "is-active", "--quiet", root.unitName]
    onExited: function(exitCode) {
      if (!root._externalOverride) {
        root._applyingStatus = true
        root.inhibiting = (exitCode === 0)
        root._applyingStatus = false
      }
      root.statusKnown = true
      root.busy = false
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
      root.broadcast("refresh")
    }
  }

  Process {
    id: stopProc
    command: ["systemctl", "--user", "stop", root.unitName]
    onExited: function() {
      root.broadcast("refresh")
    }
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
    tooltipText: root.inhibiting ? strings.t("tooltip.active") : strings.t("tooltip.inactive")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
    }
  }
}
