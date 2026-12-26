import AppKit
import SwiftUI
import ZenithCore

extension PhotoCleanerModel.Page {
    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .duplicates: String(localized: "Exact duplicates")
        case .similar: String(localized: "Similar photos")
        case .screenshots: String(localized: "Screenshots")
        case .blurry: String(localized: "Possible blur")
        case .large: String(localized: "Large photos")
        case .content: String(localized: "Text and codes")
        case .filters: String(localized: "Photo filters")
        case .videos: String(localized: "Videos")
        case .settings: String(localized: "Settings")
        case .history: String(localized: "Cleanup history")
        case .comparison: String(localized: "Compare sources")
        }
    }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .duplicates: "square.on.square"
        case .similar: "photo.stack"
        case .screenshots: "camera.viewfinder"
        case .blurry: "camera.aperture"
        case .large: "externaldrive"
        case .content: "text.viewfinder"
        case .filters: "line.3.horizontal.decrease.circle"
        case .videos: "film"
        case .settings: "gearshape"
        case .history: "clock.arrow.circlepath"
        case .comparison: "arrow.left.arrow.right"
        }
    }
}

extension PhotoCleanerModel.Notice {
    var label: String {
        switch self {
        case .denied: String(localized: "Allow Photos access in System Settings or scan folders.")
        case .limited: String(localized: "Only photos you allowed are visible.")
        case .inaccessible: String(localized: "A source is unavailable. Check access and scan again.")
        case .changed: String(localized: "An original changed or is unavailable. Scan again.")
        case .cache: String(localized: "Cache unavailable. Results are for this session only.")
        case .protectedList(let problem): problem.message
        }
    }
}

extension PhotoRemovalScope {
    var label: String {
        switch self {
        case .files: String(localized: "Files")
        case .library: String(localized: "Apple Photos")
        }
    }
}

func photoSize(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file, allowedUnits: .all, spellsOutZero: false))
}

