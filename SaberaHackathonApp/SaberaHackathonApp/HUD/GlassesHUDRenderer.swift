import Foundation

/// Renders Stage 0 Acoustic Fingerprint HUD layouts onto SABERA's 576x360 monochrome green canvas.
/// Throttles BLE partial updates in Idle mode and keeps all text packets safely under the 190-byte TLV limit.
@MainActor
final class GlassesHUDRenderer {
    private let sabera: SaberaService

    /// Toggle whether to send the 72x72 geometric icon bitmap via `sendCanvasImage` on detection.
    var enableIconBitmap = true

    private var lastIdleMeterSentAt: Date = .distantPast
    private var lastIdleMeterText: String = ""
    private var lastIdleHeaderText: String = ""
    private var isCurrentlyInIdleMode = false

    /// Minimum interval between partial level-bar updates in Idle mode (BLE bandwidth protection).
    private let idleMeterMinInterval: TimeInterval = 0.40

    init(sabera: SaberaService) {
        self.sabera = sabera
    }

    /// Draws the minimal, unobtrusive Idle HUD:
    /// - Top-left: `● READY (N)`
    /// - Bottom-right: mini level bar `[|||||     ]`
    func renderIdle(registeredSlotCount: Int, rmsLevel: Float, forceFull: Bool = false) {
        let header = "* READY (\(registeredSlotCount))"
        let meter = Self.miniLevelBar(rms: rmsLevel)
        let now = Date()

        if forceFull || !isCurrentlyInIdleMode {
            isCurrentlyInIdleMode = true
            lastIdleHeaderText = header
            lastIdleMeterText = meter
            lastIdleMeterSentAt = now

            sabera.showCanvas([
                VirtualCanvasItem(id: 0, x: 16, y: 14, width: 280, height: 44, text: header),
                VirtualCanvasItem(id: 1, x: 356, y: 304, width: 204, height: 40, text: meter)
            ], silent: true)
            return
        }

        var partialUpdates: [VirtualCanvasItem] = []

        if header != lastIdleHeaderText {
            lastIdleHeaderText = header
            partialUpdates.append(
                VirtualCanvasItem(id: 0, x: 16, y: 14, width: 280, height: 44, text: header)
            )
        }

        if meter != lastIdleMeterText && now.timeIntervalSince(lastIdleMeterSentAt) >= idleMeterMinInterval {
            lastIdleMeterText = meter
            lastIdleMeterSentAt = now
            partialUpdates.append(
                VirtualCanvasItem(id: 1, x: 356, y: 304, width: 204, height: 40, text: meter)
            )
        }

        if !partialUpdates.isEmpty {
            sabera.updateCanvasElements(partialUpdates)
        }
    }

