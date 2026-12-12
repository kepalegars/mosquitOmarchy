import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import "BatteryModel.js" as BatteryModel

Item {
  id: root

  property var shell: null
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property string batteryStatusBin: Quickshell.env("HOME") + "/.local/bin/battery-status"

  readonly property int batteryThreshold: 10
  property string pendingPowerSource: ""
  property string activePowerProfile: ""
  property bool powerProfileReadPending: false
  property int powerProfileSignals: 0
  property int powerProfileReadSignals: 0
  property int chargeLimitSignals: 0
  property bool lastOnBattery: UPower.onBattery

  readonly property string stateDir: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/battery"
  }
  readonly property string topUpOncePath: stateDir + "/top-up-once"
  readonly property bool topUpOnce: topUpOnceFile.text.trim().length > 0
  onTopUpOnceChanged: if (topUpOnce) checkTopUpOnceRearm()

  PersistentProperties {
    id: persisted
    reloadableId: "mosquito-battery"
    property bool notifiedLowBattery: false
  }

  WatchedFile {
    id: topUpOnceFile
    path: root.topUpOncePath
  }

  property var usage: ({})
  property var usageHeld: null
  property bool screenOn: true

  FileView {
    id: usageFile
    path: root.stateDir + "/usage.json"
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  function recordUsage(save) {
    if (batteryPercentage() < 0) return
    var level = Math.round(UPower.displayDevice.percentage * 1000) / 10
    if (!usageHeld) usage = BatteryModel.parseUsage(usageFile.text())

    var now = { at: Math.floor(Date.now() / 1000), plugged: !UPower.onBattery, screenOn: screenOn, level: level }
    var newHour = !usageHeld || Math.floor(now.at / 3600) !== Math.floor(usageHeld.at / 3600)
    usage = BatteryModel.recordUsage(usage, usageHeld, now, 90)
    usageHeld = now
    if (save || newHour) usageFile.setText(JSON.stringify(usage) + "\n")
  }

  function setScreenOn(on) {
    if (screenOn === on) return
    screenOn = on
    recordUsage(true)
  }

  function batteryPercentage() {
    return BatteryModel.batteryPercentage(UPower.displayDevice)
  }

  function isDischarging() {
    return BatteryModel.isDischarging(UPower.displayDevice, UPowerDeviceState.Discharging)
  }

  function checkBattery() {
    var state = BatteryModel.shouldWarnLowBattery(UPower.displayDevice, UPowerDeviceState.Discharging, batteryThreshold, persisted.notifiedLowBattery)
    persisted.notifiedLowBattery = state.notifiedLowBattery
    if (state.notify) sendLowBatteryWarning(state.level)
  }

  function sendLowBatteryWarning(level) {
    if (warningProcess.running) return
    warningProcess.command = [
      "omarchy-battery-low",
      String(level)
    ]
    warningProcess.running = true
  }

  function applyPowerProfile() {
    if (externalPowerProcess.running) return
    externalPowerProcess.running = true
  }

  function runPendingPowerProfile() {
    powerProfileProcess.command = ["omarchy-powerprofiles-set", pendingPowerSource]
    pendingPowerSource = ""
    powerProfileProcess.running = true
  }

  function refreshPowerProfile() {
    if (powerProfileReadProcess.running) {
      powerProfileReadPending = true
      return
    }
    powerProfileReadPending = false
    powerProfileReadSignals = powerProfileSignals
    powerProfileReadProcess.running = true
  }

  function refreshChargeLimit() {
    topUpOnceFile.reread()
    chargeLimitSignals++
    checkTopUpOnceRearm()
  }

  function rearmChargeLimit() {
    if (chargeLimitProcess.running) return
    chargeLimitProcess.command = ["omarchy-battery-limit", "on"]
    chargeLimitProcess.running = true
  }

  function checkTopUpOnceRearm() {
    if (!topUpOnce) return
    if (BatteryModel.shouldRearmChargeLimit(topUpOnce, UPower.displayDevice, UPower.onBattery, UPower.onBattery, UPowerDeviceState.FullyCharged))
      rearmChargeLimit()
  }

  function profileName(profile) {
    switch (profile) {
      case PowerProfile.PowerSaver: return "power-saver"
      case PowerProfile.Performance: return "performance"
      default: return "balanced"
    }
  }

  Process { id: warningProcess }

  Process {
    id: externalPowerProcess
    command: [root.batteryStatusBin, "--external"]
    onExited: function(exitCode) {
      root.pendingPowerSource = exitCode === 0 ? "ac" : "battery"
      if (!powerProfileProcess.running) root.runPendingPowerProfile()
    }
  }

  Process {
    id: chargeLimitProcess
    onExited: root.refreshChargeLimit()
  }

  Timer {
    id: topUpRearmDebounce
    interval: 2000
    onTriggered: {
      if (root.topUpOnce && UPower.onBattery) root.rearmChargeLimit()
    }
  }

  Process {
    id: powerProfileProcess
    onExited: {
      if (root.pendingPowerSource !== "") root.runPendingPowerProfile()
      root.refreshPowerProfile()
    }
  }

  Process {
    id: powerProfileReadProcess
    command: ["busctl", "--json=short", "get-property", "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", "ActiveProfile"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.activePowerProfile = BatteryModel.profileAfterRead(root.activePowerProfile, text, root.powerProfileReadSignals, root.powerProfileSignals)
    }
    onExited: {
      if (root.powerProfileReadPending) Qt.callLater(root.refreshPowerProfile)
    }
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      root.powerProfileSignals++
      root.activePowerProfile = root.profileName(PowerProfiles.profile)
    }
  }

  ShellIpc {
    target: "battery"

    function refreshPowerProfile(): void { root.refreshPowerProfile() }
    function refreshChargeLimit(): void { root.refreshChargeLimit() }
    function screen(state: string): void { root.setScreenOn(state !== "off") }
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      root.checkBattery()
      root.recordUsage(false)
    }
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() {
      var wasOnBattery = root.lastOnBattery
      root.lastOnBattery = UPower.onBattery
      root.recordUsage(true)
      root.checkBattery()
      root.applyPowerProfile()
      root.refreshPowerProfile()
      if (root.topUpOnce) {
        if (!wasOnBattery && UPower.onBattery) topUpRearmDebounce.restart()
        else if (!UPower.onBattery) {
          topUpRearmDebounce.stop()
          root.checkTopUpOnceRearm()
        }
      }
    }
  }

  Connections {
    target: UPower.displayDevice
    function onStateChanged() { root.checkTopUpOnceRearm() }
    function onPercentageChanged() {
      root.checkTopUpOnceRearm()
      root.recordUsage(false)
    }
  }

  Component.onCompleted: {
    root.refreshPowerProfile()
    root.checkTopUpOnceRearm()
  }

  Component.onDestruction: root.recordUsage(true)
}
