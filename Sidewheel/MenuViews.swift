// What the menu shows about the mouse: how it's connected, and its battery level.

import Cocoa

// MARK: Connection

enum Connection: Equatable {
    case bluetooth(name: String)
    case receiver(name: String)

    var title: String {
        switch self {
        case .bluetooth(let name): return "\(name) via Bluetooth"
        case .receiver(let name): return "Connected via \(name)"
        }
    }

    @MainActor var image: NSImage? {
        switch self {
        case .bluetooth: return bluetoothIcon
        case .receiver:
            let img = NSImage(
                systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: "USB receiver")
            img?.isTemplate = true
            return img
        }
    }
}

/// macOS has no Bluetooth SF Symbol, so draw the Bluetooth rune as a template image.
@MainActor let bluetoothIcon: NSImage = {
    let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 4, y: 4.5))  // upper left
        p.line(to: NSPoint(x: 11.5, y: 11))  // lower right
        p.line(to: NSPoint(x: 8, y: 14.5))  // bottom
        p.line(to: NSPoint(x: 8, y: 1.5))  // top
        p.line(to: NSPoint(x: 11.5, y: 5))  // upper right
        p.line(to: NSPoint(x: 4, y: 11.5))  // lower left
        p.lineWidth = 1.5
        p.lineJoinStyle = .round
        p.lineCapStyle = .round
        NSColor.black.setStroke()
        p.stroke()
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Bluetooth"
    return img
}()

func batteryIcon(_ pct: Int) -> NSImage? {
    let level = pct >= 88 ? 100 : pct >= 63 ? 75 : pct >= 38 ? 50 : pct >= 13 ? 25 : 0
    let img = NSImage(systemSymbolName: "battery.\(level)percent", accessibilityDescription: "Battery \(pct)%")
    img?.isTemplate = true
    return img
}

/// An information line for the menu (icon + grey text). macOS decides for itself
/// which menu item images to draw, so these rows draw their own.
final class MenuInfoRow: NSView {
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentTintColor = .secondaryLabelColor
        imageView.imageScaling = .scaleProportionallyDown
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .menuFont(ofSize: 0)
        label.textColor = .secondaryLabelColor
        addSubview(imageView)
        addSubview(label)
        // Icon lines up with menu icons such as Settings'; text with their titles
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 34),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, image: NSImage?) {
        label.stringValue = title
        imageView.image = image
        setAccessibilityLabel(title)
        let width = 34 + label.intrinsicContentSize.width + 14
        setFrameSize(NSSize(width: ceil(width), height: 22))
    }
}
