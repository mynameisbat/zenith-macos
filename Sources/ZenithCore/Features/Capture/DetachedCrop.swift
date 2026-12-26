import CoreGraphics

extension CGImage {
    /// `cropping(to:)` that does not keep the whole source alive. A plain crop is a view: a 200 × 100 cut out of a
    /// 5120 × 2880 screen picture holds all 58 MB for as long as the cut lives. This one is redrawn into pixels of its
    /// own, in the same colour space and format, so nothing is converted.
    ///
    /// The plain crop comes back where a copy would not help or could not be exact: more than half of the source
    /// (the copy would cost more than it frees) and formats a bitmap context cannot hold as they are (floating point,
    /// indexed, masks).
    func detachedCrop(to rect: CGRect) -> CGImage? {
        guard let crop = cropping(to: rect) else { return nil }
        guard crop.width * crop.height * 2 <= width * height,
              let space = crop.colorSpace, space.model != .indexed,
              !crop.bitmapInfo.contains(.floatComponents), crop.decode == nil,
              let context = CGContext(
                data: nil, width: crop.width, height: crop.height, bitsPerComponent: crop.bitsPerComponent,
                bytesPerRow: 0, space: space, bitmapInfo: crop.bitmapInfo.rawValue
              ) else { return crop }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return context.makeImage() ?? crop
    }
}
