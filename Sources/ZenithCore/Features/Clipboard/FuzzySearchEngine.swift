import Foundation

// MARK: - Fuzzy Search Engine

/// High-performance fuzzy and substring search engine.
/// Meets the <5ms SLA for 500 items via fast string scanning, pre-folded search tokens, and zero ICU collation overhead.
public struct FuzzySearchEngine: Sendable {
    public init() {}

    /// Filters and ranks items according to the query.
    public func search(query: String, in items: [ClipboardItem]) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        guard !items.isEmpty else { return [] }

        // Short-circuit pathological queries exceeding content window
        if trimmed.count > 4000 { return [] }

        // Upfront query sanitation & length clamping
        let clamped = trimmed.count > 120 ? String(trimmed.prefix(120)) : trimmed
        let queryHasNonASCII = clamped.utf8.contains(where: { $0 >= 0x80 })
        let lowerQuery = clamped.lowercased()
        let foldedQuery = queryHasNonASCII ? clamped.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased() : lowerQuery
        let queryLen = lowerQuery.count

        let spaceQuery = " " + lowerQuery
        let newlineQuery = "\n" + lowerQuery
        let spaceFolded = " " + foldedQuery
        let newlineFolded = "\n" + foldedQuery

        let typeScoreQuery = queryLen <= 8 ? lowerQuery : nil
        let queryBytes = Array(lowerQuery.utf8)
        let queryScalars = (queryLen >= 2 && queryLen <= 4 && queryHasNonASCII) ? Array(foldedQuery.unicodeScalars) : nil

        var scored: [(item: ClipboardItem, score: Int)] = []
        scored.reserveCapacity(items.count)

        for item in items {
            if let score = calculateScore(
                lowerQuery: lowerQuery,
                foldedQuery: foldedQuery,
                queryLen: queryLen,
                spaceQuery: spaceQuery,
                newlineQuery: newlineQuery,
                spaceFolded: spaceFolded,
                newlineFolded: newlineFolded,
                queryHasNonASCII: queryHasNonASCII,
                typeScoreQuery: typeScoreQuery,
                queryBytes: queryBytes,
                queryScalars: queryScalars,
                item: item
            ) {
                scored.append((item, score))
            }
        }

