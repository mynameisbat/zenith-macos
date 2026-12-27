import CoreGraphics
import Foundation
import Vision

package enum PhotoContentCategory: CaseIterable, Sendable {
    case all, documents, receipts, qr, barcodes
}

/// Exists only in one scan. Neither the Vision observations nor barcode values are retained.
struct PhotoContent: Sendable {
    private let text: String
    var labels: Set<PhotoContentCategory> = []

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "đ", with: "d")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func matches(_ query: String, _ category: PhotoContentCategory) -> Bool {
        (category == .all || labels.contains(category)) && (query.isEmpty || text.contains(query))
    }

    init(_ result: VisionAnalysisResult) {
        text = Self.normalized(result.textResult.fullText)
        for code in result.barcodes { labels.insert(code.type == .qr ? .qr : .barcodes) }
        let boxes = result.textResult.lines.filter { !$0.text.isEmpty && $0.boundingBox.width >= 0.15 }
            .map(\.normalizedBoundingBox)
        if boxes.count >= 3, let top = boxes.map(\.midY).max(), let bottom = boxes.map(\.midY).min(),
           top - bottom >= 0.2 { labels.insert(.documents) }

        let transaction = #/\b(hoa don|don hang|tong cong|thanh toan|receipt|invoice|total|paid|payment)\b/#
        let amount = #/(([$€£₫]|\b(usd|vnd))\s*\d+|\d[\d.,]*\s*(vnd|d|usd|eur)\b|\d[\d.,]*\s*[₫€£$]|\b(total|tong cong)\s*:?\s*\d+[.,]\d{2}\b)/#
        let merchantOrDate = #/\b(store|shop|merchant|seller|cua hang|sieu thi|nguoi ban)\b|\b\d{1,4}[-/.]\d{1,2}[-/.]\d{1,4}\b/#
        if text.contains(transaction), text.contains(amount), text.contains(merchantOrDate) {
            labels.insert(.receipts)
        }
    }
}

struct PhotoContentReport: Sendable {
    var items: [PhotoAsset.ID: PhotoContent] = [:]
    var failures = 0
}

struct PhotoContentAnalyzer: Sendable {
    // Vision language identifiers can differ from the locale identifier on the same Mac.
    static let options: VisionAnalysisOptions = {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let languages = ["vi", "en"].compactMap { code in
            supported.first { $0 == code || $0.hasPrefix(code + "-") }
        }
        return VisionAnalysisOptions(textConfig: .init(languages: languages), barcodeTypes: VisionBarcodeType.allCases)
    }()
    private let recognize: @Sendable (CGImage, VisionAnalysisOptions) async throws -> VisionAnalysisResult

    init(_ recognize: @escaping @Sendable (CGImage, VisionAnalysisOptions) async throws -> VisionAnalysisResult = {
        try await VisionEngineService.shared.analyze(image: $0, options: $1)
    }) {
        self.recognize = recognize
    }

    func analyze(_ scan: PhotoScanResult, sources: [PhotoSourceID: any PhotoSource],
                 index: (any PhotoIndexStore)?, progress: @Sendable (Int, Int) -> Void) async -> PhotoScanResult {
        var result = scan
        var report = PhotoContentReport()
        for (i, item) in scan.assets.enumerated() {
            if Task.isCancelled { break }
            defer { progress(i + 1, scan.assets.count) }
            guard item.media == .photo, item.revision != nil, !scan.unverified.contains(item.id),
                  let source = item.sources.compactMap({ sources[$0] }).first else { report.failures += 1; continue }
            do {
                let before = try await source.metadata(for: item.id)
                guard before.id == item.id, before.revision == item.revision else { throw PhotoReadError.unavailable }
                let image = try await source.thumbnail(for: item.id, maxPixelSize: 1600)
                try Task.checkCancellation()
                let analysis = try await recognize(image, Self.options)
                try Task.checkCancellation()
                guard try await source.metadata(for: item.id) == before else { throw PhotoReadError.unavailable }
                report.items[item.id] = PhotoContent(analysis)
            } catch { report.failures += 1 }
        }
        result.content = report
        return await result.checkingLibraryAccess(sources, index: index)
    }
}

package struct PhotoCatalogFilter: Sendable {
    package var day: Date?
    package var format: String?
    package var source: PhotoSourceID?
    package var minimumBytes: Int64

    package init(day: Date? = nil, format: String? = nil, source: PhotoSourceID? = nil, minimumBytes: Int64 = 0) {
        self.day = day
        self.format = format
        self.source = source
        self.minimumBytes = minimumBytes
    }

    func accepts(_ item: PhotoAsset, calendar: Calendar) -> Bool {
        if let day, item.photoDate.map({ calendar.isDate($0, inSameDayAs: day) }) != true { return false }
        if let format, item.details.format != format { return false }
        if let source, !item.sources.contains(source) { return false }
        return minimumBytes <= 0 || (item.byteCount ?? 0) >= minimumBytes
    }
}
