import AppKit
import SwiftUI

enum BrandTheme {
    // MARK: - Adaptive Color Tokens (Lean Canadian Law)

    static let paper = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.043, green: 0.051, blue: 0.067, alpha: 1) // #0B0D11
            : NSColor(srgbRed: 0.984, green: 0.984, blue: 0.980, alpha: 1) // #FBFBFA
    })

    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.063, green: 0.075, blue: 0.098, alpha: 1) // #101319
            : NSColor.white // #FFFFFF
    })

    static let surface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.090, green: 0.102, blue: 0.125, alpha: 1) // #171A20
            : NSColor(srgbRed: 0.945, green: 0.949, blue: 0.953, alpha: 1) // #F1F2F3
    })

    static let surfaceStrong = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.133, green: 0.149, blue: 0.180, alpha: 1) // #22262E
            : NSColor(srgbRed: 0.910, green: 0.914, blue: 0.922, alpha: 1) // #E8E9EB
    })

    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.965, green: 0.957, blue: 0.937, alpha: 1) // #F6F4EF
            : NSColor(srgbRed: 0.031, green: 0.051, blue: 0.098, alpha: 1) // #080D19
    })

    static let inkSoft = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.710, green: 0.718, blue: 0.741, alpha: 1) // #B5B7BD
            : NSColor(srgbRed: 0.302, green: 0.318, blue: 0.353, alpha: 1) // #4D515A
    })

    static let line = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.180, green: 0.196, blue: 0.227, alpha: 1) // #2E323A
            : NSColor(srgbRed: 0.875, green: 0.882, blue: 0.898, alpha: 1) // #DFE1E5
    })

    static let crimson = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.000, green: 0.294, blue: 0.373, alpha: 1) // #FF4B5F
            : NSColor(srgbRed: 0.847, green: 0.024, blue: 0.129, alpha: 1) // #D80621
    })

    /// Accessible crimson fill (#D80621 in both modes so #FFFFFF CTA text exceeds 5.1:1)
    static let crimsonFill = Color(red: 0.847, green: 0.024, blue: 0.129)

    static let crimsonBadgeText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.000, green: 0.443, blue: 0.506, alpha: 1) // #FF7181
            : NSColor(srgbRed: 0.659, green: 0.016, blue: 0.098, alpha: 1) // #A80419
    })

    static let crimsonFaint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.145, green: 0.075, blue: 0.090, alpha: 1) // #251317
            : NSColor(srgbRed: 1.000, green: 0.941, blue: 0.949, alpha: 1) // #FFF0F2
    })

    static let amberBg = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.169, green: 0.125, blue: 0.027, alpha: 1) // #2B2007
            : NSColor(srgbRed: 0.992, green: 0.941, blue: 0.843, alpha: 1) // #FDF0D7
    })

    static let amberText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.961, green: 0.737, blue: 0.290, alpha: 1) // #F5BC4A
            : NSColor(srgbRed: 0.541, green: 0.353, blue: 0.000, alpha: 1) // #8A5A00
    })

    static let amberFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.961, green: 0.737, blue: 0.290, alpha: 1) // #F5BC4A
            : NSColor(srgbRed: 0.761, green: 0.471, blue: 0.012, alpha: 1) // #C27803
    })

    static let emeraldText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1) // #34D399
            : NSColor(srgbRed: 0.055, green: 0.376, blue: 0.180, alpha: 1) // #0E602E (>=5.8:1 on 14% tint)
    })

    static let emeraldFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1) // #34D399
            : NSColor(srgbRed: 0.082, green: 0.502, blue: 0.239, alpha: 1) // #15803D
    })

    static let overrideBlue = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 1) // #60A5FA
            : NSColor(srgbRed: 0.114, green: 0.306, blue: 0.847, alpha: 1) // #1D4ED8
    })

    // MARK: - Typography

    static func wordmarkFont(size: CGFloat = 16.5) -> Font {
        if NSFont(name: "IowanOldStyle-Bold", size: size) != nil {
            return .custom("IowanOldStyle-Bold", size: size, relativeTo: .headline)
        }
        return .system(size: size, weight: .bold, design: .serif)
    }

    static func sectionTitleFont(size: CGFloat = 12) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func typeScale(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: return 0.94
        case .small: return 0.97
        case .medium, .large: return 1.0
        case .xLarge: return 1.08
        case .xxLarge: return 1.15
        case .xxxLarge: return 1.22
        default: return 1.28
        }
    }

    // MARK: - Metrics

    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 7
}

struct BrandCard<Content: View>: View {
    let title: String?
    let padding: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, padding: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.padding = padding
        self.content = content
    }

    var body: some View {
        let ts = BrandTheme.typeScale(dynamicTypeSize)
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5 * ts, weight: .semibold))
                    .foregroundStyle(BrandTheme.ink)
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandTheme.card, in: RoundedRectangle(cornerRadius: BrandTheme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: BrandTheme.cardRadius)
                .stroke(BrandTheme.line, lineWidth: 1)
        )
    }
}

struct BrandPill: View {
    let text: String
    var foreground: Color = BrandTheme.inkSoft
    var background: Color = BrandTheme.surface
    var border: Color? = BrandTheme.line

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let ts = BrandTheme.typeScale(dynamicTypeSize)
        Text(text)
            .font(.system(size: 9.5 * ts, weight: .semibold))
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay {
                if let border {
                    Capsule().stroke(border, lineWidth: 1)
                }
            }
    }
}
