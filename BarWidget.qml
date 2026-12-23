import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "i18n/I18n.js" as I18n

BarWidget {
  id: root
  moduleName: "io.github.ne0vo1d.omarchy-airplay"

  readonly property string ctlPath: String(Qt.resolvedUrl("bin/omarchy-airplay-run")).replace(/^file:\/\//, "")
  readonly property string runnerPath: ctlPath
  readonly property string localeName: Qt.locale().name

  property var receivers: []
  property string selectedName: ""
  property string selectedAddress: ""
  property string selectedDeviceId: ""
  property int selectedPort: 7000
  property bool receiverAvailable: false
  property bool pairingRequired: false
  property bool pairingPromptActive: false
  property bool configuredPasswordRequired: false
  property string discoveryError: ""
  property string streamError: ""
  property string lastStreamLine: ""
  property string networkDescription: ""
  property string firewallError: ""
  property bool firewallManaged: false
  property bool virtualDisplayActive: false
  property string virtualDisplayInfo: ""
  property string virtualDisplayError: ""
  property string forgettingAddress: ""
  property bool deliberateStop: false
  property bool pairingAttemptInFlight: false
  property string streamingAddress: ""
  property bool extendSessionActive: false
  property bool pendingExtendStart: false
  property bool virtualDisablePending: false
  property bool cancelLaunch: false

  readonly property bool mirroring: mirrorProcess.running
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  readonly property var mirroredProperties: [
    "bar", "settings", "receivers", "selectedName", "selectedAddress",
    "selectedDeviceId", "selectedPort", "receiverAvailable", "pairingRequired", "pairingPromptActive", "configuredPasswordRequired", "discoveryError", "streamError", "mirroring",
    "streamingAddress", "extendSessionActive", "pendingExtendStart",
    "networkDescription", "firewallError", "firewallManaged",
    "virtualDisplayActive", "virtualDisplayInfo", "virtualDisplayError"
  ]

  function boolSetting(key, fallback) {
    var value = root.setting(key, fallback)
    if (typeof value === "boolean") return value
    return String(value).toLowerCase() === "true"
  }

  function isIpv4(value) {
    var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(String(value || ""))
    if (!m) return false
    for (var i = 1; i <= 4; i++) {
      var n = Number(m[i])
      if (n > 255) return false
    }
    return true
  }

  function isDeviceId(value) {
    return /^[0-9A-Fa-f:]{2,64}$/.test(String(value || ""))
  }

  function isPortRange(value) {
    var m = /^(\d{1,5})-(\d{1,5})$/.exec(String(value || ""))
    if (!m) return false
    var lo = Number(m[1]), hi = Number(m[2])
    return lo >= 1 && hi <= 65535 && lo <= hi
  }

  function isSafeVaapiDriver(value) {
    return value === "" || /^[A-Za-z0-9._-]{1,64}$/.test(String(value))
  }

  function isSafeDoubletakePath(value) {
    var path = String(value || "")
    if (path === "doubletake") return true
    if (path.indexOf("..") >= 0) return false
    return /^\/[A-Za-z0-9._/-]*\/doubletake$/.test(path)
  }

  function clearStartupSecrets() {
    mirrorProcess.startupSecret = ""
    clearRestoreProcess.startupSecret = ""
  }

  function redactStreamDetail(text) {
    // Never surface raw helper output that may contain PINs, passwords, or
    // key material. Keep a short, redacted summary for error UI only.
    var s = String(text || "")
    s = s.replace(/^\d{4}\/\d\d\/\d\d \d\d:\d\d:\d\d(\.\d+)? /, "")
    s = s.replace(/(pin|password|passwd|passphrase|pairing code|code|credential|token|secret)\s*[:=]\s*\S+/gi, "$1=[redacted]")
    s = s.replace(/\b\d{4}\b/g, "[redacted]")
    s = s.replace(/\b[0-9A-Fa-f]{16,}\b/g, "[redacted]")
    s = s.replace(/\b[A-Za-z0-9+/=_-]{24,}\b/g, "[redacted]")
    return s.slice(0, 200).trim()
  }

  function deliverStartupSecret(promptText) {
    var secret = mirrorProcess.startupSecret
    if (secret === "") return false
    var lower = String(promptText || "").toLowerCase()
    if (!(lower.indexOf("enter the pin") >= 0 || lower.indexOf("configured password") >= 0 ||
          lower.indexOf("pairing password") >= 0 || lower.indexOf("password:") >= 0)) return false
    mirrorProcess.startupSecret = ""
    mirrorProcess.write(secret + "\n")
    return true
  }

  function t(key, values) { return I18n.t(root.localeName, key, values) }

  function notify(title, message) {
    Quickshell.execDetached(["omarchy-notification-send", "-g", "󰀟", title, message])
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
    for (var i = 0; i < root.mirroredProperties.length; i++) {
      var name = root.mirroredProperties[i]
      if (name in target) target[name] = root[name]
    }
  }

  function open() {
    if (panelLoader.item) panelLoader.item.open()
    root.discover()
    root.refreshNetwork()
    root.refreshVirtualDisplay()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    if (root.opened) root.close()
    else root.open()
  }

  function discover() {
    if (discoverProcess.running) return
    root.discoveryError = ""
    discoverProcess.command = [root.ctlPath, "discover"]
    discoverProcess.running = true
    root.injectPanel()
  }

  function pinSelected(list) {
    if (root.selectedAddress === "") return list
    var pinned = []
    var rest = []
    for (var i = 0; i < list.length; i++) {
      if (list[i].address === root.selectedAddress) pinned.push(list[i])
      else rest.push(list[i])
    }
    return pinned.concat(rest)
  }

  function parseReceivers(text) {
    var found = []
    var lines = String(text).trim().split("\n")
    for (var i = 0; i < lines.length; i++) {
      if (lines[i] === "") continue
      var fields = lines[i].split("\t")
      if (fields.length >= 2) {
        var p = fields.length >= 5 ? Number(fields[4]) : 7000
        found.push({
          name: fields[0],
          address: fields[1],
          deviceId: fields[2] || "",
          paired: fields[3] === "1",
          port: (p > 0 && p <= 65535) ? p : 7000
        })
      }
    }
    return root.pinSelected(found)
  }

  function selectReceiver(name, address, deviceId, port) {
    if (!root.isIpv4(address)) {
      root.streamError = root.t("invalidSettings")
      root.injectPanel()
      return
    }
    var id = deviceId || ""
    if (id !== "" && !root.isDeviceId(id)) {
      root.streamError = root.t("invalidSettings")
      root.injectPanel()
      return
    }
    root.selectedName = name
    root.selectedAddress = address
    root.selectedDeviceId = id
    var resolvedPort = Number(port)
    if (!(resolvedPort > 0 && resolvedPort <= 65535)) resolvedPort = 7000
    root.receiverAvailable = true
    root.pairingPromptActive = false
    root.configuredPasswordRequired = false
    for (var i = 0; i < root.receivers.length; i++) {
      if (root.receivers[i].address === address) {
        root.pairingRequired = !root.receivers[i].paired
        if (!(Number(port) > 0 && Number(port) <= 65535) && root.receivers[i].port > 0) {
          resolvedPort = root.receivers[i].port
        }
      }
    }
    root.selectedPort = resolvedPort
    root.receivers = root.pinSelected(root.receivers)
    saveProcess.command = [root.ctlPath, "save", name, address, root.selectedDeviceId, String(root.selectedPort)]
    saveProcess.running = true
    root.checkPairing()
    root.refreshFirewallState()
    root.injectPanel()
  }

  function refreshNetwork() {
    networkProcess.command = [root.ctlPath, "network"]
    networkProcess.running = true
  }

  function refreshVirtualDisplay() {
    if (virtualStatusProcess.running) return
    virtualStatusProcess.command = [root.ctlPath, "virtual-status"]
    virtualStatusProcess.running = true
  }

  function enableVirtualDisplay() {
    if (virtualToggleProcess.running) return "busy"
    var mode = String(root.setting("virtualDisplayMode", "3840x2160@60"))
    var scale = String(root.setting("virtualDisplayScale", "2"))
    root.virtualDisplayError = ""
    root.virtualDisablePending = false
    virtualToggleProcess.forExtend = false
    virtualToggleProcess.targetState = true
    virtualToggleProcess.command = [root.ctlPath, "virtual-on", mode, scale]
    virtualToggleProcess.running = true
    root.injectPanel()
    return "enabling"
  }

  function disableVirtualDisplay() {
    if (virtualToggleProcess.running) {
      root.virtualDisablePending = true
      return "queued"
    }
    root.virtualDisablePending = false
    root.virtualDisplayError = ""
    virtualToggleProcess.forExtend = false
    virtualToggleProcess.targetState = false
    virtualToggleProcess.command = [root.ctlPath, "virtual-off"]
    virtualToggleProcess.running = true
    root.injectPanel()
    return "disabling"
  }

  function toggleVirtualDisplay() {
    return root.virtualDisplayActive ? root.disableVirtualDisplay() : root.enableVirtualDisplay()
  }

  function startMirror() {
    if (root.mirroring) return "already-running"
    if (root.pendingExtendStart || root.extendSessionActive) return "busy"
    return root.start()
  }

  function startExtend() {
    if (root.mirroring) return "already-running"
    if (root.pendingExtendStart) return "busy"
    if (root.selectedAddress === "") {
      root.open()
      return "no-receiver"
    }
    if (clearRestoreProcess.running) return "preparing-capture"
    if (root.cancelLaunch) return "cancelling"
    if (virtualToggleProcess.running) {
      if (!virtualToggleProcess.targetState) return "busy"
      root.virtualDisablePending = false
      virtualToggleProcess.forExtend = true
      root.pendingExtendStart = true
      root.extendSessionActive = true
      root.injectPanel()
      return "enabling"
    }
    var mode = String(root.setting("virtualDisplayMode", "3840x2160@60"))
    var scale = String(root.setting("virtualDisplayScale", "2"))
    root.streamError = ""
    root.virtualDisplayError = ""
    root.virtualDisablePending = false
    root.cancelLaunch = false
    root.pendingExtendStart = true
    root.extendSessionActive = true
    virtualToggleProcess.forExtend = true
    virtualToggleProcess.targetState = true
    virtualToggleProcess.command = [root.ctlPath, "virtual-on", mode, scale]
    virtualToggleProcess.running = true
    root.injectPanel()
    return "enabling"
  }

  function refreshFirewallState() {
    root.firewallManaged = false
    root.firewallError = ""
    if (root.selectedDeviceId === "") { root.injectPanel(); return }
    firewallLoadProcess.command = [root.ctlPath, "firewall-load", root.selectedDeviceId]
    firewallLoadProcess.running = true
  }

  function allowSelectedReceiver() {
    if (root.selectedDeviceId === "" || root.selectedAddress === "") return "no-receiver"
    if (!root.isIpv4(root.selectedAddress) || !root.isDeviceId(root.selectedDeviceId)) return "invalid-settings"
    var portRange = String(root.setting("portRange", "60000-60010"))
    if (!root.isPortRange(portRange)) {
      root.firewallError = root.t("invalidSettings")
      root.injectPanel()
      return "invalid-settings"
    }
    root.firewallError = ""
    firewallAllowProcess.command = [root.runnerPath, "--timeout", "120", "--", "pkexec", "/usr/bin/ufw", "allow", "from", root.selectedAddress,
      "to", "any", "port", portRange.replace("-", ":"), "proto", "udp"]
    firewallAllowProcess.running = true
    root.injectPanel()
    return "authorizing-firewall"
  }

  function clearSelection() {
    if (root.mirroring) root.stop()
    root.selectedName = ""
    root.selectedAddress = ""
    root.selectedDeviceId = ""
    root.selectedPort = 7000
    root.receiverAvailable = false
    root.pairingRequired = false
    root.pairingPromptActive = false
    root.configuredPasswordRequired = false
    root.clearStartupSecrets()
    clearProcess.command = [root.ctlPath, "clear"]
    clearProcess.running = true
    root.injectPanel()
  }

  function checkPairing() {
    if (root.selectedDeviceId === "") {
      root.pairingRequired = true
      root.injectPanel()
      return
    }
    pairingCheckProcess.command = [root.ctlPath, "paired", root.selectedDeviceId]
    pairingCheckProcess.running = true
  }

  function forgetReceiver(receiver) {
    if (!receiver || receiver.deviceId === "") {
      root.streamError = root.t("pairingCannotForget")
      root.injectPanel()
      return
    }
    if (root.mirroring && receiver.address === (root.streamingAddress !== "" ? root.streamingAddress : root.selectedAddress)) root.stop()
    else if (!root.mirroring && receiver.address === root.selectedAddress && (root.pendingExtendStart || root.extendSessionActive)) root.stop()
    root.forgettingAddress = receiver.address
    pendingForgetReceiver = receiver
    firewallLookupForForgetProcess.command = [root.ctlPath, "firewall-load", receiver.deviceId]
    firewallLookupForForgetProcess.running = true
    if (receiver.address === root.selectedAddress) {
      root.pairingRequired = true
      root.pairingPromptActive = false
      root.injectPanel()
    }
  }

  function setReceiverPairing(address, paired) {
    var updated = []
    for (var i = 0; i < root.receivers.length; i++) {
      var receiver = root.receivers[i]
      updated.push({
        name: receiver.name,
        address: receiver.address,
        deviceId: receiver.deviceId,
        paired: receiver.address === address ? paired : receiver.paired,
        port: receiver.port || 7000
      })
    }
    root.receivers = updated
    if (root.selectedAddress === address) root.pairingRequired = !paired
    root.injectPanel()
  }

  function streamCommand() {
    var executable = String(root.setting("doubletakePath", "doubletake"))
    var portRange = String(root.setting("portRange", "60000-60010"))
    var codec = String(root.setting("videoCodec", "h264"))
    var encoder = String(root.setting("hardwareEncoder", "auto"))
    var fps = Number(root.setting("fps", 30))
    var latency = Number(root.setting("targetLatencyMs", 180))
    var vaapiDriver = String(root.setting("vaapiDriver", ""))
    if (!root.isSafeDoubletakePath(executable)) return null
    if (!root.isIpv4(root.selectedAddress)) return null
    if (root.selectedDeviceId !== "" && !root.isDeviceId(root.selectedDeviceId)) return null
    if (!root.isPortRange(portRange) || !root.isSafeVaapiDriver(vaapiDriver) ||
        ["h264", "hevc", "auto"].indexOf(codec) < 0 ||
        ["auto", "vaapi", "nvenc", "openh264", "none"].indexOf(encoder) < 0 ||
        fps < 15 || fps > 60 || latency < 0 || latency > 1000) return null
    var command = ["env"]
    if (vaapiDriver !== "") command.push("LIBVA_DRIVER_NAME=" + vaapiDriver)
    command.push(executable)
    command.push("-target", root.selectedAddress)
    if (root.selectedPort > 0 && root.selectedPort <= 65535 && root.selectedPort !== 7000) {
      command.push("-port", String(root.selectedPort))
    }
    if (root.selectedDeviceId !== "") command.push("-device-id", root.selectedDeviceId)
    command.push("-port-range", portRange, "-video-codec", codec, "-hwaccel", encoder, "-fps", String(fps), "-target-latency-ms", String(latency))
    if (!root.boolSetting("audio", false)) command.push("-no-audio")
    return [root.runnerPath, "--timeout", "0", "--"].concat(command)
  }

  function launchStream(credential) {
    root.streamError = ""
    root.deliberateStop = false
    root.cancelLaunch = false
    var secret = credential ? String(credential) : ""
    var command = root.streamCommand()
    if (command === null) {
      root.clearStartupSecrets()
      root.streamError = root.t("invalidSettings")
      if (root.extendSessionActive || root.pendingExtendStart) {
        root.extendSessionActive = false
        root.pendingExtendStart = false
        root.disableVirtualDisplay()
      }
      root.injectPanel()
      return "invalid-settings"
    }
    root.streamingAddress = root.selectedAddress
    root.lastStreamLine = ""
    mirrorProcess.command = command
    // Never put the PIN/password in Process.environment (visible in /proc).
    // Hold it on the Process until DoubleTake prompts, then write it on stdin.
    mirrorProcess.environment = ({})
    mirrorProcess.startupSecret = secret
    clearRestoreProcess.startupSecret = ""
    mirrorProcess.running = true
    root.notify(root.t("mirroringTitle"), root.t("connecting", { name: root.selectedName }))
    root.injectPanel()
    return "starting"
  }

  function start(credential) {
    if (root.mirroring) return "already-running"
    if (clearRestoreProcess.running) return "preparing-capture"
    if (root.cancelLaunch) return "cancelling"
    if (root.selectedAddress === "") {
      root.open()
      return "no-receiver"
    }
    root.streamError = ""
    root.pairingPromptActive = false
    var secret = credential ? String(credential) : ""
    if (root.boolSetting("alwaysPromptForCapture", true) && root.selectedDeviceId !== "") {
      clearRestoreProcess.startupSecret = secret
      clearRestoreProcess.command = [root.ctlPath, "clear-restore", root.selectedDeviceId]
      clearRestoreProcess.running = true
      root.injectPanel()
      return "preparing-capture"
    }
    return root.launchStream(secret)
  }

  function stop(silent) {
    if (root.pendingExtendStart) {
      root.pendingExtendStart = false
      root.extendSessionActive = false
      if (clearRestoreProcess.running) {
        root.cancelLaunch = true
        clearRestoreProcess.running = false
      }
      root.clearStartupSecrets()
      if (!root.mirroring) {
        root.disableVirtualDisplay()
        if (!silent) root.notify(root.t("mirroringTitle"), root.t("stopped", { name: root.selectedName }))
        root.injectPanel()
        return "stopping"
      }
    }
    if (!root.mirroring) {
      if (root.extendSessionActive || clearRestoreProcess.running) {
        var wasExtend = root.extendSessionActive
        root.extendSessionActive = false
        if (clearRestoreProcess.running) {
          root.cancelLaunch = true
          clearRestoreProcess.running = false
        }
        root.clearStartupSecrets()
        if (wasExtend) root.disableVirtualDisplay()
        if (!silent) root.notify(root.t("mirroringTitle"), root.t("stopped", { name: root.selectedName }))
        root.injectPanel()
        return "stopping"
      }
      return "stopped"
    }
    root.deliberateStop = true
    root.clearStartupSecrets()
    mirrorProcess.running = false
    if (!silent) root.notify(root.t("mirroringTitle"), root.t("stopped", { name: root.selectedName }))
    root.injectPanel()
    return "stopping"
  }

  function pair(code) {
    var raw = String(code)
    if (raw.length < 1 || raw.length > 128 || /[\u0000-\u001f\u007f]/.test(raw)) return "invalid-code"
    var pin = raw.replace(/\s/g, "")
    var isPin = /^\d{4}$/.test(pin)
    var credential = isPin ? pin : raw
    if (root.mirroring && isPin && !root.configuredPasswordRequired) {
      root.pairingAttemptInFlight = true
      root.pairingPromptActive = false
      pairingCompleteTimer.restart()
      mirrorProcess.write(credential + "\n")
      root.injectPanel()
      return "pairing"
    }
    root.setReceiverPairing(root.selectedAddress, true)
    root.pairingPromptActive = false
    root.pairingAttemptInFlight = true
    pairingCompleteTimer.restart()
    if (root.mirroring) {
      root.deliberateStop = true
      root.clearStartupSecrets()
      mirrorProcess.running = false
      Qt.callLater(function() {
        var result = root.start(credential)
        if (!(result === "preparing-capture" || result === "starting")) {
          root.pairingPromptActive = true
          root.clearStartupSecrets()
        }
        root.injectPanel()
      })
      root.injectPanel()
      return "pairing"
    }
    var result = root.start(credential)
    if (result === "preparing-capture" || result === "starting") root.pairingPromptActive = false
    else {
      root.pairingPromptActive = true
      root.clearStartupSecrets()
    }
    root.injectPanel()
    return result === "starting" || result === "preparing-capture" ? "pairing" : result
  }

  function handleStreamLine(line) {
    // Defensive cap: SplitParser has no max line length; the stream helper
    // already bounds lines, but truncate here too if a long chunk arrives.
    var text = String(line || "")
    if (text.length > 4096) text = text.slice(0, 4096)
    var lower = text.toLowerCase()
    root.deliverStartupSecret(text)
    if (text.trim() !== "") root.lastStreamLine = root.redactStreamDetail(text)
    if (lower.indexOf("enter the pin") >= 0 && !root.pairingPromptActive) {
      root.pairingPromptActive = true
      root.pairingRequired = true
      root.injectPanel()
    }
    if (lower.indexOf("pairing complete") >= 0 || lower.indexOf("pairing successful") >= 0 ||
        lower.indexOf("paired successfully") >= 0) {
      root.pairingAttemptInFlight = false
      pairingCompleteTimer.stop()
      root.pairingPromptActive = false
      root.clearStartupSecrets()
      var pairedAddress = root.streamingAddress !== "" ? root.streamingAddress : root.selectedAddress
      if (pairedAddress !== "") root.setReceiverPairing(pairedAddress, true)
      root.discover()
    } else if (lower.indexOf("pairing failed") >= 0 || lower.indexOf("invalid pin") >= 0) {
      root.pairingAttemptInFlight = false
      pairingCompleteTimer.stop()
      root.pairingPromptActive = true
      root.clearStartupSecrets()
      root.injectPanel()
    }
  }

  function toggleStream() {
    if (root.mirroring) return root.stop()
    return root.start()
  }

  Component.onCompleted: {
    loadProcess.command = [root.ctlPath, "load"]
    loadProcess.running = true
    root.discover()
    root.refreshNetwork()
    root.refreshVirtualDisplay()
  }

  Component.onDestruction: {
    root.clearStartupSecrets()
    loadProcess.running = false; networkProcess.running = false; firewallLoadProcess.running = false
    virtualStatusProcess.running = false; virtualToggleProcess.running = false
    firewallAllowProcess.running = false; firewallLookupForForgetProcess.running = false; firewallRemoveProcess.running = false
    saveProcess.running = false; clearProcess.running = false; clearRestoreProcess.running = false
    pairingCheckProcess.running = false; forgetProcess.running = false; discoverProcess.running = false; mirrorProcess.running = false
  }

  onBarChanged: root.injectPanel()
  onSettingsChanged: root.injectPanel()
  onMirroringChanged: root.injectPanel()

  Process {
    id: loadProcess
    property string outText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: loadProcess.outText = text }
    onExited: function(code) {
      if (code === 0) {
        var fields = String(loadProcess.outText).trim().split("\t")
        if (fields.length >= 2 && root.isIpv4(fields[1])) {
          var loadedId = fields[2] || ""
          if (loadedId === "" || root.isDeviceId(loadedId)) {
            root.selectedName = fields[0]
            root.selectedAddress = fields[1]
            root.selectedDeviceId = loadedId
            var savedPort = fields.length >= 4 ? Number(fields[3]) : 7000
            root.selectedPort = (savedPort > 0 && savedPort <= 65535) ? savedPort : 7000
            root.receiverAvailable = false
            root.checkPairing()
          }
        }
      }
      loadProcess.outText = ""
      root.injectPanel()
    }
  }

  property var pendingForgetReceiver: null

  function finishForget() {
    if (!pendingForgetReceiver) return
    forgetProcess.command = [root.ctlPath, "forget", pendingForgetReceiver.deviceId]
    forgetProcess.running = true
    pendingForgetReceiver = null
  }

  Process {
    id: networkProcess
    property string outText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: networkProcess.outText = text }
    onExited: function(code) {
      if (code === 0) {
        var fields = String(networkProcess.outText).trim().split("\t")
        root.networkDescription = fields.length >= 4
          ? ((fields[1] || fields[0]) + " · " + (fields[2] || fields[0]) + " · " + fields[3]) : ""
      } else root.networkDescription = ""
      networkProcess.outText = ""
      root.injectPanel()
    }
  }

  Process {
    id: virtualStatusProcess
    property string outText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: virtualStatusProcess.outText = text }
    onExited: function(code) {
      root.virtualDisplayActive = code === 0
      root.virtualDisplayInfo = code === 0 ? String(virtualStatusProcess.outText).trim() : ""
      virtualStatusProcess.outText = ""
      root.injectPanel()
    }
  }

  Process {
    id: virtualToggleProcess
    property bool targetState: false
    property bool forExtend: false
    property string outText: ""
    property string errText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: virtualToggleProcess.outText = text }
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: virtualToggleProcess.errText = text }
    onExited: function(code) {
      var wasExtend = virtualToggleProcess.forExtend
      var targetState = virtualToggleProcess.targetState
      virtualToggleProcess.forExtend = false
      if (code === 0) {
        root.virtualDisplayActive = targetState
        root.virtualDisplayInfo = targetState ? String(virtualToggleProcess.outText).trim() : ""
        root.virtualDisplayError = ""
      } else {
        root.virtualDisplayError = String(virtualToggleProcess.errText).trim() || root.t("virtualDisplayFailed")
        root.refreshVirtualDisplay()
      }
      virtualToggleProcess.outText = ""
      virtualToggleProcess.errText = ""
      if (wasExtend) {
        if (code === 0 && targetState && root.pendingExtendStart && root.selectedAddress !== "") {
          root.pendingExtendStart = false
          var result = root.start()
          if (result === "no-receiver" || result === "already-running" || result === "cancelling") {
            root.extendSessionActive = false
            root.disableVirtualDisplay()
          }
        } else {
          root.pendingExtendStart = false
          if (root.extendSessionActive) {
            root.extendSessionActive = false
            root.disableVirtualDisplay()
          }
        }
      }
      if (root.virtualDisablePending) {
        root.virtualDisablePending = false
        Qt.callLater(function() {
          if (!virtualToggleProcess.running) root.disableVirtualDisplay()
        })
      }
      root.injectPanel()
    }
  }

  Process {
    id: firewallLoadProcess
    property string outText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: firewallLoadProcess.outText = text }
    onExited: function(code) {
      var fields = String(firewallLoadProcess.outText).trim().split("\t")
      root.firewallManaged = code === 0 && fields.length >= 3 && fields[1] === root.selectedAddress
      firewallLoadProcess.outText = ""
      root.injectPanel()
    }
  }

  Process {
    id: firewallAllowProcess
    property string errText: ""
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: firewallAllowProcess.errText = text }
    onExited: function(code) {
      var portRange = String(root.setting("portRange", "60000-60010"))
      if (code === 0 && root.isIpv4(root.selectedAddress) && root.isDeviceId(root.selectedDeviceId) && root.isPortRange(portRange)) {
        firewallSaveProcess.command = [root.ctlPath, "firewall-save", root.selectedDeviceId, root.selectedAddress, portRange]
        firewallSaveProcess.running = true
        root.firewallManaged = true
        root.notify(root.t("firewallAllowedTitle"), root.t("firewallAllowed", { address: root.selectedAddress }))
      } else if (code === 0) root.firewallError = root.t("invalidSettings")
      else root.firewallError = root.t("firewallAllowFailed")
      firewallAllowProcess.errText = ""
      root.injectPanel()
    }
  }

  Process { id: firewallSaveProcess }

  Process {
    id: firewallLookupForForgetProcess
    property string outText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: firewallLookupForForgetProcess.outText = text }
    onExited: function(code) {
      var fields = String(firewallLookupForForgetProcess.outText).trim().split("\t")
      firewallLookupForForgetProcess.outText = ""
      if (code !== 0 || fields.length < 3 || !root.isIpv4(fields[1]) || !root.isPortRange(fields[2])) {
        root.finishForget()
        return
      }
      firewallRemoveProcess.command = [root.runnerPath, "--timeout", "120", "--", "pkexec", "/usr/bin/ufw", "--force", "delete", "allow", "from", fields[1],
        "to", "any", "port", String(fields[2]).replace("-", ":"), "proto", "udp"]
      firewallRemoveProcess.running = true
    }
  }

  Process {
    id: firewallRemoveProcess
    onExited: function(code) {
      if (code === 0 && pendingForgetReceiver) {
        if (pendingForgetReceiver.address === root.selectedAddress) root.firewallManaged = false
        firewallClearProcess.command = [root.ctlPath, "firewall-clear", pendingForgetReceiver.deviceId]
        firewallClearProcess.running = true
        root.finishForget()
      } else {
        root.firewallError = root.t("firewallRemoveFailed")
        pendingForgetReceiver = null
      }
      root.injectPanel()
    }
  }

  Process { id: firewallClearProcess }

  Timer {
    id: pairingCompleteTimer
    interval: 8000
    repeat: false
    onTriggered: {
      root.pairingAttemptInFlight = false
      root.discover()
    }
  }

  Process {
    id: saveProcess
    stderr: StdioCollector { waitForEnd: true }
  }

  Process { id: clearProcess }

  Process {
    id: clearRestoreProcess
    property string errText: ""
    property string startupSecret: ""
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: clearRestoreProcess.errText = text }
    onExited: function(code) {
      var cancelled = root.cancelLaunch
      var secret = clearRestoreProcess.startupSecret
      clearRestoreProcess.startupSecret = ""
      root.cancelLaunch = false
      if (cancelled) {
        clearRestoreProcess.errText = ""
        root.clearStartupSecrets()
        root.injectPanel()
        return
      }
      if (code === 0) root.launchStream(secret)
      else {
        root.clearStartupSecrets()
        root.streamError = root.redactStreamDetail(clearRestoreProcess.errText) || root.t("capturePreparationFailed")
        if (root.extendSessionActive) {
          root.extendSessionActive = false
          root.pendingExtendStart = false
          root.disableVirtualDisplay()
        }
        root.injectPanel()
      }
      clearRestoreProcess.errText = ""
    }
  }

  Process {
    id: pairingCheckProcess
    onExited: function(code) {
      root.pairingRequired = code !== 0
      root.injectPanel()
    }
  }

  Process {
    id: forgetProcess
    property string errText: ""
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: forgetProcess.errText = text }
    onExited: function(code) {
      if (code !== 0) root.streamError = root.redactStreamDetail(forgetProcess.errText) || root.t("pairingForgetFailed")
      else {
        if (root.forgettingAddress === root.selectedAddress) root.firewallManaged = false
        root.notify(root.t("pairingForgottenTitle"), root.t("pairingForgotten"))
        root.discover()
      }
      root.forgettingAddress = ""
      forgetProcess.errText = ""
      root.injectPanel()
    }
  }

  Process {
    id: discoverProcess
    property string outText: ""
    property string errText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: discoverProcess.outText = text }
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: discoverProcess.errText = text }
    onExited: function(code) {
      if (code === 0) {
        root.receivers = root.parseReceivers(discoverProcess.outText)
        var matched = null
        for (var i = 0; i < root.receivers.length; i++) {
          var r = root.receivers[i]
          if (root.selectedAddress !== "" && r.address === root.selectedAddress) { matched = r; break }
        }
        root.receiverAvailable = matched !== null
        if (matched && matched.port > 0 && matched.port !== root.selectedPort) {
          root.selectedPort = matched.port
          saveProcess.command = [root.ctlPath, "save", root.selectedName, root.selectedAddress, root.selectedDeviceId, String(root.selectedPort)]
          saveProcess.running = true
        }
        root.discoveryError = root.receivers.length === 0 ? root.t("noReceivers") : ""
      } else {
        root.receivers = []
        root.receiverAvailable = false
        root.discoveryError = String(discoverProcess.errText).trim() || root.t("discoveryFailed")
      }
      discoverProcess.outText = ""
      discoverProcess.errText = ""
      root.injectPanel()
    }
  }

  Process {
    id: mirrorProcess
    property string startupSecret: ""
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) { root.handleStreamLine(line) }
    }
    stderr: SplitParser {
      onRead: function(line) { root.handleStreamLine(line) }
    }
    onExited: function(code) {
      mirrorProcess.environment = ({})
      mirrorProcess.startupSecret = ""
      var wasDeliberate = root.deliberateStop
      root.deliberateStop = false
      var streamedAddress = root.streamingAddress !== "" ? root.streamingAddress : root.selectedAddress
      var ownsExtend = root.extendSessionActive
      root.extendSessionActive = false
      root.pendingExtendStart = false
      root.streamingAddress = ""
      root.pairingPromptActive = false
      root.cancelLaunch = false
      if (ownsExtend) root.disableVirtualDisplay()
      if (!wasDeliberate && code !== 0) {
        // lastStreamLine is already redacted; match prompt classes without raw secrets.
        var detail = String(root.lastStreamLine)
        var passwordRequired = /password cannot be empty|configured password/i.test(detail)
        var credentialRequired = passwordRequired || /pin|pairing code|enter the pin/i.test(detail)
        if (credentialRequired) {
          root.pairingRequired = true
          root.pairingPromptActive = true
          root.configuredPasswordRequired = passwordRequired
        }
        if (root.pairingAttemptInFlight) {
          root.pairingAttemptInFlight = false
          pairingCompleteTimer.stop()
          if (streamedAddress !== "") root.setReceiverPairing(streamedAddress, false)
          root.pairingPromptActive = true
        }
        root.streamError = root.t("connectionFailed", { code: code }) + (detail !== "" ? "\n" + detail : "")
        root.lastStreamLine = ""
        root.notify(root.t("connectionFailedTitle"), root.streamError)
      }
      root.injectPanel()
    }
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

  // Horizontal and vertical (left/right) bars. BarIconButton sizes its own
  // slot for the bar orientation, so the widget follows the button on both
  // axes. On a vertical bar the slot spans the bar's thickness (root.barSize).
  readonly property bool verticalBar: root.vertical
  readonly property int barThickness: root.barSize
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  IpcHandler {
    target: "io.github.ne0vo1d.omarchy-airplay"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function discover(): void { root.discover() }
    function select(name: string, address: string, deviceId: string): string {
      root.selectReceiver(name, address, deviceId)
      return "selected " + name + " (" + address + ")"
    }
    function unselect(): void { root.clearSelection() }
    function start(): string { return root.start() }
    function startMirror(): string { return root.startMirror() }
    function startExtend(): string { return root.startExtend() }
    function stop(): string { return root.stop() }
    function toggle(): string { return root.toggleStream() }
    function pair(code: string): string { return root.pair(code) }
    function virtualDisplayOn(): string { return root.enableVirtualDisplay() }
    function virtualDisplayOff(): string { return root.disableVirtualDisplay() }
    function virtualDisplayToggle(): string { return root.toggleVirtualDisplay() }
    function status(): string {
      if (root.mirroring) return "mirroring " + root.selectedName + " (" + root.selectedAddress + ")"
      if (root.selectedAddress !== "") return "stopped; selected " + root.selectedName + " (" + root.selectedAddress + ")"
      return "stopped; no receiver selected"
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰀟"
    active: root.mirroring
    dimmed: !root.mirroring
    slotSize: Commons.Style.bar.statusSlot
    fontSize: Commons.Style.font.icon
    tooltipText: root.mirroring
      ? root.t("tooltipMirroring", { name: root.selectedName })
      : root.t("tooltipChoose")
    onPressed: function(mouseButton) {
      root.togglePanel()
    }
  }
}
