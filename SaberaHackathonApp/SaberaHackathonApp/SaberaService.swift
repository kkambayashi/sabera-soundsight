import Foundation
import Observation
import SaberaAppSDK

final class IOSPlatformContext: PlatformContext {}

enum SaberaGesture: String, Equatable {
    case singleTap = "SINGLE_TAP"
    case doubleTap = "DOUBLE_TAP"
    case hold = "HOLD"

    init?(sdkGesture: GestureType) {
        if sdkGesture == .singleTap {
            self = .singleTap
        } else if sdkGesture == .doubleTap {
            self = .doubleTap
        } else if sdkGesture == .hold {
            self = .hold
        } else {
            return nil
        }
    }
}

/// Lock-protected holder for the raw PCM callback, readable from the SDK collector thread.
final class PcmHandlerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (Data) -> Void)?

    func set(_ newHandler: (@Sendable (Data) -> Void)?) {
        lock.withLock { handler = newHandler }
    }

    func call(_ data: Data) {
        let current = lock.withLock { handler }
        current?(data)
    }
}

struct SaberaImuSample: Equatable {
    let timestampMs: Int64
    let pitchDegrees: Float
    let yawDegrees: Float
    let gyroXDps: Float
    let gyroYDps: Float
    let gyroZDps: Float
    let accelXMilliG: Int32
    let accelYMilliG: Int32
    let accelZMilliG: Int32
}

struct VirtualCanvasItem: Identifiable, Equatable {
    let id: Int32
    let x: Int32
    let y: Int32
    let width: Int32
    let height: Int32
    let text: String

    /// TLV byte size for Type 0x02 text element: 1(type) + 2(len) + 1(id) + 8(x,y,w,h) + N(utf8)
    var tlvByteSize: Int {
        12 + text.utf8.count
    }

    func toSdkElement() -> CommandManagerCanvasElement {
        CommandManagerCanvasElement(
            id: id,
            x: x,
            y: y,
            width: width,
            height: height,
            text: text
        )
    }
}

struct VirtualCanvasImage: Identifiable, Equatable {
    let id: Int32
    let x: Int32
    let y: Int32
    let width: Int32
    let height: Int32
    /// Row-major grayscale pixel buffer (0 = black/off, 255 = green/bright), length == width * height.
    let grayscale: [UInt8]
}

enum VirtualDisplayMode: Equatable {
    case home
    case text(String)
    case teleprompter(String)
    case canvas([VirtualCanvasItem])
}

struct SaberaLogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let message: String
}

@MainActor
@Observable
final class SaberaService {
    static let canvasWidth: CGFloat = 576
    static let canvasHeight: CGFloat = 360

    /// BLE 0x1B payload limit is 190 bytes; keep a small safety margin.
    private static let maxCanvasPayloadBytes = 185
    private static let clearControlTlvBytes = 5

    private let manager = GlassManager.companion.shared
    private var currentClient: GlassClient?
    private var commandManager: CommandManager?

    private var connectionObserver: SdkFlowObserver?
    private var gestureObserver: SdkFlowObserver?
    private var batteryObserver: SdkFlowObserver?
    private var imuObserver: SdkFlowObserver?
    private var micObserver: SdkFlowObserver?

    // Connection & hardware status
    private(set) var isConnected = false
    private(set) var deviceName: String?
    private(set) var batteryLevel: Int?
    private(set) var isImuStreaming = false
    private(set) var isMicStreaming = false
    private(set) var latestPitch: Float = 0
    private(set) var latestYaw: Float = 0
    private(set) var latestImuSample: SaberaImuSample?
    private(set) var micLevel: Float = 0
    private(set) var lastGesture: String = "-"

    /// Automatically restart IMU streaming whenever SABERA connects or reconnects.
    var autoStartImuOnConnect = false

    // Virtual HUD Mirror (works both in Mock mode and as live Presentation Mirror!)
    private(set) var displayMode: VirtualDisplayMode = .home
    private(set) var canvasImages: [VirtualCanvasImage] = []
    private(set) var logs: [SaberaLogEntry] = []

    // Hooks for app domain logic
    var onGesture: ((SaberaGesture) -> Void)?
    var onImuSample: ((SaberaImuSample) -> Void)?
    var onMicPcmChunk: ((Data) -> Void)?
    /// Thread-safe hook invoked directly on the SDK collector thread, without hopping through MainActor.
    private nonisolated let rawPcmHandler = PcmHandlerBox()
    var onConnectionChanged: ((Bool) -> Void)?

    init() {
        startConnectionMonitoring()
        appendLog("Ready (Mock HUD active until SABERA connects)")
    }

    // MARK: - Connection

