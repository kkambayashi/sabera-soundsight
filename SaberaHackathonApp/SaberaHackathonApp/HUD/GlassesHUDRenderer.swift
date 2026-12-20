import Foundation

/// Renders sleek, 8-level grayscale smart-glasses HUD layouts onto SABERA's
/// 576x360 right-eye monochrome green waveguide canvas.
///
/// - Keeps every text packet strictly under the 190-byte TLV single-packet limit for instant display.
/// - Uses SABERA's 3-bit (8-level) grayscale bitmaps for translucent glassmorphic icon tiles,
///   pill progress bars, and tapered luminous dividers (all tiny RLE payloads).
/// - Uses only ASCII and JIS X 0208 characters so nothing ever renders as missing glyphs on device.
@MainActor
final class GlassesHUDRenderer {
    private let sabera: SaberaService

    /// Toggle whether to send 8-level grayscale graphic elements (icon tile, progress bar, accent lines).
    var enableIconBitmap = true

    private var lastIdleMeterSentAt: Date = .distantPast
    private var lastIdleSnrSentAt: Date = .distantPast
    private var lastIdleMeterText: String = ""
    private var lastIdleHeaderText: String = ""
    private var lastIdleSnrText: String = ""
    private var isCurrentlyInIdleMode = false
    private var isIdleDisplayHidden = false

    /// Minimum intervals between partial BLE updates in Idle mode (DESIGN.md spec).
    private let idleMeterMinInterval: TimeInterval = 0.40
    private let idleSnrMinInterval: TimeInterval = 1.00

    private var pendingGraphicsTask: Task<Void, Never>?

    // SABERA 3-bit grayscale quantization (`value >> 5` -> 0...7)
    private nonisolated static let shadeDim: UInt8 = 40       // level 1: subtle translucent glass fill
    private nonisolated static let shadeSoft: UInt8 = 76      // level 2: gentle fade
    private nonisolated static let shadeMid: UInt8 = 112      // level 3: hairline divider / bar rim
    private nonisolated static let shadeBorder: UInt8 = 148   // level 4: crisp card outline
    private nonisolated static let shadeBright: UInt8 = 184   // level 5: glowing edge
    private nonisolated static let shadeHighlight: UInt8 = 216 // level 6: top bevel highlight
    private nonisolated static let shadeFull: UInt8 = 255     // level 7: peak phosphor green

    init(sabera: SaberaService) {
        self.sabera = sabera
    }

    /// Draws the ultra-minimal, peripheral Idle HUD (center field of view stays 100% clear):
    /// - Top-left     [id=0]: `● 待機中 ・ N音` (or `○ 待機中 ・ 未登録`) + subtle 160x2 tapered underline
    /// - Top-right    [id=2]: `SNR +12dB` (Stage 1, updated only on change >= 1.0s)
    /// - Bottom-right [id=1]: clean minimal level bars `||||....` (updated >= 0.4s)
    func renderIdle(
        registeredSlotCount: Int,
        rmsLevel: Float,
        snrDb: Float? = nil,
        hideDisplay: Bool = false,
        forceFull: Bool = false
    ) {
        if hideDisplay {
            if forceFull || !isCurrentlyInIdleMode || !isIdleDisplayHidden {
                pendingGraphicsTask?.cancel()
                isCurrentlyInIdleMode = true
                isIdleDisplayHidden = true
                lastIdleHeaderText = ""
                lastIdleMeterText = ""
                lastIdleSnrText = ""
                sabera.clearCanvas()
            }
            return
        }

        let header = registeredSlotCount > 0
            ? "● 待機中 ・ \(registeredSlotCount)音"
            : "○ 待機中 ・ 未登録"
        let meter = Self.miniLevelBar(rms: rmsLevel)
        let snrText = snrDb.map { Self.formatSnr($0) } ?? ""
        let now = Date()

        if forceFull || !isCurrentlyInIdleMode || isIdleDisplayHidden {
            pendingGraphicsTask?.cancel()
            isCurrentlyInIdleMode = true
            isIdleDisplayHidden = false
            lastIdleHeaderText = header
            lastIdleMeterText = meter
            lastIdleSnrText = snrText
            lastIdleMeterSentAt = now
            lastIdleSnrSentAt = now

            var elements: [VirtualCanvasItem] = [
                VirtualCanvasItem(id: 0, x: 20, y: 16, width: 300, height: 42, text: header),
                VirtualCanvasItem(id: 1, x: 384, y: 306, width: 172, height: 38, text: meter)
            ]
            if !snrText.isEmpty {
                elements.append(
                    VirtualCanvasItem(id: 2, x: 356, y: 16, width: 200, height: 42, text: snrText)
                )
            }
            // Total TLV stays ~86 bytes (< 185B single-packet limit)
            sabera.showCanvas(elements, silent: true)

            if enableIconBitmap {
                let saberaService = sabera
                pendingGraphicsTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    let underline = Self.renderTaperedUnderline(width: 176, height: 2)
                    saberaService.sendCanvasImage(
                        VirtualCanvasImage(
                            id: 0,
                            x: 20,
                            y: 62,
                            width: 176,
                            height: 2,
                            grayscale: underline
                        )
                    )
                }
            }
            return
        }

