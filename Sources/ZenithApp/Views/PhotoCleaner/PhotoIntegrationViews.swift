import SwiftUI
import ZenithCore

struct PhotoIslandProgress: View {
    let size: CGFloat
    @ObservedObject var controller: PhotoCleanerWindowController = .shared

    var body: some View {
        if let progress = controller.activity {
            VStack(spacing: 1) {
                ProgressView(value: progress.total.flatMap { $0 > 0 ? Double(progress.processed) / Double($0) : nil })
                    .progressViewStyle(.linear).tint(.white)
                Text(progress.processed, format: .number.notation(.compactName))
                    .monospacedDigit().font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
            .padding(3).frame(width: size, height: size)
            .background(.blue, in: .rect(cornerRadius: size * 0.36))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(progress.analyzing ? Text("Analyzing originals…") : Text("Scanning…"))
            .accessibilityValue(Text(progress.processed, format: .number))
            .allowsHitTesting(false)
        }
    }
}

/// The AppKit hosting view handles the actual pasteboard. Use the rendered target's bounds
/// rather than guessing its position on displays with different notch geometry.
struct PhotoShelfTarget: NSViewRepresentable {
    @MainActor private static weak var target: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Self.target = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) { Self.target = nsView }

    @MainActor static func contains(_ point: NSPoint, window: NSWindow?) -> Bool {
        guard let target, let window, target.window === window, !target.isHiddenOrHasHiddenAncestor else { return false }
        return target.bounds.contains(target.convert(point, from: nil))
    }
}

struct PhotoScanNotice: View {
    let count: Int
    let review: () -> Void

    var body: some View {
        Button(action: review) {
            HStack(spacing: 12) {
                Image(systemName: "photo.stack.fill").font(.title).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clean Photos").font(.headline)
                    Text(String(localized: "New verified copies") + " · " + count.formatted()).font(.callout)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: .rect(cornerRadius: 18))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Review"))
    }
}

struct PhotoSettingsView: View {
    @ObservedObject var model: PhotoCleanerModel

    var body: some View {
        Form {
            Section {
                Picker("Scheduled scan", selection: Binding(get: { model.automation.frequency }, set: { frequency in
                    Task { await model.configureSchedule(frequency) }
                })) {
                    Text("Off").tag(PhotoFrequency.off)
                    Text("Every day").tag(PhotoFrequency.daily).disabled(model.sources.isEmpty)
                    Text("Every week").tag(PhotoFrequency.weekly).disabled(model.sources.isEmpty)
                }
                if let next = model.automation.next {
                    LabeledContent("Next scan", value: next.formatted(date: .abbreviated, time: .shortened))
                    Button("Use current sources") { Task { await model.configureSchedule(model.automation.frequency) } }
                        .disabled(model.sources.isEmpty)
                }
            } header: {
                Label("Exact duplicates", systemImage: "calendar.badge.clock")
            } footer: {
                Text("While Zenith is running, scan the selected sources and notify me of new copies. No automatic removal.")
            }

            Section {
                ForEach(model.sources) { source in
                    HStack {
                        Image(systemName: source.folder == nil ? "photo.on.rectangle.angled" : "folder")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.folder?.path ?? String(localized: "Apple Photos"))
                                .lineLimit(1).truncationMode(.middle)
                                .help(source.folder?.path ?? String(localized: "Apple Photos"))
                            HStack {
                                status(model.access[source.id])
                                if model.automation.includes(source.id) {
                                    Label("Scheduled scan", systemImage: "calendar")
                                }
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove source") { Task { await model.remove(source.id) } }
                    }
                }
                Button("System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } header: {
                Label("Photo sources", systemImage: "lock.shield")
            } footer: {
                Text("Removing a source clears its index and schedule. Your originals stay in place.")
            }

            Section {
                LabeledContent("Analysis cache", value: model.cacheBytes.map(photoSize) ?? String(localized: "Unavailable"))
                Button("Clear cache", role: .destructive) { model.confirmClearCache = true }
                    .disabled(model.cacheBytes == nil)
                    .confirmationDialog("Clear analysis cache?", isPresented: $model.confirmClearCache) {
                        Button("Clear cache", role: .destructive) { Task { await model.clearAnalysisCache() } }
                        Button("Cancel", role: .cancel) {}
                    }
            } header: {
                Label("On this Mac only", systemImage: "internaldrive")
            } footer: {
                Text("The next scan rebuilds the index. History and exclusions are kept.")
            }
        }
        .formStyle(.grouped).disabled(model.busy)
        .task { await model.refreshSettings() }
    }

    @ViewBuilder private func status(_ value: PhotoCleanerModel.PhotoAccessStatus?) -> some View {
        switch value {
        case .authorized: Text("Access granted")
        case .limited: Text("Limited access")
        case .denied: Text("Access denied")
        case .unavailable: Text("Unavailable")
        case nil: Text("Checking access…")
        }
    }
}
