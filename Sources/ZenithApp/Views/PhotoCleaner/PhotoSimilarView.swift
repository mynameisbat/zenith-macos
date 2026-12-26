import SwiftUI
import ZenithCore

struct PhotoSimilarView: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        if model.analyzedSimilar {
            VStack(spacing: 10) {
                HStack {
                    Picker("Similarity", selection: Binding(get: { model.level }, set: model.setLevel)) {
                        Text("Strict").tag(SimilarityLevel.strict)
                        Text("Balanced").tag(SimilarityLevel.balanced)
                        Text("Wide").tag(SimilarityLevel.wide)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)
                    Spacer()
                    Toggle("Show suggestions", isOn: Binding(get: { model.suggestions }, set: { _ in model.toggleSuggestions() }))
                        .toggleStyle(.checkbox)
                }.padding(.horizontal, 24)
                if model.skippedSimilar > 0 || model.hasIgnored {
                    HStack {
                        if model.skippedSimilar > 0 {
                            Label("Could not analyze", systemImage: "exclamationmark.triangle")
                            Text(model.skippedSimilar, format: .number)
                        }
                        Spacer()
                        if model.hasIgnored {
                            Button("Restore ignored groups") { Task { await model.restoreIgnored() } }.buttonStyle(.link)
                        }
                    }.font(.callout).padding(.horizontal, 24)
                }
                if model.groups.isEmpty {
                    if model.skippedSimilar > 0 && model.skippedSimilar == model.summary.count {
                        ContentUnavailableView("Visual analysis unavailable", systemImage: "photo.badge.exclamationmark")
                    } else {
                        ContentUnavailableView("No similar groups to review", systemImage: "photo.stack")
                    }
                } else {
                    PhotoGroupGrid(model: model)
                }
            }.padding(.top, 16)
        } else {
            ContentUnavailableView {
                Label("Scan for similar photos on this Mac", systemImage: "photo.stack")
            } actions: {
                Button("Scan") { Task { await model.scan() } }.disabled(!model.canScan)
            }
        }
    }
}

struct PhotoEvidence: View {
    @ObservedObject var model: PhotoCleanerModel
    let match: PhotoMatch
    let item: PhotoAsset

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.suggestions && match.best == item.id {
                Label("Suggested pick", systemImage: "star.fill").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                if !match.reasons.isEmpty {
                    Text(match.reasons.map(\.label).joined(separator: " · ")).foregroundStyle(.secondary)
                }
            }
            if let warnings = match.warnings[item.id], !warnings.isEmpty {
                Text(warnings.map(\.label).joined(separator: " · ")).foregroundStyle(.secondary)
            }
        }.font(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

private extension PhotoSignal {
    var label: String {
        switch self {
        case .aesthetics: String(localized: "Higher aesthetic score")
        case .sharpness: String(localized: "Sharper detail")
        case .face: String(localized: "Better face quality")
        case .resolution: String(localized: "Higher resolution")
        case .exposure: String(localized: "Less clipping")
        case .shadows: String(localized: "Lost shadow detail")
        case .highlights: String(localized: "Lost highlight detail")
        @unknown default: ""
        }
    }
}
