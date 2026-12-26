import SwiftUI
import AppKit
import ZenithCore

/// The same guide can be opened again from Settings without resetting any preferences.
@MainActor
final class GettingStartedController: NSObject, NSWindowDelegate {
    static let shared = GettingStartedController()
    private let seenKey = "zenith.gettingStarted.presented"
    private var window: NSWindow?

    func shouldPresentAtLaunch() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: seenKey) { return false }
        // Existing installs already have preferences. Leave their normal launch uninterrupted.
        if let id = Bundle.main.bundleIdentifier,
           let keys = defaults.persistentDomain(forName: id)?.keys,
           keys.contains(where: { $0.hasPrefix("gg_") || $0.hasPrefix("zenith.") }) {
            defaults.set(true, forKey: seenKey)
            return false
        }
        return true
    }

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            let guide = GettingStartedView { [weak self] tool in
                self?.window?.close()
                if let tool { ZenithToolActions.run(tool) }
            }
            let panel = NSWindow(contentViewController: NSHostingController(rootView: guide))
            panel.title = String(localized: "Getting started")
            panel.styleMask = [.titled, .closable, .fullSizeContentView]
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.setContentSize(GettingStartedView.size)
            panel.center()
            window = panel
            panel.makeKeyAndOrderFront(nil)
            UserDefaults.standard.set(true, forKey: seenKey)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

struct GettingStartedView: View {
    static let size = CGSize(width: 720, height: 454)
    var onFinish: (IslandTool?) -> Void
    @State private var tool: IslandTool = .area
    @State private var reviewing = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 35, height: 35)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: ZenithTheme.appName)
                        .font(.system(size: 24, weight: .bold)).tracking(-1.2)
                }
                Spacer()
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(LinearGradient(colors: [Color(red: 0.21, green: 0.25, blue: 0.19),
                                                       Color(red: 0.055, green: 0.073, blue: 0.05)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    UnevenRoundedRectangle(bottomLeadingRadius: 7, bottomTrailingRadius: 7)
                        .fill(.black).frame(width: 40, height: 8)
                    Image(systemName: tool.icon)
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(Color(red: 0.94, green: 1, blue: 0.64))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: 96)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.22), lineWidth: 2))
                .accessibilityHidden(true)
                Text(tool.title).font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 44).padding(.bottom, 24)
            .frame(width: 190)
            // The warm paper and charcoal used behind the website's masthead.
            .background(colorScheme == .dark
                        ? Color(red: 0.094, green: 0.090, blue: 0.082)
                        : Color(red: 0.980, green: 0.973, blue: 0.961))
            Divider()
            VStack(alignment: .leading, spacing: 15) {
                Text(reviewing ? String(localized: "Before you begin") : String(localized: "Choose your first tool"))
                    .font(.system(size: 31, weight: .bold)).tracking(-1)
                    .accessibilityAddTraits(.isHeader)
                if reviewing {
                    Label(tool.title, systemImage: tool.icon).font(.headline)
                    if tool == .clipboard {
                        Text("Open your copy history without granting access. To paste automatically, you can enable Accessibility later.")
                    } else {
                        Text("macOS needs Screen Recording access to read the area you select. You can review this in System Settings.")
                    }
                    Text("You can reopen this guide from Zenith Settings.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach([IslandTool.area, .ocr, .clipboard]) { option in
                        Button {
                            tool = option
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: option.icon).frame(width: 23)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.title).font(.headline)
                                    Text(option.detail).font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: tool == option ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(tool == option ? Color.accentColor : Color.secondary)
                            }
                            .padding(10)
                            .background(tool == option ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tool == option ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                Divider()
                HStack {
                    if reviewing {
                        Button("Back") { reviewing = false }
                    } else {
                        Button("Not now") { onFinish(nil) }
                    }
                    Spacer()
                    if reviewing {
                        Button(tool.title) { onFinish(tool) }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        Button("Continue") { reviewing = true }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }
}
