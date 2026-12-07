import SwiftUI
import ZenithCore

/// What the rows say about each tool that the catalog does not know: its status line and its shortcut. The live one
/// reads this Mac; the pictures use made-up values (`--render-screenshots` must never show this Mac's state).
struct CommandPaletteStatusSource {
    let status: @MainActor (CommandPaletteItem) -> String
    let shortcut: @MainActor (CommandPaletteItem) -> String?

    @MainActor
    static var live: CommandPaletteStatusSource {
        CommandPaletteStatusSource(
            status: { item in
                switch item.tool {
                case .privacyShield:
                    return PrivacyShieldController.shared.isRunning ? String(localized: "On") : String(localized: "Off")
                case .keepAwake:
                    return KeepAwakeService.shared.snapshot?.statusText ?? String(localized: "Off")
                default:
                    return item.detail
                }
            },
            shortcut: { item in
                // The palette's own shortcut is not a tool's. A tool has one only if it is a hub action.
                item.tool.hubAction == nil ? nil : IslandToolStyle.shortcut(for: item.tool)
            }
        )
    }

    /// Invented state, and the built-in shortcuts.
    @MainActor
    static func preview(privacyShieldOn: Bool, keepAwakeText: String?) -> CommandPaletteStatusSource {
        CommandPaletteStatusSource(
            status: { item in
                switch item.tool {
                case .privacyShield: return privacyShieldOn ? String(localized: "On") : String(localized: "Off")
                case .keepAwake: return keepAwakeText ?? String(localized: "Off")
                default: return item.detail
                }
            },
            shortcut: { item in
                // (Cleaning Mode's shortcut is off unless Settings turns it on.)
                item.tool == .cleaning ? nil : item.tool.hubAction.map { HotKeyDefinition.menuStyle($0.shortcut) }
            }
        )
    }
}

/// Zenith Command: a search field and the tools that match, in the look of the snippet menu and the clipboard strip (a
/// Liquid Glass plate, a capsule field, accent-filled rows). ↑↓ choose, Return runs, ⌘1–⌘9 run the n-th row, Escape
/// clears the field and then closes (`CommandPaletteController` handles the keys).
///
/// Keep Awake asks "for how long?" here, in place of the list, rather than starting "until turned off" silently.
struct CommandPaletteView: View {
    @ObservedObject var model: CommandPaletteModel
    @ObservedObject var choice: CommandPaletteDurationChoice
    let statusSource: CommandPaletteStatusSource
    let onRun: (CommandPaletteItem) -> Void
    let onChoose: (KeepAwakeMode) -> Void
    let onAllTools: () -> Void
    let onSettings: () -> Void
    /// False when the island cannot show pages (off, or hidden by a full-screen app); the pictures pass true.
    private let showsAllTools: Bool
    /// False only for `--render-screenshots`: a window that is not on screen has nothing behind it for glass to refract.
    private let drawsGlass: Bool

    static let cornerRadius: CGFloat = 28
    private static let rowHeight: CGFloat = 44

    @FocusState private var isSearchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    // The rows' status lines follow these two switches (the live source reads them).
    @ObservedObject private var keepAwake = KeepAwakeService.shared
    @ObservedObject private var privacyShield = PrivacyShieldController.shared