        var partialUpdates: [VirtualCanvasItem] = []

        if header != lastIdleHeaderText {
            lastIdleHeaderText = header
            partialUpdates.append(
                VirtualCanvasItem(id: 0, x: 20, y: 16, width: 300, height: 42, text: header)
            )
        }

        if meter != lastIdleMeterText && now.timeIntervalSince(lastIdleMeterSentAt) >= idleMeterMinInterval {
            lastIdleMeterText = meter
            lastIdleMeterSentAt = now
            partialUpdates.append(
                VirtualCanvasItem(id: 1, x: 384, y: 306, width: 172, height: 38, text: meter)
            )
        }

        if snrText != lastIdleSnrText && (snrText.isEmpty || now.timeIntervalSince(lastIdleSnrSentAt) >= idleSnrMinInterval) {
            lastIdleSnrText = snrText
            lastIdleSnrSentAt = now
            partialUpdates.append(
                VirtualCanvasItem(id: 2, x: 356, y: 16, width: 200, height: 42, text: snrText)
            )
        }

        if !partialUpdates.isEmpty {
            sabera.updateCanvasElements(partialUpdates)
        }
    }

    /// Draws a refined smartphone-notification-style Detected HUD with 8-level grayscale accents:
    /// - Top      [Image 2]: 528x6 tapered luminous header accent bar
    /// - Left     [Image 0]: 84x84 glassmorphic rounded icon tile with high-contrast pictogram
    /// - Right    [Text 0]:  `通知 ・ たった今  84%`
    /// - Right    [Text 1]:  Slot title (e.g. `インターホン`)
    /// - Right    [Text 2]:  1-line subtitle (e.g. `玄関チャイムを検知`)
    /// - Right    [Image 1]: 408x14 pill-shaped confidence progress bar
    /// - Divider  [Image 3]: 528x2 soft hairline separator
    /// - Footer   [Text 3]:  `[タップ] 閉じる  [2回] 誤検知` (or `[タップ] 確認して閉じる`)
    ///
    /// Worst-case text TLV stays <= 167 bytes (< 185B single-packet BLE limit) for instant flash.
    func renderDetected(event: DetectionEvent, showNegativeHint: Bool = true) {
        pendingGraphicsTask?.cancel()
        isCurrentlyInIdleMode = false
        isIdleDisplayHidden = false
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
            ? "[タップ] 閉じる  [2回] 誤検知"
            : "[タップ] 確認して閉じる"

        let textX: Int32 = enableIconBitmap ? 132 : 28
        let textWidth: Int32 = enableIconBitmap ? 420 : 520

        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: textX, y: 48, width: textWidth, height: 38, text: headerLine),
            VirtualCanvasItem(id: 1, x: textX, y: 98, width: textWidth, height: 56, text: titleLine),
            VirtualCanvasItem(id: 2, x: textX, y: 162, width: textWidth, height: 42, text: subtitleLine),
            VirtualCanvasItem(id: 3, x: 24, y: 294, width: 528, height: 44, text: footerLine)
        ], silent: true)

        if enableIconBitmap {
            let iconKind = event.iconKind
            let confidence = event.confidence
            let saberaService = sabera
            // Send compact RLE graphics sequentially right after text so the alert flashes instantly
            // and never contends with BLE mic streaming.
            pendingGraphicsTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(65))
                guard !Task.isCancelled else { return }
                let iconBitmap = Self.renderNotificationIcon(kind: iconKind, size: 84)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 0, x: 24, y: 66, width: 84, height: 84, grayscale: iconBitmap)
                )

                try? await Task.sleep(for: .milliseconds(45))
                guard !Task.isCancelled else { return }
                let gaugeBitmap = Self.renderPillProgressBar(width: 408, height: 14, progress: Double(confidence))
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 1, x: 132, y: 214, width: 408, height: 14, grayscale: gaugeBitmap)
                )

                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                let topAccent = Self.renderTopAccentBar(width: 528, height: 6)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 2, x: 24, y: 20, width: 528, height: 6, grayscale: topAccent)
                )

                try? await Task.sleep(for: .milliseconds(35))
                guard !Task.isCancelled else { return }
                let divider = Self.renderHairlineDivider(width: 528, height: 2)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 3, x: 24, y: 274, width: 528, height: 2, grayscale: divider)
                )
            }
        }
    }

    /// Draws a temporary recording indicator on the glasses HUD while enrolling a slot.
    func renderRecording(slotLabel: String, progress: Double) {
        pendingGraphicsTask?.cancel()
        isCurrentlyInIdleMode = false
        isIdleDisplayHidden = false
        let safeLabel = Self.sanitizeLabel(slotLabel, maxBytes: 18)
        let pct = max(0, min(100, Int(round(progress * 100))))
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 76, width: 528, height: 48, text: "● 録音中 ・ \(safeLabel)"),
            VirtualCanvasItem(id: 1, x: 24, y: 144, width: 528, height: 48, text: "音を鳴らしてください  \(pct)%")
        ], silent: true)

        if enableIconBitmap {
            let saberaService = sabera
            pendingGraphicsTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                let topAccent = Self.renderTopAccentBar(width: 528, height: 6)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 2, x: 24, y: 24, width: 528, height: 6, grayscale: topAccent)
                )
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                let bar = Self.renderPillProgressBar(width: 528, height: 14, progress: max(0.08, progress))
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 1, x: 24, y: 214, width: 528, height: 14, grayscale: bar)
                )
            }
        }
    }

    /// Draws a temporary noise-floor calibration indicator on the glasses HUD (Stage 1).
    func renderCalibratingNoise(progress: Double) {
        pendingGraphicsTask?.cancel()
        isCurrentlyInIdleMode = false
        isIdleDisplayHidden = false
        let pct = max(0, min(100, Int(round(progress * 100))))
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 76, width: 528, height: 48, text: "● 周囲ノイズ計測中"),
            VirtualCanvasItem(id: 1, x: 24, y: 144, width: 528, height: 48, text: "静かにお待ちください  \(pct)%")
        ], silent: true)

        if enableIconBitmap {
            let saberaService = sabera
            pendingGraphicsTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                let bar = Self.renderPillProgressBar(width: 528, height: 14, progress: max(0.08, progress))
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 1, x: 24, y: 214, width: 528, height: 14, grayscale: bar)
                )
            }
        }
    }

    /// Draws a brief confirmation on the glasses HUD when a false alarm is learned as negative (Stage 2).
    func renderNegativeLearned(totalNegativeCount: Int) {
        pendingGraphicsTask?.cancel()
        isCurrentlyInIdleMode = false
        isIdleDisplayHidden = false
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 92, width: 528, height: 52, text: "○ 誤検知を学習しました"),
            VirtualCanvasItem(id: 1, x: 24, y: 168, width: 528, height: 48, text: "除外パターン ・ \(totalNegativeCount)件")
        ], silent: true)

        if enableIconBitmap {
            let saberaService = sabera
            pendingGraphicsTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                let divider = Self.renderHairlineDivider(width: 528, height: 2)
                saberaService.sendCanvasImage(
                    VirtualCanvasImage(id: 3, x: 24, y: 240, width: 528, height: 2, grayscale: divider)
                )
            }
        }
    }

    /// Tells the wearer a double-tapped detection was not learned because it sounds like an enrolled sound (Stage 2).
    func renderNegativeRejected(similarSlotLabel: String) {
        pendingGraphicsTask?.cancel()
        isCurrentlyInIdleMode = false
        isIdleDisplayHidden = false
        let safeLabel = Self.sanitizeLabel(similarSlotLabel, maxBytes: 24)
        sabera.showCanvas([
            VirtualCanvasItem(id: 0, x: 24, y: 92, width: 528, height: 52, text: "! 学習をスキップ"),
            VirtualCanvasItem(id: 1, x: 24, y: 168, width: 528, height: 48, text: "\(safeLabel) と同じ音です")
        ], silent: true)
    }

    // MARK: - Formatting Helpers

    static func formatSnr(_ snrDb: Float) -> String {
        let rounded = Int(round(snrDb))
        let sign = rounded >= 0 ? "+" : ""
        return "SNR \(sign)\(rounded)dB"
    }

    static func miniLevelBar(rms: Float) -> String {
        let normalized = max(0, min(1, rms / 0.22))
        let filled = Int(round(normalized * 8))
        return String(repeating: "|", count: filled) + String(repeating: ".", count: 8 - filled)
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

    // MARK: - 8-Level Grayscale Graphic Generators (Compact 3-bit RLE)

    /// Generates a sleek tapered underline for the Idle status header (single RLE packet).
    static func renderTaperedUnderline(width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let t = Double(x) / Double(max(1, width - 1))
                let shade: UInt8
                if t < 0.30 {
                    shade = shadeBorder
                } else if t < 0.65 {
                    shade = shadeMid
                } else {
                    shade = shadeDim
                }
                pixels[y * width + x] = y == 0 ? shade : shadeDim
            }
        }
        return pixels
    }

    /// Generates a refined top luminous accent bar with subtle corner ticks (single RLE packet).
    static func renderTopAccentBar(width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let halfW = Double(width - 1) * 0.5
        for y in 0..<height {
            for x in 0..<width {
                let distFromCenter = abs(Double(x) - halfW) / max(1.0, halfW)
                // Top 2 rows: center-glowing tapered accent line
                if y <= 1 {
                    let shade: UInt8
                    if distFromCenter < 0.35 {
                        shade = y == 0 ? shadeFull : shadeHighlight
                    } else if distFromCenter < 0.68 {
                        shade = y == 0 ? shadeBright : shadeBorder
                    } else if distFromCenter < 0.90 {
                        shade = shadeMid
                    } else {
                        shade = shadeSoft
                    }
                    pixels[y * width + x] = shade
                } else if x < 2 || x >= width - 2 {
                    // Subtle L-corner ticks at left & right edges
                    pixels[y * width + x] = shadeBorder
                }
            }
        }
        return pixels
    }

    /// Generates a soft hairline separator fading gently at both ends (single RLE packet).
    static func renderHairlineDivider(width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let halfW = Double(width - 1) * 0.5
        for y in 0..<height {
            for x in 0..<width {
                let dist = abs(Double(x) - halfW) / max(1.0, halfW)
                let shade: UInt8
                if dist < 0.55 {
                    shade = y == 0 ? shadeMid : shadeDim
                } else if dist < 0.85 {
                    shade = shadeSoft
                } else {
                    shade = shadeDim
                }
                pixels[y * width + x] = shade
            }
        }
        return pixels
    }

    /// Generates a pill-shaped 8-level grayscale progress bar (single RLE packet).
    static func renderPillProgressBar(width: Int, height: Int, progress: Double) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let clamped = max(0.0, min(1.0, progress))
        let radius = Double(height - 1) * 0.5
        let leftCx = radius
        let rightCx = Double(width - 1) - radius
        let fillEndX = Double(width - 1) * clamped

        for y in 0..<height {
            for x in 0..<width {
                let px = Double(x)
                let py = Double(y)
                let clampedCx = min(max(px, leftCx), rightCx)
                let dx = px - clampedCx
                let dy = py - radius
                let dist = sqrt(dx * dx + dy * dy)
                guard dist <= radius + 0.35 else { continue }

                let isRim = dist >= radius - 1.25
                if px <= fillEndX {
                    if isRim && px > fillEndX - 2.0 {
                        pixels[y * width + x] = shadeBright
                    } else {
                        pixels[y * width + x] = shadeFull
                    }
                } else {
                    pixels[y * width + x] = isRim ? shadeMid : shadeDim
                }
            }
        }
        return pixels
    }

    /// Generates an 8-level grayscale notification icon inside a glowing glassmorphic rounded tile.
    static func renderNotificationIcon(kind: SoundIconKind, size: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size)
        let s = Double(size)

        func setPixel(_ x: Int, _ y: Int, value: UInt8 = shadeFull) {
            guard x >= 0, x < size, y >= 0, y < size else { return }
            pixels[y * size + x] = value
        }

        func fillCircle(cx: Double, cy: Double, radius: Double, value: UInt8 = shadeFull) {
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

        func strokeCircle(cx: Double, cy: Double, radius: Double, thickness: Double, value: UInt8 = shadeFull) {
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
                        setPixel(x, y, value: value)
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
            endAngleDeg: Double,
            value: UInt8 = shadeFull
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
                        setPixel(x, y, value: value)
                    }
                }
            }
        }

        func fillRect(x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8 = shadeFull) {
            guard x0 <= x1, y0 <= y1 else { return }
            for y in max(0, y0)...min(size - 1, y1) {
                for x in max(0, x0)...min(size - 1, x1) {
                    setPixel(x, y, value: value)
                }
            }
        }

        func drawLine(x0: Double, y0: Double, x1: Double, y1: Double, thickness: Double, value: UInt8 = shadeFull) {
            let steps = max(1, Int(ceil(hypot(x1 - x0, y1 - y0) * 2.0)))
            let radius = thickness * 0.5
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                fillCircle(cx: x0 + (x1 - x0) * t, cy: y0 + (y1 - y0) * t, radius: radius, value: value)
            }
        }

        // Glassmorphic rounded tile: translucent level-1 fill + refined level-4 border + brighter top rim
        let inset = 2.0
        let cornerRadius = s * 0.22
        let minCoord = inset
        let maxCoord = s - 1.0 - inset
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
                if abs(signedDist) <= 1.25 {
                    // Subtle top-edge highlight for depth
                    let rimShade: UInt8 = (py < s * 0.28) ? shadeHighlight : shadeBorder
                    setPixel(x, y, value: rimShade)
                } else if signedDist < -1.25 {
                    setPixel(x, y, value: shadeDim)
                }
            }
        }

        let cx = (s - 1.0) * 0.5

        switch kind {
        case .doorbell:
            fillCircle(cx: cx, cy: s * 0.20, radius: s * 0.045)
            fillCircle(cx: cx, cy: s * 0.37, radius: s * 0.165)
            let topY = Int(round(s * 0.37))
            let botY = Int(round(s * 0.63))
            for y in topY...botY {
                let t = Double(y - topY) / Double(max(1, botY - topY))
                let halfW = s * (0.165 + 0.08 * t * t)
                fillRect(x0: Int(round(cx - halfW)), y0: y, x1: Int(round(cx + halfW)), y1: y)
            }
            fillRect(
                x0: Int(round(cx - s * 0.265)),
                y0: Int(round(s * 0.62)),
                x1: Int(round(cx + s * 0.265)),
                y1: Int(round(s * 0.68))
            )
            fillCircle(cx: cx, cy: s * 0.74, radius: s * 0.062)
            // Secondary ringing waves in softer bright shade for crisp layering
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.285, thickness: 2.6, startAngleDeg: -38, endAngleDeg: 18, value: shadeBright)
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.285, thickness: 2.6, startAngleDeg: 162, endAngleDeg: 180, value: shadeBright)
            strokeArc(cx: cx, cy: s * 0.42, radius: s * 0.285, thickness: 2.6, startAngleDeg: -180, endAngleDeg: -142, value: shadeBright)

        case .notification:
            let px0 = Int(round(s * 0.28))
            let px1 = Int(round(s * 0.65))
            let py0 = Int(round(s * 0.18))
            let py1 = Int(round(s * 0.82))
            fillRect(x0: px0, y0: py0, x1: px1, y1: py0 + 2)
            fillRect(x0: px0, y0: py1 - 2, x1: px1, y1: py1)
            fillRect(x0: px0, y0: py0, x1: px0 + 2, y1: py1)
            fillRect(x0: px1 - 2, y0: py0, x1: px1, y1: py1)
            fillRect(x0: Int(round(s * 0.41)), y0: py0 + 5, x1: Int(round(s * 0.52)), y1: py0 + 6, value: shadeBright)
            fillRect(x0: Int(round(s * 0.40)), y0: py1 - 7, x1: Int(round(s * 0.53)), y1: py1 - 5, value: shadeBright)
            fillRect(x0: px0 + 6, y0: Int(round(s * 0.40)), x1: px1 - 8, y1: Int(round(s * 0.45)), value: shadeBright)
            fillRect(x0: px0 + 6, y0: Int(round(s * 0.51)), x1: px1 - 12, y1: Int(round(s * 0.56)), value: shadeBorder)
            fillCircle(cx: s * 0.67, cy: s * 0.24, radius: s * 0.125, value: shadeDim)
            fillCircle(cx: s * 0.67, cy: s * 0.24, radius: s * 0.095, value: shadeFull)

        case .timer:
            let clockCy = s * 0.54
            let clockR = s * 0.265
            strokeCircle(cx: cx, cy: clockCy, radius: clockR, thickness: 3.4)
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
            drawLine(x0: cx + s * 0.19, y0: clockCy - s * 0.19, x1: cx + s * 0.25, y1: clockCy - s * 0.25, thickness: 4.0, value: shadeBright)
            drawLine(x0: cx, y0: clockCy, x1: cx, y1: clockCy - s * 0.16, thickness: 3.4)
            drawLine(x0: cx, y0: clockCy, x1: cx + s * 0.13, y1: clockCy - s * 0.04, thickness: 3.2, value: shadeBright)
            fillCircle(cx: cx, cy: clockCy, radius: s * 0.045)

        case .voiceCall:
            let headCx = s * 0.35
            let headCy = s * 0.35
            fillCircle(cx: headCx, cy: headCy, radius: s * 0.11)
            let shCy = s * 0.72
            let shR = s * 0.195
            for y in Int(round(s * 0.52))...Int(round(s * 0.76)) {
                for x in Int(round(headCx - shR))...Int(round(headCx + shR)) {
                    let dx = Double(x) - headCx
                    let dy = Double(y) - shCy
                    if dx * dx + dy * dy <= shR * shR {
                        setPixel(x, y)
                    }
                }
            }
            strokeArc(cx: s * 0.44, cy: s * 0.41, radius: s * 0.17, thickness: 3.0, startAngleDeg: -42, endAngleDeg: 42, value: shadeFull)
            strokeArc(cx: s * 0.44, cy: s * 0.41, radius: s * 0.29, thickness: 3.0, startAngleDeg: -45, endAngleDeg: 45, value: shadeBright)

        case .generic:
            let heights: [Double] = [0.16, 0.30, 0.46, 0.32, 0.20, 0.38, 0.22]
            let barHalfWidth = s * 0.026
            let step = s * 0.082
            let startX = cx - step * Double(heights.count - 1) / 2
            for (i, h) in heights.enumerated() {
                let bx = startX + step * Double(i)
                let barShade: UInt8 = (i == 2 || i == 5) ? shadeFull : shadeBright
                fillRect(
                    x0: Int(round(bx - barHalfWidth)),
                    y0: Int(round(s * 0.5 - s * h / 2)),
                    x1: Int(round(bx + barHalfWidth)),
                    y1: Int(round(s * 0.5 + s * h / 2)),
                    value: barShade
                )
            }
        }

        return pixels
    }
}
