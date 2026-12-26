import SwiftUI
import ZenithCore

/// These pages only expose previews and filters. Selection and removal stay in verified groups.
struct PhotoCatalogView: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                filters
                Spacer(minLength: 0)
                Label("Read only", systemImage: "lock.fill").font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).padding(.vertical, 14)
            Divider()
            if model.page == .content && !model.hasContentScan {
                ContentUnavailableView {
                    Label("Text and codes", systemImage: model.page.icon)
                } description: {
                    Text("Search text stays in this session.")
                } actions: {
                    Button("Scan") { Task { await model.scan() } }.disabled(!model.canScan)
                }
            } else if model.page == .blurry && !model.hasBlurScan {
                ContentUnavailableView {
                    Label("Check sharpness on this Mac", systemImage: "camera.aperture")
                } actions: {
                    Button("Scan") { Task { await model.scan() } }.disabled(!model.canScan)
                }
            } else if model.browseItems.isEmpty {
                empty
            } else {
                grid
            }
        }
    }

    @ViewBuilder private var filters: some View {
        switch model.page {
        case .filters, .videos, .content:
            PhotoOrganizationControls(model: model)
        case .screenshots:
            Picker("Age", selection: Binding(get: { model.age }, set: model.setAge)) {
                Text("All").tag(PhotoScreenshotAge.all)
                Text("Older than 7 days").tag(PhotoScreenshotAge.over7)
                Text("Older than 30 days").tag(PhotoScreenshotAge.over30)
                Text("Older than 90 days").tag(PhotoScreenshotAge.over90)
                Text("Unknown date").tag(PhotoScreenshotAge.undated)
            }.fixedSize()
        case .large:
            Text("Minimum bytes").foregroundStyle(.secondary)
            TextField("Minimum bytes", value: Binding(get: { model.minimumBytes }, set: model.setMinimumBytes),
                      format: .number)
                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().frame(maxWidth: 180)
            Menu {
                ForEach([5, 10, 25, 50, 100], id: \.self) { mb in
                    let size = Int64(mb) * 1_000_000
                    Button(photoSize(size)) { model.setMinimumBytes(size) }
                }
            } label: {
                Text(photoSize(model.minimumBytes))
            }.fixedSize()
        case .blurry:
            if model.hasBlurScan {
                Label("Insufficient detail", systemImage: "questionmark.circle")
                Text(model.blurUncertain, format: .number).monospacedDigit()
                if model.blurFailures > 0 {
                    Label("Could not analyze", systemImage: "exclamationmark.triangle")
                    Text(model.blurFailures, format: .number).monospacedDigit()
                }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var empty: some View {
        switch model.page {
        case .screenshots: ContentUnavailableView("No screenshots match this filter", systemImage: model.page.icon)
        case .large: ContentUnavailableView("No photos meet this size", systemImage: model.page.icon)
        case .blurry:
            if model.summary.count > 0 && model.blurFailures + model.blurUncertain >= model.summary.count {
                ContentUnavailableView("Sharpness could not be assessed", systemImage: model.page.icon)
            } else {
                ContentUnavailableView("No possible blur detected", systemImage: model.page.icon)
            }
        default: ContentUnavailableView("No matching items", systemImage: model.page.icon)
        }
    }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 228), spacing: 16, alignment: .top)], spacing: 20) {
                    ForEach(model.browseItems) { item in
                        VStack(alignment: .leading) {
                            Button { model.openPreview(item.id) } label: {
                                tile(item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint(Text("Quick Look"))
                            .help(item.location)
                            .id(item.id)
                            if model.page == .content {
                                PhotoContentLabels(model: model, item: item)
                            }
                        }
                    }
                }.padding(.horizontal, 24).padding(.vertical, 18)
            }
            .onChange(of: model.focus) { _, id in
                if let id, model.layer == .grid { scroll.scrollTo(id) }
            }
            .onChange(of: model.layer) { _, layer in
                if layer == .grid, let id = model.focus { scroll.scrollTo(id) }
            }
        }
    }

    private func tile(_ item: PhotoAsset) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotoThumbnail(model: model, item: item)
                .aspectRatio(1.55, contentMode: .fit)
                .overlay {
                    if model.focus == item.id {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
            HStack {
                Text(item.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(item.sizeLabel).monospacedDigit().fixedSize()
            }
            Text(item.photoDate?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Unknown date"))
                .foregroundStyle(.secondary).font(.callout)
            Text(item.location).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).font(.caption)
            if model.page == .videos, model.duplicateVideos, let n = model.videoGroupNumber(item.id) {
                Label(String(localized: "Group") + " " + n.formatted(), systemImage: "film.stack").foregroundStyle(.tint)
            }
            if let reason = item.protection {
                Label(reason, systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}
