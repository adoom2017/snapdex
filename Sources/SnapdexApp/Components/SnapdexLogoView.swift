import SwiftUI

/// Vector brand mark matching the PRD icon specification:
/// - Space gray vertical gradient rounded plate (#1C1C1E -> #2C2C2E)
/// - 15-degree tilted frosted magnifying glass with brushed silver/white rim & soft inner glow
/// - 3 subtle horizontal index lines inside the lens
/// - Sharp electric cyan (#00E5FF) & amber (#FF9F0A) lightning bolt (Snap)
struct SnapdexLogoView: View {
    var size: CGFloat = 36

    var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let rect = CGRect(origin: .zero, size: canvasSize)
            let corner = w * 0.23

            // 1. Space gray vertical gradient plate
            let plate = Path(roundedRect: rect, cornerRadius: corner)
            context.fill(
                plate,
                with: .linearGradient(
                    Gradient(colors: [SnapdexTheme.spaceGrayTop, SnapdexTheme.spaceGrayBottom]),
                    startPoint: CGPoint(x: w * 0.5, y: 0),
                    endPoint: CGPoint(x: w * 0.5, y: h)
                )
            )
            context.stroke(
                plate,
                with: .color(Color.white.opacity(0.14)),
                lineWidth: max(0.75, w * 0.018)
            )

            // 2. Rotated ~15 deg magnifying glass group
            context.drawLayer { layerCtx in
                layerCtx.translateBy(x: w * 0.48, y: h * 0.48)
                layerCtx.rotate(by: .degrees(-15))

                let lensRadius = w * 0.255
                let lensRect = CGRect(x: -lensRadius, y: -lensRadius, width: lensRadius * 2, height: lensRadius * 2)
                let lensPath = Path(ellipseIn: lensRect)

                // Handle
                var handle = Path()
                handle.move(to: CGPoint(x: lensRadius * 0.68, y: lensRadius * 0.68))
                handle.addLine(to: CGPoint(x: lensRadius * 1.48, y: lensRadius * 1.48))
                layerCtx.stroke(
                    handle,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.85), Color(white: 0.68)]),
                        startPoint: CGPoint(x: lensRadius * 0.68, y: lensRadius * 0.68),
                        endPoint: CGPoint(x: lensRadius * 1.48, y: lensRadius * 1.48)
                    ),
                    style: StrokeStyle(lineWidth: max(2.2, w * 0.085), lineCap: .round)
                )

                // Frosted lens fill
                layerCtx.fill(
                    lensPath,
                    with: .radialGradient(
                        Gradient(colors: [
                            SnapdexTheme.electricCyan.opacity(0.18),
                            Color.white.opacity(0.08),
                            Color.black.opacity(0.22)
                        ]),
                        center: .zero,
                        startRadius: 0,
                        endRadius: lensRadius
                    )
                )

                // 3 subtle horizontal memory index lines clipped to lens
                layerCtx.drawLayer { clipped in
                    clipped.clip(to: lensPath)
                    let lineOffsets: [CGFloat] = [-lensRadius * 0.36, 0, lensRadius * 0.36]
                    for (idx, yOff) in lineOffsets.enumerated() {
                        let halfLen = lensRadius * (idx == 1 ? 0.68 : 0.54)
                        var line = Path()
                        line.move(to: CGPoint(x: -halfLen, y: yOff))
                        line.addLine(to: CGPoint(x: halfLen, y: yOff))
                        clipped.stroke(
                            line,
                            with: .color(Color.white.opacity(0.24)),
                            style: StrokeStyle(lineWidth: max(0.8, w * 0.024), lineCap: .round)
                        )
                    }
                }

                // Soft inner glow + brushed silver rim
                layerCtx.stroke(
                    lensPath,
                    with: .color(SnapdexTheme.electricCyan.opacity(0.45)),
                    lineWidth: max(1.6, w * 0.06)
                )
                layerCtx.stroke(
                    lensPath,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.95), Color(white: 0.72)]),
                        startPoint: CGPoint(x: -lensRadius, y: -lensRadius),
                        endPoint: CGPoint(x: lensRadius, y: lensRadius)
                    ),
                    lineWidth: max(1.3, w * 0.048)
                )

                // Sharp lightning bolt (Snap) inside the lens
                var bolt = Path()
                bolt.move(to: CGPoint(x: lensRadius * 0.14, y: -lensRadius * 0.62))
                bolt.addLine(to: CGPoint(x: -lensRadius * 0.28, y: lensRadius * 0.04))
                bolt.addLine(to: CGPoint(x: lensRadius * 0.04, y: lensRadius * 0.04))
                bolt.addLine(to: CGPoint(x: -lensRadius * 0.16, y: lensRadius * 0.64))
                bolt.addLine(to: CGPoint(x: lensRadius * 0.30, y: -lensRadius * 0.05))
                bolt.addLine(to: CGPoint(x: -lensRadius * 0.02, y: -lensRadius * 0.05))
                bolt.closeSubpath()

                layerCtx.fill(
                    bolt,
                    with: .linearGradient(
                        Gradient(colors: [SnapdexTheme.electricCyan, SnapdexTheme.amberOrange.opacity(0.85)]),
                        startPoint: CGPoint(x: 0, y: -lensRadius * 0.62),
                        endPoint: CGPoint(x: 0, y: lensRadius * 0.64)
                    )
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Snapdex 瞬索图标")
    }
}
