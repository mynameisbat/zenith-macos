import SwiftUI
import AppKit
import ZenithCore

// Settings → Homebrew. The page is split into small view structs on purpose: one big `some View` tree here was deep
// enough to overflow the main thread's stack while SwiftUI instantiated its type in a debug build.

/// Opens Settings on the Homebrew tab (from the Command Hub). The window may not exist yet when asked, so the request
/// is also kept until the Settings view appears.
@MainActor
enum HomebrewSettingsLink {
    static let notification = Notification.Name("zenith.showHomebrewSettings")
    private static var isPending = false

    static func request() {
        isPending = true
        NotificationCenter.default.post(name: notification, object: nil)
    }

    static func takePending() -> Bool {
        defer { isPending = false }
        return isPending
    }
}

/// What is installed, what is outdated, search, and a queue of brew commands with a live log. Everything that changes
/// the Mac goes through `HomebrewManagerModel` (Core), which confirms removals and upgrades.
public struct HomebrewSettingsTab: View {
    nonisolated static let tint = Color(nsColor: .systemBrown)

    private let model: HomebrewManagerModel

    public init(model: HomebrewManagerModel = .shared) {
        self.model = model
    }

    public var body: some View {
        content
            .onAppear {
                if model.brewPath == nil { model.locate() }
                if model.brewPath != nil && !model.hasLoaded {
                    Task { await model.refresh() }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.availability {
        case .unknown:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing:
            HomebrewMissingView(model: model)
        case .available(let path):
            HomebrewManagerView(model: model, brewPath: path)
        }
    }
}

// MARK: - brew is not installed

private struct HomebrewMissingView: View {
    let model: HomebrewManagerModel
    private static let website = URL(string: "https://brew.sh")!

    var body: some View {
        ZenithSettingsPage {
            ZenithSettingsSection(footer: "Zenith never installs Homebrew itself. Install it from its website by pasting the command shown there into Terminal, then come back here.") {
                ZenithSettingsRow(
                    "Homebrew is not installed",
                    subtitle: "Homebrew installs command-line tools and apps with one command and keeps them up to date. Zenith looked in /opt/homebrew and /usr/local.",
                    symbol: "shippingbox.fill",
                    tint: HomebrewSettingsTab.tint
                )
                ZenithSettingsDivider()
                HStack(spacing: 8) {
                    Spacer()
                    Button("Check Again") {
                        if model.locate() != nil {
                            Task { await model.refresh() }
                        }
                    }
                    Button("Open brew.sh") {
                        NSWorkspace.shared.open(Self.website)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
        }
    }
}

// MARK: - The manager

/// Which list shows and whether the log is open.
@MainActor @Observable
final class HomebrewViewState {
    enum Section: Hashable {
        case installed, updates, search
    }

    var section: Section = .installed
    var showsLog = false
}

private struct HomebrewManagerView: View {
    let model: HomebrewManagerModel
    let brewPath: String
    @State private var state = HomebrewViewState()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Homebrew", selection: $state.section) {
                Text("Installed").tag(HomebrewViewState.Section.installed)
                Text(model.upgradable.isEmpty ? "Updates" : "Updates (\(model.upgradable.count))").tag(HomebrewViewState.Section.updates)
                Text("Search").tag(HomebrewViewState.Section.search)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 2)

            ZenithSettingsPage {
                sectionContent
            }

            if !model.jobs.isEmpty || !model.log.text.isEmpty {
                Divider()
                HomebrewActivityPanel(model: model, state: state)
            }
        }
    }

    private var sectionContent: AnyView {
        switch state.section {
        case .installed: return AnyView(HomebrewInstalledSection(model: model, brewPath: brewPath))
        case .updates: return AnyView(HomebrewUpdatesSection(model: model))
        case .search: return AnyView(HomebrewSearchSection(model: model))
        }
    }
}
