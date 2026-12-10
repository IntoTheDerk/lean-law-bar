import LeanLawBarCore
import SwiftUI

struct BurnBarView: View {
    let burnPct: Double
    let elapsedPct: Double
    let reserveCapPct: Double
    let overrideActive: Bool

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let clampedBurn = min(100.0, max(0.0, burnPct))
            let clampedElapsed = min(100.0, max(0.0, elapsedPct))
            let clampedCap = min(100.0, max(0.0, reserveCapPct))

            let burnW = w * (clampedBurn / 100.0)
            let elapsedX = min(w - 2, max(0, w * (clampedElapsed / 100.0) - 1))
            let reserveX = w * (clampedCap / 100.0)
            let reserveW = max(0, w - reserveX)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(0.08))

                if reserveW > 0 {
                    Rectangle()
                        .fill(Color.red.opacity(0.14))
                        .frame(width: reserveW)
                        .offset(x: reserveX)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                RoundedRectangle(cornerRadius: 4)
                    .fill(barColor)
                    .frame(width: max(clampedBurn > 0 ? 4 : 0, burnW))

                Rectangle()
                    .fill(Color.primary.opacity(0.85))
                    .frame(width: 2, height: 12)
                    .offset(x: elapsedX)
            }
        }
        .frame(height: 10)
    }

    private var barColor: Color {
        if overrideActive {
            return .blue
        }
        if burnPct >= reserveCapPct {
            return .red
        }
        if burnPct > elapsedPct {
            return .orange
        }
        return .green
    }
}
