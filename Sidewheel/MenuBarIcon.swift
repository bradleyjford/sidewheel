// The menu bar icon: the winking mouse from the app icon, in one colour for macOS to tint.

import Cocoa

/// Filled while Sidewheel is active, an outline while it's paused.
func menuBarIcon(filled: Bool) -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor.black.set()
        if filled {
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 16, height: 16), xRadius: 4.6, yRadius: 4.6).fill()
            // Cut the face out of the shape
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            drawFace()
            NSBezierPath(roundedRect: NSRect(x: 7.4, y: 6, width: 3.2, height: 6), xRadius: 1.6, yRadius: 1.6).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        } else {
            let outline = NSBezierPath(
                roundedRect: NSRect(x: 1.6, y: 1.6, width: 14.8, height: 14.8), xRadius: 4, yRadius: 4)
            outline.lineWidth = 1.2
            outline.stroke()
            drawFace()
        }
        // The wheel
        NSBezierPath(roundedRect: NSRect(x: 8.2, y: 6.8, width: 1.6, height: 4.4), xRadius: 0.8, yRadius: 0.8).fill()
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Sidewheel"
    return img
}

/// The gaps between the mouse's buttons, an open eye, a wink and a smile
private func drawFace() {
    let seams = NSBezierPath()
    seams.move(to: NSPoint(x: 9, y: 1))
    seams.line(to: NSPoint(x: 9, y: 6.2))
    seams.move(to: NSPoint(x: 1, y: 10))
    seams.line(to: NSPoint(x: 7.4, y: 10))
    seams.move(to: NSPoint(x: 10.6, y: 10))
    seams.line(to: NSPoint(x: 17, y: 10))
    seams.lineWidth = 1
    seams.stroke()

    NSBezierPath(ovalIn: NSRect(x: 3.1, y: 5.3, width: 3.1, height: 3.1)).fill()

    let curves = NSBezierPath()
    curves.move(to: NSPoint(x: 11.8, y: 7.5))
    curves.curve(
        to: NSPoint(x: 14.9, y: 7.5), controlPoint1: NSPoint(x: 12.8, y: 5.9), controlPoint2: NSPoint(x: 13.9, y: 5.9))
    curves.move(to: NSPoint(x: 6, y: 13))
    curves.curve(
        to: NSPoint(x: 12, y: 13), controlPoint1: NSPoint(x: 8, y: 14.7), controlPoint2: NSPoint(x: 10, y: 14.7))
    curves.lineWidth = 1.3
    curves.lineCapStyle = .round
    curves.stroke()
}
