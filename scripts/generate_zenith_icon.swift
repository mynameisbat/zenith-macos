import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// One normalized drawing for the app bundle, Finder sizes and website.
func writeIcon(pixels: Int, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
    let scale = CGFloat(pixels) / 100
    g.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 6, y: 6, width: 88, height: 88),
                      cornerWidth: 20, cornerHeight: 20, transform: nil)
    g.addPath(tile)
    g.clip()
    let top = CGColor(srgbRed: 0.21, green: 0.25, blue: 0.19, alpha: 1)
    let bottom = CGColor(srgbRed: 0.055, green: 0.073, blue: 0.05, alpha: 1)
    let gradient = CGGradient(colorsSpace: space, colors: [bottom, top] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(gradient, start: CGPoint(x: 64, y: 6), end: CGPoint(x: 37, y: 94), options: [])
    func face(_ points: [CGPoint], color: CGColor) {
        g.beginPath(); g.addLines(between: points); g.closePath()
        g.setFillColor(color); g.fillPath()
    }
    let summit = CGPoint(x: 58, y: 80), ridge = CGPoint(x: 49, y: 46)
    face([CGPoint(x: 17, y: 28), summit, ridge, CGPoint(x: 37, y: 32)],
         color: CGColor(srgbRed: 0.94, green: 1, blue: 0.64, alpha: 1))
    face([summit, CGPoint(x: 82, y: 28), ridge],
         color: CGColor(srgbRed: 0.66, green: 0.81, blue: 0.32, alpha: 1))
    guard let image = g.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try writeIcon(pixels: points * scale, to: root.appendingPathComponent("AppIcon.iconset/icon_\(points)x\(points)\(suffix).png"))
    }
}
for file in ["AppIcon_1024.png", "ZenithAppIcon_1024.png"] {
    try writeIcon(pixels: 1024, to: root.appendingPathComponent(file))
}
try writeIcon(pixels: 192, to: root.appendingPathComponent("website/assets/app-icon.png"))
