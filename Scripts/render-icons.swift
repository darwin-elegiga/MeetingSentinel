// Renders the app icon and the menu bar template images.
// Usage: swift Scripts/render-icons.swift <Assets.xcassets path>
import AppKit

let assets = URL(filePath: CommandLine.arguments[1])

/// Shield outline in a unit square (y up).
func shieldPath(in rect: CGRect) -> NSBezierPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
    let path = NSBezierPath()
    path.move(to: p(0.0, 0.86))
    path.curve(to: p(1.0, 0.86), controlPoint1: p(0.30, 1.0), controlPoint2: p(0.70, 1.0))
    path.line(to: p(1.0, 0.52))
    path.curve(to: p(0.5, 0.0), controlPoint1: p(1.0, 0.24), controlPoint2: p(0.78, 0.09))
    path.curve(to: p(0.0, 0.52), controlPoint1: p(0.22, 0.09), controlPoint2: p(0.0, 0.24))
    path.close()
    path.lineJoinStyle = .round
    return path
}

/// Waveform bars centered in rect; returns (path, index) per bar.
func bars(in rect: CGRect, heights: [CGFloat], width: CGFloat, gap: CGFloat) -> [NSBezierPath] {
    let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
    var x = rect.midX - total / 2
    return heights.map { h in
        let bar = CGRect(x: x, y: rect.midY - h / 2, width: width, height: h)
        x += width + gap
        return NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2)
    }
}

func png(size: Int, draw: (CGRect) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(CGRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// MARK: App icon (macOS grid: 824 pt rounded square centered in 1024)

func appIcon(_ canvas: CGRect) {
    let s = canvas.width / 1024
    let tile = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    // Soft drop shadow, as macOS icons have.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 18 * s
    shadow.shadowOffset = NSSize(width: 0, height: -8 * s)
    shadow.set()
    NSColor(srgbRed: 0.09, green: 0.14, blue: 0.25, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    // Very subtle vertical tone, no gloss.
    NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.21, blue: 0.36, alpha: 1),
               ending: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 1))!.draw(in: shape, angle: -90)

    let shieldRect = CGRect(x: 302 * s, y: 238 * s, width: 420 * s, height: 520 * s)
    let shield = shieldPath(in: shieldRect)
    shield.lineWidth = 34 * s
    NSColor.white.setStroke()
    shield.stroke()

    let wave = bars(in: CGRect(x: shieldRect.minX, y: shieldRect.minY + 70 * s, width: shieldRect.width, height: shieldRect.height * 0.82),
                    heights: [90, 170, 250, 170, 90].map { $0 * s }, width: 34 * s, gap: 30 * s)
    for (i, bar) in wave.enumerated() {
        (i == 2 ? NSColor(srgbRed: 1.0, green: 0.71, blue: 0.20, alpha: 1) : NSColor.white).setFill()
        bar.fill()
    }
}

// MARK: Menu bar template (18 pt): outline when idle, filled with cut-out bars when listening

func menuBar(filled: Bool) -> (CGRect) -> Void {
    { canvas in
        let s = canvas.width / 18
        let shieldRect = CGRect(x: 3.2 * s, y: 1.4 * s, width: 11.6 * s, height: 15 * s)
        let shield = shieldPath(in: shieldRect)
        let wave = bars(in: CGRect(x: shieldRect.minX, y: shieldRect.minY + 1.6 * s, width: shieldRect.width, height: shieldRect.height * 0.82),
                        heights: [3.2, 6.4, 3.2].map { $0 * s }, width: 1.6 * s, gap: 1.3 * s)
        NSColor.black.set()
        if filled {
            shield.fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            wave.forEach { $0.fill() }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        } else {
            shield.lineWidth = 1.4 * s
            shield.stroke()
            wave.forEach { $0.fill() }
        }
    }
}

// MARK: Write

let iconDir = assets.appending(path: "AppIcon.appiconset")
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! png(size: pixels, draw: appIcon).write(to: iconDir.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let iconJSON: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try! JSONSerialization.data(withJSONObject: iconJSON, options: [.prettyPrinted, .sortedKeys]).write(to: iconDir.appending(path: "Contents.json"))
try! png(size: 1024, draw: appIcon).write(to: assets.deletingLastPathComponent().appending(path: "AppIcon-1024.png"))

for (name, filled) in [("MenuBarIdle", false), ("MenuBarActive", true)] {
    let dir = assets.appending(path: "\(name).imageset")
    var files: [[String: String]] = []
    for scale in [1, 2] {
        let file = "\(name)\(scale == 2 ? "@2x" : "").png"
        try! png(size: 18 * scale, draw: menuBar(filled: filled)).write(to: dir.appending(path: file))
        files.append(["idiom": "universal", "scale": "\(scale)x", "filename": file])
    }
    let json: [String: Any] = ["images": files, "info": ["version": 1, "author": "xcode"], "properties": ["template-rendering-intent": "template"]]
    try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: dir.appending(path: "Contents.json"))
}
print("ok")