struct PhotoCleanerView: View {
    @ObservedObject var model: PhotoCleanerModel
    private var pictures: URL { URL.picturesDirectory }
    private var picturesSource: PhotoCleanerModel.Source? {
        model.sources.first { $0.folder?.standardizedFileURL.path == pictures.standardizedFileURL.path }
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 776
            HStack(spacing: 0) {
                if !compact {
                    sidebar.frame(width: 216)
                    Divider()
                }
                VStack(spacing: 0) {
                    header(compact)
                    Divider()
                    if let report = model.report, model.page != .history {
                        PhotoReport(report: report, dismiss: model.dismissReport)
                    }
                    if model.page != .history { notices }
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.reviewingGroups && !model.busy {
                        Divider()
                        footer
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
            }
            .accessibilityHidden(model.layer != .grid)
            .disabled(model.layer != .grid)
            .overlay {
                if model.layer != .grid { PhotoInspector(model: model) }
            }
        }
        .onChange(of: model.policy.selected.count) { _, count in
            if NSWorkspace.shared.isVoiceOverEnabled {
                AccessibilityNotification.Announcement(String(localized: "Selected") + " " + count.formatted()).post()
            }
        }
        .onChange(of: model.phase) { _, phase in
            guard NSWorkspace.shared.isVoiceOverEnabled else { return }
            switch phase {
            case .finished:
                let count = model.page.isCatalog ? (model.page == .videos ? String(localized: "Videos") : String(localized: "Photos")) + " " + model.browseItems.count.formatted()
                                                 : String(localized: "Groups") + " " + model.groups.count.formatted()
                AccessibilityNotification.Announcement(count).post()
            case .failed: AccessibilityNotification.Announcement(String(localized: "Scan failed")).post()
            case .cancelled: AccessibilityNotification.Announcement(String(localized: "Scan cancelled")).post()
            default: break
            }
        }
        .task(id: model.session) {
            guard !model.sources.isEmpty else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                await model.refreshAccess(checkSelection: false)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "photo.stack.fill")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.blue.gradient, in: .rect(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clean Photos").font(.title3.bold())
                    Text(verbatim: "Zenith").foregroundStyle(.secondary).font(.caption)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 18)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    navigation
                    Text("Photo sources").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.leading, 10).padding(.top, 22).padding(.bottom, 4)
                    sourceControls.disabled(model.busy)
                }
                .buttonStyle(.plain)
            }
            Label("On this Mac only", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary).padding(10)
        }
        .padding(.horizontal, 12).padding(.bottom, 6)
        .background(.regularMaterial)
    }

    private var navigation: some View {
        ForEach(PhotoCleanerModel.Page.allCases, id: \.self) { page in
            Button { model.navigate(page) } label: {
                HStack {
                    Image(systemName: page.icon).frame(width: 20).foregroundStyle(.tint)
                    Text(page.title).fontWeight(model.page == page ? .semibold : .regular)
                    Spacer()
                    if page == .duplicates && model.exactCount > 0 {
                        Text(model.exactCount, format: .number).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10).frame(minHeight: 36)
                .background(model.page == page ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(model.page == page ? .isSelected : [])
        }
    }

    private var sourceControls: some View {
        Group {
            sourceButton(String(localized: "Apple Photos"), "photo.on.rectangle.angled", model.hasLibrary) {
                Task { await model.toggleLibrary() }
            }
            sourceButton(String(localized: "Pictures"), "photo", picturesSource != nil) {
                if let picturesSource { Task { await model.remove(picturesSource.id) } }
                else { Task { await model.addFolders([pictures]) } }
            }
            ForEach(model.sources) { source in
                if let url = source.folder, source.id != picturesSource?.id {
                    sourceButton(url.lastPathComponent, "folder", true) { Task { await model.remove(source.id) } }
                        .help(url.path)
                }
            }
            Button { PhotoCleanerWindowController.chooseFolders(model) } label: {
                Label("Add folders…", systemImage: "plus").foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 10)
            }
        }
    }

    private func sourceButton(_ title: String, _ icon: String, _ enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon).foregroundStyle(.tint).frame(width: 20)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(enabled ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 10).frame(minHeight: 34).contentShape(Rectangle())
        }
        .accessibilityAddTraits(enabled ? .isSelected : [])
    }

    private func header(_ compact: Bool) -> some View {
        HStack(spacing: 14) {
            if compact {
                Menu {
                    navigation
                    Divider()
                    sourceControls.disabled(model.busy)
                } label: {
                    Label("Photo sources", systemImage: "sidebar.left").labelStyle(.iconOnly)
                }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.page.title).font(.system(size: 23, weight: .bold))
                if model.phase == .finished, model.page != .history && model.page != .settings {
                    HStack(spacing: 6) {
                        if model.page.isCatalog {
                            Text(model.page == .videos ? String(localized: "Videos") : String(localized: "Photos"))
                            Text(model.browseItems.count, format: .number)
                            Text(verbatim: "·")
                            Text(photoSize(model.browseBytes))
                        } else {
                            Text("Groups")
                            Text(model.groups.count, format: .number)
                            Text(verbatim: "·")
                            Text("Photos")
                            Text(model.summary.count, format: .number)
                            Text(verbatim: "·")
                            Text(photoSize(model.summary.bytes))
                        }
                    }.foregroundStyle(.secondary).font(.callout).monospacedDigit()
                }
            }
            Spacer()
            if [.scanning, .stopping, .validating].contains(model.phase) {
                Button("Cancel") { model.cancel() }.buttonStyle(PhotoActionStyle()).disabled(model.phase == .stopping)
            } else if model.page != .history && model.page != .settings {
                Button { Task { await model.scan() } } label: {
                    Label(model.phase == .finished ? String(localized: "Scan again") : String(localized: "Scan"),
                          systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(PhotoActionStyle(primary: true)).disabled(!model.canScan)
            }
        }.padding(.horizontal, 24).padding(.vertical, 16)
    }

    @ViewBuilder private var notices: some View {
        if let notice = model.notice {
            HStack {
                Label(notice.label, systemImage: "exclamationmark.circle")
                Spacer()
                if notice == .denied {
                    Button("System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if case .protectedList(let problem) = notice {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
            }.padding(10).background(.orange.opacity(0.12))
        }
        if model.discarded > 0 {
            LabeledContent("Selection cleared", value: model.discarded.formatted())
                .font(.callout).padding(8)
        }
        if model.phase == .finished && (model.summary.errors > 0 || model.summary.unverified > 0) {
            HStack {
                Label("Unverified", systemImage: "questionmark.circle")
                Text(model.summary.unverified, format: .number)
                Text("Errors")
                Text(model.summary.errors, format: .number)
                Spacer()
                Button("Overview") { model.navigate(.overview) }.buttonStyle(.link)
            }.padding(.horizontal, 24).padding(.vertical, 8).background(.orange.opacity(0.1))
        }
    }

    @ViewBuilder private var content: some View {
        if model.page == .settings {
            PhotoSettingsView(model: model)
        } else if model.page == .history {
            PhotoHistoryView(model: model)
        } else {
            scanContent
        }
    }

    @ViewBuilder private var scanContent: some View {
        switch model.phase {
        case .ready:
            VStack(spacing: 18) {
                Image(systemName: model.page.isCatalog ? model.page.icon : "photo.stack.fill")
                    .font(.system(size: 58)).foregroundStyle(.blue.gradient)
                if model.page.isCatalog {
                    Text(model.page.title).font(.title2.bold())
                    if model.page == .content { Text("Search text stays in this session.").foregroundStyle(.secondary) }
                    Label("Read only", systemImage: "lock.fill").foregroundStyle(.secondary)
                } else {
                    Text(model.page == .similar ? String(localized: "Scan for similar photos on this Mac") :
                         String(localized: "Find exact duplicates in Photos and folders")).font(.title2.bold()).multilineTextAlignment(.center)
                }
                if model.sources.isEmpty {
                    HStack {
                        Button("Apple Photos") { Task { await model.toggleLibrary() } }
                        Button("Add folders…") { PhotoCleanerWindowController.chooseFolders(model) }
                    }.controlSize(.large)
                } else {
                    Label("Ready to scan", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            }.padding()
        case .scanning, .stopping, .authorizing, .validating, .removing:
            VStack(spacing: 14) {
                ProgressView()
                if model.phase == .stopping { Text("Stopping…") }
                else if model.phase == .validating { Text("Verifying originals…") }
                else if model.phase == .removing { Text("Processing selection…") }
                else if model.phase == .authorizing { Text("Checking access…") }
                else if let progress = model.progress {
                    if [.similar, .blurry, .content].contains(model.page), progress.phase == .analyzing,
                       let total = progress.total, total > 0 {
                        if model.page == .content { Text("Reading text and codes…") }
                        else { Text(model.page == .blurry ? String(localized: "Checking sharpness…") : String(localized: "Analyzing similar photos…")) }
                        ProgressView(value: Double(progress.processed), total: Double(total)).frame(maxWidth: 250)
                    } else {
                        Text(progress.phase == .analyzing ? String(localized: "Analyzing originals…") : String(localized: "Scanning…"))
                    }
                    if let source = model.sources.first(where: { $0.id == progress.source }) {
                        Text(source.folder?.lastPathComponent ?? String(localized: "Apple Photos"))
                    }
                    Text(progress.processed, format: .number).monospacedDigit()
                }
            }
        case .cancelled: ContentUnavailableView("Scan cancelled", systemImage: "pause.circle")
        case .failed: ContentUnavailableView("Scan failed", systemImage: "exclamationmark.triangle")
        case .finished:
            switch model.page {
            case .overview: overview
            case .comparison: PhotoComparisonList(model: model)
            case .similar: PhotoSimilarView(model: model)
            case .screenshots, .blurry, .large, .content, .filters, .videos: PhotoCatalogView(model: model)
            case .history, .settings: EmptyView()
            case .duplicates:
                if model.groups.isEmpty {
                    if model.summary.count == 0 { ContentUnavailableView("No photos found", systemImage: "photo") }
                    else { ContentUnavailableView("No exact duplicates", systemImage: "checkmark.circle") }
                } else { PhotoGroupGrid(model: model) }
            }
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Extra copies").foregroundStyle(.secondary)
                        Text(photoSize(model.policy.redundantBytes)).font(.largeTitle.bold())
                    }
                    Spacer()
                    Button("Exact duplicates") { model.navigate(.duplicates) }.buttonStyle(PhotoActionStyle())
                }
                ProgressView(value: Double(model.policy.eligibleCount), total: Double(max(1, model.summary.count)))
                    .accessibilityLabel(Text("Extra copies"))
                ForEach(stats, id: \.0) { title, value in
                    Divider()
                    LabeledContent(title, value: value.formatted()).monospacedDigit()
                }
                if model.summary.count == 0 { Text("No photos found") }
                else if model.groups.isEmpty { Text("No exact duplicates") }
            }.padding(26)
        }
    }

    private var stats: [(String, Int)] {
        let s = model.summary
        return [(String(localized: "Photos"), s.count), (String(localized: "Extra copies"), model.policy.eligibleCount),
                (String(localized: "Protected"), s.protected), (String(localized: "Unverified"), s.unverified),
                (String(localized: "Unknown size"), s.unknown), (String(localized: "Skipped"), s.skipped),
                (String(localized: "Errors"), s.errors)]
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.page == .duplicates {
                Button { model.smartSelect() } label: { Label("Smart Select", systemImage: "wand.and.stars") }
                    .buttonStyle(PhotoActionStyle()).disabled(model.policy.eligibleCount == 0)
            } else {
                Label("Select photos manually", systemImage: "hand.tap").font(.callout).foregroundStyle(.secondary)
            }
            if !model.policy.selected.isEmpty {
                Button { model.clearSelection() } label: {
                    Label("Deselect all", systemImage: "xmark.circle").labelStyle(.iconOnly)
                }.buttonStyle(.plain).help("Deselect all")
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(model.sections) { section in
                    Text(verbatim: "\(section.scope.label) · \(section.targets.count) · \(photoSize(section.bytes))")
                        .font(.callout).monospacedDigit()
                }
            }
            Button("Review") { model.review() }
                .buttonStyle(PhotoActionStyle(primary: true)).disabled(model.sections.isEmpty)
        }
        .padding(.horizontal, 20).padding(.vertical, 14).background(.bar)
    }
}

