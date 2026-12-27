import SwiftUI
import AppKit
import ZenithCore

// The lists of Settings → Homebrew: what is installed, what can be upgraded, what a search found.

// MARK: Installed

struct HomebrewInstalledSection: View {
    let model: HomebrewManagerModel
    let brewPath: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            list
        }
    }

    private var header: some View {
        ZenithSettingsSection {
            ZenithSettingsRow(
                title: Text("Homebrew"),
                subtitle: Text(verbatim: brewPath),
                symbol: "shippingbox.fill",
                tint: HomebrewSettingsTab.tint
            ) {
                HStack(spacing: 6) {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        if model.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(model.isRefreshing)
                    .help("Read the installed and outdated packages again")

                    HomebrewUpdateButton(model: model)
                }
                .controlSize(.small)
            }
            if let error = model.refreshError {
                ZenithSettingsDivider()
                ZenithSettingsNotice(text: error)
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        let casks = model.installed.filter { $0.kind == .cask }
        let formulae = model.installed.filter { $0.kind == .formula }
        if model.installed.isEmpty {
            Text(model.hasLoaded ? "Nothing is installed with Homebrew yet. Use Search to find something." : "Reading what Homebrew has installed…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        }
        if !casks.isEmpty {
            ZenithSettingsSection(casks.count == 1 ? "1 App" : "\(casks.count) Apps") {
                HomebrewRows(packages: casks) { HomebrewInstalledRow(model: model, package: $0) }
            }
        }
        if !formulae.isEmpty {
            ZenithSettingsSection(formulae.count == 1 ? "1 Command-Line Tool" : "\(formulae.count) Command-Line Tools") {
                HomebrewRows(packages: formulae) { HomebrewInstalledRow(model: model, package: $0) }
            }
        }
    }
}

/// Rows with hairlines between them.
private struct HomebrewRows<Item: Identifiable, Row: View>: View {
    let packages: [Item]
    let row: (Item) -> Row

    var body: some View {
        ForEach(Array(packages.enumerated()), id: \.element.id) { index, package in
            if index > 0 { ZenithSettingsDivider(inset: 42) }
            row(package)
        }
    }
}

private struct HomebrewUpdateButton: View {
    let model: HomebrewManagerModel

    var body: some View {
        Button("Update Homebrew") {
            model.update()
        }
        .lineLimit(1)
        .fixedSize()
        .layoutPriority(1)
        .disabled(model.isQueued(.update))
        .help("Run brew update: fetch the newest package list, so new versions show up")
    }
}

private struct HomebrewInstalledRow: View {
    let model: HomebrewManagerModel
    let package: HomebrewPackage

    var body: some View {
        let outdated = model.outdatedEntry(for: package)
        HStack(alignment: .center, spacing: 10) {
            HomebrewKindIcon(kind: package.kind)
            HomebrewInstalledLabel(package: package, outdated: outdated)
            if let bytes = package.bytes {
                Text(verbatim: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let outdated, !outdated.isPinned {
                Button("Upgrade") {
                    model.upgrade(outdated)
                }
                .controlSize(.small)
                .disabled(model.isQueued(.upgrade(names: [outdated.name], kind: outdated.kind)))
            }
            uninstallButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var uninstallButton: some View {
        Button {
            model.uninstall(package) { confirmation in
                DestructiveConfirmation.confirm(
                    verbatimTitle: confirmation.title,
                    message: confirmation.message,
                    destructiveTitle: confirmation.actionTitle
                )
            }
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .disabled(model.isQueued(.uninstall(name: package.name, kind: package.kind)))
        .help("Uninstall")
        .accessibilityLabel("Uninstall \(package.displayName)")
    }
}

private struct HomebrewInstalledLabel: View {
    let package: HomebrewPackage
    let outdated: HomebrewOutdatedPackage?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: package.displayName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(verbatim: package.version)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !package.isInstalledOnRequest {
                    HomebrewTag(text: "Dependency")
                }
                if package.isPinned {
                    HomebrewTag(text: "Pinned")
                }
                if let outdated {
                    Text(verbatim: "→ \(outdated.currentVersion)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(ZenithTheme.warning)
                        .lineLimit(1)
                }
            }
            if !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let summary = package.summary ?? ""
        guard package.displayName != package.name else { return summary }
        return summary.isEmpty ? package.name : "\(package.name) · \(summary)"
    }
}

// MARK: Updates

struct HomebrewUpdatesSection: View {
    let model: HomebrewManagerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ZenithSettingsSection(footer: "Homebrew only knows about new versions after it updates its package list. Pinned formulae are left as they are.") {
                ZenithSettingsRow(title: Text(headline), symbol: "arrow.up.circle.fill", tint: HomebrewSettingsTab.tint) {
                    HStack(spacing: 6) {
                        HomebrewUpdateButton(model: model)
                        Button("Upgrade All…") {
                            model.upgradeAll { confirmation in
                                DestructiveConfirmation.confirm(
                                    verbatimTitle: confirmation.title,
                                    message: confirmation.message,
                                    destructiveTitle: confirmation.actionTitle
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                        .disabled(model.upgradable.isEmpty)
                    }
                    .controlSize(.small)
                }
            }
            if !model.outdated.isEmpty {
                ZenithSettingsSection {
                    HomebrewRows(packages: model.outdated) { HomebrewOutdatedRow(model: model, entry: $0) }
                }
            }
        }
    }

    private var headline: LocalizedStringKey {
        let count = model.upgradable.count
        if !model.hasLoaded { return "Checking for updates…" }
        if count == 0 { return "Everything is up to date" }
        return count == 1 ? "1 package can be upgraded" : "\(count) packages can be upgraded"
    }
}

private struct HomebrewOutdatedRow: View {
    let model: HomebrewManagerModel
    let entry: HomebrewOutdatedPackage

    var body: some View {
        HStack(spacing: 10) {
            HomebrewKindIcon(kind: entry.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(verbatim: "\(entry.installedVersion) → \(entry.currentVersion)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if entry.isPinned {
                HomebrewTag(text: "Pinned")
            } else {
                Button("Upgrade") {
                    model.upgrade(entry)
                }
                .controlSize(.small)
                .disabled(model.isQueued(.upgrade(names: [entry.name], kind: entry.kind)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

// MARK: Search

struct HomebrewSearchSection: View {
    @Bindable var model: HomebrewManagerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            searchField
            results
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            TextField("Search formulae and casks", text: $model.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await model.search() } }
            Button {
                Task { await model.search() }
            } label: {
                if model.isSearching {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Search")
                }
            }
            .disabled(model.isSearching || HomebrewCommand.normalizedQuery(model.searchQuery) == nil)
        }
    }

    @ViewBuilder
    private var results: some View {
        let casks = model.searchResults.filter { $0.kind == .cask }
        let formulae = model.searchResults.filter { $0.kind == .formula }
        if let error = model.searchError {
            ZenithSettingsSection {
                ZenithSettingsNotice(text: error)
            }
        } else if model.hasSearched && model.searchResults.isEmpty && !model.isSearching {
            Text("Nothing found.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        }
        if !formulae.isEmpty {
            ZenithSettingsSection("Command-Line Tools") {
                HomebrewRows(packages: formulae) { HomebrewSearchRow(model: model, package: $0) }
            }
        }
        if !casks.isEmpty {
            ZenithSettingsSection("Apps") {
                HomebrewRows(packages: casks) { HomebrewSearchRow(model: model, package: $0) }
            }
        }
    }
}

private struct HomebrewSearchRow: View {
    let model: HomebrewManagerModel
    let package: HomebrewPackage

    var body: some View {
        HStack(spacing: 10) {
            HomebrewKindIcon(kind: package.kind)
            label
            if let homepage {
                Button {
                    NSWorkspace.shared.open(homepage)
                } label: {
                    Image(systemName: "safari")
                }
                .buttonStyle(.borderless)
                .help("Open the homepage")
                .accessibilityLabel("Open the homepage of \(package.name)")
            }
            if package.isInstalled || model.isInstalled(package.name, kind: package.kind) {
                ZenithStatusBadge(text: "Installed", kind: .ok)
            } else {
                Button("Install") {
                    model.install(package)
                }
                .controlSize(.small)
                .disabled(model.isQueued(.install(name: package.name, kind: package.kind)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var homepage: URL? {
        guard let url = package.homepage.flatMap(URL.init(string:)), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }

    private var summary: String {
        [package.displayName != package.name ? package.displayName : nil, package.summary].compactMap { $0 }.joined(separator: " · ")
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: package.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(verbatim: package.version)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !summary.isEmpty {
                Text(verbatim: summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pieces

private struct HomebrewKindIcon: View {
    let kind: HomebrewPackageKind

    var body: some View {
        Image(systemName: kind == .cask ? "app.dashed" : "terminal")
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(width: 20)
            .help(kind == .cask ? "App (cask)" : "Command-line tool (formula)")
    }
}

private struct HomebrewTag: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .fixedSize()
    }
}
