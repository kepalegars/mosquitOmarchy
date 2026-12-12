import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root

  moduleName: "mosquito.jamjamjam"

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor(moduleName) : null
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool holdAnalyzing: service ? service.hold === true : false
  readonly property bool listening: service ? (service.hold === true || (service.recording === true && service.paused !== true)) : false
  property bool blinkOn: false

  Timer {
    interval: 420
    repeat: true
    running: root.listening
    onRunningChanged: if (!running) root.blinkOn = false
    onTriggered: root.blinkOn = !root.blinkOn
  }

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }
  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }
  function toggle() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    target.bar = root.bar
    target.settings = root.settings
    target.anchorItem = button
    target.hostWidget = root
    target.service = root.service
  }

  implicitWidth: root.barSize
  implicitHeight: root.barSize

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()
  onServiceChanged: injectPanel()

  ShellIpc {
    target: root.moduleName + ".panel"
    function open(): string { root.open(); return "ok" }
    function close(): string { root.close(); return "ok" }
    function toggle(): string { root.toggle(); return "ok" }
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: root.barSize
    tooltipText: !root.service ? "jamjamjam is starting"
      : (root.holdAnalyzing ? "jamjamjam · analyzing… (hold released to stop)"
        : (root.service.recording ? (root.service.paused ? "jamjamjam · paused" : "jamjamjam · analyzing")
          : "jamjamjam · tap to analyze audio"))

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton && root.service) root.service.toggleRecording()
      else root.toggle()
    }

    Item {
      anchors.centerIn: parent
      width: Style.space(14)
      height: Style.space(14)

      NoteGlyph {
        id: noteGlyph
        anchors.centerIn: parent
        width: Style.space(16)
        height: Style.space(16)
        color: root.listening && root.blinkOn
          ? Color.urgent
          : (root.bar ? root.bar.barForeground : Color.foreground)
      }

      Rectangle {
        id: analyzeRing
        anchors.fill: parent
        anchors.margins: -Style.space(2)
        radius: Style.cornerRadius
        color: "transparent"
        border.color: Color.urgent
        border.width: 1
        visible: root.holdAnalyzing
        SequentialAnimation on border.width {
          running: analyzeRing.visible
          loops: Animation.Infinite
          NumberAnimation { to: 3; duration: 320 }
          NumberAnimation { to: 1; duration: 320 }
        }
      }

    }
  }
}
