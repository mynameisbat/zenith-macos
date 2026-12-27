import SwiftUI
import AppKit
import ZenithCore

extension PrivacySettingsTab {
    // MARK: - Tracker blocking

    /// The second layer: a resolver that blocks ads itself (AdGuard DNS, a NextDNS profile). Zenith turns its
    /// `0.0.0.0` answers into the same 403 as its own list, and asks an unfiltered resolver for Never Block names.
    @ViewBuilder
    private var dnsFilteringRow: some View {
        let provider = controller.statistics.selectedProvider
        if provider.blocksAdsItself {
            Label {
                Text("\(provider.displayName) also blocks ads and trackers, with a list it keeps up to date. Its blocks are counted here, and Never Block applies to it too.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "checkmark.shield")
                    .foregroundColor(.green)
            }
        } else if case .custom = provider {
            // A custom resolver may be the user's own filter (AdGuard Home, Pi-hole): no AdGuard offer over it.
            Label {
                Text("If your custom resolver filters ads, its blocks are counted here too, and Never Block applies to it.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "shield")
                    .foregroundColor(.secondary)
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Block More with AdGuard DNS")
                        .font(.system(size: 12, weight: .medium))
                    Text("AdGuard DNS answers ad and tracker names with nothing, from a long list it keeps up to date, so nothing has to be downloaded here. Like any resolver, it sees the names you look up.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Use AdGuard DNS") {
                    controller.updateProvider(.adguard)
                    syncFromCurrentProvider()
                }
                .controlSize(.small)
            }
        }
    }

    var trackerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZenithSettingsHeader("Tracker Blocking")

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Block Ads and Trackers")
                            .font(.system(size: 12, weight: .medium))
                        Text("Refuses connections to the domains on your lists before any lookup is made for them, and to the ones a filtering resolver blocks. It applies to apps that use the system proxy, and only while Privacy Shield is on.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("Block Ads and Trackers", isOn: $blocking.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if blocking.isEnabled {
                    divider

                    HStack {
                        Text(domainCountText(blocking.activeDomainCount))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                        Spacer()
                        Text(stats.totalRequestsBlocked == 1
                             ? String(localized: "1 request refused")
                             : String(localized: "\(stats.totalRequestsBlocked) requests refused"))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }

                    if !controller.isRunning {
                        Label("Turn on Privacy Shield above for blocking to take effect.", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }

                    if blocking.activeDomainCount == 0,
                       !controller.statistics.selectedProvider.blocksAdsItself,
                       !isCustomProvider(controller.statistics.selectedProvider) {
                        // Since the built-in list went away, a switch that is on can block nothing at all.
                        Label("Nothing is blocked: your lists are empty and this resolver does not filter ads. Use AdGuard DNS below, or import a list.", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    divider
                    dnsFilteringRow

                    divider

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Domain List")
                                .font(.system(size: 12, weight: .medium))
                            if let name = blocking.importedListName {
                                Text(importedListText(name: name, count: blocking.importedDomainCount))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text("No list imported. Import a hosts file, or use a filtering resolver.")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if blocking.importedListName != nil {
                            Button("Remove") {
                                blocking.removeImportedList()
                                tabModel.trackerMessage = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button("Import List…") { chooseListFile() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }

                    domainListEditor(
                        title: "Always Block",
                        placeholder: "ads.example.com",
                        text: $tabModel.newBlockedDomain,
                        domains: blocking.customDomains,
                        add: { addDomain(tabModel.newBlockedDomain, allow: false) },
                        remove: { blocking.removeCustomDomain($0) }
                    )

                    neverBlockEditor
                    trackerMessageText
                } else if controller.statistics.selectedProvider.blocksAdsItself {
                    // The switch is off, but the resolver still filters: show that, and the override for it.
                    divider
                    dnsFilteringRow
                    neverBlockEditor
                    trackerMessageText
                }
            }
            .zenithSettingsCard(cornerRadius: 10, padding: 12)
        }
    }

    private func isCustomProvider(_ provider: DoHProvider) -> Bool {
        if case .custom = provider { return true }
        return false
    }

    /// Never Block also wins over a filtering resolver, so it is shown whenever one is in use, switch on or off.
    private var neverBlockEditor: some View {
        domainListEditor(
            title: "Never Block",
            placeholder: "example.com",
            text: $tabModel.newAllowedDomain,
            domains: blocking.allowedDomains,
            add: { addDomain(tabModel.newAllowedDomain, allow: true) },
            remove: { blocking.removeAllowedDomain($0) }
        )
    }

    @ViewBuilder
    private var trackerMessageText: some View {
        if let message = tabModel.trackerMessage {
            Text(verbatim: message)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
    }

    private func domainListEditor(
        title: LocalizedStringKey,
        placeholder: String,
        text: Binding<String>,
        domains: [String],
        add: @escaping () -> Void,
        remove: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            HStack(spacing: 6) {
                TextField(placeholder, text: text, onCommit: add)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                Button("Add", action: add)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(domains, id: \.self) { domain in
                HStack(spacing: 6) {
                    Text(verbatim: domain)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        remove(domain)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove")
                    .accessibilityLabel(Text("Remove \(domain)"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    private func domainCountText(_ count: Int) -> String {
        // With no list of its own, a "0 domains blocked" headline reads as broken while a filtering resolver blocks.
        if count == 0 { return String(localized: "No domains on your lists") }
        return count == 1 ? String(localized: "1 domain blocked") : String(localized: "\(count) domains blocked")
    }

    private func importedListText(name: String, count: Int) -> String {
        count == 1
            ? String(localized: "\(name): 1 domain")
            : String(localized: "\(name): \(count) domains")
    }

    private func addDomain(_ text: String, allow: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let result = allow ? blocking.addAllowedDomain(trimmed) : blocking.addCustomDomain(trimmed)
        switch result {
        case .added:
            tabModel.trackerMessage = nil
            if allow { tabModel.newAllowedDomain = "" } else { tabModel.newBlockedDomain = "" }
        case .alreadyListed(let domain):
            tabModel.trackerMessage = String(localized: "\(domain) is already in the list.")
        case .invalid:
            tabModel.trackerMessage = String(localized: "That is not a domain name Zenith can block. Use a name such as ads.example.com.")
        }
    }

    private func chooseListFile() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose a hosts file or a list of domains")
        panel.prompt = String(localized: "Import")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try blocking.importList(from: url)
            tabModel.trackerMessage = count == 1
                ? String(localized: "Imported 1 domain.")
                : String(localized: "Imported \(count) domains.")
        } catch {
            tabModel.trackerMessage = error.localizedDescription
        }
    }
}
