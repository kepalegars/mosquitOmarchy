import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "mosquito.jamjamjam"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var service: null

  property bool pinned: false

  function closeForPopoutSwitch() {
    if (root.pinned) return
    popoutSwitchClosing = true
    close()
    Qt.callLater(function() { popoutSwitchClosing = false })
  }

  readonly property var snapshot: service ? service.snapshot : ({})
  readonly property var analyzer: snapshot.analyzer || ({ key: "", keyConfidence: 0, bpm: 0, currentChord: "", progression: [] })
  readonly property bool keyStable: analyzer.keyStable === true
  readonly property bool songChanged: analyzer.songChanged === true
  readonly property bool analysisLocked: snapshot.locked === true
  readonly property int beatsPerBar: Number(analyzer.beatsPerBar || 4)
  readonly property string timeSignature: String(analyzer.timeSignature || (beatsPerBar + "/4"))
  readonly property var guitar: snapshot.guitar || ({ strings: [], dots: [], label: "" })
  readonly property string keyName: String(analyzer.key || "")
  readonly property real bpm: Number(analyzer.bpm || 0)
  readonly property string currentAudioChord: String(analyzer.currentChord || "")
  readonly property bool noChordSignal: analyzer.noSignal === true
  readonly property var chordNotes: analyzer.chordNotes || []
  readonly property var mic: snapshot.mic || ({ available: true, muted: false })
  readonly property bool micCut: mic.available === false || mic.muted === true
  readonly property bool paused: snapshot.paused === true
  readonly property bool analyzing: snapshot.recording === true
  property bool manualEditing: false
  property string manualTarget: ""
  readonly property string dashGlyph: "—"
  readonly property bool needsReset: snapshot.needsReset === true
  readonly property var configState: snapshot.config || ({ noteNaming: "flats", showChordBox: false })
  readonly property bool showKeyCard: configState.showKeyCard !== false
  readonly property bool showBpmCard: configState.showBpmCard !== false
  readonly property bool showChordCard: configState.showChordCard !== false
  readonly property bool autoAnalyze: configState.autoAnalyze !== false
  readonly property bool analysisSuspended: snapshot.analysisSuspended === true
  readonly property var metronome: snapshot.metronome || ({ enabled: false, bpm: 120, beats: 4 })
  readonly property bool metronomeEnabled: metronome.enabled === true
  readonly property real metronomeBpm: root.bpm > 0 ? root.bpm : Number(metronome.bpm || 120)
  property bool beatPulse: false
  property bool settingsVisible: false
  function toggleSettings() {
    root.settingsVisible = !root.settingsVisible
    if (root.settingsVisible)
      root.refreshTunerInputs();
  }

  Timer {
    running: root.metronomeEnabled
    interval: Math.max(80, 60000 / Math.max(40, root.metronomeBpm))
    repeat: true
    onTriggered: {
      root.beatPulse = true
      beatOff.restart()
    }
  }
  Timer {
    id: beatOff
    interval: 90
    repeat: false
    onTriggered: root.beatPulse = false
  }
  readonly property var progression: analyzer.progression || []
  readonly property var loop: snapshot.loop || ({ active: false, chords: [], pos: 0 })
  readonly property var tuner: snapshot.tuner || ({ active: false, freq: 0, note: "", octave: 0, cents: 0 })
  readonly property bool recording: snapshot.recording === true
  readonly property string inputSource: String(snapshot.inputSource || "pc")
  readonly property bool inputIsMic: inputSource === "mic"
  readonly property bool tunerActive: tuner.active === true
  readonly property string tunerNote: String(tuner.note || "")
  readonly property int tunerOctave: Number(tuner.octave || 0)
  readonly property real tunerFreq: Number(tuner.freq || 0)
  readonly property real cents: tunerActive ? Number(tuner.cents || 0) : 0
  readonly property bool inTune: tunerActive && Math.abs(cents) <= 4

  readonly property real holdSeconds: 2.5
  property real clockMs: 0
  property string heldNote: ""
  property int heldOctave: 0
  property real heldFreq: 0
  property real heldCents: 0
  property double heldAtMs: -1e9

  readonly property bool tunerShowing: tunerActive || (clockMs - heldAtMs) < holdSeconds * 1000
  readonly property string shownNote: tunerActive ? tunerNote : (tunerShowing ? heldNote : "")
  readonly property int shownOctave: tunerActive ? tunerOctave : (tunerShowing ? heldOctave : 0)
  readonly property real shownFreq: tunerActive ? tunerFreq : (tunerShowing ? heldFreq : 0)
  readonly property real shownCents: tunerActive ? cents : (tunerShowing ? heldCents : 0)

  Timer {
    interval: 150
    repeat: true
    running: true
    onTriggered: {
      root.clockMs = Date.now();
      if (root.tunerActive) {
        root.heldNote = root.tunerNote;
        root.heldOctave = root.tunerOctave;
        root.heldFreq = root.tunerFreq;
        root.heldCents = root.cents;
        root.heldAtMs = root.clockMs;
      }
    }
  }
  readonly property color foreground: Color.popups.text
  readonly property color accent: Color.accent
  readonly property color muted: Color.muted
  readonly property color micAlert: Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property bool showFretboard: root.keyStable && root.keyName !== ""
    && !root.noChordSignal && (guitar && guitar.dots && guitar.dots.length > 0)

  property Region fullInputRegion: Region {
    width: popup.screenW
    height: popup.screenH
  }
  property Region pinnedInputRegion: Region {
    x: Math.round(popup.cardOrigin.x - popup.padding)
    y: Math.round(popup.cardOrigin.y - popup.padding)
    width: Math.round(popup.contentWidth + popup.padding * 2)
    height: Math.round(popup.contentHeight + popup.padding * 2)
  }

  readonly property int visibleCardCount: (showKeyCard ? 1 : 0) + (showBpmCard ? 1 : 0) + (showChordCard ? 1 : 0)
  readonly property real cardWeightTotal: (showKeyCard ? 0.42 : 0) + (showBpmCard ? 0.18 : 0) + (showChordCard ? 0.40 : 0)
  readonly property real cardAvailable: Math.max(0, keyCardsRow.width - keyCardsRow.spacing * Math.max(0, visibleCardCount - 1))
  readonly property int headerHeight: Style.space(44)
  readonly property int fretboardHeight: showFretboard ? Style.space(180) : 0
  readonly property bool showChordBox: configState.showChordBox === true
  readonly property int chordBoxHeight: showChordBox ? Style.space(56) : 0
  readonly property bool aecEnabled: configState.aecEnabled === true
  readonly property int tunerHeight: Style.space(132)

  function open() { controller.show() }
  function close() { controller.hide() }
  function toggle() { opened ? close() : open() }

  readonly property int valueRowHeight: Style.space(34)
  readonly property int settingsLabelWidth: Style.space(120)
  property var tunerInputs: []
  property string tunerInput: ""
  property bool tunerInputsLoading: false
  function refreshTunerInputs() {
    if (!root.service || root.tunerInputsLoading)
      return;
    root.tunerInputsLoading = true;
    root.service.ask("listInputs", {}, function(ok, data) {
      root.tunerInputsLoading = false;
      if (!ok)
        return;
      var rows = (data && data.inputs) || [];
      root.tunerInputs = rows;
      root.tunerInput = String((data && data.current) || "");
    });
  }
  readonly property string tunerInputLabel: {
    for (var i = 0; i < root.tunerInputs.length; i++) {
      if (String(root.tunerInputs[i].name) === root.tunerInput)
        return String(root.tunerInputs[i].label || root.tunerInputs[i].name);
    }
    return root.tunerInput.length > 0 ? root.tunerInput : "System default";
  }
  readonly property int cardMetaHeight: Style.space(13)

  function beginManual(target) {
    root.manualTarget = String(target)
    root.manualEditing = true
    manualInput.text = target === "key"
      ? String(root.keyName || "")
      : (root.bpm > 0 ? String(Math.round(root.bpm)) : "")
    manualInput.forceActiveFocus()
    manualInput.selectAll()
  }
  function commitManual() {
    if (root.manualTarget === "key") {
      if (root.service) root.service.setManualKey(manualInput.text)
    } else if (root.manualTarget === "bpm") {
      if (root.service) root.service.setManualBpm(manualInput.text)
    }
    root.manualEditing = false
  }
  function cancelManual() { root.manualEditing = false }
  function nudgeBpm(delta) {
    var base = root.bpm > 0 ? root.bpm : Number(root.metronome.bpm || 120)
    var next = Math.round(base) + delta
    next = Math.max(40, Math.min(240, next))
    if (root.service) root.service.setManualBpm(String(next))
  }

  property real tapLast: 0
  property real tapSum: 0
  property int tapCount: 0
  function tapTempoBeat() {
    var now = Date.now()
    if (root.tapLast <= 0 || (now - root.tapLast) > 2500) {
      root.tapSum = 0
      root.tapCount = 0
    } else {
      root.tapSum += (now - root.tapLast)
      root.tapCount += 1
      if (root.tapCount > 6) {
        root.tapSum = Math.max(50, root.tapSum * 0.8)
        root.tapCount = 5
      }
      var bpm = Math.round(60000 * root.tapCount / root.tapSum)
      if (!isFinite(bpm)) bpm = 120
      if (bpm < 40) bpm = 40
      if (bpm > 240) bpm = 240
      manualInput.text = String(bpm)
    }
    root.tapLast = now
    manualInput.forceActiveFocus()
  }

  function contrastText(fill) {
    return (0.299 * fill.r + 0.587 * fill.g + 0.114 * fill.b) < 0.5 ? "#ffffff" : "#000000"
  }

  function toneComposite(fill, a) {
    var bgc = Qt.color(Color.background)
    var f = Qt.color(fill)
    return Qt.rgba(
      f.r * a + bgc.r * (1 - a),
      f.g * a + bgc.g * (1 - a),
      f.b * a + bgc.b * (1 - a),
      1)
  }
  function contrastOn(fill, a) {
    return root.contrastText(root.toneComposite(fill, a))
  }

  function keyRootHz(keyLabel) {
    var name = String(keyLabel || "")
    if (name === "") return ""
    var pc = { "C":0, "D":2, "E":4, "F":5, "G":7, "A":9, "B":11 }
    var c = name.charAt(0).toUpperCase()
    if (!(c in pc)) return ""
    var idx = pc[c]
    var rest = name.substring(1)
    if (rest.charAt(0) === "#" || rest.charAt(0) === "♯") idx += 1
    else if (rest.charAt(0) === "b" || rest.charAt(0) === "♭") idx -= 1
    var hz = 440 * Math.pow(2, (idx - 9) / 12)
    return "≈ " + Math.round(hz) + " Hz (root note · A4 = 440 Hz)"
  }

  readonly property real gridRowHeight: Style.space(30)

  onOpenedChanged: {
    if (!opened) {
      root.pinned = false
      root.manualEditing = false
    }
    if (root.service) root.service.setVisible(opened)
  }

  KeyboardPanel {
    id: popup
    anchorItem: root.anchorItem
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    mask: root.pinned ? root.pinnedInputRegion : root.fullInputRegion
    contentWidth: popup.fittedContentWidth(Style.space(440), Style.space(560))
    contentHeight: popup.fittedContentHeight(column.implicitHeight, Style.space(760))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.manualEditing
      onCloseRequested: root.close()
      onTextKey: function(text) {
        var key = String(text || "").toLowerCase()
        if (root.pinned && !keyCatcher.activeFocus && key !== "p") {
          return
        }
        if (root.settingsVisible && key === "n") {
          if (root.service) root.service.setConfig(String(root.configState.noteNaming || "flats") === "flats" ? "sharps" : "flats")
          return
        }
        if (key === "r" && root.service) root.service.resetAnalysis()
        else if (key === "p") root.pinned = !root.pinned
        else if (key === "," && root.service) root.service.togglePaused()
        else if (key === "s") root.toggleSettings()
        else if (key === "m" && root.service) root.service.setMetronome(!root.metronomeEnabled)
        else if (key === "+" || key === "=") root.nudgeBpm(5)
        else if (key === "-" || key === "_") root.nudgeBpm(-5)
      }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.spacing.md

        Item {
          id: headerItem
          width: parent.width
          height: root.headerHeight
          implicitHeight: root.headerHeight

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm
            readonly property int pinIconSize: Style.space(24)

            Button {
              id: pinButton
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(26)
              height: Style.space(26)
              text: ""
              bordered: false
              active: root.pinned
              foreground: Color.urgent
              accent: root.accent
              horizontalPadding: Style.spacing.xs
              verticalPadding: 0
              tooltipText: root.pinned
                ? "Pinned — click (or press p) to unpin and let it close normally"
                : "Pin the panel (p) — keep it open while you use other apps"

              NoteGlyph {
                anchors.centerIn: parent
                width: Style.space(17)
                height: width
                color: Color.urgent
              }
              onClicked: root.pinned = !root.pinned
            }

            Item {
              width: titleText.implicitWidth
              height: titleText.implicitHeight

              FontMetrics {
                id: titleFm
                font: titleText.font
              }

              Text {
                id: titleText
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Math.round(titleFm.ascent - titleFm.xHeight / 2 - titleFm.height / 2)
                text: "jamjamjam"
                color: root.analyzing ? Color.urgent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                font.bold: true
                font.letterSpacing: Style.space(1)
              }
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.xs

            Button {
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(26)
              height: Style.space(26)
              iconText: "󰑓"
              iconSize: Style.space(15)
              text: ""
              horizontalPadding: 0
              verticalPadding: 0
              bordered: false
              foreground: root.accent
              accent: root.accent
              tooltipText: "Clear the detected key, BPM and chord history (r)"
              onClicked: if (root.service) root.service.resetAnalysis()
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(26)
              height: Style.space(26)
              iconText: root.paused ? "󰐊" : "󰏤"
              iconSize: Style.space(15)
              text: ""
              horizontalPadding: 0
              verticalPadding: 0
              bordered: false
              foreground: root.accent
              accent: root.accent
              tooltipText: root.paused ? "Resume the analysis" : "Pause the analysis"
              onClicked: if (root.service) root.service.togglePaused()
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(26)
              height: Style.space(26)
              iconText: root.inputIsMic ? "󰍬" : "󰍹"
              iconSize: Style.space(15)
              text: ""
              selected: root.inputIsMic
              bordered: false
              foreground: root.accent
              accent: root.accent
              horizontalPadding: 0
              verticalPadding: 0
              tooltipText: root.inputIsMic
                ? "Analyze the default microphone"
                : "Analyze PC audio (speaker monitor)"
              onClicked: if (root.service) root.service.setSource(root.inputIsMic ? "pc" : "mic")
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(26)
              height: Style.space(26)
              iconText: "󰒓"
              iconSize: Style.space(15)
              text: ""
              horizontalPadding: 0
              verticalPadding: 0
              selected: root.settingsVisible
              bordered: false
              foreground: root.accent
              accent: root.accent
              tooltipText: "Plugin settings (s) — hides the rest of the panel: note naming, chord zone, AEC, metronome click (volume/style/import)"
              onClicked: root.toggleSettings()
            }
          }
        }

        Item {
          visible: !root.settingsVisible && root.visibleCardCount > 0
          width: parent.width
          height: root.visibleCardCount > 0 ? Style.space(110) : 0
          implicitHeight: height

          Row {
            id: keyCardsRow
            anchors.fill: parent
            spacing: Style.spacing.sm

            Rectangle {
              id: keyCard
              visible: root.showKeyCard
              width: root.cardAvailable * (0.42 / Math.max(0.01, root.cardWeightTotal))
              height: parent.height
              radius: Style.cornerRadius
              color: root.keyName !== "" ? Util.alpha(root.accent, 0.16) : "transparent"

              Column {
                anchors.centerIn: parent
                spacing: Style.spacing.xs

                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: "KEY"
                  color: root.keyName !== "" ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.valueRowHeight
                  verticalAlignment: Text.AlignVCenter
                  text: root.keyName !== "" ? root.keyName : root.dashGlyph
                  color: root.keyName !== "" ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(32)
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.cardMetaHeight
                  text: root.keyName !== ""
                    ? "conf " + Math.round(root.analyzer.keyConfidence * 100) + "%"
                    : ""
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
              MouseArea {
                id: keyHzMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                  if (mouse.button === Qt.RightButton) root.beginManual("key")
                }
              }
              PanelToolTip {
                visible: keyHzMouse.containsMouse && !root.manualEditing
                text: (root.keyRootHz(root.keyName) || "hover for the root Hz")
                  + "  ·  right-click to set a manual key"
                fontFamily: root.fontFamily
              }
            }

            Rectangle {
              id: bpmCard
              visible: root.showBpmCard
              width: root.cardAvailable * (0.18 / Math.max(0.01, root.cardWeightTotal))
              height: parent.height
              radius: Style.cornerRadius
              color: root.bpm > 0 ? Util.alpha(root.accent, 0.16) : "transparent"
              border.color: root.metronomeEnabled ? Util.alpha(Color.foreground, 0.35 + root.beatPulse * 0.65) : "transparent"
              border.width: root.metronomeEnabled ? 1 : 0

              Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Color.foreground
                opacity: root.metronomeEnabled ? root.beatPulse * 0.30 : 0
                Behavior on opacity { NumberAnimation { duration: 60 } }
              }

              Column {
                anchors.centerIn: parent
                spacing: Style.spacing.xs

                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: (root.metronomeEnabled ? "BPM ♪ " : "BPM ") + root.timeSignature
                  color: root.bpm > 0 ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.valueRowHeight
                  verticalAlignment: Text.AlignVCenter
                  text: root.bpm > 0 ? Math.round(root.bpm) : root.dashGlyph
                  color: root.bpm > 0 ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(32)
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.cardMetaHeight
                  text: ""
                  font.pixelSize: Style.font.caption
                }
              }

              MouseArea {
                id: bpmMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                  if (mouse.button === Qt.RightButton) root.beginManual("bpm")
                  else if (root.service) root.service.setMetronome(!root.metronomeEnabled)
                }
              }
              PanelToolTip {
                visible: bpmMouse.containsMouse && !root.manualEditing
                text: "Metronome (m)  ·  +/- switch tempo by 5  ·  right-click for BPM / time signature"
                fontFamily: root.fontFamily
              }
            }

            Rectangle {
              id: chordCard
              visible: root.showChordCard
              width: root.cardAvailable * (0.40 / Math.max(0.01, root.cardWeightTotal))
              height: parent.height
              radius: Style.cornerRadius
              color: root.currentAudioChord !== "" ? Util.alpha(Color.urgent, 0.16) : "transparent"

              Column {
                anchors.centerIn: parent
                spacing: Style.spacing.xs

                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: "CHORD"
                  color: root.currentAudioChord !== "" ? root.contrastOn(Color.urgent, 0.16) : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.valueRowHeight
                  verticalAlignment: Text.AlignVCenter
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  elide: Text.ElideRight
                  text: root.currentAudioChord !== "" ? root.currentAudioChord : root.dashGlyph
                  color: root.currentAudioChord !== "" ? root.contrastOn(Color.urgent, 0.16) : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(32)
                  font.bold: true
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  height: root.cardMetaHeight
                  text: ""
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          Rectangle {
            id: manualEditor
            visible: root.manualEditing && root.visibleCardCount > 0
            anchors.fill: parent
            radius: Style.cornerRadius
            color: Util.alpha(Color.background, 0.92)
            border.width: 1
            border.color: root.accent
            focus: root.manualEditing
            Keys.forwardTo: [manualInput]
            Keys.onEscapePressed: root.cancelManual()
            Keys.onReturnPressed: root.commitManual()
            Keys.onEnterPressed: root.commitManual()
            MouseArea {
              anchors.fill: parent
              z: -1
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              onClicked: function(mouse) {
                mouse.accepted = false
                root.cancelManual()
              }
            }

            Column {
              anchors.centerIn: parent
              width: parent.width - Style.space(24)
              spacing: Style.spacing.sm
              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                text: root.manualTarget === "key"
                  ? "Manual KEY (e.g. F#m, Bb) — Enter to apply, Esc to cancel"
                  : "Manual BPM / time signature (e.g. 120 4/4, 6/8) — Enter to apply, Esc to cancel"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
              Item {
                width: parent.width
                height: Style.space(30)

                Rectangle {
                  id: bpmField
                  anchors.left: parent.left
                  anchors.right: tapButton.visible ? tapButton.left : parent.right
                  anchors.rightMargin: tapButton.visible ? Style.spacing.sm : 0
                  height: parent.height
                  radius: Style.cornerRadius
                  color: Util.alpha(Color.foreground, 0.08)
                  border.width: 1
                  border.color: root.accent
                  TextInput {
                    id: manualInput
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    verticalAlignment: TextInput.AlignVCenter
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    selectByMouse: true
                    focus: root.manualEditing
                    Keys.onEscapePressed: root.cancelManual()
                    onAccepted: root.commitManual()
                  }
                }

                Button {
                  id: tapButton
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: visible ? Style.space(74) : 0
                  height: parent.height
                  text: "TAP"
                  bordered: true
                  foreground: root.accent
                  accent: root.accent
                  fontSize: Style.font.caption
                  tooltipText: "Tap on the beat to set the tempo"
                  onClicked: root.tapTempoBeat()
                  visible: root.manualTarget === "bpm"
                }
              }
            }
          }
        }


        Item {
          visible: !root.settingsVisible
          width: parent.width
          height: root.tunerHeight
          implicitHeight: root.tunerHeight

          Rectangle {
            id: tunerCard
            anchors.fill: parent
            radius: Style.cornerRadius * 2
            color: root.micCut
              ? "transparent"
              : (root.tunerActive
                ? (root.inTune ? Util.alpha(root.accent, 0.16) : Util.alpha(root.foreground, 0.06))
                : Util.alpha(root.foreground, 0.04))
            border.width: 1
            border.color: root.inTune ? Util.alpha(root.accent, 0.55) : "transparent"

            Column {
              id: tunerBody
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(14)
              anchors.rightMargin: Style.space(14)
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.micCut
                  ? "—"
                  : (root.tunerShowing
                    ? (root.shownNote + (root.shownOctave > 0 ? String(root.shownOctave) : ""))
                    : "—")
                color: root.tunerActive && !root.micCut
                  ? (root.inTune ? root.accent : root.foreground)
                  : (root.tunerShowing && !root.micCut ? root.muted : root.muted)
                opacity: root.tunerActive ? 1 : 0.55
                font.family: root.fontFamily
                font.pixelSize: Math.round(Style.font.caption * 4)
                font.bold: true
              }

              Rectangle {
                id: tunerTrack
                width: parent.width
                height: Style.space(22)
                radius: Style.cornerRadius
                color: Util.alpha(root.foreground, 0.1)

                Rectangle {
                  width: Math.max(2, tunerTrack.width * 0.1)
                  height: parent.height
                  radius: parent.radius
                  anchors.horizontalCenter: parent.horizontalCenter
                  color: root.inTune ? Util.alpha(root.accent, 0.3) : Util.alpha(root.foreground, 0.12)
                }

                Rectangle {
                  width: 1
                  height: parent.height
                  anchors.horizontalCenter: parent.horizontalCenter
                  color: Util.alpha(root.foreground, 0.45)
                }

                Text {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(6)
                  text: "♭"
                  color: root.muted
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Text {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.rightMargin: Style.space(6)
                  text: "♯"
                  color: root.muted
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Rectangle {
                  width: Style.space(3)
                  height: parent.height
                  radius: width / 2
                  color: root.micCut
                    ? Util.alpha(root.foreground, 0.25)
                    : (root.tunerActive ? (root.inTune ? root.accent : Color.urgent) : Util.alpha(root.foreground, 0.4))
                  x: Math.max(0, Math.min(tunerTrack.width - width,
                      (tunerTrack.width - width) * (Math.max(-50, Math.min(50, root.shownCents)) + 50) / 100))

                  Behavior on x {
                    NumberAnimation {
                      duration: 55
                      easing.type: Easing.OutCubic
                    }
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: !root.micCut
                height: Style.font.body * 1.4
                verticalAlignment: Text.AlignVCenter
                text: root.tunerShowing && root.shownFreq > 0
                  ? (root.shownCents > 0 ? "+" : "") + Math.round(root.shownCents) + " cents  ·  " + root.shownFreq.toFixed(2) + " Hz"
                  : ""
                color: root.muted
                opacity: root.tunerActive ? 1 : 0.55
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
                maximumLineCount: 1
                wrapMode: Text.NoWrap
              }
            }

            Text {
              anchors.centerIn: parent
              visible: root.micCut && !root.tunerActive
              text: "mic muted"
              color: root.micAlert
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Behavior on color {
              ColorAnimation { duration: 140 }
            }
          }
        }


        Item {
          id: chordZone
          visible: !root.settingsVisible && root.showChordBox
          width: parent.width
          height: root.chordBoxHeight
          implicitHeight: root.chordBoxHeight

          Column {
            width: parent.width
            height: parent.height
            spacing: 2

            Text {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              anchors.verticalCenterOffset: (root.analysisLocked || root.songChanged) ? -Style.space(8) : 0
              text: root.currentAudioChord !== ""
                ? (root.chordNotes.length > 0 ? root.chordNotes.join(" ") : root.currentAudioChord)
                : "—"
              color: root.currentAudioChord !== "" ? root.contrastOn(Color.urgent, 0.16) : root.muted
              font.family: root.fontFamily
              font.pixelSize: root.currentAudioChord !== "" ? Style.space(20) : Style.space(12)
              font.bold: true
            }

            Text {
              visible: root.analysisLocked || root.analysisSuspended
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: root.analysisSuspended
                ? "⏸ auto-analysis off — press r to start"
                : "⏸ key found — analysis stopped · press r to restart"
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Text {
              visible: root.songChanged
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: "⟳ new song detected — press r to reset the analysis"
              color: Color.urgent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        Item {
          visible: !root.settingsVisible
          width: parent.width
          height: root.fretboardHeight
          implicitHeight: root.fretboardHeight
          clip: true

          Column {
            anchors.fill: parent
            anchors.margins: Style.spacing.sm
            spacing: Style.spacing.xs

              Row {
                id: fretLegend
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "SCALE: " + String(guitar.label || "—")
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "root"
                  color: Color.urgent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Rectangle {
                  width: Style.space(8)
                  height: Style.space(8)
                  radius: width / 2
                  color: Color.urgent
                  anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "3rd/6th"
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                Rectangle {
                  width: Style.space(8)
                  height: Style.space(8)
                  radius: width / 2
                  color: root.accent
                  anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "5th"
                  color: Util.alpha(Color.foreground, 0.9)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              Item {
                width: parent.width
                height: Math.max(Style.space(90), parent.height - fretLegend.height - Style.spacing.xs)

                Column {
                  id: stringNoteColumn
                  width: Style.space(14)
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  spacing: 0
                  Repeater {
                    model: 6
                    delegate: Item {
                      width: parent.width
                      height: parent.height / 6
                      property string note: {
                        var arr = root.guitar.strings || []
                        var i = 5 - index
                        return (arr[i] && arr[i].name !== undefined) ? arr[i].name : ""
                      }
                      Text {
                        anchors.centerIn: parent
                        text: parent.note
                        color: Util.alpha(Color.foreground, 0.65)
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }
                  }
                }

                GuitarFretboard {
                  anchors.left: stringNoteColumn.right
                  anchors.leftMargin: Style.spacing.xs
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  dots: (guitar.dots || []).filter(function(d) { return d.fret < 12 })
                  stringsData: guitar.strings || []
                  keyLabel: String(guitar.label || "")
                  accentColor: root.accent
                  rootColor: Color.urgent
                }
              }
            }
          }

        Column {
          id: settingsContent
          visible: root.settingsVisible
          width: parent.width
          spacing: Style.spacing.sm

          Item {
            id: settingsHeaderRow
            width: parent.width
            height: Style.space(30)
            implicitHeight: Style.space(30)

            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: "SETTINGS"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: Style.space(1)
            }
          }

          Flickable {
            id: settingsFlick
            width: parent.width
            height: Math.min(settingsRows.implicitHeight, Style.space(360))
            implicitHeight: height
            contentWidth: width
            contentHeight: settingsRows.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            Column {
              id: settingsRows
              width: parent.width
              spacing: Style.spacing.sm
              topPadding: Style.space(4)

              Row {
                id: tunerInputRow
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "TUNER INPUT"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                PitchDropdown {
                  id: tunerInputDropdown
                  width: Math.max(0, parent.width - root.settingsLabelWidth - Style.spacing.sm)
                  label: ""
                  fontFamily: root.fontFamily
                  rowHeight: Math.round(Style.font.caption * 1.3) + Style.spacing.xs * 2
                  options: {
                    var rows = [];
                    for (var i = 0; i < root.tunerInputs.length; i++)
                      rows.push({ value: String(root.tunerInputs[i].name), label: String(root.tunerInputs[i].label) });
                    return rows;
                  }
                  value: root.tunerInput
                  accent: root.accent
                  onChanged: function(selected) {
                    if (root.service)
                      root.service.setTunerInput(String(selected || ""));
                    root.tunerInput = String(selected || "");
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "NOTE NAMING"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " FLATS "
                  selected: String(root.configState.noteNaming || "flats") === "flats"
                  bordered: true
                  foreground: String(root.configState.noteNaming || "flats") === "flats" ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  onClicked: if (root.service) root.service.setConfig("flats")
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " SHARPS "
                  selected: String(root.configState.noteNaming || "flats") === "sharps"
                  bordered: true
                  foreground: String(root.configState.noteNaming || "flats") === "sharps" ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  onClicked: if (root.service) root.service.setConfig("sharps")
                }
              }

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "NOTE CARD"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " SHOWN "
                  selected: root.showChordBox
                  bordered: true
                  foreground: root.showChordBox ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: "The note/chord readout below the tuner (off by default)"
                  onClicked: if (root.service) root.service.setConfigBool("showChordBox", true)
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " HIDDEN "
                  selected: !root.showChordBox
                  bordered: true
                  foreground: !root.showChordBox ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  onClicked: if (root.service) root.service.setConfigBool("showChordBox", false)
                }
              }

              Repeater {
                model: [
                  { label: "KEY CARD", key: "showKeyCard", value: root.showKeyCard },
                  { label: "BPM CARD", key: "showBpmCard", value: root.showBpmCard },
                  { label: "CHORD CARD", key: "showChordCard", value: root.showChordCard },
                  { label: "AUTO ANALYZE", key: "autoAnalyze", value: root.autoAnalyze },
                ]
                delegate: Row {
                  required property var modelData
                  width: parent.width
                  spacing: Style.spacing.sm
                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.settingsLabelWidth
                    text: modelData.label
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                  Button {
                    anchors.verticalCenter: parent.verticalCenter
                    text: " ON "
                    selected: modelData.value
                    bordered: true
                    foreground: modelData.value ? root.accent : root.foreground
                    accent: root.accent
                    fontSize: Style.font.caption
                    horizontalPadding: Style.spacing.xs
                    verticalPadding: Style.spacing.xs
                    onClicked: if (root.service) root.service.setConfigBool(modelData.key, true)
                  }
                  Button {
                    anchors.verticalCenter: parent.verticalCenter
                    text: " OFF "
                    selected: !modelData.value
                    bordered: true
                    foreground: !modelData.value ? root.accent : root.foreground
                    accent: root.accent
                    fontSize: Style.font.caption
                    horizontalPadding: Style.spacing.xs
                    verticalPadding: Style.spacing.xs
                    onClicked: if (root.service) root.service.setConfigBool(modelData.key, false)
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "TUNER AEC"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " ON "
                  selected: root.aecEnabled
                  bordered: true
                  foreground: root.aecEnabled ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: "Subtract the PC's own output audio from the mic — only when the output is loud enough to be heard (output audio)"
                  onClicked: if (root.service) root.service.setConfigBool("aecEnabled", true)
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " OFF "
                  selected: !root.aecEnabled
                  bordered: true
                  foreground: !root.aecEnabled ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: "Standard tuner (mic only)"
                  onClicked: if (root.service) root.service.setConfigBool("aecEnabled", false)
                }
              }

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "CLICK VOL"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                PanelSlider {
                  anchors.verticalCenter: parent.verticalCenter
                  bar: root.bar
                  width: Style.space(160)
                  value: Number(root.metronome.volume !== undefined ? root.metronome.volume : 0.7)
                  minimum: 0
                  maximum: 1
                  step: 0.05
                  onReleased: function(v) { if (root.service) root.service.setMetronomeVolume(v) }
                }
              }

              Row {
                width: parent.width
                spacing: Style.spacing.sm

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.settingsLabelWidth
                  text: "CUSTOM CLICK"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " IMPORT DOWN "
                  bordered: true
                  foreground: root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: "Pick a .wav for the down beat"
                  onClicked: if (root.service) root.service.importClick("down")
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: " IMPORT UP "
                  bordered: true
                  foreground: root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: "Pick a .wav for the UP beat"
                  onClicked: if (root.service) root.service.importClick("up")
                }
                Button {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.metronome.custom ? " USE DEFAULT " : " USE IMPORTED "
                  selected: root.metronome.custom === true
                  bordered: true
                  foreground: root.metronome.custom === true ? root.accent : root.foreground
                  accent: root.accent
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.xs
                  verticalPadding: Style.spacing.xs
                  tooltipText: root.metronome.custom === true
                    ? "Back to the built-in dlpwaters click"
                    : "Use the imported .wav files for down/up beats"
                  onClicked: if (root.service) root.service.setClickCustom(!(root.metronome.custom === true))
                }
                Item {
                  height: Style.font.caption
                  width: Style.space(4)
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: String(root.metronome.customDown || "") !== "" || String(root.metronome.customUp || "") !== ""
                  width: parent.width
                  text: String(root.metronome.customDown || "") !== ""
                    ? "↓ " + String(root.metronome.customDown || "").split("/").pop()
                      + (String(root.metronome.customUp || "") !== "" ? "   ↑ " + String(root.metronome.customUp || "").split("/").pop() : "")
                    : ""
                  elide: Text.ElideMiddle
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

            }
          }

          Text {
            width: parent.width
            color: Util.alpha(root.foreground, 0.6)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
            text: "KEYS — r: reset/start · s: settings · m: metronome · ,: pause · p: pin/unpin · n: note naming (in settings)"
          }
          Text {
            width: parent.width
            color: Util.alpha(root.foreground, 0.5)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
            text: "jamjamjam v"
              + (root.manifest && root.manifest.version !== undefined ? String(root.manifest.version) : "1.0.0")
              + " · ultra-alpha (some features are still rough)"
          }
        }

      }
    }
  }
}