        // Sort descending by score, tie-break by newer timestamp first
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.item.timestamp > rhs.item.timestamp
        }

        return scored.map(\.item)
    }

    private func calculateScore(
        lowerQuery: String,
        foldedQuery: String,
        queryLen: Int,
        spaceQuery: String,
        newlineQuery: String,
        spaceFolded: String,
        newlineFolded: String,
        queryHasNonASCII: Bool,
        typeScoreQuery: String?,
        queryBytes: [UInt8],
        queryScalars: [UnicodeScalar]?,
        item: ClipboardItem
    ) -> Int? {
        var score = 0
        let normPreview = item.normalizedPreview
        let isPureASCII = !queryHasNonASCII && item.isASCIIOnly
        let previewLen = item.previewCount

        // 1. Preview matching rules (skipped if query is longer than candidate preview)
        if queryLen <= previewLen {
            if isPureASCII {
                // Pure ASCII Fast-Path
                if normPreview == lowerQuery {
                    score = 1000
                } else if normPreview.hasPrefix(lowerQuery) {
                    score = 500
                } else if let range = normPreview.range(of: lowerQuery, options: .literal) {
                    let isWordBoundary: Bool = {
                        if range.lowerBound == normPreview.startIndex { return true }
                        let prevChar = normPreview[normPreview.index(before: range.lowerBound)]
                        return prevChar == " " || prevChar == "\n" || prevChar == "\t"
                    }()
                    if isWordBoundary {
                        score = 350
                    } else {
                        let distance = normPreview.utf8.distance(from: normPreview.utf8.startIndex, to: range.lowerBound.samePosition(in: normPreview.utf8) ?? normPreview.utf8.startIndex)
                        score = 250 + max(0, 50 - distance)
                    }
                }
            } else {
                // Unicode / Diacritic Fast-Path (Pre-folded, Zero ICU calls)
                let foldedPreview = item.foldedPreview
                if foldedPreview == foldedQuery {
                    score = 1000
                } else if foldedPreview.hasPrefix(foldedQuery) {
                    score = 500
                } else if let range = foldedPreview.range(of: foldedQuery, options: .literal) {
                    let isWordBoundary: Bool = {
                        if range.lowerBound == foldedPreview.startIndex { return true }
                        let prevChar = foldedPreview[foldedPreview.index(before: range.lowerBound)]
                        return prevChar == " " || prevChar == "\n" || prevChar == "\t"
                    }()
                    if isWordBoundary {
                        score = 350
                    } else {
                        let distance = foldedPreview.utf8.distance(from: foldedPreview.utf8.startIndex, to: range.lowerBound.samePosition(in: foldedPreview.utf8) ?? foldedPreview.utf8.startIndex)
                        score = 250 + max(0, 50 - distance)
                    }
                }
            }
        }

        // 2. Explicit type query search
        var typeScore = 0
        if let tq = typeScoreQuery {
            typeScore = calculateTypeScore(query: tq, itemType: item.itemType)
            score += typeScore
        }

        // 3. Substring in body content (only if preview didn't match and content exists)
        if score == 0, let contentPrefix = item.searchContentPrefix, queryLen <= item.searchContentPrefixCount {
            if isPureASCII {
                if let range = contentPrefix.range(of: lowerQuery, options: .literal) {
                    let distance = contentPrefix.utf8.distance(from: contentPrefix.utf8.startIndex, to: range.lowerBound.samePosition(in: contentPrefix.utf8) ?? contentPrefix.utf8.startIndex)
                    score = 150 + max(0, 30 - distance)
                }
            } else if let foldedContent = item.foldedContentPrefix {
                if let range = foldedContent.range(of: foldedQuery, options: .literal) {
                    let distance = foldedContent.utf8.distance(from: foldedContent.utf8.startIndex, to: range.lowerBound.samePosition(in: foldedContent.utf8) ?? foldedContent.utf8.startIndex)
                    score = 150 + max(0, 30 - distance)
                }
            }
        }

        // 4. Fuzzy subsequence match (short queries 2...4 chars when no other match)
        let isEligibleForFuzzySubsequence = score == 0 && typeScore == 0 && (2...4).contains(queryLen) && queryLen <= previewLen
        if isEligibleForFuzzySubsequence {
            if isPureASCII {
                if let subseq = fuzzySubsequenceScoreASCII(queryBytes: queryBytes, target: normPreview) {
                    score = subseq
                }
            } else if let scalars = queryScalars {
                if let subseq = fuzzySubsequenceScoreUnicode(queryScalars: scalars, target: item.foldedPreview) {
                    score = subseq
                }
            }
        }

        // 5. Pinned item affinity bonus
        if score > 0 && item.isPinned {
            score += 15
        }

        return score > 0 ? score : nil
    }

    private func calculateTypeScore(query: String, itemType: ClipboardItemType) -> Int {
        switch itemType {
        case .image:
            if ["image", "img", "picture", "png", "tiff"].contains(query) { return 300 }
        case .richText:
            if ["rtf", "rich", "richtext"].contains(query) { return 300 }
        case .plainText:
            if ["text", "txt", "plain"].contains(query) { return 300 }
        }
        return 0
    }

    private func fuzzySubsequenceScoreASCII(queryBytes: [UInt8], target: String) -> Int? {
        var qIdx = 0
        let qLen = queryBytes.count
        var consecutive = 0
        var score = 50
        var lastTargetOffset = 0
        var currentTargetOffset = 0

        for byte in target.utf8 {
            if byte == queryBytes[qIdx] {
                let gap = currentTargetOffset - lastTargetOffset - 1
                if gap > 0 {
                    score -= min(gap, 10)
                    consecutive = 0
                } else {
                    consecutive += 1
                    score += (consecutive * 15)
                }
                lastTargetOffset = currentTargetOffset
                qIdx += 1
                if qIdx == qLen {
                    return max(1, score)
                }
            }
            currentTargetOffset += 1
        }
        return nil
    }

    private func fuzzySubsequenceScoreUnicode(queryScalars: [UnicodeScalar], target: String) -> Int? {
        var qIdx = 0
        let qLen = queryScalars.count
        var consecutive = 0
        var score = 50
        var lastTargetOffset = 0
        var currentTargetOffset = 0

        for scalar in target.unicodeScalars {
            if scalar == queryScalars[qIdx] {
                let gap = currentTargetOffset - lastTargetOffset - 1
                if gap > 0 {
                    score -= min(gap, 10)
                    consecutive = 0
                } else {
                    consecutive += 1
                    score += (consecutive * 15)
                }
                lastTargetOffset = currentTargetOffset
                qIdx += 1
                if qIdx == qLen {
                    return max(1, score)
                }
            }
            currentTargetOffset += 1
        }
        return nil
    }
}
