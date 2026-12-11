import AppKit
import Foundation

enum GavelIconState: Sendable {
    case paused
    case armed
    case running
    case conflict
}

enum MenuBarIcon {
    private static let runningGreen = NSColor(srgbRed: 0.20, green: 0.84, blue: 0.36, alpha: 1.0)

    static func statusBarImage(state: GavelIconState) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let isRunning = (state == .running)
        let image = NSImage(size: size, flipped: false) { _ in
            drawGavel(in: size, state: state, tintColor: isRunning ? runningGreen : nil)
            return true
        }
        image.isTemplate = !isRunning
        image.accessibilityDescription = isRunning ? "LeanLawBar (Working)" : "LeanLawBar"
        return image
    }

    static func headerImage(state: GavelIconState = .armed) -> NSImage {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size, flipped: false) { _ in
            drawGavel(in: size, state: state, tintColor: nil)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LeanLawBar Gavel"
        return image
    }

    private static func drawGavel(in size: NSSize, state: GavelIconState, tintColor: NSColor? = nil) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let scaleX = size.width / 18.0
        let scaleY = size.height / 18.0
        let scaleTransform = NSAffineTransform()
        scaleTransform.scaleX(by: scaleX, yBy: scaleY)
        scaleTransform.concat()

        let primaryAlpha: CGFloat = (state == .paused) ? 0.85 : 1.0
        let color = tintColor ?? NSColor.black.withAlphaComponent(primaryAlpha)
        color.setFill()
        color.setStroke()

        // Sounding block (bottom-left base)
        let blockRect = NSRect(x: 1.4, y: 1.8, width: 8.4, height: 2.0)
        NSBezierPath(roundedRect: blockRect, xRadius: 0.9, yRadius: 0.9).fill()

        // Gavel head + ferrules + handle
        NSGraphicsContext.saveGraphicsState()
        let xform = NSAffineTransform()
        xform.translateX(by: 8.0, yBy: 11.4)
        xform.rotate(byDegrees: state == .running ? 38.0 : 45.0)
        xform.concat()

        // Barrel
        let barrel = NSRect(x: -3.0, y: -1.75, width: 6.0, height: 3.5)
        NSBezierPath(roundedRect: barrel, xRadius: 0.5, yRadius: 0.5).fill()

        // Flared end caps (ferrules)
        let leftCap = NSRect(x: -4.3, y: -2.45, width: 1.5, height: 4.9)
        let rightCap = NSRect(x: 2.8, y: -2.45, width: 1.5, height: 4.9)
        NSBezierPath(roundedRect: leftCap, xRadius: 0.65, yRadius: 0.65).fill()
        NSBezierPath(roundedRect: rightCap, xRadius: 0.65, yRadius: 0.65).fill()

        // Handle
        let handle = NSRect(x: -1.0, y: -10.8, width: 2.0, height: 9.2)
        NSBezierPath(roundedRect: handle, xRadius: 0.95, yRadius: 0.95).fill()

        NSGraphicsContext.restoreGraphicsState()

        if state == .running {
            let tick1 = NSBezierPath()
            tick1.move(to: NSPoint(x: 2.0, y: 13.9))
            tick1.line(to: NSPoint(x: 3.6, y: 12.7))
            tick1.lineWidth = 1.35
            tick1.lineCapStyle = .round
            tick1.stroke()

            let tick2 = NSBezierPath()
            tick2.move(to: NSPoint(x: 4.3, y: 16.0))
            tick2.line(to: NSPoint(x: 5.5, y: 14.3))
            tick2.lineWidth = 1.35
            tick2.lineCapStyle = .round
            tick2.stroke()
        } else if state == .conflict {
            let dot = NSRect(x: 13.2, y: 13.0, width: 3.6, height: 3.6)
            NSBezierPath(ovalIn: dot).fill()
        }
    }
}
