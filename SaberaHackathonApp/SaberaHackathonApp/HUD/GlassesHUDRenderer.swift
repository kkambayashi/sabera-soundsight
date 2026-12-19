import Foundation

/// Renders smartphone-notification-style Acoustic Fingerprint HUD layouts onto SABERA's
/// 576x360 monochrome green canvas.
/// Throttles BLE partial updates in Idle mode and keeps all text packets safely under the 190-byte TLV limit.
@MainActor
final class GlassesHUDRenderer {
    private let sabera: SaberaService

    /// Toggle whether to send the 72x72 notification pictogram bitmap via `sendCanvasImage` on detection.
    var enableIconBitmap = true

    private var lastIdleMeterSentAt: Date = .distantPast
    private var lastIdleSnrSentAt: Date = .distantPast
    private var lastIdleMeterText: String = ""
    private var lastIdleHeaderText: String = ""
    private var lastIdleSnrText: String = ""
    private var isCurrentlyInIdleMode = false

    /// Minimum intervals between partial BLE updates in Idle mode (DESIGN.md spec).
    private let idleMeterMinInterval: TimeInterval = 0.40
    private let idleSnrMinInterval: TimeInterval = 1.00

    init(sabera: SaberaService) {
        self.sabera = sabera
    }

    /// Draws the minimal, unobtrusive Idle HUD (center remains clear):
    /// - Top-left     [id=0]: `● 待機中 (N)`
    /// - Top-right    [id=2]: `SNR +12dB` (Stage 1, updated only on value change >= 1.0s)
    /// - Bottom-right [id=1]: mini level bar `[|||||   ]` (updated >= 0.4s)
    func renderIdle(
        registeredSlotCount: Int,
        rmsLevel: Float,
        snrDb: Float? = nil,
        forceFull: Bool = false
    ) {
        let header = "● 待機中 (\(registeredSlotCount))"
        let meter = Self.miniLevelBar(rms: rmsLevel)
        let snrText = snrDb.map { Self.formatSnr($0) } ?? ""
        let now = Date()

        if forceFull || !isCurrentlyInIdleMode {
            pendingIconTask?.cancel()
            isCurrentlyInIdleMode = true
            lastIdleHeaderText = header
            lastIdleMeterText = meter
            lastIdleSnrText = snrText
            lastIdleMeterSentAt = now
            lastIdleSnrSentAt = now

            var elements: [VirtualCanvasItem] = [
                VirtualCanvasItem(id: 0, x: 16, y: 14, width: 280, height: 44, text: header),
                VirtualCanvasItem(id: 1, x: 356, y: 304, width: 204, height: 40, text: meter)
            ]
            if !snrText.isEmpty {
                elements.append(
                    VirtualCanvasItem(id: 2, x: 352, y: 14, width: 208, height: 44, text: snrText)
                )
            }
            // Total TLV stays ~76 bytes (< 185B single-packet limit)
            sabera.showCanvas(elements, silent: true)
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

        if snrText != lastIdleSnrText && (snrText.isEmpty || now.timeIntervalSince(lastIdleSnrSentAt) >= idleSnrMinInterval) {
            lastIdleSnrText = snrText
            lastIdleSnrSentAt = now
            partialUpdates.append(
                VirtualCanvasItem(id: 2, x: 352, y: 14, width: 208, height: 44, text: snrText)
            )
        }

        if !partialUpdates.isEmpty {
            sabera.updateCanvasElements(partialUpdates)
        }
    }

    private var pendingIconTask: Task<Void, Never>?

    /// Draws a smartphone-notification-style Detected HUD:
    /// - Left (72x72 bitmap): rounded-tile notification pictogram (bell / phone / timer / voice)
    /// - Right top    [id=0]: `通知 ・ たった今  84%`
    /// - Right middle [id=1]: Slot title (e.g. `インターホン`)
    /// - Right lower  [id=2]: 1-line subtitle (e.g. `玄関チャイムを検知`)
    /// - Bottom       [id=3]: `[タップ] OK  [2回] 誤検知` (or `[タップ] 確認して閉じる`)
    ///
    /// Worst-case total TLV stays <= 164 bytes (< 185B single-packet BLE limit) for instant display.
    func renderDetected(event: DetectionEvent, showNegativeHint: Bool = true) {
        pendingIconTask?.cancel()
        isCurrentlyInIdleMode = false
        lastIdleHeaderText = ""
        lastIdleMeterText = ""
        lastIdleSnrText = ""

        let safeLabel = Self.sanitizeLabel(event.label, maxBytes: 24)
        let percent = max(0, min(100, Int(round(event.confidence * 100))))
        let headerLine = "通知 ・ たった今  \(percent)%"
        let titleLine = enableIconBitmap
            ? safeLabel
            : "\(event.iconKind.asciiGlyph) \(safeLabel)"
        let subtitleLine = event.iconKind.notificationSubtitle
        let footerLine = showNegativeHint
            ? "[タップ] OK  [2回] 誤検知"
            : "[タップ] 確認して閉じる"

        let textX: Int32 = enableIconBitmap ? 118 : 28
        let textWidth: Int32 = enableIconBitmap ? 434 : 520

        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: textX, y: 42, width: textWidth, height: 42, text: headerLine),
            VirtualCanvasItem(id: 1, x: textX, y: 98, width: textWidth, height: 56, text: titleLine),
            VirtualCanvasItem(id: 2, x: textX, y: 164, width: textWidth, height: 46, text: subtitleLine),
            VirtualCanvasItem(id: 3, x: 24, y: 288, width: 528, height: 46, text: footerLine)
        ], silent: true)

        if enableIconBitmap {
            let iconKind = event.iconKind
            let saberaService = sabera
            // Slight delay so the text alert renders immediately even while BLE mic streaming is active
            pendingIconTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                let iconBitmap = Self.renderNotificationIcon(kind: iconKind, size: 72)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(
                        id: 0,
                        x: 24,
                        y: 72,
                        width: 72,
                        height: 72,
                        grayscale: iconBitmap
                    )
                )
            }
        }
    }

    /// Draws a temporary recording indicator on the glasses HUD while enrolling a slot.
    func renderRecording(slotLabel: String, progress: Double) {
        pendingIconTask?.cancel()
        isCurrentlyInIdleMode = false
        let safeLabel = Self.sanitizeLabel(slotLabel, maxBytes: 18)
        let bars = max(0, min(10, Int(round(progress * 10))))
        let gauge = "[" + String(repeating: "#", count: bars) + String(repeating: "-", count: 10 - bars) + "]"
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 84, width: 528, height: 48, text: "● 録音中: \(safeLabel)"),
            VirtualCanvasItem(id: 1, x: 24, y: 158, width: 528, height: 56, text: "音を鳴らしてください \(gauge)")
        ], silent: true)
    }

    /// Draws a temporary noise-floor calibration indicator on the glasses HUD (Stage 1).
    func renderCalibratingNoise(progress: Double) {
        pendingIconTask?.cancel()
        isCurrentlyInIdleMode = false
        let bars = max(0, min(10, Int(round(progress * 10))))
        let gauge = "[" + String(repeating: "#", count: bars) + String(repeating: "-", count: 10 - bars) + "]"
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 84, width: 528, height: 48, text: "● 周囲ノイズ計測中"),
            VirtualCanvasItem(id: 1, x: 24, y: 158, width: 528, height: 56, text: "\(gauge)")
        ], silent: true)
    }

    /// Draws a brief confirmation on the glasses HUD when a false alarm is learned as negative (Stage 2).
    func renderNegativeLearned(totalNegativeCount: Int) {
        pendingIconTask?.cancel()
        isCurrentlyInIdleMode = false
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 92, width: 528, height: 52, text: "○ 誤検知を学習しました"),
            VirtualCanvasItem(id: 1, x: 24, y: 170, width: 528, height: 48, text: "除外パターン: \(totalNegativeCount)件")
        ], silent: true)
    }

    /// Tells the wearer a double-tapped detection was not learned because it sounds like an enrolled sound (Stage 2).
    func renderNegativeRejected(similarSlotLabel: String) {
        pendingIconTask?.cancel()
        isCurrentlyInIdleMode = false
        let safeLabel = Self.sanitizeLabel(similarSlotLabel, maxBytes: 24)
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 92, width: 528, height: 52, text: "! 学習をスキップ"),
            VirtualCanvasItem(id: 1, x: 24, y: 170, width: 528, height: 48, text: "\(safeLabel) と同じ音です")
        ], silent: true)
    }

    // MARK: - Formatting & 72x72 Notification Pictogram Rasterizer

    static func formatSnr(_ snrDb: Float) -> String {
        let rounded = Int(round(snrDb))
        let sign = rounded >= 0 ? "+" : ""
        return "SNR \(sign)\(rounded)dB"
    }

    static func miniLevelBar(rms: Float) -> String {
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
        guard !trimmed.isEmpty else { return "通知音" }
        var result = ""
        var byteCount = 0
        for ch in trimmed {
            let len = String(ch).utf8.count
            if byteCount + len > maxBytes { break }
            result.append(ch)
            byteCount += len
        }
        return result.isEmpty ? "通知音" : result
    }

    /// Generates a crisp 1-byte-per-pixel grayscale notification pictogram (0 or 255),
    /// framed in a smartphone-notification-style rounded tile and optimized for SABERA 3-bit RLE compression.
    static func renderNotificationIcon(kind: SoundIconKind, size: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size)
        let s = Double(size)

        func setPixel(_ x: Int, _ y: Int, value: UInt8 = 255) {
            guard x >= 0, x < size, y >= 0, y < size else { return }
            pixels[y * size + x] = value
        }

        func fillCircle(cx: Double, cy: Double, radius: Double, value: UInt8 = 255) {
            let r2 = radius * radius
            let minX = max(0, Int(floor(cx - radius)))
            let maxX = min(size - 1, Int(ceil(cx + radius)))
            let minY = max(0, Int(floor(cy - radius)))
            let maxY = min(size - 1, Int(ceil(cy + radius)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = Double(x) - cx
                    let dy = Double(y) - cy
                    if dx * dx + dy * dy <= r2 {
                        setPixel(x, y, value: value)
                    }
                }
            }
        }

        func strokeCircle(cx: Double, cy: Double, radius: Double, thickness: Double) {
            let halfT = thickness * 0.5
            let minX = max(0, Int(floor(cx - radius - halfT)))
            let maxX = min(size - 1, Int(ceil(cx + radius + halfT)))
            let minY = max(0, Int(floor(cy - radius - halfT)))
            let maxY = min(size - 1, Int(ceil(cy + radius + halfT)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = Double(x) - cx
                    let dy = Double(y) - cy
                    let dist = sqrt(dx * dx + dy * dy)
                    if abs(dist - radius) <= halfT {
                        setPixel(x, y)
                    }
                }
            }
        }

        func strokeArc(
            cx: Double,
            cy: Double,
            radius: Double,
            thickness: Double,
            startAngleDeg: Double,
            endAngleDeg: Double
        ) {
            let halfT = thickness * 0.5
            let minX = max(0, Int(floor(cx - radius - halfT)))
            let maxX = min(size - 1, Int(ceil(cx + radius + halfT)))
            let minY = max(0, Int(floor(cy - radius - halfT)))
            let maxY = min(size - 1, Int(ceil(cy + radius + halfT)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = Double(x) - cx
                    let dy = Double(y) - cy
                    let dist = sqrt(dx * dx + dy * dy)
                    guard abs(dist - radius) <= halfT else { continue }
                    let deg = atan2(dy, dx) * 180.0 / .pi
                    if deg >= startAngleDeg && deg <= endAngleDeg {
                        setPixel(x, y)
                    }
                }
            }
        }

        func fillRect(x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8 = 255) {
            guard x0 <= x1, y0 <= y1 else { return }
            for y in max(0, y0)...min(size - 1, y1) {
                for x in max(0, x0)...min(size - 1, x1) {
                    setPixel(x, y, value: value)
                }
            }
        }

        func drawLine(x0: Double, y0: Double, x1: Double, y1: Double, thickness: Double) {
            let steps = max(1, Int(ceil(hypot(x1 - x0, y1 - y0) * 2.0)))
            let radius = thickness * 0.5
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                fillCircle(cx: x0 + (x1 - x0) * t, cy: y0 + (y1 - y0) * t, radius: radius)
            }
        }

        func strokeRoundedRect(inset: Double, cornerRadius: Double, thickness: Double) {
            let minCoord = inset
            let maxCoord = s - 1.0 - inset
            let halfT = thickness * 0.5
            let innerMin = minCoord + cornerRadius
            let innerMax = maxCoord - cornerRadius
            for y in 0..<size {
                for x in 0..<size {
                    let px = Double(x)
                    let py = Double(y)
                    let clampedX = min(max(px, innerMin), innerMax)
                    let clampedY = min(max(py, innerMin), innerMax)
                    let dx = px - clampedX
                    let dy = py - clampedY
                    let signedDist: Double
                    if dx != 0 || dy != 0 {
                        signedDist = sqrt(dx * dx + dy * dy) - cornerRadius
                    } else {
                        let dLeft = px - minCoord
                        let dRight = maxCoord - px
                        let dTop = py - minCoord
                        let dBottom = maxCoord - py
                        signedDist = -min(min(dLeft, dRight), min(dTop, dBottom))
                    }
                    if abs(signedDist) <= halfT {
                        setPixel(x, y)
                    }
                }
            }
        }

        // Outer smartphone-notification rounded tile border
        strokeRoundedRect(inset: 2.0, cornerRadius: s * 0.20, thickness: 2.4)

        let cx = (s - 1.0) * 0.5

        switch kind {
        case .doorbell:
            // Classic bell silhouette + ringing sound-wave arcs
            // Top loop
            fillCircle(cx: cx, cy: s * 0.20, radius: s * 0.045)
            // Bell dome (upper semicircle)
            fillCircle(cx: cx, cy: s * 0.37, radius: s * 0.17)
            // Bell flared body (trapezoid from y=0.37 to y=0.63)
            let topY = Int(round(s * 0.37))
            let botY = Int(round(s * 0.63))
            for y in topY...botY {
                let t = Double(y - topY) / Double(max(1, botY - topY))
                let halfW = s * (0.17 + 0.08 * t * t)
                fillRect(x0: Int(round(cx - halfW)), y0: y, x1: Int(round(cx + halfW)), y1: y)
            }
            // Bell bottom rim bar
            fillRect(
                x0: Int(round(cx - s * 0.27)),
                y0: Int(round(s * 0.62)),
                x1: Int(round(cx + s * 0.27)),
                y1: Int(round(s * 0.68))
            )
            // Clapper
            fillCircle(cx: cx, cy: s * 0.74, radius: s * 0.065)
            // Ringing wave arcs on left & right
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.29, thickness: 2.6, startAngleDeg: -38, endAngleDeg: 18)
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.29, thickness: 2.6, startAngleDeg: 162, endAngleDeg: 180)
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.29, thickness: 2.6, startAngleDeg: -180, endAngleDeg: -142)

        case .notification:
            // Smartphone silhouette with notification badge dot & message lines
            let px0 = Int(round(s * 0.27))
            let px1 = Int(round(s * 0.66))
            let py0 = Int(round(s * 0.17))
            let py1 = Int(round(s * 0.83))
            // Phone outer outline (3px thick)
            fillRect(x0: px0, y0: py0, x1: px1, y1: py0 + 2)
            fillRect(x0: px0, y0: py1 - 2, x1: px1, y1: py1)
            fillRect(x0: px0, y0: py0, x1: px0 + 2, y1: py1)
            fillRect(x0: px1 - 2, y0: py0, x1: px1, y1: py1)
            // Top speaker notch & bottom home bar
            fillRect(x0: Int(round(s * 0.41)), y0: py0 + 5, x1: Int(round(s * 0.52)), y1: py0 + 6)
            fillRect(x0: Int(round(s * 0.40)), y0: py1 - 7, x1: Int(round(s * 0.53)), y1: py1 - 5)
            // Notification message bars inside phone screen
            fillRect(x0: px0 + 6, y0: Int(round(s * 0.39)), x1: px1 - 8, y1: Int(round(s * 0.44)))
            fillRect(x0: px0 + 6, y0: Int(round(s * 0.50)), x1: px1 - 12, y1: Int(round(s * 0.55)))
            // Prominent circular notification badge at top-right corner of phone
            fillCircle(cx: s * 0.68, cy: s * 0.24, radius: s * 0.125, value: 0) // clean cutout halo
            fillCircle(cx: s * 0.68, cy: s * 0.24, radius: s * 0.095, value: 255)

        case .timer:
            // Stopwatch / kitchen timer icon
            let clockCy = s * 0.54
            let clockR = s * 0.27
            strokeCircle(cx: cx, cy: clockCy, radius: clockR, thickness: 3.4)
            // Top crown bar & stem
            fillRect(
                x0: Int(round(cx - s * 0.09)),
                y0: Int(round(s * 0.15)),
                x1: Int(round(cx + s * 0.09)),
                y1: Int(round(s * 0.20))
            )
            fillRect(
                x0: Int(round(cx - s * 0.03)),
                y0: Int(round(s * 0.19)),
                x1: Int(round(cx + s * 0.03)),
                y1: Int(round(clockCy - clockR + 1))
            )
            // Side pusher button at top-right
            drawLine(x0: cx + s * 0.19, y0: clockCy - s * 0.19, x1: cx + s * 0.25, y1: clockCy - s * 0.25, thickness: 4.0)
            // Clock hands (12 o'clock & ~2:30) + center pivot
            drawLine(x0: cx, y0: clockCy, x1: cx, y1: clockCy - s * 0.16, thickness: 3.4)
            drawLine(x0: cx, y0: clockCy, x1: cx + s * 0.13, y1: clockCy - s * 0.04, thickness: 3.2)
            fillCircle(cx: cx, cy: clockCy, radius: s * 0.045)

        case .voiceCall:
            // Person silhouette on left + radiating voice waves on right
            let headCx = s * 0.35
            let headCy = s * 0.35
            fillCircle(cx: headCx, cy: headCy, radius: s * 0.115)
            // Rounded shoulders
            let shCy = s * 0.72
            let shR = s * 0.20
            for y in Int(round(s * 0.52))...Int(round(s * 0.76)) {
                for x in Int(round(headCx - shR))...Int(round(headCx + shR)) {
                    let dx = Double(x) - headCx
                    let dy = Double(y) - shCy
                    if dx * dx + dy * dy <= shR * shR {
                        setPixel(x, y)
                    }
                }
            }
            // Two bold sound wave arcs radiating to the right
            strokeArc(cx: s * 0.44, cy: s * 0.41, radius: s * 0.17, thickness: 3.0, startAngleDeg: -42, endAngleDeg: 42)
            strokeArc(cx: s * 0.44, cy: s * 0.41, radius: s * 0.29, thickness: 3.0, startAngleDeg: -45, endAngleDeg: 45)

        case .generic:
            // Sound waveform bars for any other enrolled sound
            let heights: [Double] = [0.16, 0.30, 0.46, 0.30, 0.20, 0.38, 0.22]
            let barHalfWidth = s * 0.028
            let step = s * 0.085
            let startX = cx - step * Double(heights.count - 1) / 2
            for (i, h) in heights.enumerated() {
                let bx = startX + step * Double(i)
                fillRect(
                    x0: Int(round(bx - barHalfWidth)),
                    y0: Int(round(s * 0.5 - s * h / 2)),
                    x1: Int(round(bx + barHalfWidth)),
                    y1: Int(round(s * 0.5 + s * h / 2))
                )
            }
        }

        return pixels
    }
}