struct PhotoActionStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(primary || scheme == .dark ? Color.white : Color.black)
            .symbolRenderingMode(.monochrome)
            .padding(.horizontal, 14).frame(minHeight: 34)
            .background(primary ? Color(nsColor: .systemBlue) : Color.primary.opacity(0.075), in: Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
            .clipShape(Capsule())
            .overlay { Capsule().stroke(.primary.opacity(contrast == .increased ? 0.75 : 0.12), lineWidth: 1) }
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.76 : 1)
            .contentShape(Capsule())
    }
}

private extension PhotoCleanupResult.Outcome {
    var title: String {
        switch self {
        case .processed: String(localized: "Processed")
        case .skipped: String(localized: "Skipped")
        case .cancelled: String(localized: "Cancelled")
        case .failed: String(localized: "Errors")
        case .unknown: String(localized: "Outcome unknown")
        }
    }
}

private struct PhotoReport: View {
    let report: PhotoCleanupResult
    let dismiss: () -> Void
    private final class Presentation: ObservableObject { @Published var details = false }
    @StateObject private var presentation = Presentation()

    private var summary: String {
        let categories: [PhotoCleanupResult.Outcome] = [.processed, .skipped, .cancelled, .failed, .unknown]
        return categories.compactMap { outcome -> String? in
            let count = report.count(outcome)
            return count > 0 ? outcome.title + " " + count.formatted() : nil
        }.joined(separator: " · ")
    }

