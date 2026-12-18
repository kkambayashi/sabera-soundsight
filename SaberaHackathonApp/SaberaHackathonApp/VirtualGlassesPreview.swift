import SwiftUI

/// Renders a faithful 576x360 phosphor-green preview of SABERA's right-eye waveguide display.
/// Useful both for device-less prototyping AND for mirroring the glasses HUD on a projector during demos.
struct VirtualGlassesPreview: View {
    let displayMode: VirtualDisplayMode
    let isConnected: Bool

    private let hudGreen = Color(red: 0.15, green: 1.0, blue: 0.45)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(
                    isConnected ? "SABERA LIVE MIRROR" : "VIRTUAL SABERA HUD (MOCK)",
                    systemImage: "eyeglasses"
                )
                .font(.caption.monospaced().bold())
                .foregroundStyle(hudGreen)
                Spacer()
                Text("576×360 / Green")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                let scaleX = geo.size.width / SaberaService.canvasWidth
                let scaleY = geo.size.height / SaberaService.canvasHeight

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(hudGreen.opacity(0.45), lineWidth: 1.5)
                        )

                    switch displayMode {
                    case .home:
                        VStack(spacing: 8) {
                            Text(Date(), style: .time)
                                .font(.system(size: 36, weight: .light, design: .monospaced))
                            Text("SABERA READY")
                                .font(.caption.monospaced())
                                .opacity(0.75)
                        }
                        .foregroundStyle(hudGreen)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    case .text(let content):
                        Text(content)
                            .font(.system(size: 18, weight: .medium, design: .monospaced))
                            .foregroundStyle(hudGreen)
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
                        ForEach(items) { item in
                            Text(item.text)
                                .font(.system(size: max(10, 22 * min(scaleX, scaleY)), design: .monospaced))
                                .foregroundStyle(hudGreen)
                                .frame(
                                    width: CGFloat(item.width) * scaleX,
                                    height: CGFloat(item.height) * scaleY,
                                    alignment: .topLeading
                                )
                                .overlay(
                                    Rectangle()
                                        .stroke(hudGreen.opacity(0.2), style: StrokeStyle(lineWidth: 0.75, dash: [3]))
                                )
                                .offset(
                                    x: CGFloat(item.x) * scaleX,
                                    y: CGFloat(item.y) * scaleY
                                )
                        }
                    }
                }
            }
            .aspectRatio(SaberaService.canvasWidth / SaberaService.canvasHeight, contentMode: .fit)
        }
    }
}
