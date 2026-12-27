import SwiftUI
import ZenithCore

@MainActor
@Observable
final class IslandToolHover {
    var tool: IslandTool?
}

/// Where the dragged icon is on the Tools page's dock strip, from the strip's leading edge. It changes with every
/// pointer move, so it is an object of its own: only the one small view that draws the dragged icon observes it,
/// and the rest of the page is not redrawn sixty times a second.
@MainActor
@Observable
final class IslandDockDragPosition {
    static let shared = IslandDockDragPosition()
    var x: CGFloat = 0
}

/// The icon being dragged, drawn over the strip at the pointer.
struct IslandDockDragGhost: View {
    let tool: IslandTool
    private let position = IslandDockDragPosition.shared

    var body: some View {
        IslandToolIcon(tool: tool, size: IslandDockEditor.stripIconSize, isHovered: true)
            .offset(x: position.x)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Editing the dock: whether the Tools page is in its edit mode, and the icon being dragged there.
@MainActor
@Observable
final class IslandDockEditor {
    static let shared = IslandDockEditor()

    /// An icon on the Tools page's dock strip, and its slot: the icon and the gap to the next. Seven slots, and in
    /// edit mode Reset and Done after them, fit the 348 pt the strip has in the 380 pt island.
    static let stripIconSize: CGFloat = 28
    static let slotWidth: CGFloat = 34

    var isEditing = false
    /// The icon being dragged on the strip. Its slot in the row is left empty (and moves as the others make room);
    /// the icon itself is drawn apart, at `IslandDockDragPosition.x`, so it follows the pointer exactly.
    private(set) var draggedTool: IslandTool?
    @ObservationIgnored private var dragStartIndex = 0
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    private var settings: IslandWidgetSettings { .shared }
    private var position: IslandDockDragPosition { .shared }

    /// The pointer has moved `translation` points sideways with `tool` held. `translation` must be measured in a
    /// coordinate space that does not move with the icon (the gesture uses the screen's): measured in the icon's
    /// own space it changes by a slot every time the icon changes slot, and the icon flickers between two places.
    func drag(_ tool: IslandTool, translation: CGFloat) {
        guard let current = settings.dockLayout.pinned.firstIndex(of: tool) else { return }
        if draggedTool != tool {
            settleTask?.cancel()
            draggedTool = tool
            dragStartIndex = current
        }
        let count = settings.dockLayout.pinned.count
        let target = IslandDockLayout.dragTargetIndex(
            startIndex: dragStartIndex, translation: translation, slotWidth: Self.slotWidth, count: count
        )
        if target != current {
            // Only the other icons are seen sliding: the dragged one is not drawn in the row.
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                settings.dockLayout.move(tool, to: target)
            }
        }
        // A little past either end, so the icon does not stop dead at the edge of the strip.
        position.x = IslandDockLayout.dragGhostOffset(
            startIndex: dragStartIndex, translation: translation, slotWidth: Self.slotWidth, count: count
        )
    }

    /// The icon is let go: it glides into the slot it has, then takes its place in the row again.
    func endDrag() {
        guard let tool = draggedTool, let index = settings.dockLayout.pinned.firstIndex(of: tool) else {
            draggedTool = nil
            return
        }
        withAnimation(.easeOut(duration: 0.14)) {
            position.x = CGFloat(index) * Self.slotWidth
        }
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self = self, !Task.isCancelled, self.draggedTool == tool else { return }
            self.draggedTool = nil
        }
    }

    /// Opens the Tools page ready for editing (the dock's "Edit Dock…").
    func beginEditing(on island: ZenithIslandState) {
        isEditing = true
        island.openPage(.tools)
    }
}

/// The dock under the open island: the tools the user put there and, last, the way to all the others. Above them
/// one line names the icon under the pointer, so an icon never has to be guessed at. Right-click an icon to move or
/// remove it.
struct IslandDock: View {
    /// Seven icons (six tools and All Tools) and the rule fit the tray in 380 pt (`ZenithIslandGeometry.dockRowWidth`).
    static let iconSize: CGFloat = ZenithIslandGeometry.dockIconSize
    let islandState: ZenithIslandState
    @State private var hover = IslandToolHover()
    private let settings = IslandWidgetSettings.shared
    private let keepAwakePrompt = IslandKeepAwakePrompt.shared
    private let keepAwake = KeepAwakeService.shared

