import SwiftUI
import ZenithCore

/// A tool as a rounded icon, in the style the user chose (`IslandWidgetSettings.dockIconStyle`).
///
/// Tinted: a faint light tile with an inner highlight and the glyph in the tool's colour; a switch that is off is a
/// dimmer tile with a grey glyph. Color: a solid tile in the tool's colour with a white glyph; a switch that is off is
/// grey. The corners are 36 % of the side (14 pt at 40), concentric with the dock's tray around the icons.
///
/// Under the pointer (`isHovered`, set by the dock) the icon lifts a little, unless Reduce Motion is on.
struct IslandToolIcon: View {
    let tool: IslandTool
    let size: CGFloat
    let isHovered: Bool
    private let settings = IslandWidgetSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOff = IslandToolStyle.isOn(tool) == false
        let shape = RoundedRectangle(cornerRadius: size * 0.36, style: .continuous)
        return Image(systemName: tool.icon)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(glyphColor(isOff: isOff))
            .frame(width: size, height: size)
            .background(tileFill(isOff: isOff), in: shape)
            .overlay(highlight(shape))
            .overlay { if tool == .cleanPhotos { PhotoIslandProgress(size: size) } }
            // The island clips everything to its rounded shape, and a clip flattens a symbol's colour to white (record,
            // sparkles, the window and viewfinder symbols came out white in the tinted style). Drawing the icon as one
            // group first keeps the glyph's colour.
            .compositingGroup()
            .offset(y: isHovered && !reduceMotion ? -2 : 0)
            .scaleEffect(isHovered && !reduceMotion ? 1.06 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7), value: isHovered)
    }

    private var isTinted: Bool { settings.dockIconStyle == .tinted }

    private func glyphColor(isOff: Bool) -> Color {
        if isTinted {
            return isOff ? .white.opacity(0.45) : IslandToolStyle.glyphTint(for: tool)
        }
        return .white.opacity(isOff ? 0.7 : 1)
    }

    private func tileFill(isOff: Bool) -> Color {
        if isTinted { return .white.opacity(isOff ? 0.04 : 0.08) }
        return isOff ? Color(white: 0.2) : IslandToolStyle.tint(for: tool)
    }

    /// Tinted tiles get a 1 pt inner stroke, brighter along the top edge; solid ones a light edge on top.
    @ViewBuilder
    private func highlight(_ shape: RoundedRectangle) -> some View {
        if isTinted {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        } else {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .top, endPoint: .center),
                lineWidth: 1
            )
        }
    }
}

/// What a switch offers beyond on and off, in its context menu: how long Keep Awake holds, and Privacy Shield's
/// settings. Nothing for the other tools.
struct IslandToolMenuItems: View {
    let tool: IslandTool
    let islandState: ZenithIslandState

    var body: some View {
        switch tool {
        case .keepAwake:
            KeepAwakeModeMenuItems(service: .shared, settings: .shared)
            Divider()
        case .privacyShield:
            Button("Privacy Shield Settings…") {
                islandState.close()
                ZenithToolActions.openSettings(on: .privacy)
            }
            Divider()
        case .allTools:
            Button("Show All Tools") { islandState.openPage(.tools) }
            Divider()
        default:
            EmptyView()
        }
    }
}