    init(
        model: CommandPaletteModel,
        choice: CommandPaletteDurationChoice,
        statusSource: CommandPaletteStatusSource = .live,
        drawsGlass: Bool = true,
        showsAllTools: Bool = CommandPaletteController.islandCanShowPages,
        onRun: @escaping (CommandPaletteItem) -> Void,
        onChoose: @escaping (KeepAwakeMode) -> Void,
        onAllTools: @escaping () -> Void = {},
        onSettings: @escaping () -> Void = {}
    ) {
        self.showsAllTools = showsAllTools
        self.onAllTools = onAllTools
        self.onSettings = onSettings
        self.model = model
        self.choice = choice
        self.statusSource = statusSource
        self.drawsGlass = drawsGlass
        self.onRun = onRun
        self.onChoose = onChoose
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 10) {
            if choice.isShowing {
                choiceHeader
                choiceList
            } else {
                searchField
                let results = model.results
                if results.isEmpty {
                    emptyState
                } else {
                    sectionLabel(model.isShowingSuggestions ? Text("Suggestions") : Text("Results"))
                    list(results)
                }
            }
            footer
        }
        .padding(.top, 14)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(width: CommandPaletteController.panelSize.width, height: CommandPaletteController.panelSize.height)
        .background {
            if !drawsGlass { standInGlass }
        }
        .modifier(CommandPaletteGlass(isOn: drawsGlass, shape: shape))
    }

    /// What the glass looks like over a desktop, for the pictures (as `SnippetPickerView` does).
    private var standInGlass: some View {
        shape
            .fill(colorScheme == .dark ? Color(white: 0.11, opacity: 0.62) : Color(white: 1, opacity: 0.55))
            .overlay(shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.7), lineWidth: 1))
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Search tools and actions", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($isSearchFocused)

            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .hubCapsule()
        .overlay(RoundedRectangle(cornerRadius: 1000, style: .circular).strokeBorder(ZenithTheme.accent.opacity(isSearchFocused ? 0.55 : 0), lineWidth: 1.5))
        .onAppear { isSearchFocused = true }
    }

    private func sectionLabel(_ title: Text) -> some View {
        HStack {
            title
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Results

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("No tool matches “\(model.query)”")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
    }

    private func list(_ results: [CommandPaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                        row(item, index: index, isSelected: item.id == model.selected?.id)
                            .id(item.id)
                    }
                }
            }
            .onChange(of: model.selected?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ item: CommandPaletteItem, index: Int, isSelected: Bool) -> some View {
        let status = statusSource.status(item)
        let shortcut = statusSource.shortcut(item)
        return Button {
            onRun(item)
        } label: {
            HStack(spacing: 12) {
                tile(symbol: item.icon, tool: item.tool)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    // (Quit's description is its own title: say it once.)
                    if status != item.title {
                        Text(verbatim: status)
                            .font(.system(size: 11.5))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let shortcut {
                    hint(shortcut, isSelected: isSelected)
                } else if index < 9 {
                    hint("⌘\(index + 1)", isSelected: isSelected)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? ZenithTheme.accent : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase, model.selected?.id != item.id { model.select(item) }
        }
        .accessibilityLabel(Text(verbatim: "\(item.title), \(status)"))
        .accessibilityHint("Runs the tool")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// White on the tool's colour; dark on the yellow ones (white on them is about 1.6:1).
    private func tile(symbol: String, tool: IslandTool) -> some View {
        let isYellow = tool == .keepAwake || tool == .boost
        return Image(systemName: symbol)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isYellow ? Color.black.opacity(0.85) : Color.white)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(IslandToolStyle.tint(for: tool)))
            .accessibilityHidden(true)
    }

    private func hint(_ text: String, isSelected: Bool) -> some View {
        Text(verbatim: text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: Keep Awake: for how long?

    private var choiceHeader: some View {
        HStack(spacing: 10) {
            Button {
                choice.cancel()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Back")
            .accessibilityLabel("Back")

            tile(symbol: IslandTool.keepAwake.icon, tool: .keepAwake)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: IslandTool.keepAwake.title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text("For how long?")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    private var choiceList: some View {
        VStack(spacing: 2) {
            ForEach(Array(choice.choices.enumerated()), id: \.offset) { index, mode in
                choiceRow(mode, index: index, isSelected: index == choice.selectedIndex)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    private func choiceRow(_ mode: KeepAwakeMode, index: Int, isSelected: Bool) -> some View {
        Button {
            onChoose(mode)
        } label: {
            HStack(spacing: 12) {
                tile(symbol: mode == .indefinite ? "infinity" : "clock", tool: .keepAwake)
                Text(verbatim: mode.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                hint("⌘\(index + 1)", isSelected: isSelected)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? ZenithTheme.accent : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase, choice.selectedIndex != index { choice.select(index) }
        }
        .accessibilityLabel(Text(verbatim: mode.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            ZenithKeyHint("↑↓", "Choose")
            if choice.isShowing {
                ZenithKeyHint("↩", "Start")
                ZenithKeyHint("esc", "Back")
            } else {
                ZenithKeyHint("↩", "Run")
                ZenithKeyHint("esc", "Close")
            }
            Spacer(minLength: 0)
            if !choice.isShowing {
                if showsAllTools {
                    footerButton("All Tools", symbol: "square.grid.2x2", help: "Every tool in groups, and Edit Dock", action: onAllTools)
                }
                footerButton("Settings", symbol: "gearshape", help: "Open Zenith's Settings", action: onSettings)
            }
        }
        .frame(height: 24)
        .padding(.horizontal, 6)
    }
}

extension CommandPaletteView {
    /// A quiet capsule in the footer. Plain buttons do not take first responder, so the search field keeps typing,
    /// ↑↓ and Return.
    fileprivate func footerButton(_ title: LocalizedStringKey, symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        CommandPaletteFooterButton(title: title, symbol: symbol, help: help, action: action)
    }
}

private struct CommandPaletteFooterButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let help: LocalizedStringKey
    let action: () -> Void
    @ObservedObject private var hover = HoverFlag()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .medium))
                Text(title).font(.system(size: 11)).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(hover.isOn ? ZenithTheme.accent : Color.secondary)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 1000, style: .circular).fill(Color.primary.opacity(hover.isOn ? 0.10 : 0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 1000, style: .circular))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover.isOn = $0 }
        .help(help)
        .accessibilityLabel(title)
        .accessibilityHint(help)
    }
}

@MainActor
private final class HoverFlag: ObservableObject {
    @Published var isOn = false
}

/// Liquid Glass behind the panel, unless this is a picture (see `CommandPaletteView.drawsGlass`).
private struct CommandPaletteGlass: ViewModifier {
    let isOn: Bool
    let shape: RoundedRectangle

    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content.glassEffect(.regular, in: shape)
        } else {
            content.clipShape(shape)
        }
    }
}
