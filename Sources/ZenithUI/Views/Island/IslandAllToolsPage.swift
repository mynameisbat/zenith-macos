import SwiftUI
import ZenithCore

/// The Tools page: every tool as an icon with its full name under it, in named groups one row each, and at the bottom the dock as it is now, with Edit, Settings and Quit. It is as wide as the
/// island, 380 pt.
///
/// In edit mode a click on a tool puts it on the dock or takes it off, and the icons on the strip can be dragged
/// into another order (or moved from their context menu). Every change is saved as it is made.
struct IslandAllToolsPage: View {
    let islandState: ZenithIslandState
    @State private var hover = IslandToolHover()
    private let editor = IslandDockEditor.shared
    private let settings = IslandWidgetSettings.shared
    private let keepAwakePrompt = IslandKeepAwakePrompt.shared

    private static let sideInset: CGFloat = 16
    private static let stripHeight: CGFloat = 64

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(IslandTool.groups) { group in
                    groupView(group)
                }
            }
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            dockStrip
        }
        .onDisappear {
            editor.isEditing = false
            keepAwakePrompt.isShowing = false
        }
    }

    /// Equal tile widths within each row keep the five cleanup actions inside the same grid.
    private func groupView(_ group: IslandTool.Group) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: group.title)
                .textCase(.uppercase)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundColor(.white.opacity(0.5))
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 0) {
                ForEach(group.tools) { tool in
                    tile(tool, width: group.tileWidth)
                }
            }
        }
    }

    private func tile(_ tool: IslandTool, width: CGFloat) -> some View {
        let isPinned = settings.dockLayout.contains(tool)
        // In edit mode a tool that cannot be added (the dock is full) steps back.
        let isUnavailable = editor.isEditing && !isPinned && settings.dockLayout.isFull
        let isHovered = hover.tool == tool
        return Button {
            if editor.isEditing {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    _ = settings.dockLayout.toggle(tool)
                }
            } else {
                IslandToolStyle.activate(tool, islandState: islandState)
            }
        } label: {
            VStack(spacing: 4) {
                // The tile as a whole lights up under the pointer, so the icon itself does not lift here.
                IslandToolIcon(tool: tool, size: 38, isHovered: false)
                    .overlay(alignment: .topTrailing) {
                        if editor.isEditing && !isUnavailable {
                            Image(systemName: isPinned ? "checkmark.circle.fill" : "plus.circle.fill")
                                .font(.system(size: 13, weight: .bold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, isPinned ? Color(nsColor: .systemGreen) : Color(white: 0.42))
                                .offset(x: 4, y: -4)
                        }
                    }
                Text(verbatim: tool.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            .padding(.top, 5)
            .frame(width: width, height: 72, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.07 : 0))
            )
            .contentShape(Rectangle())
            .opacity(isUnavailable ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .contextMenu {
            IslandToolMenuItems(tool: tool, islandState: islandState)
        }
        .help(IslandToolStyle.tooltip(for: tool))
        .accessibilityLabel(Text(verbatim: tool.title))
        .accessibilityHint(Text(verbatim: tool.detail))
        .accessibilityValue(Text(verbatim: editor.isEditing
            ? (isPinned ? String(localized: "On the dock") : String(localized: "Not on the dock"))
            : ""))
        .onHover { hovering in
            if hovering {
                hover.tool = tool
            } else if hover.tool == tool {
                hover.tool = nil
            }
        }
    }

    // MARK: Dock strip

    /// The strip at the bottom: the dock as it is, or, while Keep Awake is being turned on, for how long.
    @ViewBuilder
    private var dockStrip: some View {
        if keepAwakePrompt.isShowing {
            VStack(alignment: .leading, spacing: 4) {
                Text("Keep the Mac awake for")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(1)
                IslandKeepAwakeChoices()
                    .frame(height: 28)
            }
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .frame(height: Self.stripHeight)
            .background(Color.white.opacity(0.05))
        } else {
            dockIcons
        }
    }

    /// Caption row (the strip's name and Edit, or while editing what to do), then the icons; while editing, Reset and
    /// Done at the end of the icons; otherwise Settings and Quit.
    private var dockIcons: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if editor.isEditing {
                    Text(verbatim: stripCaption)
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    // The same small uppercase label as the groups above.
                    Text(verbatim: stripCaption)
                        .textCase(.uppercase)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    stripButton("Edit Dock") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { editor.isEditing = true }
                    }
                    .help("Choose which tools are on the dock under the island, and in what order")
                }
            }
            .frame(height: 20)

            HStack(spacing: 0) {
                HStack(spacing: IslandDockEditor.slotWidth - IslandDockEditor.stripIconSize) {
                    ForEach(settings.dockLayout.pinned) { tool in
                        stripIcon(tool)
                    }
                    IslandToolIcon(tool: .allTools, size: IslandDockEditor.stripIconSize, isHovered: false)
                        .opacity(0.55)
                        .help("Search Tools is always the last icon on the dock")
                        .accessibilityLabel(Text(verbatim: IslandTool.allTools.title))
                }
                .overlay(alignment: .leading) {
                    if let dragged = editor.draggedTool {
                        IslandDockDragGhost(tool: dragged)
                    }
                }
                Spacer(minLength: 8)
                if !editor.isEditing {
                    // Apart from the tools on purpose: small, in the corner, where nobody reaching for a tool lands on Quit.
                    HStack(spacing: 6) {
                        cornerButton(.settings)
                        cornerButton(.quit)
                    }
                }
                if editor.isEditing {
                    stripButton("Reset") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { settings.dockLayout = IslandDockLayout() }
                    }
                    .disabled(settings.dockLayout == IslandDockLayout())
                    .padding(.trailing, 6)
                    stripButton("Done", prominent: true) { editor.isEditing = false }
                }
            }
        }
        .padding(.horizontal, Self.sideInset)
        .padding(.top, 5)
        .padding(.bottom, 7)
        .frame(height: Self.stripHeight)
        .background(Color.white.opacity(0.05))
    }

    private func cornerButton(_ tool: IslandTool) -> some View {
        Button {
            IslandToolStyle.activate(tool, islandState: islandState)
        } label: {
            Image(systemName: tool.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.09)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tool.title)
        .accessibilityLabel(Text(verbatim: tool.title))
    }

    private var stripCaption: String {
        guard editor.isEditing else { return String(localized: "Dock") }
        return settings.dockLayout.isFull
            ? String(localized: "The dock is full. Click a tool on it to remove it.")
            : String(localized: "Click a tool to add or remove it. Drag icons to reorder.")
    }

    /// An icon on the strip. In edit mode it can be dragged sideways, clicked to take it off, and moved from its
    /// context menu (the way to reorder without a pointer drag).
    private func stripIcon(_ tool: IslandTool) -> some View {
        let isDragged = editor.draggedTool == tool
        return IslandToolIcon(tool: tool, size: IslandDockEditor.stripIconSize, isHovered: false)
            // While it is dragged the icon is drawn by `IslandDockDragGhost`; this is its empty slot.
            .opacity(isDragged ? 0 : 1)
            .overlay(alignment: .topTrailing) {
                if editor.isEditing && !isDragged {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color(white: 0.42))
                        .offset(x: 5, y: -5)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                // The screen's coordinates, not the icon's: the icon moves under the pointer as it changes slot.
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { value in
                        guard editor.isEditing else { return }
                        editor.drag(tool, translation: value.translation.width)
                    }
                    .onEnded { _ in editor.endDrag() }
            )
            .onTapGesture {
                guard editor.isEditing else { return }
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { settings.dockLayout.unpin(tool) }
            }
            .contextMenu {
                Button("Move Left") { settings.dockLayout.move(tool, by: -1) }
                    .disabled(!settings.dockLayout.canMove(tool, by: -1))
                Button("Move Right") { settings.dockLayout.move(tool, by: 1) }
                    .disabled(!settings.dockLayout.canMove(tool, by: 1))
                Button("Remove from Dock") { settings.dockLayout.unpin(tool) }
            }
            .help(tool.title)
            .accessibilityLabel(Text(verbatim: tool.title))
            .accessibilityAddTraits(editor.isEditing ? .isButton : [])
            .accessibilityAction(named: "Move Left") { settings.dockLayout.move(tool, by: -1) }
            .accessibilityAction(named: "Move Right") { settings.dockLayout.move(tool, by: 1) }
            .accessibilityAction(named: "Remove from Dock") { settings.dockLayout.unpin(tool) }
    }

    private func stripButton(_ title: LocalizedStringKey, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(prominent ? .black : .white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(prominent ? Color.white.opacity(0.92) : Color.white.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
