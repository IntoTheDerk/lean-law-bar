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
            let reserveX = min(w - 2, max(0, w * (clampedCap / 100.0)))
            let reserveW = max(0, w - reserveX)

            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(BrandTheme.surfaceStrong)

                    // Shaded reserve zone (last 100 - reserveCap %)
                    if reserveW > 0 {
                        Rectangle()
                            .fill(BrandTheme.crimson.opacity(0.14))
                            .frame(width: reserveW, height: 10)
                            .offset(x: reserveX)
                    }

                    // Actual weekly burn bar
                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor)
                        .frame(width: max(clampedBurn > 0 ? 4 : 0, burnW), height: 10)
                }
                .frame(width: w, height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 4))

                // Distinct crimson 15%-reserve cap boundary line (keeps reserve limit separate from pace needle)
                if clampedCap < 99.5 && clampedCap > 0.5 {
                    Rectangle()
                        .fill(BrandTheme.crimson.opacity(0.82))
                        .frame(width: 1.5, height: 12)
                        .offset(x: max(0, reserveX - 0.75))
                }

                // Crisp weekly elapsed pace needle
                Rectangle()
                    .fill(BrandTheme.ink)
                    .frame(width: 2, height: 13)
                    .offset(x: elapsedX)
            }
        }
        .frame(height: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weekly burn vs pace")
        .accessibilityValue(
            String(
                format: "%.1f percent burned, %.1f percent of week elapsed, reserve cap at %.0f percent",
                burnPct,
                elapsedPct,
                reserveCapPct
            )
        )
    }

    private var barColor: Color {
        if overrideActive {
            return BrandTheme.overrideBlue
        }
        if burnPct >= reserveCapPct {
            return BrandTheme.crimson
        }
        if burnPct > elapsedPct {
            return BrandTheme.amberFill
        }
        return BrandTheme.emeraldFill
    }
}
