import SwiftUI
import ZenithCore

// MARK: - Network speed

/// Download and upload speed on one line under the meters. It only shows the number; the popover's controller
/// starts and stops the measuring while the hub is open.
struct HubNetworkSpeedView: View {
    private let monitor: NetworkSpeedMonitor = .shared

    var body: some View {
        HStack(spacing: 22) {
            item(symbol: "arrow.down", text: monitor.speed.formattedDownload)
            item(symbol: "arrow.up", text: monitor.speed.formattedUpload)
        }
        .frame(maxWidth: .infinity)
        // Measuring starts and stops with the popover (ZenithCommandHubController), not with this view.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Network speed"))
        .accessibilityValue(Text("Download \(monitor.speed.formattedDownload), upload \(monitor.speed.formattedUpload)"))
        .help("Network speed: download and upload")
    }

    private func item(symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
            Text(verbatim: text)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
    }
}
