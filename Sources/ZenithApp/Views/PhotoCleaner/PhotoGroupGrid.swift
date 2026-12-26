import SwiftUI
import ZenithCore

extension PhotoAsset {
    var label: String { name ?? String(localized: "Unknown") }
    var location: String { details.path ?? id.scope.label }
    var sizeLabel: String { byteCount.map(photoSize) ?? String(localized: "Unknown size") }
    var protection: String? {
        let reasons: [(PhotoProtection, String)] = [
            (.favorite, String(localized: "Favorite")), (.raw, "RAW"), (.livePhoto, "Live Photo"),
            (.edited, String(localized: "Edited")), (.shared, String(localized: "Shared")),
            (.referenced, String(localized: "Referenced original")), (.hidden, String(localized: "Hidden")),
            (.burst, String(localized: "Burst")), (.sidecar, String(localized: "Linked resources")),
            (.unverified, String(localized: "Unverified"))
        ]
        let labels = reasons.compactMap { protections.contains($0.0) ? $0.1 : nil }
        return labels.isEmpty ? nil : labels.joined(separator: ", ")
    }
}

struct PhotoThumbnail: View {
    @ObservedObject var model: PhotoCleanerModel
    let item: PhotoAsset
    var large = false
    private final class ImageState: ObservableObject {
        @Published var loaded: (PhotoCleanerModel.ImageTicket, CGImage)?
    }
    @StateObject private var imageState = ImageState()

