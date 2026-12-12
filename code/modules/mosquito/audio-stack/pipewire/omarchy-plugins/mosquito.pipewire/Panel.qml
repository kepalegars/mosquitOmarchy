import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import QtQuick.Effects

Panel {
    id: root

    moduleName: "mosquito.pipewire"
    ipcTarget: "mosquito.pipewire"

    readonly property bool vertical: bar ? bar.vertical : false
    readonly property int barSize: bar ? bar.barSize : Style.bar.sizeHorizontal
    implicitWidth: root.vertical ? root.barSize : Style.bar.iconSlot
    implicitHeight: root.barSize

    property string backendPath: Quickshell.env("MOSQUITOMARCHY_PIPEWIRE") ||
        (Quickshell.env("HOME") + "/.local/bin/mosquitomarchy-pipewire-settings")

    property bool busy: false
    property string error: ""
    property var info: ({})
    property int row: 0

    readonly property var rates: ["0", "44100", "48000", "88200", "96000", "176000", "192000", "352800", "384000"]
    readonly property var quantums: ["0", "32", "48", "64", "96", "128", "256", "512", "1024", "2048"]

    readonly property var rows: [
        { label: "Sample rate", kind: "rate" },
        { label: "Buffer size", kind: "quantum" },
        { label: "Force these values", kind: "force" },
        { label: "Remember on restart", kind: "persist" }
    ]

    property bool liveActive: false
    property bool unlocked: false
    property bool unlockConfirmOpen: false
    property int unlockSelected: 1

    property bool moveLocked: false
    property bool moveUnlocked: false

    property bool aggregateLocked: false
    property bool aggregateUnlocked: false

    readonly property bool locked: (root.liveActive && !root.unlocked) ||
                                   (root.moveLocked && !root.moveUnlocked) ||
                                   (root.aggregateLocked && !root.aggregateUnlocked)
    readonly property bool autoLock: root.info.autolock !== false
    readonly property var displayRows: {
        if (!root.locked) return root.rows
        return root.rows.filter(function (r) {
            return r.kind === "rate" || r.kind === "quantum"
        })
    }

    function setLive(on) {
        var changed = on !== root.liveActive
        root.liveActive = on
        if (!on) {
            root.unlocked = false
            if (changed) root.unlockConfirmOpen = false
        } else if (changed) {
            root.unlocked = !root.autoLock
        }
        if (changed) root.row = 0
    }

    function setMove(on) {
        if (on === root.moveLocked) return
        root.moveLocked = on
        root.moveUnlocked = false
        if (!on && !root.liveActive) root.row = 0
    }
    function requestUnlock() {
        if (!root.locked) return
        root.unlockSelected = 1
        root.unlockConfirmOpen = true
    }
    function confirmUnlock() {
        root.unlockConfirmOpen = false
        root.unlocked = true
        root.moveUnlocked = true
        root.aggregateUnlocked = true
    }
    function cancelUnlock() { root.unlockConfirmOpen = false }
    function toggleLock() {
        if (!root.liveActive && !root.moveLocked && !root.aggregateLocked) return
        if (!root.locked) {
            root.unlocked = false
            root.moveUnlocked = false
            root.aggregateUnlocked = false
        } else {
            root.requestUnlock()
        }
    }
    function setAggregate(on) {
        if (on === root.aggregateLocked) return
        root.aggregateLocked = on
        root.aggregateUnlocked = false
        if (!on && !root.liveActive && !root.moveLocked) root.row = 0
    }
    function lockLegend() {
        if (!root.locked) {
            return (root.liveActive || root.moveLocked || root.aggregateLocked)
                   ? "Unlocked · ↑↓ choose   ←→ change · L lock"
                   : "↑↓ choose   ←→ change   enter toggles"
        }
        if (root.aggregateLocked && !root.liveActive && !root.moveLocked)
            return "Locked by aggregate " + (root.info.aggregate || "device") + " · L unlock"
        if (root.moveLocked && !root.liveActive)
            return "Locked by Ableton Move (44.1 kHz) · L unlock"
        if (root.moveLocked)
            return "Locked for live mode & Ableton Move · L unlock"
        if (root.aggregateLocked)
            return "Locked for live mode & aggregate · L unlock"
        return "Locked for live mode · L unlock"
    }

    onOpenedChanged: if (opened) read()
    Timer {
        interval: 2000
        running: root.opened
        repeat: true
        onTriggered: root.read()
    }

    Component.onCompleted: read()

    property string outBuf: ""
    property var onDone: null

    function run(args, done) {
        if (root.busy) return
        root.busy = true
        root.outBuf = ""
        root.onDone = done || null
        backend.command = [root.backendPath].concat(args)
        backend.running = true
    }

    function finish() {
        root.busy = false
        var cb = root.onDone
        root.onDone = null
        if (cb) cb()
    }

    function read() {
        root.run(["show"], function () {
            var raw = String(root.outBuf).trim()
            if (!raw) { root.error = "no answer from PipeWire"; return }
            try {
                root.info = JSON.parse(raw)
                root.error = ""
                root.setLive(root.info.live === true)
                root.setMove(root.info.move_locked === true)
                root.setAggregate(root.info.aggregate_locked === true)
            } catch (e) {
                root.error = "cannot read: " + e
            }
        })
    }

    function write(args) {
        root.run(args, function () { root.read() })
    }

    Process {
        id: backend
        stdout: SplitParser { onRead: function (line) { root.outBuf += line + "\n" } }
        stderr: SplitParser {
            onRead: function (line) {
                var t = String(line || "").trim()
                if (t) root.error = t
            }
        }
        onExited: root.finish()
    }

    function currentRate() { return root.info.configured_rate || "0" }
    function currentQuantum() { return root.info.quantum || "0" }

    function forcing() {
        return String(root.info.force_rate || "0") !== "0" ||
               String(root.info.force_quantum || "0") !== "0";
    }
    function persisting() { return root.info.persist === true }

    function label(value) {
        if (value === undefined || value === null || value === "0") return "dynamic"
        return String(value)
    }
    function rateLabel() {
        var s = root.label(root.info.rate)
        return s === "dynamic" ? s : s + " Hz"
    }
    function quantumLabel() {
        var s = root.label(root.info.quantum)
        return s === "dynamic" ? s : s + " frames"
    }
    function rowValue(index) {
        var k = root.displayRows[index].kind
        if (k === "rate") return root.rateLabel()
        if (k === "quantum") return root.quantumLabel()
        if (k === "force") return root.forcing() ? "on" : "off"
        return root.persisting() ? "on" : "off"
    }
    function isSwitch(index) {
        var k = root.displayRows[index].kind
        return k === "force" || k === "persist"
    }

    function step(list, current, delta) {
        var i = list.indexOf(String(current))
        if (i < 0) i = 0
        var n = list.length
        return list[(((i + delta) % n) + n) % n]
    }

    function moveCursor(dy) {
        if (root.locked) return
        var n = root.displayRows.length
        root.row = (((root.row + dy) % n) + n) % n
    }

    function adjust(delta) {
        if (root.locked) return
        var kind = root.displayRows[root.row].kind
        if (kind === "rate")
            root.write(["set-rate", root.step(root.rates, root.currentRate(), delta)])
        else if (kind === "quantum")
            root.write(["set-quantum", root.step(root.quantums, root.currentQuantum(), delta)])
        else if (kind === "force")
            root.write(["set-force", "both", root.forcing() ? "0" : "1"])
        else if (kind === "persist")
            root.write(["persist", root.persisting() ? "0" : "1"])
    }

    function selectAt(index) {
        if (root.locked) return
        root.row = index
    }

    readonly property color iconColor: root.bar ? root.bar.barForeground : Color.foreground

    readonly property color dim: Util.alpha(Color.foreground, 0.55)

    BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        iconComponent: pipewireMark
        tooltipText: root.info.rate
            ? "PipeWire · " + root.rateLabel() + " · " + root.quantumLabel()
              + (root.info.aggregate ? " · aggregate: " + root.info.aggregate : "")
            : "PipeWire Settings"
        onPressed: function (b) { root.toggle() }
    }

    Component {
        id: pipewireMark

        Item {
            id: mark

            implicitWidth: Style.bar.iconCanvas
            implicitHeight: Style.bar.iconCanvas

            readonly property string markFile: "assets/pipewire-condensed-symbolic.png"

            readonly property color ink: root.barForeground

            Image {
                id: glyph
                anchors.centerIn: parent
                width: parent.width * 0.78
                height: parent.height * 0.78
                source: mark.markFile
                fillMode: Image.PreserveAspectFit
                sourceSize.width: 128
            }

            MultiEffect {
                anchors.fill: glyph
                source: glyph
                colorization: 1
                colorizationColor: mark.ink
            }
        }
    }

    KeyboardPanel {
        id: panel
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        focusTarget: keyCatcher
        contentWidth: panel.fittedContentWidth(Style.space(340), Style.space(340))
        contentHeight: panel.fittedContentHeight(panelColumn.implicitHeight, Style.space(420))

        Item {
            id: keyCatcher
            anchors.fill: parent
            focus: true
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function (event) {
                if (root.unlockConfirmOpen) {
                    if (event.key === Qt.Key_Escape) {
                        root.cancelUnlock()
                    } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right ||
                               event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                        root.unlockSelected = root.unlockSelected === 0 ? 1 : 0
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        if (root.unlockSelected === 1) root.confirmUnlock()
                        else root.cancelUnlock()
                    } else {
                        return
                    }
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_Escape) {
                    root.toggle()
                } else if (event.key === Qt.Key_Up) {
                    root.moveCursor(-1)
                } else if (event.key === Qt.Key_Down) {
                    root.moveCursor(1)
                } else if (event.key === Qt.Key_Left) {
                    root.adjust(-1)
                } else if (event.key === Qt.Key_Right) {
                    root.adjust(1)
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (!root.locked && root.isSwitch(root.row)) root.adjust(1)
                } else if (event.text === "l" || event.text === "L") {
                    root.toggleLock()
                } else {
                    return
                }
                event.accepted = true
            }


            Column {
                id: panelColumn
                width: parent.width
                spacing: Style.spacing.xs

                Text {
                    text: "PipeWire"
                    color: Color.foreground
                    font.family: Style.font.family
                    font.pixelSize: Style.font.title
                    font.bold: true
                    leftPadding: Style.spacing.md
                    bottomPadding: Style.spacing.xs
                }

                Item {
                    id: body
                    width: parent.width
                    height: Math.max(normalBody.implicitHeight,
                                     confirmBody.implicitHeight + Style.spacing.sm)

                    Column {
                        id: normalBody
                        width: parent.width
                        spacing: Style.spacing.xs

                    Repeater {
                        model: root.displayRows

                        delegate: Rectangle {
                            id: rowItem
                            required property var modelData
                            required property int index
                            readonly property bool active: root.row === index && !root.locked

                            width: panelColumn.width
                            height: Style.spacing.popupRowHeight
                            color: active ? Util.alpha(Color.foreground, 0.08) : "transparent"
                            radius: Style.cornerRadius

                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: Style.spacing.md
                                anchors.verticalCenter: parent.verticalCenter
                                text: rowItem.modelData.label
                                color: root.dim
                                font.family: Style.font.family
                                font.pixelSize: Style.font.body
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: Style.spacing.md
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.locked
                                      ? root.rowValue(rowItem.index)
                                      : (root.isSwitch(rowItem.index)
                                         ? (root.rowValue(rowItem.index) === "on" ? "[on]" : "[off]")
                                         : "◂ " + root.rowValue(rowItem.index) + " ▸")
                                color: root.locked ? root.dim : Color.foreground
                                font.family: Style.font.family
                                font.pixelSize: Style.font.body
                                font.bold: rowItem.active
                            }

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton
                                enabled: !root.locked
                                onClicked: function (mouse) {
                                    root.selectAt(rowItem.index)
                                }
                            }
                        }
                    }

                    Text {
                        visible: root.error !== ""
                        text: root.error
                        color: Color.urgent
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        leftPadding: Style.spacing.md
                        rightPadding: Style.spacing.md
                        wrapMode: Text.WordWrap
                        width: panelColumn.width - Style.spacing.md * 2
                    }

                    Text {
                        text: root.lockLegend()
                        color: root.dim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        leftPadding: Style.spacing.md
                        topPadding: Style.spacing.xs
                    }
                }

                    Rectangle {
                        anchors.fill: parent
                        visible: root.unlockConfirmOpen
                        color: Color.background
                        radius: Style.cornerRadius
                        z: 5

                        MouseArea { anchors.fill: parent }

                        Column {
                            id: confirmBody
                            width: parent.width
                            spacing: Style.spacing.xs

                    Text {
                        text: "Unlock PipeWire Settings?"
                        color: Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                        leftPadding: Style.spacing.md
                    }

                    Text {
                        text: root.aggregateLocked && !root.moveLocked
                              ? "An aggregate device is active. Changing the sample rate or buffer size can desync its members."
                              : root.moveLocked
                                ? "The Ableton Move's interface is fixed at 44.1 kHz. Another sample rate can conflict with it (and with any other card used at the same time)."
                                : "Changing the sample rate or buffer size can cause audio crackles."
                        color: root.dim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        leftPadding: Style.spacing.md
                        rightPadding: Style.spacing.md
                        wrapMode: Text.WordWrap
                        width: panelColumn.width - Style.spacing.md * 2
                    }

                    Row {
                        x: Style.spacing.md
                        spacing: Style.space(8)

                        Repeater {
                            model: ["Keep locked", "Unlock"]

                            delegate: BorderSurface {
                                required property int index
                                required property string modelData
                                readonly property bool selected: root.unlockSelected === index
                                readonly property bool destructive: index === 1

                                width: Style.space(104)
                                height: Style.space(28)
                                color: selected
                                    ? Util.alpha(destructive ? Color.urgent : Color.foreground, 0.22)
                                    : "transparent"
                                borderSpec: Border.flat(destructive
                                    ? (selected ? Color.urgent : Util.alpha(Color.urgent, 0.56))
                                    : (selected ? Color.accent : Util.alpha(Color.foreground, 0.38)),
                                    Style.normalBorderWidth)
                                radius: Style.cornerRadius

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData
                                    color: destructive
                                        ? (selected ? Color.urgent : Color.foreground)
                                        : (selected ? Color.accent : Color.foreground)
                                    font.family: Style.font.family
                                    font.pixelSize: Style.font.caption
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: index === 0 ? root.cancelUnlock() : root.confirmUnlock()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
}
}
