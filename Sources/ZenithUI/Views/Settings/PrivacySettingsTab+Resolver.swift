import SwiftUI
import ZenithCore

extension PrivacySettingsTab {
    var configurationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZenithSettingsHeader("DNS-over-HTTPS Server")

            VStack(alignment: .leading, spacing: 10) {
                Picker("Resolver Provider", selection: Binding(
                    get: { tabModel.selectedProviderType },
                    set: { newType in
                        tabModel.selectedProviderType = newType
                        applyProviderChange()
                    }
                )) {
                    ForEach(ProviderType.allCases) { type in
                        Text(verbatim: type.title).tag(type)
                    }
                }
                .pickerStyle(.menu)

                if tabModel.selectedProviderType == .nextdns {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Profile ID:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                        // Applied when editing ends (Return, Tab, or clicking away), not on every key: a half-typed ID
                        // would otherwise become the live resolver and break browsing until the typing was done.
                        TextField("e.g. 2b489c", text: $tabModel.nextDNSProfileID, onCommit: applyProviderChange)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                    }
                    .padding(.top, 2)
                }

                if tabModel.selectedProviderType == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("DoH URL:")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("https://example.com/dns-query", text: $tabModel.customURLString, onCommit: applyProviderChange)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Bootstrap IP (Optional):")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("e.g. 9.9.9.9", text: $tabModel.customBootstrapIP, onCommit: applyProviderChange)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        }
                    }
                    .padding(.top, 2)
                }

                Text(controller.statistics.selectedProvider.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.leading, 2)

                if let message = tabModel.providerMessage {
                    Label {
                        Text(verbatim: message)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Local Proxy Endpoint:")
                            .font(.system(size: 12))
                        Spacer()
                        HStack(spacing: 4) {
                            Text("127.0.0.1 :")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)

                            if controller.isRunning {
                                Text(verbatim: "\(stats.port)")
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundColor(.secondary)
                            } else {
                                TextField("Port", value: $stats.port, format: .number.grouping(.never))
                                    .frame(width: 58)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .monospacedDigit()
                            }
                        }
                    }

                    if controller.isRunning {
                        Text("Stop Privacy Shield to reconfigure local proxy port.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.8))
                    } else {
                        HStack(spacing: 6) {
                            Text("Common Ports:")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)

                            Button("8080") { stats.port = 8080 }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                            Button("8085") { stats.port = 8085 }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                            Button("1080") { stats.port = 1080 }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }
            }
            .zenithSettingsCard(cornerRadius: 10, padding: 12)
        }
    }

    func syncFromCurrentProvider() {
        switch controller.statistics.selectedProvider {
        case .cloudflare:
            tabModel.selectedProviderType = .cloudflare
        case .adguard:
            tabModel.selectedProviderType = .adguard
        case .google:
            tabModel.selectedProviderType = .google
        case .quad9:
            tabModel.selectedProviderType = .quad9
        case .nextdns(let profileID):
            tabModel.selectedProviderType = .nextdns
            tabModel.nextDNSProfileID = profileID
        case .custom(let url, let bootstrapIP):
            tabModel.selectedProviderType = .custom
            tabModel.customURLString = url.absoluteString
            tabModel.customBootstrapIP = bootstrapIP ?? ""
        }
    }

    private func applyProviderChange() {
        let newProvider: DoHProvider
        switch tabModel.selectedProviderType {
        case .cloudflare:
            newProvider = .cloudflare
        case .adguard:
            newProvider = .adguard
        case .google:
            newProvider = .google
        case .quad9:
            newProvider = .quad9
        case .nextdns:
            guard let provider = DoHProvider.nextDNS(profileID: tabModel.nextDNSProfileID) else {
                tabModel.providerMessage = String(localized: "A NextDNS profile ID has only letters and numbers. The resolver was not changed.")
                return
            }
            newProvider = provider
        case .custom:
            guard let provider = DoHProvider.custom(urlString: tabModel.customURLString, bootstrapIP: tabModel.customBootstrapIP) else {
                tabModel.providerMessage = String(localized: "The custom resolver needs an https:// address (and an IP address if you fill in the bootstrap field). The resolver was not changed.")
                return
            }
            newProvider = provider
        }
        tabModel.providerMessage = nil
        controller.updateProvider(newProvider)
    }
}
