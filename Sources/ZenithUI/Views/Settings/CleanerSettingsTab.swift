import SwiftUI
import ZenithCore

/// Settings tab for scanning, inspecting, and safely purging system and developer junk files.
public struct CleanerSettingsTab: View {
    @Bindable public var cleaner: SystemCleanerService = .shared

    fileprivate enum Section: String, CaseIterable, Identifiable {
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

    @MainActor @Observable fileprivate final class SectionModel {
        var section: Section = .system
        /// Set while the user's list of protected items cannot be read: nothing here removes anything until it can.
        private(set) var listProblem: CleanerWhitelistService.Problem?

        func checkList() {
            let problem = CleanerWhitelistService.shared.problem
            if problem != listProblem { listProblem = problem }
        }
    }

    @State private var sectionModel = SectionModel()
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
                SystemCleanerSettingsView(cleaner: cleaner)
            }
        }
    }
}
