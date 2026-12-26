import AppKit
import CoreText

enum PhotoContentFixtures {
    static func page() -> CGImage? {
        guard let canvas = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        canvas.setFillColor(gray: 0, alpha: 1)
        for (i, text) in ["Đơn hàng", "Store receipt", "Total $123.45"].enumerated() {
            canvas.textPosition = CGPoint(x: 100, y: 600 - i * 180)
            let line = NSAttributedString(string: text, attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 84, nil)])
            CTLineDraw(CTLineCreateWithAttributedString(line), canvas)
        }
        if let qr = code(qr: true) {
            canvas.interpolationQuality = .none
            canvas.draw(qr, in: CGRect(x: 790, y: 410, width: 350, height: 350))
        }
        return canvas.makeImage()
    }

    /// Fixed modules for "ZENITH09" (QR v1-L, byte mode, mask 0) and "A" (Code 128B).
    /// Draw directly into a bitmap so the fixtures never require a GPU or Core Image service.
    static func code(qr: Bool) -> CGImage? {
        let rows = [0x1fc57f, 0x104141, 0x17545d, 0x17415d, 0x174b5d, 0x104e41,
                    0x1fd57f, 0x1400, 0x1df5c4, 0x6a2d2, 0x1fd2df, 0x1cb7a3,
                    0x9c654, 0x1054, 0x1fd513, 0x105062, 0x175544, 0x174eae,
                    0x1756fd, 0x105fa2, 0x1fd6ff]
        let widths = [2,1,1,2,1,4, 1,1,1,3,2,3, 1,3,1,1,2,3, 2,3,3,1,1,1,2]
        let width = qr ? 580 : (widths.reduce(0, +) + 20) * 12
        let height = qr ? 580 : 400
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 0, alpha: 1)
        if qr {
            for (y, row) in rows.enumerated() {
                for x in 0..<21 where row & (1 << (20 - x)) != 0 {
                    ctx.fill(CGRect(x: 80 + 20*x, y: 480 - 20*y, width: 20, height: 20))
                }
            }
        } else {
            var x = 120
            for (i, n) in widths.enumerated() {
                if i.isMultiple(of: 2) { ctx.fill(CGRect(x: x, y: 50, width: 12*n, height: 300)) }
                x += 12*n
            }
        }
        return ctx.makeImage()
    }
}
