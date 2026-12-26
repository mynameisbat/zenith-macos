import SwiftUI
import ZenithCore

/// Settings tab for scanning, inspecting, and safely purging system and developer junk files.
public struct CleanerSettingsTab: View {
    @ObservedObject public var cleaner: SystemCleanerService = .shared
    @ObservedObject private var schedule: CleanerScanScheduleSettings = .shared
    @ObservedObject private var scheduler: CleanerScanScheduler = .shared

    private enum Section: String, CaseIterable, Identifiable {
        case system = "System", projects = "Projects", installers = "Installers", leftovers = "Leftovers", drives = "Drives"
        case uninstall = "Uninstall"
        var id: String { rawValue }

        /// (A literal, so the segment is translated; `Text(rawValue)` would show the English word.)
        var title: LocalizedStringKey {
            switch self {
            case .system: return "System"
            case .projects: return "Projects"
            case .installers: return "Installers"
            case .leftovers: return "Leftovers"
            case .drives: return "Drives"
            case .uninstall: return "Uninstall"
            }
        }
    }

    /// (Not `@State`: the SwiftUI macro plugin is not available to a Command Line Tools build.)
    private final class SectionModel: ObservableObject {
        @Published var section: Section = .system
        /// Set while the user's list of protected items cannot be read: nothing here removes anything until it can.
        @Published private(set) var listProblem: CleanerWhitelistService.Problem?

        func checkList() {
            let problem = CleanerWhitelistService.shared.problem
            if problem != listProblem { listProblem = problem }
        }
    }

    @StateObject private var sectionModel = SectionModel()
    private let tools = CleanupTools.shared

    public init() {}

    private func tool(for section: Section) -> CleanupToolModel? {
        switch section {
        case .system, .uninstall: return nil
        case .projects: return tools.projects
        case .installers: return tools.installers
        case .leftovers: return tools.leftovers
        case .drives: return tools.drives
        }
    }

    /// A section asked for from elsewhere (the island's Uninstall tool, which opens this Settings window), once.
    private func takePendingSection() {
        if let raw = CleanerSettingsLink.takePending(), let section = Section(rawValue: raw) {
            sectionModel.section = section
        }
    }