    var body: some View {
        let ticket = model.imageTicket(for: item.id)
        GeometryReader { proxy in
            ZStack {
                Color(nsColor: .quaternaryLabelColor).opacity(0.45)
                if model.unavailable.contains(item.id) {
                    Label("Unavailable", systemImage: "exclamationmark.triangle").font(.caption)
                } else if let loaded = imageState.loaded, loaded.0 == ticket {
                    Image(decorative: loaded.1, scale: 1)
                        .resizable().aspectRatio(contentMode: large ? .fit : .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .clipShape(.rect(cornerRadius: large ? 10 : 13))
        .task(id: ticket) {
            imageState.loaded = nil
            guard !model.unavailable.contains(item.id),
                  let image = try? await model.loadImage(item, size: large ? 2048 : 560),
                  !Task.isCancelled, model.imageTicket(for: item.id) == ticket else { return }
            if large && model.layer == .preview && !model.acceptsPreview(ticket) { return }
            imageState.loaded = (ticket, image)
        }
    }
}

struct PhotoGroupGrid: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        GeometryReader { geometry in
            let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: geometry.size.width < 780 ? 2 : 3)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 18) {
                        ForEach(Array(model.groups.enumerated()), id: \.element.id) { offset, group in
                            VStack(spacing: 12) {
                                HStack {
                                    Text(String(localized: "Group") + " " + (offset + 1).formatted()).font(.headline)
                                    Text(verbatim: "·").foregroundStyle(.tertiary)
                                    Text(group.members.count, format: .number).foregroundStyle(.secondary)
                                    Text("Photos").foregroundStyle(.secondary)
                                    Spacer()
                                    if let match = model.match(group) {
                                        if let sequence = match.sequence {
                                            Text(sequence == .burst ? String(localized: "Burst") : String(localized: "Estimated burst"))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Button("Ignore group") { Task { await model.ignore(group) } }.buttonStyle(.link)
                                    }
                                    Button { model.compare(group.members[0].id) } label: {
                                        Label("Compare", systemImage: "rectangle.split.2x1")
                                    }.buttonStyle(.link)
                                }
                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(Array(group.members.enumerated()), id: \.element.id) { index, item in
                                        PhotoTile(model: model, item: item, index: index + 1,
                                                  keeper: model.keeper(group)?.id == item.id, match: model.match(group))
                                            .id(item.id)
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 18)
                }
                .onChange(of: model.focus) { _, id in
                    if model.layer == .grid, let id { scroll.scrollTo(id) }
                }
                .onChange(of: model.layer) { _, layer in
                    if layer == .grid, let id = model.focus { scroll.scrollTo(id) }
                }
            }
        }
    }
}

private struct PhotoTile: View {
    @ObservedObject var model: PhotoCleanerModel
    let item: PhotoAsset
    let index: Int
    let keeper: Bool
    let match: PhotoMatch?

    private var selected: Bool { model.policy.selected.contains(item.id) }
    private var enabled: Bool { model.policy.maySelect(item.id) }
    private var state: String {
        if model.unavailable.contains(item.id) { return String(localized: "Unavailable") }
        if model.policy.ambiguous.contains(item.id), item.id.scope == .files { return String(localized: "Possible Photos reference") }
        if keeper { return model.policy.mayKeep(item.id) ? String(localized: "Keep") : String(localized: "Read only") }
        if !enabled { return item.protection ?? String(localized: "Protected") }
        return selected ? String(localized: "Selected") : String(localized: "Not selected")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .top) {
                Button { model.openPreview(item.id) } label: {
                    PhotoThumbnail(model: model, item: item)
                        .aspectRatio(1.55, contentMode: .fit)
                        .overlay {
                            RoundedRectangle(cornerRadius: 13)
                                .strokeBorder(Color.accentColor, lineWidth: selected ? 3 : model.focus == item.id ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([index.formatted(), item.label, item.location, state, item.protection].compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint(Text("Quick Look"))
                HStack(alignment: .top) {
                    if !enabled {
                        Label(state, systemImage: keeper && model.policy.mayKeep(item.id) ? "checkmark.shield.fill" : "lock.fill")
                            .font(.caption.weight(.semibold)).lineLimit(2)
                            .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(.black.opacity(0.72), in: Capsule())
                            .allowsHitTesting(false)
                    }
                    Spacer()
                    if enabled {
                        Button { model.toggle(item.id) } label: {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .medium))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, selected ? Color.accentColor : Color.black.opacity(0.35))
                                .background(selected ? Color.accentColor : .black.opacity(0.28), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.label)
                        .accessibilityValue(state)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(10)
            }
            HStack(spacing: 6) {
                Text(item.label).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                Spacer(minLength: 0)
                Text(item.sizeLabel).foregroundStyle(.secondary).fixedSize()
            }.font(.callout)
            Text(item.location).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
            if let match {
                PhotoEvidence(model: model, match: match, item: item)
                if !keeper && model.policy.mayKeep(item.id) {
                    Button("Keep this photo") { model.keep(item.id) }.buttonStyle(.link).font(.callout)
                }
            }
        }
        .help(item.location)
        .contextMenu {
            Button("Quick Look") { model.openPreview(item.id) }
            Button("Compare") { model.compare(item.id) }
            Button("Keep this photo") { model.keep(item.id) }.disabled(!model.policy.mayKeep(item.id) || keeper)
        }
    }
}

struct PhotoComparisonList: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        if let comparison = model.comparison {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Label("Read only", systemImage: "lock.fill").foregroundStyle(.secondary)
                    Text("Not found in the other source").font(.headline)
                    Picker("Not found in the other source", selection: $model.compareFromFiles) {
                        Text(String(localized: "Files") + " → " + String(localized: "Apple Photos")).tag(true)
                        Text(String(localized: "Apple Photos") + " → " + String(localized: "Files")).tag(false)
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(model.scannedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(model.sources) { source in
                        let complete = source.folder == nil ? comparison.libraryComplete : comparison.filesComplete
                        HStack {
                            Label(source.folder?.path ?? String(localized: "Apple Photos"),
                                  systemImage: complete ? "checkmark.circle" : "exclamationmark.triangle")
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(comparison.counts[source.id, default: 0], format: .number).monospacedDigit()
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    if model.compareFromFiles ? comparison.libraryComplete : comparison.filesComplete {
                        let missing = comparison.missing(fromFiles: model.compareFromFiles)
                        if missing.isEmpty { Text("No matching items").foregroundStyle(.secondary) }
                        rows(missing)
                    } else {
                        Label("Incomplete scan. Absence cannot be verified.", systemImage: "questionmark.circle")
                            .foregroundStyle(.orange)
                    }
                    Text("Unverified").font(.headline)
                    rows(comparison.unverified)
                    Text("In both sources").font(.headline)
                    ForEach(comparison.matches, id: \.self) { ids in
                        rows(ids)
                        Divider()
                    }
                }.padding(24)
            }
        } else {
            ContentUnavailableView("Select Apple Photos and a folder", systemImage: "arrow.left.arrow.right")
        }
    }

    private func rows(_ ids: Set<PhotoAsset.ID>) -> some View {
        let items = ids.compactMap { model.asset($0) }.sorted { $0.location < $1.location }
        return ForEach(items) { item in
            Button { model.openPreview(item.id) } label: {
                PhotoLine(model: model, item: item)
            }.buttonStyle(.plain)
        }
    }
}

struct PhotoLine: View {
    @ObservedObject var model: PhotoCleanerModel
    let item: PhotoAsset

    var body: some View {
        HStack(spacing: 12) {
            PhotoThumbnail(model: model, item: item).frame(width: 64, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label).fontWeight(.medium)
                Text(item.location).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }.lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(item.sizeLabel).monospacedDigit()
        }.help(item.location)
    }
}
