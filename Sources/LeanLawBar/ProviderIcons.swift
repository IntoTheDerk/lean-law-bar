import LeanLawBarCore
import SwiftUI

struct ProviderBrandIcon: View {
    let provider: ProviderID
    var size: CGFloat = 14
    var isEnabled: Bool = true

    var body: some View {
        Group {
            switch provider {
            case .claude:
                ClaudeStarburstShape()
                    .fill(isEnabled ? claudeTerracotta : BrandTheme.inkSoft.opacity(0.55))
            case .gemini:
                if isEnabled {
                    GeminiSparkleShape()
                        .fill(geminiGradient)
                } else {
                    GeminiSparkleShape()
                        .fill(BrandTheme.inkSoft.opacity(0.55))
                }
            case .codex:
                OpenAIBlossomShape()
                    .stroke(
                        isEnabled ? BrandTheme.ink : BrandTheme.inkSoft.opacity(0.55),
                        style: StrokeStyle(
                            lineWidth: max(1.05, size * 0.088),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var claudeTerracotta: Color {
        Color(red: 0.851, green: 0.467, blue: 0.341) // Anthropic Claude terracotta #D97757
    }

    private var geminiGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.106, green: 0.631, blue: 0.890), // #1BA1E3
                Color(red: 0.329, green: 0.537, blue: 0.839), // #5489D6
                Color(red: 0.608, green: 0.447, blue: 0.796), // #9B72CB
                Color(red: 0.851, green: 0.396, blue: 0.439)  // #D96570
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Anthropic Claude 12-ray starburst mark normalized in a square bounds.
struct ClaudeStarburstShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let cx = rect.midX
        let cy = rect.midY
        var path = Path()

        // Solid inner core
        let hubR = 2.55 * scale
        path.addEllipse(in: CGRect(x: cx - hubR, y: cy - hubR, width: hubR * 2, height: hubR * 2))

        // 12 characteristic rounded tapered rays with subtle organic variation
        let rays: [(deg: CGFloat, len: CGFloat, halfBase: CGFloat, halfTip: CGFloat)] = [
            (0,   10.6, 1.05, 0.78),
            (29,  10.1, 1.00, 0.72),
            (58,  10.8, 1.05, 0.78),
            (90,  10.2, 1.00, 0.74),
            (121, 10.7, 1.05, 0.78),
            (150, 10.0, 1.00, 0.72),
            (180, 10.8, 1.05, 0.78),
            (211, 10.1, 1.00, 0.72),
            (240, 10.7, 1.05, 0.78),
            (269, 10.2, 1.00, 0.74),
            (299, 10.7, 1.05, 0.78),
            (330, 10.0, 1.00, 0.72)
        ]

        for ray in rays {
            let rad = (ray.deg - 90.0) * .pi / 180.0
            let ux = cos(rad)
            let uy = sin(rad)
            let px = -uy
            let py = ux

            let rInner = 1.6 * scale
            let rOuter = (ray.len - ray.halfTip) * scale
            let hb = ray.halfBase * scale
            let ht = ray.halfTip * scale

            let b1 = CGPoint(x: cx + ux * rInner + px * hb, y: cy + uy * rInner + py * hb)
            let b2 = CGPoint(x: cx + ux * rInner - px * hb, y: cy + uy * rInner - py * hb)
            let t1 = CGPoint(x: cx + ux * rOuter + px * ht, y: cy + uy * rOuter + py * ht)
            let tipCenter = CGPoint(x: cx + ux * rOuter, y: cy + uy * rOuter)

            path.move(to: b1)
            path.addLine(to: t1)
            path.addArc(
                center: tipCenter,
                radius: ht,
                startAngle: Angle(radians: Double(rad + .pi / 2)),
                endAngle: Angle(radians: Double(rad - .pi / 2)),
                clockwise: true
            )
            path.addLine(to: b2)
            path.closeSubpath()
        }

        return path
    }
}

/// Google Gemini 4-pointed concave star mark normalized in a square bounds.
struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24.0
        let ox = rect.midX - 12.0 * s
        let oy = rect.midY - 12.0 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }

        var path = Path()
        path.move(to: pt(12.0, 0.6))
        path.addCurve(to: pt(23.4, 12.0), control1: pt(12.0, 7.2), control2: pt(16.8, 12.0))
        path.addCurve(to: pt(12.0, 23.4), control1: pt(16.8, 12.0), control2: pt(12.0, 16.8))
        path.addCurve(to: pt(0.6, 12.0), control1: pt(12.0, 16.8), control2: pt(7.2, 12.0))
        path.addCurve(to: pt(12.0, 0.6), control1: pt(7.2, 12.0), control2: pt(12.0, 7.2))
        path.closeSubpath()
        return path
    }
}

/// OpenAI / Codex 6-lobe interlocking hexagonal blossom with exact 6-fold C1-tangent geometry.
struct OpenAIBlossomShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24.0
        let mx = rect.midX
        let my = rect.midY

        // Exact C1-tangent 6-fold parameters in centered [-12, 12] math space (+y up):
        // d: center-to-hexagon-edge distance, cx: straight spoke end, 3r = d - sqrt(3)*cx
        let d: CGFloat = 2.45
        let hexHalfEdge = d / sqrt(3.0) // ~1.415
        let spokeEndX: CGFloat = -4.35
        let arcR: CGFloat = (d - sqrt(3.0) * spokeEndX) / 3.0 // ~3.328
        let arcCenterY = d + arcR

        var path = Path()
        for k in 0..<6 {
            let rot = CGFloat(k) * (.pi / 3.0)
            let cosR = cos(rot)
            let sinR = sin(rot)

            func map(_ x: CGFloat, _ yUp: CGFloat) -> CGPoint {
                let rx = x * cosR - yUp * sinR
                let ry = x * sinR + yUp * cosR
                return CGPoint(x: mx + rx * s, y: my - ry * s)
            }

            // Inner hexagon side chord extending out to spokeEndX
            path.move(to: map(hexHalfEdge, d))
            path.addLine(to: map(spokeEndX, d))

            // Outer circular lobe sweeping 240 deg over the top in screen coords (y down => clockwise: false)
            let arcCenter = map(spokeEndX, arcCenterY)
            // Note: y-down screen angle = -mathAngle - rot
            let startScreenAngle = Angle(radians: Double(.pi / 2.0 - rot))
            let endScreenAngle = Angle(radians: Double(-.pi / 6.0 - rot))
            path.addArc(
                center: arcCenter,
                radius: arcR * s,
                startAngle: startScreenAngle,
                endAngle: endScreenAngle,
                clockwise: false
            )

            // Return straight segment along adjacent hex boundary back to vertex
            path.addLine(to: map(hexHalfEdge, d))
        }

        return path
    }
}