    var body: some View {
        let complete = report.count(.processed) == report.targets.count
        HStack(spacing: 12) {
            Image(systemName: complete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(complete ? Color.green : .orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(report.scope.label + " · " + summary).font(.headline)
                if report.count(.unknown) > 0 {
                    Text("Check the source before trying again.")
                } else if report.count(.processed) > 0 {
                    recovery
                }
            }
            Spacer(minLength: 0)
            Button("Cleanup report") { presentation.details = true }
                .popover(isPresented: $presentation.details) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(report.scope.label).font(.title2.bold())
                        Text(summary).fontWeight(.medium)
                        if report.count(.processed) > 0 {
                            Text(photoSize(report.processedBytes))
                            recovery
                        }
                        if report.count(.skipped) > 0 { Text("Skipped items could not be verified or processing stopped.") }
                        if report.count(.failed) > 0 { Text("The system refused the operation.") }
                        if report.count(.unknown) > 0 { Text("Check the source before trying again.") }
                        Divider()
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(report.targets) { item in
                                    HStack {
                                        Text(item.details.path ?? item.label).textSelection(.enabled)
                                        Spacer()
                                        Text((report.outcomes[item.id] ?? .unknown).title).fontWeight(.medium)
                                    }
                                }
                            }
                        }
                    }.padding(18).frame(width: 440, height: 350)
                }
            Button(action: dismiss) {
                Label("Dismiss report", systemImage: "xmark").labelStyle(.iconOnly)
            }.buttonStyle(.plain)
        }
        .font(.callout).padding(12).background(.regularMaterial)
        .onAppear {
            if NSWorkspace.shared.isVoiceOverEnabled { AccessibilityNotification.Announcement(summary).post() }
        }
    }

    private var recovery: Text {
        report.scope == .files ? Text("Check the Trash to recover files.") : Text("Check Recently Deleted in Photos.")
    }
}
