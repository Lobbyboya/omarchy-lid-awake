.pragma library

var ALLOWED_THRESHOLDS = [15, 20, 30]
var ALLOWED_TIMER_MINUTES = [0, 30, 60, 120]

function defaultConfig() {
  return {
    autoBluetoothMedia: true,
    batteryGuardEnabled: true,
    batteryGuardThreshold: 20
  }
}

function sanitizeThreshold(value) {
  var num = Number(value)
  for (var i = 0; i < ALLOWED_THRESHOLDS.length; i++) {
    if (ALLOWED_THRESHOLDS[i] === num) return num
  }
  return 20
}

function sanitizeTimerMinutes(value) {
  var num = Math.round(Number(value))
  if (!isFinite(num) || num <= 0) return 0
  if (num > 720) return 720
  return num
}

function parseConfig(rawText) {
  var base = defaultConfig()
  if (!rawText || typeof rawText !== "string") return base
  if (rawText.length > 4096) return base

  try {
    var parsed = JSON.parse(rawText)
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return base
    return {
      autoBluetoothMedia: typeof parsed.autoBluetoothMedia === "boolean"
        ? parsed.autoBluetoothMedia : base.autoBluetoothMedia,
      batteryGuardEnabled: typeof parsed.batteryGuardEnabled === "boolean"
        ? parsed.batteryGuardEnabled : base.batteryGuardEnabled,
      batteryGuardThreshold: sanitizeThreshold(parsed.batteryGuardThreshold)
    }
  } catch (e) {
    return base
  }
}

function serializeConfig(config) {
  var clean = {
    autoBluetoothMedia: !!(config && config.autoBluetoothMedia),
    batteryGuardEnabled: !!(config && config.batteryGuardEnabled),
    batteryGuardThreshold: sanitizeThreshold(config ? config.batteryGuardThreshold : 20)
  }
  return JSON.stringify(clean, null, 2) + "\n"
}

function isBluetoothSinkName(name) {
  return String(name || "").indexOf("bluez_output.") === 0
}

function batteryPercent(device) {
  if (!device || !device.isPresent) return -1
  var pct = Number(device.percentage)
  if (!isFinite(pct) || pct < 0) return -1
  if (pct <= 1) return Math.round(pct * 100)
  return Math.round(Math.min(100, pct))
}

function isBatteryLow(percent, discharging, guardEnabled, threshold) {
  if (!guardEnabled || !discharging) return false
  if (typeof percent !== "number" || percent < 0) return false
  return percent <= sanitizeThreshold(threshold)
}

// Compute desired inhibitor state and human-readable reason key.
// Returns { shouldInhibit: bool, reason: "off"|"manual"|"timer"|"bluetooth"|"battery-guard" }
function evaluateState(input) {
  var lowBattery = isBatteryLow(
    input.batteryPercent,
    !!input.discharging,
    !!input.batteryGuardEnabled,
    input.batteryGuardThreshold
  )

  var wantsManual = !!input.manualActive
  var wantsTimer = !!input.timerActive
  var wantsBluetooth = !!input.autoBluetoothMedia
    && !!input.bluetoothMediaPlaying
    && !input.autoSnoozed

  if (lowBattery) {
    return {
      shouldInhibit: false,
      blockedByBattery: wantsManual || wantsTimer || wantsBluetooth || !!input.wasInhibiting,
      reason: "battery-guard"
    }
  }

  if (wantsTimer) {
    return { shouldInhibit: true, blockedByBattery: false, reason: "timer" }
  }
  if (wantsManual) {
    return { shouldInhibit: true, blockedByBattery: false, reason: "manual" }
  }
  if (wantsBluetooth) {
    return { shouldInhibit: true, blockedByBattery: false, reason: "bluetooth" }
  }

  return { shouldInhibit: false, blockedByBattery: false, reason: "off" }
}

function remainingMinutes(endsAtMs, nowMs) {
  var diff = Number(endsAtMs) - Number(nowMs)
  if (!isFinite(diff) || diff <= 0) return 0
  return Math.ceil(diff / 60000)
}

function formatDurationMinutes(minutes) {
  var m = Math.max(0, Math.round(Number(minutes) || 0))
  if (m >= 60) {
    var h = Math.floor(m / 60)
    var rem = m % 60
    return rem > 0 ? (h + "h " + rem + "m") : (h + "h")
  }
  return m + "m"
}
