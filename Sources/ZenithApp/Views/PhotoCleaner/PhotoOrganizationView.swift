import SwiftUI
import UniformTypeIdentifiers
import ZenithCore

private extension PhotoContentCategory {
    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .documents: String(localized: "Documents")
        case .receipts: String(localized: "Receipts")
        case .qr: String(localized: "QR code")
        case .barcodes: String(localized: "Barcode")
        }
    }
}

struct PhotoOrganizationControls: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        switch model.page {
        case .content:
            if model.hasContentScan {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Search", text: Binding(get: { model.query }, set: model.searchContent))
                            .textFieldStyle(.roundedBorder)
                            .disableAutocorrection(true)
                        Picker("Text and codes", selection: Binding(get: { model.category }, set: model.selectContent)) {
                            ForEach(PhotoContentCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    if model.contentFailures > 0 {
                        Label(String(localized: "Could not analyze") + " " + model.contentFailures.formatted(),
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else {
                        Text("Search text stays in this session.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case .videos:
            Picker("Videos", selection: Binding(get: { model.duplicateVideos }, set: model.showVideoDuplicates)) {
                Text("Large videos").tag(false)
                Text("Duplicate videos").tag(true)
            }.labelsHidden().fixedSize()
            if model.duplicateVideos {
                Text(String(localized: "Groups") + " " + model.videoGroups.count.formatted())
            } else {
                TextField("Minimum bytes", value: Binding(get: { model.videoMinimum }, set: model.setVideoMinimum),
                          format: .number).textFieldStyle(.roundedBorder).frame(maxWidth: 135)
                Text(photoSize(model.videoMinimum)).font(.caption)
            }
        case .filters: filters
        default: EmptyView()
        }
    }

    private func binding<T>(_ key: WritableKeyPath<PhotoCatalogFilter,T>) -> Binding<T> {
        Binding(get: { model.filter[keyPath: key] }, set: { value in
            var next = model.filter
            next[keyPath: key] = value
            model.applyFilter(next)
        })
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Photo sources", selection: binding(\.source)) {
                    Text("Photo sources").tag(nil as PhotoSourceID?)
                    ForEach(model.sources) { source in
                        Text(source.folder?.lastPathComponent ?? String(localized: "Apple Photos"))
                            .tag(Optional(source.id)).help(source.folder?.path ?? String(localized: "Apple Photos"))
                    }
                }.labelsHidden()
                Picker("Format", selection: binding(\.format)) {
                    Text("Format").tag(nil as String?)
                    ForEach(model.formats, id: \.self) { type in
                        Text(UTType(type)?.preferredFilenameExtension?.uppercased() ?? type).tag(Optional(type))
                    }
                }.labelsHidden()
                Button("Reset") { model.applyFilter(.init()) }
            }
            HStack {
                Toggle("Date", isOn: Binding(get: { model.filter.day != nil }, set: { enabled in
                    binding(\.day).wrappedValue = enabled ? Date() : nil
                }))
                DatePicker("Date", selection: Binding(get: { model.filter.day ?? Date() },
                           set: { binding(\.day).wrappedValue = $0 }), displayedComponents: .date)
                    .labelsHidden().disabled(model.filter.day == nil)
                Spacer()
                Text("Minimum bytes").font(.caption).foregroundStyle(.secondary)
                TextField("Minimum bytes", value: binding(\.minimumBytes), format: .number)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 135)
            }
        }
    }
}

struct PhotoContentLabels: View {
    @ObservedObject var model: PhotoCleanerModel
    let item: PhotoAsset

    var body: some View {
        ForEach(model.labels(for: item.id), id: \.self) { label in
            HStack {
                Label(label.title, systemImage: "tag").foregroundStyle(.secondary)
                if label == .documents || label == .receipts {
                    Button { model.removeLabel(label, from: item.id) } label: {
                        Label("Remove label", systemImage: "xmark.circle").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).help("Remove label")
                }
            }.font(.caption)
        }
    }
}

struct PhotoHistoryView: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Label("On this Mac only", systemImage: "lock.shield").foregroundStyle(.secondary)
                Spacer()
                Button("Clear history", role: .destructive) { model.confirmClearHistory = true }
                    .disabled(model.history.isEmpty && !model.historyFailed)
                    .confirmationDialog("Clear history?", isPresented: $model.confirmClearHistory) {
                        Button("Clear history", role: .destructive) { Task { await model.clearHistory() } }
                        Button("Cancel", role: .cancel) {}
                    }
            }.padding(.horizontal, 24).padding(.top)
            if model.historyFailed {
                Label("History unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).padding(.horizontal, 24)
            }
            if model.history.isEmpty {
                ContentUnavailableView("No cleanup history", systemImage: "clock.arrow.circlepath")
            } else {
                List(Array(model.history.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(entry.files ? String(localized: "Files") : String(localized: "Apple Photos"),
                                  systemImage: entry.files ? "folder" : "photo.on.rectangle.angled").font(.headline)
                            Spacer()
                            Text(entry.date.formatted(date: .abbreviated, time: .standard))
                        }
                        Text(summary(entry)).foregroundStyle(.secondary).font(.callout)
                    }.padding(.vertical, 8).accessibilityElement(children: .combine)
                }
            }
        }.task { await model.loadHistory() }
    }

    private func summary(_ entry: PhotoHistoryEntry) -> String {
        var parts = [String(localized: "Processed") + " \(entry.processed)/\(entry.total)", photoSize(entry.bytes)]
        for (title, count) in [(String(localized: "Skipped"), entry.skipped), (String(localized: "Errors"), entry.failed),
                               (String(localized: "Cancelled"), entry.cancelled), (String(localized: "Unknown"), entry.unknown)]
            where count > 0 { parts.append(title + " " + count.formatted()) }
        return parts.joined(separator: "  ·  ")
    }
}
