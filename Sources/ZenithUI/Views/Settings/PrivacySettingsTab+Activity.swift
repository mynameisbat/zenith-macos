import SwiftUI
import ZenithCore

extension PrivacySettingsTab {
    var telemetryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZenithSettingsHeader("Activity")

            VStack(spacing: 8) {
                telemetryRow(
                    label: "DPI Bypassed Requests",
                    value: String(localized: "\(stats.totalRequestsProtected) requests (\(stats.formattedShieldedBytes))"),
                    icon: "lock.shield"
                )
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)

                if blocking.isEnabled || stats.totalRequestsBlocked > 0 {
                    telemetryRow(
                        label: "Blocked Requests",
                        value: stats.totalRequestsBlocked == 1
                            ? String(localized: "1 request")
                            : String(localized: "\(stats.totalRequestsBlocked) requests"),
                        icon: "hand.raised"
                    )
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }

                telemetryRow(
                    label: "DoH Resolver Latency",
                    value: stats.dohLatencyMs > 0 ? String(localized: "\(stats.dohLatencyMs) ms") : String(localized: "Untested"),
                    icon: "network"
                )
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)

                telemetryRow(
                    label: "Last Protected Domain",
                    value: stats.lastProtectedDomain ?? String(localized: "None yet"),
                    icon: "globe"
                )
            }
            .zenithSettingsCard(cornerRadius: 10, padding: 12)
        }
    }

    private func telemetryRow(label: LocalizedStringKey, value: String, icon: String) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 16)
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.primary)
            Spacer()
            Text(verbatim: value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
    }

    var liveInspectorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ZenithSettingsHeader("Recent Connections")

                if !stats.recentRequests.isEmpty {
                    Text("\(stats.recentRequests.count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .foregroundColor(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    // Only while the shield is on: with it off nothing is recorded, and "Recording" claimed otherwise.
                    if controller.isRunning {
                        Button {
                            stats.toggleRecording()
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(stats.isRecordingEnabled ? Color.green : Color.orange)
                                    .frame(width: 6, height: 6)
                                Text(stats.isRecordingEnabled ? "Recording" : "Paused")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    if !stats.recentRequests.isEmpty {
                        Button {
                            stats.clearRecentRequests()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "trash")
                                    .font(.system(size: 9))
                                Text("Clear")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            VStack(spacing: 0) {
                if stats.recentRequests.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: controller.isRunning ? "antenna.radiowaves.left.and.right" : "shield.slash")
                            .font(.system(size: 22))
                            .foregroundColor(.secondary.opacity(0.5))
                            .padding(.top, 14)
                        Text(controller.isRunning ? "Listening for live traffic..." : "Privacy Shield is OFF")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                        Text(controller.isRunning ? "Browse any website or run terminal requests to inspect routed traffic." : "Turn on Privacy Shield above to start intercepting and shielding requests.")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 14)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 4) {
                            ForEach(stats.recentRequests) { req in
                                requestLogRow(req)
                            }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                    }
                    .frame(height: 180)
                }
            }
            .zenithSettingsCard(cornerRadius: 10, padding: 0)
        }
    }

    private func requestLogRow(_ req: PrivacyRequestLogRecord) -> some View {
        HStack(spacing: 8) {
            // Timestamp
            Text(req.formattedTime)
                .font(.system(size: 10, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 52, alignment: .leading)

            // Domain & Port
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(req.domain)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(verbatim: ":\(req.port)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                if let ip = req.resolvedIP {
                    Text("DoH → \(ip)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.8))
                }
            }

            Spacer()

            // Status Badge
            statusBadge(for: req)

            // Bytes
            Text(req.formattedBytes)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.02))
        )
    }

    private func statusBadge(for req: PrivacyRequestLogRecord) -> some View {
        let (bg, fg, border, title): (Color, Color, Color, String) = {
            switch req.status {
            case .shielded:
                return (
                    Color.accentColor.opacity(0.12),
                    Color.accentColor,
                    Color.accentColor.opacity(0.25),
                    req.chunkSize > 0 ? String(localized: "SHIELDED (\(req.chunkSize)B)") : String(localized: "SHIELDED")
                )
            case .plain:
                return (
                    Color.primary.opacity(0.06),
                    Color.secondary,
                    Color.primary.opacity(0.1),
                    req.protocolType
                )
            case .blocked:
                return (
                    Color.orange.opacity(0.14),
                    Color.orange,
                    Color.orange.opacity(0.3),
                    String(localized: "BLOCKED")
                )
            case .failed:
                return (
                    Color.red.opacity(0.12),
                    Color.red,
                    Color.red.opacity(0.25),
                    String(localized: "FAILED")
                )
            }
        }()

        return Text(title)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(border, lineWidth: 0.8)
            )
            .foregroundColor(fg)
    }
}