    var body: some View {
        VStack(spacing: 3) {
            Text(verbatim: caption)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
                .lineLimit(1)
                .frame(height: 11)
                .accessibilityHidden(keepAwakePrompt.isShowing ? false : true)

            Group {
                if keepAwakePrompt.isShowing {
                    IslandKeepAwakeChoices()
                        .padding(.horizontal, 6)
                        .frame(height: ZenithIslandGeometry.dockIconSize)
                } else {
                    HStack(spacing: ZenithIslandGeometry.dockIconSpacing) {
                        ForEach(settings.dockLayout.pinned) { tool in
                            button(tool)
                        }
                        if !settings.dockLayout.pinned.isEmpty {
                            // A thin rule before the way to everything that is not on the dock.
                            Rectangle()
                                .fill(Color.white.opacity(0.12))
                                .frame(width: 1, height: 22)
                                .padding(.horizontal, (ZenithIslandGeometry.dockRuleWidth - 1) / 2)
                                .accessibilityHidden(true)
                        }
                        button(.allTools)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(ZenithIslandGeometry.dockTrayPadding)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )
        }
        .padding(.horizontal, ZenithIslandGeometry.dockSideInset)
        .padding(.bottom, 6)
        .frame(width: ZenithIslandGeometry.expandedWidth, height: ZenithIslandGeometry.dockHeight, alignment: .bottom)
        // The question is not left open behind a closed island.
        .onDisappear { keepAwakePrompt.isShowing = false }
    }

    /// The question while Keep Awake is being turned on; else the hovered tool's name (with "On"/"Off" for a
    /// switch, and for Keep Awake how long it still holds); else nothing.
    private var caption: String {
        if keepAwakePrompt.isShowing { return String(localized: "Keep the Mac awake for") }
        guard let tool = hover.tool else { return "" }
        guard let isOn = IslandToolStyle.isOn(tool) else { return IslandToolStyle.caption(for: tool) }
        if tool == .keepAwake, isOn, let status = keepAwake.snapshot?.statusText {
            return "\(tool.title): \(status)"
        }
        return isOn ? String(localized: "\(tool.title): On") : String(localized: "\(tool.title): Off")
    }

    private func button(_ tool: IslandTool) -> some View {
        Button {
            IslandToolStyle.activate(tool, islandState: islandState)
        } label: {
            IslandToolIcon(tool: tool, size: Self.iconSize, isHovered: hover.tool == tool)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(IslandToolStyle.tooltip(for: tool))
        .accessibilityLabel(Text(verbatim: tool.title))
        .accessibilityHint(Text(verbatim: tool.detail))
        .accessibilityValue(Text(verbatim: switchValue(tool)))
        .onHover { hovering in
            if hovering {
                hover.tool = tool
            } else if hover.tool == tool {
                hover.tool = nil
            }
        }
        .contextMenu {
            IslandToolMenuItems(tool: tool, islandState: islandState)
            if settings.dockLayout.contains(tool) {
                Button("Move Left") { settings.dockLayout.move(tool, by: -1) }
                    .disabled(!settings.dockLayout.canMove(tool, by: -1))
                Button("Move Right") { settings.dockLayout.move(tool, by: 1) }
                    .disabled(!settings.dockLayout.canMove(tool, by: 1))
                Button("Remove from Dock") { settings.dockLayout.unpin(tool) }
                Divider()
            }
            Button("Edit Dock…") { IslandDockEditor.shared.beginEditing(on: islandState) }
        }
    }

    private func switchValue(_ tool: IslandTool) -> String {
        guard let isOn = IslandToolStyle.isOn(tool) else { return "" }
        return isOn ? String(localized: "On") : String(localized: "Off")
    }
}