    public var body: some View {
        content
            .onAppear {
                takePendingSection()
                checkList()
            }
            // The list is edited in another app, so look again on the way back.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                checkList()
            }
            .onReceive(NotificationCenter.default.publisher(for: CleanerSettingsLink.notification)) { _ in
                takePendingSection()
            }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack {
                Label(String(localized: "Find exact duplicates in Photos and folders"), systemImage: "photo.stack.fill")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clean Photos") { ZenithToolActions.run(.cleanPhotos) }
                    .buttonStyle(.glass)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            if let problem = sectionModel.listProblem {
                listNotice(problem)
            } else {
                sections
            }
        }
    }

    private func checkList() {
        sectionModel.checkList()
        cleaner.leaveOutProtectedItems()
    }

    /// Instead of the sections, which would all say that there is nothing to clean.
    private func listNotice(_ problem: CleanerWhitelistService.Problem) -> some View {
        ScrollView(.vertical) {
            ZenithSettingsSection {
                ZenithSettingsNotice(text: problem.message)
                ZenithSettingsDivider()
                HStack(spacing: 8) {
                    Text(verbatim: problem.location)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                    Button("Check Again") { checkList() }
                }
                .padding(.horizontal, ZenithSettingsMetrics.rowInset)
                .padding(.vertical, 12)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private var sections: some View {
        VStack(spacing: 0) {
            // The segments at their natural width while they fit; a pop-up menu when a long translation does not
            // (the bar used to run past the pane and clip "Uninstall").
            ViewThatFits(in: .horizontal) {
                Picker("Cleaner", selection: $sectionModel.section) {
                    ForEach(Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Picker("Cleaner", selection: $sectionModel.section) {
                    ForEach(Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 4)

            if let model = tool(for: sectionModel.section) {
                ScrollView(.vertical, showsIndicators: true) {
                    CleanupToolView(model: model, projectRoots: tools.projectRoots)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                }
                .id(sectionModel.section)
            } else if sectionModel.section == .uninstall {
                ScrollView(.vertical, showsIndicators: true) {
                    AppUninstallerView(model: tools.uninstaller, projectRoots: tools.projectRoots)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                }
            } else {
                systemCleaner
            }
        }
    }

    private var systemCleaner: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Storage Status & Action Banner
                headerBanner

                // 2. Dual Telemetry Gauges (Storage Space & Live RAM)
                telemetryGaugesCard

                // 2b. Scheduled scan (scans only; cleaning stays behind Clean and its confirmation)
                scheduledScanSection

                // 3. Selection Toolbar (Select All / Items Count)
                if !cleaner.categories.isEmpty {
                    selectionToolbar
                }

                // 4. Categories Breakdown List
                if cleaner.isScanning && cleaner.categories.isEmpty {
                    scanningPlaceholder
                } else if cleaner.categories.isEmpty {
                    emptyCleanState
                } else {
                    categoriesList
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .onAppear {
            cleaner.refreshMemoryTelemetry()
            if cleaner.categories.isEmpty && !cleaner.isScanning {
                Task {
                    await cleaner.scan()
                    CleanerScanScheduler.shared.noteManualScan(reclaimableBytes: cleaner.selectedJunkSize, itemCount: cleaner.selectedItemCount)
                }
            }
        }
        .confirmationDialog(
            "Clean Selected Files?",
            isPresented: $cleaner.showCleanConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clean \(cleaner.formatSelectedSize)", role: .destructive) {
                Task {
                    let freed = await cleaner.cleanSelected()
                    if freed > 0 {
                        ToastHUDController.shared.show(
                            message: "Freed \(SystemCleanerService.formatBytes(freed))!",
                            icon: "sparkles"
                        )
                        AudioFeedbackManager.shared.playNewCopySound()
                    }
                    if let message = ZenithCommandHubView.failureMessage(for: cleaner.lastFailedItemNames) {
                        ToastHUDController.shared.show(verbatim: message, icon: "exclamationmark.triangle.fill")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These will be permanently deleted and cannot be restored:\n\(cleaner.selectionSummary)")
        }
    }

    // MARK: - Subviews

    private var scheduledScanSection: some View {
        ZenithSettingsSection(
            "Scheduled Scan",
            footer: "Scans only while Zenith is running, at low priority. A scheduled scan never deletes anything: you still choose Clean and confirm. You are told when more than 1 GB can be cleaned."
        ) {
            ZenithSettingsRow(
                "Scan Automatically",
                subtitle: "Looks for cleanable files on a schedule.",
                symbol: "calendar.badge.clock",
                tint: ZenithTint.cleaner
            ) {
                Toggle("Scan Automatically", isOn: $schedule.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            if schedule.isEnabled {
                ZenithSettingsDivider(inset: 44)
                ZenithSettingsRow("Frequency") {
                    Picker("Frequency", selection: $schedule.interval) {
                        ForEach(CleanerScanInterval.allCases) { interval in
                            Text(verbatim: interval.title).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if schedule.isEnabled || schedule.lastResult != nil {
                ZenithSettingsDivider(inset: 12)
                TimelineView(.periodic(from: Date(), by: 60)) { context in
                    ZenithSettingsRow(
                        title: Text(verbatim: schedule.lastScanDescription(now: context.date)),
                        subtitle: schedule.nextScanDescription(now: context.date, isScanning: scheduler.isRunningScheduledScan)
                            .map { Text(verbatim: $0) }
                    ) { EmptyView() }
                }
            }
        }
    }

    private var headerBanner: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 44, height: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.25), lineWidth: 1)
                    )
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.accentColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(cleaner.categories.isEmpty ? "System Clean" : SystemCleanerService.formatBytes(cleaner.totalJunkSize))
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(.primary)

                    if cleaner.selectedJunkSize > 0 {
                        Text("(\(cleaner.formatSelectedSize) selected)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                }

                Text(verbatim: cleaner.statusMessage ?? String(localized: "Scan your Mac to identify safe cleanable files and developer caches."))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    Task {
                        await cleaner.scan()
                        CleanerScanScheduler.shared.noteManualScan(reclaimableBytes: cleaner.selectedJunkSize, itemCount: cleaner.selectedItemCount)
                    }
                } label: {
                    if cleaner.isScanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                            Text("Scan")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(cleaner.isScanning || cleaner.isCleaning)

                Button {
                    cleaner.leaveOutProtectedItems()
                    cleaner.showCleanConfirmation = cleaner.selectedJunkSize > 0
                } label: {
                    if cleaner.isCleaning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10))
                            Text("Clean")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(cleaner.selectedJunkSize == 0 || cleaner.isCleaning || cleaner.isScanning)
            }
        }
        .zenithSettingsCard(cornerRadius: 10, padding: 14)
    }

    private var telemetryGaugesCard: some View {
        VStack(spacing: 12) {
            // Gauge 1: Storage Space
            if let disk = cleaner.diskInfo {
                diskMeterView(disk)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            // Gauge 2: Live System Memory (RAM)
            memoryMeterView
        }
        .zenithSettingsCard(cornerRadius: 10, padding: 12)
    }

    private func diskMeterView(_ disk: DiskSpaceInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text("Macintosh HD Storage")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text("\(disk.formattedFree) available of \(disk.formattedTotal)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 5)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(disk.usedPercentage > 0.85 ? Color.orange : Color.accentColor)
                        .frame(width: max(4, geo.size.width * CGFloat(disk.usedPercentage)), height: 5)
                }
            }
            .frame(height: 5)
        }
    }

    private var memoryMeterView: some View {
        let mem = cleaner.memoryTelemetry ?? SystemMemoryTelemetry.current()
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text("Live System Memory (RAM)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text("\(mem.formattedUsed) used (\(mem.formattedPercentage)) of \(mem.formattedTotal)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 5)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(mem.usedPercentage > 0.85 ? Color.orange : Color.purple)
                        .frame(width: max(4, geo.size.width * CGFloat(mem.usedPercentage)), height: 5)
                }
            }
            .frame(height: 5)

            HStack {
                Text("Wired: \(SystemCleanerService.formatBytes(Int64(mem.wiredBytes))) • Compressed: \(SystemCleanerService.formatBytes(Int64(mem.compressedBytes))) • Available: \(mem.formattedAvailable)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)

                Spacer()

                Button {
                    Task {
                        let result = await cleaner.optimizeMemory()
                        let freedStr = SystemCleanerService.formatBytes(Int64(result.freedBytes))
                        let availStr = SystemCleanerService.formatBytes(Int64(result.availableBytes))
                        let subtitle = result.freedBytes > 0 ? "Freed \(freedStr)" : "Available: \(availStr)"
                        ToastHUDController.shared.show(
                            message: "RAM Optimized",
                            icon: "bolt.fill",
                            subtitle: subtitle
                        )
                        AudioFeedbackManager.shared.playNewCopySound()
                    }
                } label: {
                    if cleaner.isOptimizingMemory {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9))
                            Text("Optimize RAM")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(cleaner.isOptimizingMemory)
            }
            .padding(.top, 2)
        }
    }

    private var selectionToolbar: some View {
        HStack {
            Button {
                let allSelected = cleaner.categories.allSatisfy(\.isSelected)
                cleaner.selectAll(!allSelected)
            } label: {
                let allSelected = cleaner.categories.allSatisfy(\.isSelected)
                HStack(spacing: 4) {
                    Image(systemName: allSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11))
                        .foregroundColor(allSelected ? .accentColor : .secondary)
                    Text(allSelected ? "Deselect All" : "Select All")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Text("\(cleaner.selectedItemCount) of \(cleaner.totalItemCount) items selected")
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private var categoriesList: some View {
        VStack(spacing: 8) {
            ForEach(cleaner.categories) { category in
                categoryCard(category)
            }
        }
    }

    private func categoryCard(_ category: JunkCategory) -> some View {
        VStack(spacing: 0) {
            // Category Header
            HStack(spacing: 10) {
                Button {
                    cleaner.toggleCategory(id: category.id)
                } label: {
                    Image(systemName: category.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundColor(category.isSelected ? .accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.isSelected ? "Deselect \(category.title)" : "Select \(category.title)")
                .accessibilityAddTraits(category.isSelected ? [.isButton, .isSelected] : .isButton)

                Image(systemName: category.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.accentColor)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(category.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("(\(category.items.count))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    Text(category.description)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text(category.formattedTotalSize)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.primary)

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        cleaner.toggleCategoryExpansion(id: category.id)
                    }
                } label: {
                    Image(systemName: category.isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(category.isExpanded ? "Hide items" : "Show items")
                .accessibilityLabel(category.isExpanded ? "Hide items in \(category.title)" : "Show items in \(category.title)")
            }
            .padding(12)
            .background(Color.primary.opacity(0.035))

            // Expandable Items Breakdown
            if category.isExpanded {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)

                VStack(spacing: 2) {
                    ForEach(category.items) { item in
                        itemRow(category: category, item: item)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(Color.primary.opacity(0.02))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func itemRow(category: JunkCategory, item: JunkItem) -> some View {
        HStack(spacing: 8) {
            Button {
                cleaner.toggleItem(categoryId: category.id, itemId: item.id)
            } label: {
                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundColor(item.isSelected ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isSelected ? "Deselect \(item.name)" : "Select \(item.name)")
            .accessibilityAddTraits(item.isSelected ? [.isButton, .isSelected] : .isButton)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text(abbreviateHomePath(item.path))
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.8))
                    .lineLimit(1)
            }

            Spacer()

            Text(item.formattedSize)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(item.isSelected ? Color.primary.opacity(0.02) : Color.clear)
        )
    }

    private var scanningPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("Scanning system caches and developer files...")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var emptyCleanState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 28))
                .foregroundColor(.accentColor.opacity(0.8))
                .padding(.top, 20)
            Text("Your Mac is Clean")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary)
            Text("No significant junk or developer cache files were found.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
        .zenithSettingsCard(cornerRadius: 10, padding: 0)
    }

    private func abbreviateHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