    private func startConnectionMonitoring() {
        connectionObserver?.cancel()
        let observer = SdkFlowObserver(
            onValue: { [weak self] value in
                Task { @MainActor in
                    self?.handleConnectionChange(value as? GlassClient)
                }
            },
            onError: { [weak self] error in
                Task { @MainActor in
                    self?.appendLog("Connection error: \(error.localizedDescription)")
                }
            }
        )
        connectionObserver = observer
        observer.collect(manager.connectedDevice)
    }

    private func handleConnectionChange(_ client: GlassClient?) {
        // Deduplicate repeated emissions for the same already-connected client
        if let client, let existing = currentClient,
           client.deviceIdentifier == existing.deviceIdentifier {
            return
        }

        stopDeviceObservers()
        currentClient = client
        commandManager = client?.createCommandManager()
        isConnected = client != nil
        deviceName = client?.deviceName
        batteryLevel = nil
        isImuStreaming = false
        isMicStreaming = false

        if let client {
            appendLog("Connected: \(client.deviceName ?? client.deviceIdentifier)")
            startDeviceObservers()
            if autoStartImuOnConnect {
                startImu()
            } else {
                // Stop any leftover IMU stream from previous sessions to free BLE bandwidth for mic & HUD
                commandManager?.stopImuData()
            }
        } else {
            appendLog("Disconnected (switched to Mock HUD)")
        }
        onConnectionChanged?(isConnected)
    }

    func connect() {
        appendLog("Opening SABERA selection dialog...")
        manager.showAutomaticSelectionDialog(context: IOSPlatformContext()) { [weak self] client, error in
            Task { @MainActor in
                if let error {
                    self?.appendLog("Selection error: \(error.localizedDescription)")
                } else if let client {
                    self?.appendLog("Selected: \(client.deviceName ?? client.deviceIdentifier)")
                } else {
                    self?.appendLog("Selection cancelled")
                }
            }
        }
    }

