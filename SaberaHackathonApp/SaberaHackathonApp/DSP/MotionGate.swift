import Foundation

/// Pure-Swift IMU sample representation decoupled from `SaberaAppSDK` so core DSP logic
/// can be unit-tested on macOS without importing the iOS SDK.
struct MotionSample: Equatable, Sendable {
    /// Sensor timestamp in milliseconds reported by the glasses IMU (used for hold-window elapsed time).
    let timestampMs: Int64
    let gyroXDps: Float
    let gyroYDps: Float
    let gyroZDps: Float
    let accelXMilliG: Int32
    let accelYMilliG: Int32
    let accelZMilliG: Int32

    /// Euclidean angular velocity magnitude in deg/s.
    var gyroMagnitudeDps: Float {
        sqrtf(gyroXDps * gyroXDps + gyroYDps * gyroYDps + gyroZDps * gyroZDps)
    }

    /// Euclidean acceleration magnitude in milli-G (stationary gravity is ~1000 mG).
    var accelMagnitudeMilliG: Float {
        let ax = Float(accelXMilliG)
        let ay = Float(accelYMilliG)
        let az = Float(accelZMilliG)
        return sqrtf(ax * ax + ay * ay + az * az)
    }

    /// Absolute deviation of acceleration magnitude from 1G (1000 mG).
    var accelDeviationFrom1GMilliG: Float {
        abs(accelMagnitudeMilliG - 1000.0)
    }
}

/// Stage 2 IMU-based motion suppression gate.
///
/// Detects when the wearer is moving vigorously (head turns, walking, rustle) and keeps that state
/// briefly after motion settles using the sensor's `timestampMs`. While moving, detection requires a
/// clearer match (`motionThresholdBoost`) rather than being blocked, so a real chime is not missed while walking.
/// Fails open (reports "not moving") whenever `enableMotionSuppression` is false or IMU samples
/// stop arriving past `motionStaleTimeoutSeconds` (e.g., BLE congestion), so real alerts are never missed.
///
/// Note: Value type intended to be stored inside a lock-protected shared state (such as `DspSharedState`).
struct MotionGate: Sendable {
    private var lastSampleTimestampMs: Int64?
    private var lastMotionTimestampMs: Int64?
    private var lastSampleReceivedAt: Date?

    mutating func observe(
        sample: MotionSample,
        config: AcousticConfig,
        receivedAt: Date = Date()
    ) {
        guard config.enableMotionSuppression else {
            return
        }

        // If sensor timestamp jumped backwards (e.g. device reboot/reconnect), discard stale motion timestamp.
        if let prevTs = lastSampleTimestampMs, sample.timestampMs < prevTs {
            lastMotionTimestampMs = nil
        }

        let isMoving = sample.gyroMagnitudeDps >= config.motionGyroThresholdDps
            || sample.accelDeviationFrom1GMilliG >= config.motionAccelDeviationMilliG

        if isMoving {
            lastMotionTimestampMs = sample.timestampMs
        }

        lastSampleTimestampMs = sample.timestampMs
        lastSampleReceivedAt = receivedAt
    }

    /// Returns true while the wearer is moving (or within the hold window after motion).
    /// Detection then requires `similarityThreshold + motionThresholdBoost` instead of being blocked.
    func isWearerMoving(config: AcousticConfig, now: Date = Date()) -> Bool {
        guard config.enableMotionSuppression else {
            return false
        }
        guard let lastReceived = lastSampleReceivedAt,
              let lastSampleTs = lastSampleTimestampMs,
              let lastMotionTs = lastMotionTimestampMs else {
            return false
        }

        // Fail open when IMU packets drop or stop arriving: missing a chime is worse than a false alarm.
        let wallAge = now.timeIntervalSince(lastReceived)
        guard wallAge <= config.motionStaleTimeoutSeconds else {
            return false
        }

        // Evaluate hold duration strictly using sensor `timestampMs` rather than wall-clock arrival times.
        let holdMs = Int64(max(0.0, config.motionHoldSeconds) * 1000.0)
        let elapsedMs = lastSampleTs - lastMotionTs
        return elapsedMs >= 0 && elapsedMs <= holdMs
    }

    mutating func reset() {
        lastSampleTimestampMs = nil
        lastMotionTimestampMs = nil
        lastSampleReceivedAt = nil
    }
}
