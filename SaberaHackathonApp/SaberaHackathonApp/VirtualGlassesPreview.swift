import SwiftUI

/// Renders a faithful 576x360 phosphor-green preview of SABERA's right-eye waveguide display,
/// including both canvas text elements and row-major grayscale images.
struct VirtualGlassesPreview: View {
    let displayMode: VirtualDisplayMode
    var canvasImages: [VirtualCanvasImage] = []
    let isConnected: Bool
    var stateBadge: String? = nil
    var showElementBounds: Bool = false

    private let hudGreen = Color(red: 0.18, green: 1.0, blue: 0.48)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(
                    isConnected ? "SABERA LIVE MIRROR" : "VIRTUAL SABERA HUD",
                    systemImage: "eyeglasses"
                )
                .font(.caption.monospaced().bold())
                .foregroundStyle(hudGreen)

                Spacer()

                if let stateBadge {
                    Text(stateBadge)
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(hudGreen.opacity(0.18), in: Capsule())
                        .foregroundStyle(hudGreen)
                } else {
                    Text("576×360 / Green")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { geo in
                let scaleX = geo.size.width / SaberaService.canvasWidth
                let scaleY = geo.size.height / SaberaService.canvasHeight
                let scale = min(scaleX, scaleY)

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(hudGreen.opacity(0.55), lineWidth: 1.5)
                        )

                    switch displayMode {
                    case .home:
                        VStack(spacing: 8) {
                            Text(Date(), style: .time)
                                .font(.system(size: 34, weight: .light, design: .monospaced))
                            Text("SABERA READY")
                                .font(.caption.monospaced())
                                .opacity(0.75)
                        }
                        .foregroundStyle(hudGreen)
                        .shadow(color: hudGreen.opacity(0.5), radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    case .text(let content):
                        Text(content)
                            .font(.system(size: 18, weight: .medium, design: .monospaced))
                            .foregroundStyle(hudGreen)
                            .shadow(color: hudGreen.opacity(0.45), radius: 3)
                            .padding(16)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    case .teleprompter(let content):
                        VStack(alignment: .leading, spacing: 6) {
                            Text("TELEPROMPTER")
                                .font(.caption2.monospaced())
                                .opacity(0.7)
                            Divider().background(hudGreen.opacity(0.4))
                            Text(content)
                                .font(.system(size: 16, design: .monospaced))
                        }
                        .foregroundStyle(hudGreen)
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    case .canvas(let items):
                        // Canvas images are drawn behind text elements (matches SABERA 0x1B spec)
                        ForEach(canvasImages) { img in
                            GrayscaleHudBitmapView(image: img, tint: hudGreen)
                                .frame(
                                    width: CGFloat(img.width) * scaleX,
                                    height: CGFloat(img.height) * scaleY
                                )
                                .offset(
                                    x: CGFloat(img.x) * scaleX,
                                    y: CGFloat(img.y) * scaleY
                                )
                        }

                        if items.isEmpty && canvasImages.isEmpty {
                            Text("通知待機中（非表示）")
                                .font(.caption2.monospaced())
                                .foregroundStyle(hudGreen.opacity(0.45))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ForEach(items) { item in
                                Text(item.text)
                                    .font(.system(size: max(11, 22 * scale), weight: item.height >= 54 ? .bold : .medium, design: .monospaced))
                                    .foregroundStyle(hudGreen)
                                    .shadow(color: hudGreen.opacity(0.5), radius: 3)
                                    .lineSpacing(4 * scale)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(
                                        width: CGFloat(item.width) * scaleX,
                                        height: CGFloat(item.height) * scaleY,
                                        alignment: .topLeading
                                    )
                                    .overlay {
                                        if showElementBounds {
                                            Rectangle()
                                                .stroke(hudGreen.opacity(0.25), style: StrokeStyle(lineWidth: 0.75, dash: [3]))
                                        }
                                    }
                                    .offset(
                                        x: CGFloat(item.x) * scaleX,
                                        y: CGFloat(item.y) * scaleY
                                    )
                            }
                        }
                    }
                }
            }
            .aspectRatio(SaberaService.canvasWidth / SaberaService.canvasHeight, contentMode: .fit)
        }
    }
}

/// Renders a row-major 8-bit grayscale bitmap in SABERA's 3-bit (8-level) phosphor green.
private struct GrayscaleHudBitmapView: View {
    let image: VirtualCanvasImage
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let w = Int(image.width)
            let h = Int(image.height)
            guard w > 0, h > 0, image.grayscale.count == w * h else { return }

            let cellW = size.width / CGFloat(w)
            let cellH = size.height / CGFloat(h)

            for y in 0..<h {
                var runStart = -1
                var runLevel: UInt8 = 0
                for x in 0...w {
                    let level: UInt8 = (x < w) ? (image.grayscale[y * w + x] >> 5) : 0
                    if level != runLevel {
                        if runLevel > 0 && runStart >= 0 {
                            let rect = CGRect(
                                x: CGFloat(runStart) * cellW,
                                y: CGFloat(y) * cellH,
                                width: CGFloat(x - runStart) * cellW + 0.25,
                                height: cellH + 0.25
                            )
                            let opacity = Double(runLevel) / 7.0
                            context.fill(Path(rect), with: .color(tint.opacity(opacity)))
                        }
                        runStart = level > 0 ? x : -1
                        runLevel = level
                    }
                }
            }
        }
    }
}
