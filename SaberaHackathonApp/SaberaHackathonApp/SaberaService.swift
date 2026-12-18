import Foundation
import Observation
import SaberaAppSDK

final class IOSPlatformContext: PlatformContext {}

struct VirtualCanvasItem: Identifiable, Equatable {
    let id: Int32
    let x: Int32
    let y: Int32
    let width: Int32
    let height: Int32
    let text: String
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
    private(set) var micLevel: Float = 0
    private(set) var lastGesture: String = "-"

    // Virtual HUD Mirror (works both in Mock mode and as live Presentation Mirror!)
    private(set) var displayMode: VirtualDisplayMode = .home
    private(set) var logs: [SaberaLogEntry] = []

    // Custom hook so your hackathon app logic can react to gestures
    var onGesture: ((String) -> Void)?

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
        } else {
            appendLog("Disconnected (switched to Mock HUD)")
        }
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

    // MARK: - Device Observers

    private func startDeviceObservers() {
        guard let commandManager else { return }

        let gestureObs = SdkFlowObserver(onValue: { [weak self] value in
            guard let gesture = value as? GestureType else { return }
            Task { @MainActor in
                self?.handleGesture(gesture.name)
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

    private func handleGesture(_ name: String) {
        lastGesture = name
        appendLog("Gesture: \(name)")
        onGesture?(name)
    }

    // MARK: - Display Commands

    func returnHome() {
        displayMode = .home
        if let commandManager {
            commandManager.enterHomePage()
        }
        appendLog("Display -> Home")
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

    func showCanvas(_ items: [VirtualCanvasItem]) {
        displayMode = .canvas(items)
        if let commandManager {
            let elements = items.map {
                CommandManagerCanvasElement(
                    id: $0.id,
                    x: $0.x,
                    y: $0.y,
                    width: $0.width,
                    height: $0.height,
                    text: $0.text
                )
            }
            commandManager.sendCanvas(elements: elements)
        }
        appendLog("Display -> Canvas (\(items.count) elements)")
    }

    // MARK: - IMU & Mic

    func toggleImu() {
        guard let commandManager else {
            isImuStreaming.toggle()
            appendLog("Mock IMU: \(isImuStreaming ? "ON" : "OFF")")
            return
        }
        if isImuStreaming {
            commandManager.stopImuData()
            imuObserver?.cancel()
            imuObserver = nil
            isImuStreaming = false
            appendLog("IMU stopped")
        } else {
            let obs = SdkFlowObserver(onValue: { [weak self] value in
                guard let imu = value as? CommandManagerImuData else { return }
                Task { @MainActor in
                    self?.latestPitch = imu.pitchDegrees
                    self?.latestYaw = imu.yawDegrees
                }
            })
            imuObserver = obs
            obs.collect(commandManager.imuData)
            commandManager.startImuData()
            isImuStreaming = true
            appendLog("IMU started")
        }
    }

    func toggleMic() {
        guard let commandManager else {
            isMicStreaming.toggle()
            micLevel = isMicStreaming ? 0.35 : 0
            appendLog("Mock Mic: \(isMicStreaming ? "ON" : "OFF")")
            return
        }
        if isMicStreaming {
            commandManager.stopMicStreaming()
            micObserver?.cancel()
            micObserver = nil
            isMicStreaming = false
            micLevel = 0
            appendLog("Mic stopped")
        } else {
            let obs = SdkFlowObserver(onValue: { [weak self] value in
                guard let pcm = value as? KotlinByteArray else { return }
                let level = Self.computePcm16Level(pcm)
                Task { @MainActor in
                    self?.micLevel = level
                }
            })
            micObserver = obs
            obs.collect(commandManager.micAudio)
            commandManager.startMicStreaming()
            isMicStreaming = true
            appendLog("Mic streaming started (16kHz PCM16)")
        }
    }

    // MARK: - Mock Controls (for pre-hackathon testing without hardware)

    func simulateGesture(_ name: String) {
        handleGesture("\(name) [MOCK]")
    }

    func setMockImu(pitch: Float, yaw: Float) {
        latestPitch = pitch
        latestYaw = yaw
    }

    // MARK: - Helpers

    private func appendLog(_ message: String) {
        logs.insert(SaberaLogEntry(timestamp: Date(), message: message), at: 0)
        if logs.count > 40 {
            logs.removeLast()
        }
    }

    private nonisolated static func computePcm16Level(_ bytes: KotlinByteArray) -> Float {
        let count = Int(bytes.size)
        guard count >= 2 else { return 0 }
        let sampleCount = count / 2
        var sumSquares: Float = 0
        for i in stride(from: 0, to: sampleCount * 2, by: 2) {
            let lo = UInt16(bitPattern: Int16(bytes.get(index: Int32(i)))) & 0xFF
            let hi = UInt16(bitPattern: Int16(bytes.get(index: Int32(i + 1)))) & 0xFF
            let sample = Int16(bitPattern: lo | (hi << 8))
            let normalized = Float(sample) / 32768.0
            sumSquares += normalized * normalized
        }
        let rms = sqrt(sumSquares / Float(sampleCount))
        return min(1.0, rms * 4.0)
    }
}