    func disconnect() {
        guard let currentClient else { return }
        manager.disconnect(glassClient: currentClient) { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.appendLog("Disconnect error: \(error.localizedDescription)")
                } else {
                    self?.appendLog("Disconnected cleanly")
                }
            }
        }
    }

    /// Sends a clean software reboot command to the connected SABERA glasses via `GlassClient.reboot`.
    func rebootGlasses() {
        guard let currentClient else {
            appendLog("Reboot skipped (not connected)")
            return
        }
        appendLog("Sending reboot command to SABERA...")
        currentClient.reboot { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.appendLog("Reboot error: \(error.localizedDescription)")
                } else {
                    self?.appendLog("Reboot command sent (wait ~5s for reconnect)")
                }
            }
        }
    }

    // MARK: - Device Observers

    private func startDeviceObservers() {
        guard let commandManager else { return }

        let gestureObs = SdkFlowObserver(onValue: { [weak self] value in
            guard let gesture = value as? GestureType,
                  let mapped = SaberaGesture(sdkGesture: gesture) else { return }
            Task { @MainActor in
                self?.handleGesture(mapped, isMock: false)
            }
        })
        gestureObserver = gestureObs
        gestureObs.collect(commandManager.gestureEvents)

        let batteryObs = SdkFlowObserver(onValue: { [weak self] value in
            guard let level = value as? KotlinInt else { return }
            Task { @MainActor in
                self?.batteryLevel = level.intValue
            }
        })
        batteryObserver = batteryObs
        batteryObs.collect(commandManager.batteryLevel)

        commandManager.requestSystemStatus()
    }

    private func stopDeviceObservers() {
        gestureObserver?.cancel()
        gestureObserver = nil
        batteryObserver?.cancel()
        batteryObserver = nil
        imuObserver?.cancel()
        imuObserver = nil
        micObserver?.cancel()
        micObserver = nil
    }

    private func handleGesture(_ gesture: SaberaGesture, isMock: Bool) {
        lastGesture = isMock ? "\(gesture.rawValue) [MOCK]" : gesture.rawValue
        appendLog("Gesture: \(lastGesture)")
        onGesture?(gesture)
    }

    // MARK: - Display Commands

    func returnHome() {
        displayMode = .home
        canvasImages = []
        commandManager?.enterHomePage()
        appendLog("Display -> Home")
    }

    func closeCanvas() {
        displayMode = .home
        canvasImages = []
        commandManager?.closeCanvas()
        appendLog("Display -> Close Canvas")
    }

    func clearCanvas() {
        displayMode = .canvas([])
        canvasImages = []
        commandManager?.clearCanvas()
    }

    func showText(_ text: String) {
        displayMode = .text(text)
        if let commandManager {
            commandManager.enterEmptyScreenPage()
            commandManager.sendEmptyScreenContent(content: text)
        }
        appendLog("Display -> Text (\(text.prefix(24)))")
    }

    func showTeleprompter(_ text: String) {
        displayMode = .teleprompter(text)
        if let commandManager {
            commandManager.enterTeleprompterPage()
            commandManager.sendTeleprompterContent(content: text)
        }
        appendLog("Display -> Teleprompter")
    }

    /// Replaces the entire 576x360 canvas, automatically chunking if the combined TLV exceeds the 190-byte BLE limit.
    func showCanvas(_ items: [VirtualCanvasItem], silent: Bool = false) {
        let nonEmpty = items.filter { !$0.text.isEmpty }
        displayMode = .canvas(nonEmpty)
        canvasImages = []

        if let commandManager {
            let totalBytes = Self.clearControlTlvBytes + nonEmpty.reduce(0) { $0 + $1.tlvByteSize }
            if totalBytes <= Self.maxCanvasPayloadBytes {
                commandManager.sendCanvas(elements: nonEmpty.map { $0.toSdkElement() })
            } else {
                // Split safely: clear first, then send element batches within 190 bytes
                commandManager.clearCanvas()
                for batch in Self.chunkCanvasItems(nonEmpty, limit: Self.maxCanvasPayloadBytes) {
                    commandManager.sendCanvasElements(elements: batch.map { $0.toSdkElement() })
                }
            }
        }

        if !silent {
            appendLog("Canvas full (\(nonEmpty.count) items)")
        }
    }

    /// Places a row-major grayscale image behind canvas text elements (ID 0...7).
    func sendCanvasImage(_ image: VirtualCanvasImage) {
        guard image.grayscale.count == Int(image.width) * Int(image.height),
              image.x >= 0, image.y >= 0,
              image.x + image.width <= Int32(Self.canvasWidth),
              image.y + image.height <= Int32(Self.canvasHeight) else {
            return
        }

        if let index = canvasImages.firstIndex(where: { $0.id == image.id }) {
            canvasImages[index] = image
        } else {
            canvasImages.append(image)
        }

        if let commandManager {
            let kotlinBytes = KotlinByteArray(size: Int32(image.grayscale.count))
            for i in 0..<image.grayscale.count {
                kotlinBytes.set(index: Int32(i), value: Int8(bitPattern: image.grayscale[i]))
            }
            commandManager.sendCanvasImage(
                id: image.id,
                x: image.x,
                y: image.y,
                width: image.width,
                height: image.height,
                grayscale: kotlinBytes
            )
        }
    }

    func removeCanvasImage(id: Int32) {
        canvasImages.removeAll { $0.id == id }
        commandManager?.removeCanvasImage(id: id)
    }

    func setRawPcmHandler(_ handler: (@Sendable (Data) -> Void)?) {
        rawPcmHandler.set(handler)
    }

    /// Partially updates only the given element IDs without clearing other elements (flicker-free).
    func updateCanvasElements(_ updates: [VirtualCanvasItem]) {
        guard !updates.isEmpty else { return }

        // Mirror locally
        var current: [VirtualCanvasItem]
        if case .canvas(let existing) = displayMode {
            current = existing
        } else {
            current = []
        }

        for item in updates {
            if let index = current.firstIndex(where: { $0.id == item.id }) {
                if item.text.isEmpty {
                    current.remove(at: index)
                } else {
                    current[index] = item
                }
            } else if !item.text.isEmpty {
                current.append(item)
            }
        }
        current.sort { $0.id < $1.id }
        displayMode = .canvas(current)

        if let commandManager {
            for batch in Self.chunkCanvasItems(updates, limit: Self.maxCanvasPayloadBytes) {
                commandManager.sendCanvasElements(elements: batch.map { $0.toSdkElement() })
            }
        }
    }

    private static func chunkCanvasItems(_ items: [VirtualCanvasItem], limit: Int) -> [[VirtualCanvasItem]] {
        var batches: [[VirtualCanvasItem]] = []
        var currentBatch: [VirtualCanvasItem] = []
        var currentBytes = 0

        for item in items {
            let size = item.tlvByteSize
            if !currentBatch.isEmpty && currentBytes + size > limit {
                batches.append(currentBatch)
                currentBatch = [item]
                currentBytes = size
            } else {
                currentBatch.append(item)
                currentBytes += size
            }
        }
        if !currentBatch.isEmpty {
            batches.append(currentBatch)
        }
        return batches
    }

    // MARK: - IMU & Mic

    func startImu() {
        guard let commandManager else {
            if !isImuStreaming {
                isImuStreaming = true
                appendLog("Mock IMU: ON")
            }
            return
        }
        guard !isImuStreaming else { return }

        imuObserver?.cancel()
        let obs = SdkFlowObserver(onValue: { [weak self] value in
            guard let imu = value as? CommandManagerImuData else { return }
            let sample = SaberaImuSample(
                timestampMs: imu.timestampMs,
                pitchDegrees: imu.pitchDegrees,
                yawDegrees: imu.yawDegrees,
                gyroXDps: imu.gyroXDps,
                gyroYDps: imu.gyroYDps,
                gyroZDps: imu.gyroZDps,
                accelXMilliG: imu.accelXMilliG,
                accelYMilliG: imu.accelYMilliG,
                accelZMilliG: imu.accelZMilliG
            )
            Task { @MainActor in
                self?.processImuSample(sample)
            }
        })
        imuObserver = obs
        obs.collect(commandManager.imuData)
        commandManager.startImuData()
        isImuStreaming = true
        appendLog("IMU started")
    }

    func stopImu() {
        if let commandManager {
            commandManager.stopImuData()
        }
        imuObserver?.cancel()
        imuObserver = nil
        if isImuStreaming {
            isImuStreaming = false
            appendLog("IMU stopped")
        }
    }

    func toggleImu() {
        if isImuStreaming {
            stopImu()
        } else {
            startImu()
        }
    }

    private func processImuSample(_ sample: SaberaImuSample) {
        latestPitch = sample.pitchDegrees
        latestYaw = sample.yawDegrees
        latestImuSample = sample
        onImuSample?(sample)
    }

    func startMic() {
        guard let commandManager else {
            if !isMicStreaming {
                isMicStreaming = true
                micLevel = 0.35
                appendLog("Mock Mic: ON")
            }
            return
        }
        guard !isMicStreaming else { return }

        micObserver?.cancel()
        // Mic audio (50 chunks/s) is handled on the SDK thread so a busy main thread never stalls the stream.
        let pcmHandler = rawPcmHandler
        let obs = SdkFlowObserver(deliverOnMain: false, onValue: { @Sendable [weak self] value in
            guard let pcm = value as? KotlinByteArray else { return }
            let (data, level) = SaberaService.extractPcm16(pcm)
            pcmHandler.call(data)
            Task { @MainActor in
                self?.micLevel = level
                self?.onMicPcmChunk?(data)
            }
        })
        micObserver = obs
        obs.collect(commandManager.micAudio)
        commandManager.startMicStreaming()
        isMicStreaming = true
        appendLog("Mic streaming started (16kHz PCM16)")
    }

    func stopMic() {
        if let commandManager {
            commandManager.stopMicStreaming()
        }
        micObserver?.cancel()
        micObserver = nil
        if isMicStreaming {
            isMicStreaming = false
            micLevel = 0
            appendLog("Mic stopped")
        }
    }

    func toggleMic() {
        if isMicStreaming {
            stopMic()
        } else {
            startMic()
        }
    }

    // MARK: - Mock Controls (for device-less testing & demo backup)

    func simulateGesture(_ gesture: SaberaGesture) {
        handleGesture(gesture, isMock: true)
    }

    func injectMockImu(pitch: Float, yaw: Float) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let sample = SaberaImuSample(
            timestampMs: nowMs,
            pitchDegrees: pitch,
            yawDegrees: yaw,
            gyroXDps: 0,
            gyroYDps: 0,
            gyroZDps: 0,
            accelXMilliG: 0,
            accelYMilliG: 0,
            accelZMilliG: 1000
        )
        processImuSample(sample)
    }

    // MARK: - Helpers

    func appendLog(_ message: String) {
        logs.insert(SaberaLogEntry(timestamp: Date(), message: message), at: 0)
        if logs.count > 50 {
            logs.removeLast()
        }
    }

    private nonisolated static func extractPcm16(_ bytes: KotlinByteArray) -> (Data, Float) {
        let count = Int(bytes.size)
        guard count >= 2 else { return (Data(), 0) }

        var raw = Data(count: count)
        var sumSquares: Float = 0
        let sampleCount = count / 2

        raw.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<count {
                base[i] = UInt8(bitPattern: bytes.get(index: Int32(i)))
            }
            for i in stride(from: 0, to: sampleCount * 2, by: 2) {
                let lo = UInt16(base[i])
                let hi = UInt16(base[i + 1])
                let sample = Int16(bitPattern: lo | (hi << 8))
                let normalized = Float(sample) / 32768.0
                sumSquares += normalized * normalized
            }
        }

        let rms = sqrt(sumSquares / Float(sampleCount))
        return (raw, min(1.0, rms * 4.0))
    }
}