    /// Draws the high-visibility Detected HUD:
    /// - Double-line border emphasis (top & bottom)
    /// - Geometric icon (72x72 bitmap or ASCII glyph)
    /// - Short label + MATCH gauge & %
    /// - Bottom `[TAP] OK` hint
    func renderDetected(event: DetectionEvent) {
        isCurrentlyInIdleMode = false
        lastIdleHeaderText = ""
        lastIdleMeterText = ""

        let safeLabel = Self.sanitizeLabel(event.label, maxBytes: 24)
        let percent = max(0, min(100, Int(round(event.confidence * 100))))
        let gauge = Self.matchGauge(confidence: event.confidence)
        let titleLine = enableIconBitmap
            ? "[!] \(safeLabel)"
            : "\(event.iconKind.asciiGlyph) \(safeLabel)"

        let textX: Int32 = enableIconBitmap ? 116 : 28
        let textWidth: Int32 = enableIconBitmap ? 440 : 520

        // Total TLV stays ~165 bytes (< 190-byte single-packet limit)
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 16, y: 12, width: 544, height: 38, text: "================================"),
            VirtualCanvasItem(id: 1, x: textX, y: 84, width: textWidth, height: 68, text: titleLine),
            VirtualCanvasItem(id: 2, x: textX, y: 172, width: textWidth, height: 56, text: "MATCH \(gauge) \(percent)%"),
            VirtualCanvasItem(id: 3, x: 16, y: 296, width: 544, height: 46, text: "========  [TAP] OK  ========")
        ], silent: true)

        if enableIconBitmap {
            let iconBitmap = Self.renderGeometricIcon(kind: event.iconKind, size: 72)
            sabera.sendCanvasImage(
                VirtualCanvasImage(
                    id: 0,
                    x: 24,
                    y: 96,
                    width: 72,
                    height: 72,
                    grayscale: iconBitmap
                )
            )
        }
    }

    /// Draws a temporary recording indicator on the glasses HUD while enrolling a slot.
    func renderRecording(slotLabel: String, progress: Double) {
        isCurrentlyInIdleMode = false
        let safeLabel = Self.sanitizeLabel(slotLabel, maxBytes: 18)
        let bars = max(0, min(10, Int(round(progress * 10))))
        let gauge = "[" + String(repeating: "#", count: bars) + String(repeating: "-", count: 10 - bars) + "]"
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 16, y: 24, width: 544, height: 48, text: "[REC] \(safeLabel)"),
            VirtualCanvasItem(id: 1, x: 16, y: 140, width: 544, height: 64, text: "CAPTURING \(gauge)")
        ], silent: true)
    }

    // MARK: - Formatting & Geometric Icon Rasterizer

    static func miniLevelBar(rms: Float) -> String {
        // Map RMS (0.0 ... 0.25) to 0...8 bars
        let normalized = max(0, min(1, rms / 0.22))
        let filled = Int(round(normalized * 8))
        return "[" + String(repeating: "|", count: filled) + String(repeating: " ", count: 8 - filled) + "]"
    }

    static func matchGauge(confidence: Float) -> String {
        let clamped = max(0, min(1, confidence))
        let filled = Int(round(clamped * 10))
        return "[" + String(repeating: "#", count: filled) + String(repeating: "-", count: 10 - filled) + "]"
    }

    static func sanitizeLabel(_ raw: String, maxBytes: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "SOUND" }
        var result = ""
        var byteCount = 0
        for ch in trimmed {
            let len = String(ch).utf8.count
            if byteCount + len > maxBytes { break }
            result.append(ch)
            byteCount += len
        }
        return result.isEmpty ? "SOUND" : result
    }

    /// Generates a crisp 1-byte-per-pixel grayscale bitmap (0 or 255) optimized for SABERA 3-bit RLE compression.
    static func renderGeometricIcon(kind: SoundIconKind, size: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size)
        let center = Double(size - 1) * 0.5

        func setPixel(_ x: Int, _ y: Int) {
            guard x >= 0, x < size, y >= 0, y < size else { return }
            pixels[y * size + x] = 255
        }

        switch kind {
        case .circle:
            // Concentric double ring + center dot
            let outerR = Double(size) * 0.44
            let innerR = Double(size) * 0.28
            let dotR = Double(size) * 0.09
            for y in 0..<size {
                for x in 0..<size {
                    let dx = Double(x) - center
                    let dy = Double(y) - center
                    let dist = sqrt(dx * dx + dy * dy)
                    if abs(dist - outerR) <= 2.2 || abs(dist - innerR) <= 1.8 || dist <= dotR {
                        setPixel(x, y)
                    }
                }
            }

        case .triangle:
            // Alert triangle outline + inner exclamation mark
            let topY = 6
            let bottomY = size - 7
            let halfBase = Double(size - 12) * 0.5
            for y in topY...bottomY {
                let t = Double(y - topY) / Double(max(1, bottomY - topY))
                let leftX = Int(round(center - halfBase * t))
                let rightX = Int(round(center + halfBase * t))
                for dx in -2...2 {
                    setPixel(leftX + dx, y)
                    setPixel(rightX + dx, y)
                }
                if y >= bottomY - 3 {
                    for x in leftX...rightX {
                        setPixel(x, y)
                    }
                }
            }
            // Exclamation stem & dot
            let cx = Int(round(center))
            for y in (size * 36 / 100)...(size * 64 / 100) {
                for dx in -2...2 { setPixel(cx + dx, y) }
            }
            for y in (size * 72 / 100)...(size * 79 / 100) {
                for dx in -2...2 { setPixel(cx + dx, y) }
            }

        case .doubleFrame:
            // High-emphasis nested double square frame
            let m1 = 3
            let m2 = 12
            for i in 0..<size {
                // Outer frame (thickness 3)
                if i >= m1 && i < size - m1 {
                    for t in 0..<3 {
                        setPixel(i, m1 + t)
                        setPixel(i, size - 1 - m1 - t)
                        setPixel(m1 + t, i)
                        setPixel(size - 1 - m1 - t, i)
                    }
                }
                // Inner frame (thickness 2)
                if i >= m2 && i < size - m2 {
                    for t in 0..<2 {
                        setPixel(i, m2 + t)
                        setPixel(i, size - 1 - m2 - t)
                        setPixel(m2 + t, i)
                        setPixel(size - 1 - m2 - t, i)
                    }
                }
            }
            // Center diamond highlight
            let r = 8
            let c = size / 2
            for dy in -r...r {
                for dx in -r...r where abs(dx) + abs(dy) <= r {
                    setPixel(c + dx, c + dy)
                }
            }
        }

        return pixels
    }
}
