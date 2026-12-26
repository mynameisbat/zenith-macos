import SwiftUI
import ZenithCore

/// The tabs as icon-only pills in segmented capsules. Beside a notch there are only about 97 pt either side of it,
/// so the tabs are shared between the two sides, two pills each, and the shelf is a pill with a small count
/// (`IslandTabStrip`). Without a notch the pills are one capsule at the left and the shelf, with the number of
/// items on it, a small capsule at the right. Nothing sits in the middle: beside a notch that is the hardware.
struct IslandTabSwitcher: View {
    let islandState: ZenithIslandState
    let geometry: ZenithIslandGeometry
    let tabs: [IslandExpandedTab]
    let current: IslandExpandedTab

    var body: some View {
        let strip = IslandTabStrip.layout(tabs: tabs, hasNotch: geometry.hasNotch)
        return HStack(spacing: 0) {
            tabCapsule(strip.left, current: current)
            Spacer(minLength: geometry.hasNotch ? geometry.notchRect.width + 8 : 8)
            if geometry.hasNotch {
                tabCapsule(strip.right, current: current)
            } else if tabs.contains(.shelf) {
                shelfCapsule(isSelected: current == .shelf)
            }
        }
        .padding(.horizontal, ZenithIslandGeometry.tabEdgeInset)
    }

    @ViewBuilder
    private func tabCapsule(_ tabs: [IslandExpandedTab], current: IslandExpandedTab) -> some View {
        if !tabs.isEmpty {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    tabPill(for: tab, isSelected: tab == current)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
    }

    private func select(_ tab: IslandExpandedTab) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            islandState.activeTab = tab
        }
    }

    private func tabPill(for tab: IslandExpandedTab, isSelected: Bool) -> some View {
        let symbol: String
        let title: String
        switch tab {
        case .nowPlaying:
            symbol = "music.note"
            title = String(localized: "Now Playing")
        case .widgets:
            symbol = islandState.focusTimer != nil ? "timer" : "square.grid.2x2.fill"
            title = String(localized: "Widgets")
        case .aiAgents:
            symbol = islandState.workingAIAgent != nil ? "sparkles" : "sparkle"
            title = String(localized: "AI")
        case .shelf:
            symbol = "tray.and.arrow.down.fill"
            title = String(localized: "Shelf (\(islandState.droppedItems.count))")
        }
        return Button {
            select(tab)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isSelected ? .white : .white.opacity(0.6))
                .frame(width: ZenithIslandGeometry.tabPillWidth, height: 24)
                .background(Capsule().fill(isSelected ? Color.white.opacity(0.18) : Color.clear))
                .overlay(alignment: .topTrailing) {
                    // The shelf's pill has no room for its count: a small badge, only beside a notch.
                    if tab == .shelf, !islandState.droppedItems.isEmpty {
                        Text(verbatim: String(islandState.droppedItems.count))
                            .font(.system(size: 8.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundColor(.black)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 11, minHeight: 11)
                            .background(Capsule().fill(Color.white.opacity(0.92)))
                            .offset(x: 4, y: -3)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shelfCapsule(isSelected: Bool) -> some View {
        let count = islandState.droppedItems.count
        let title = String(localized: "Shelf (\(count))")
        return Button {
            select(.shelf)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(verbatim: String(count))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundColor(isSelected ? .white : .white.opacity(0.8))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(isSelected ? 0.18 : 0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
