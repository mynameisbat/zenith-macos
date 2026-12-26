import SwiftUI
import ZenithCore

public struct PrivacySettingsTab: View {
    typealias ProviderType = PrivacyTabViewModel.ProviderType

    public var controller: PrivacyShieldController = .shared
    @Bindable public var stats: PrivacyShieldStatistics = .shared
    @Bindable public var tabModel: PrivacyTabViewModel = .shared
    @Bindable var blocking: TrackerBlockingSettings

    public init(blocking: TrackerBlockingSettings = .shared) {
        self.blocking = blocking
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Master Activation Card
                activationCard

                // 2. Tracker blocking
                trackerCard

                // 3. Real-time Telemetry & Live Monitor
                telemetryCard

                // 3. Live Traffic Inspector Card
                liveInspectorCard

                // 4. DoH Configuration Card
                configurationCard

                // 5. Diagnostic Self-Test Card
                diagnosticCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .onAppear {
            syncFromCurrentProvider()
        }
    }

    private var activationCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(controller.isRunning ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(controller.isRunning ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
                Image(systemName: controller.isRunning ? SymbolName.shieldProtected : "shield.slash")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(controller.isRunning ? .accentColor : .secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Privacy Shield")
                        .font(.system(size: 13, weight: .semibold))
                    Text(controller.isRunning ? "On" : "Off")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(controller.isRunning ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06))
                        )
                        .foregroundColor(controller.isRunning ? .accentColor : .secondary)
                }

                // Never cut short: the end of it ("not a VPN") is the part people need to read.
                Text("Looks up site names over encrypted DNS and splits the first TLS packet of each connection. It is not a VPN and does not hide your IP address.")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { controller.isRunning },
                set: { _ in controller.toggle() }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .zenithSettingsCard(cornerRadius: 10, padding: 14)
    }

    private var diagnosticCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZenithSettingsHeader("Check That It Works")

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automated Connectivity Probe")
                            .font(.system(size: 12, weight: .medium))
                        Text("Send sample requests through the local proxy to verify DoH resolution and TLS bypass.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button {
                        Task {
                            await controller.runDiagnosticTest()
                        }
                    } label: {
                        if controller.isDiagnosticRunning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9))
                                Text("Run Test")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(controller.isDiagnosticRunning)
                }

                if let message = controller.diagnosticMessage {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)

                    HStack(spacing: 6) {
                        Image(systemName: message.contains("✔") ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(message.contains("✔") ? .accentColor : .red)
                        Text(message)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                }
            }
            .zenithSettingsCard(cornerRadius: 10, padding: 12)
        }
    }
}
