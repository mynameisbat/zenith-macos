import SwiftUI
import AppKit
import ZenithCore

/// Hardware-integrated notch shelf and transient alert HUD for Zenith.
/// Pure black stealth integration into MacBook hardware notch.
/// Seamlessly transitions between idle notch indicator, transient alert HUD, and file drop shelf.
public struct ZenithDynamicIslandView: View {
    public var islandState: ZenithIslandState = .shared

    public var geometry: ZenithIslandGeometry

    public init(geometry: ZenithIslandGeometry = ZenithIslandGeometry()) {
        self.geometry = geometry
    }

    private var isDisplayingAlert: Bool {
        islandState.activeAlert != nil
    }

    /// Something shows beside the notch while the island is closed: a running timer, or else playing media.
    private var isNowPlayingActive: Bool {
        islandState.hasCompactActivity
    }

    /// The closed island swells a little under the pointer before it opens (`ZenithIslandState.isHoverEmphasized`).
    private var isEmphasized: Bool {
        islandState.isHoverEmphasized && !islandState.isExpanded && !isDisplayingAlert
    }

    private var currentWidth: CGFloat {
        restingWidth + (isEmphasized ? 2 * ZenithTheme.Island.hoverEmphasisSide : 0)
    }

    /// Hanging from a notch it also grows down; a floating pill only stretches along the menu bar and stays in it.
    private var currentHeight: CGFloat {
        restingHeight + (isEmphasized && geometry.hasNotch ? ZenithTheme.Island.hoverEmphasisDrop : 0)
    }

    /// The open island's size: what is going on plus the dock, or the page it has grown into.
    private var expandedSize: CGSize {
        geometry.expandedSize(page: islandState.page, showsDock: islandState.showsToolsTab)
    }

    private var restingWidth: CGFloat {
        if isDisplayingAlert {
            return geometry.alertWidth
        } else if islandState.isExpanded {
            return expandedSize.width
        } else if islandState.compactActivityUsesWideWings {
            return geometry.timerIdleWidth
        } else if isNowPlayingActive {
            return geometry.nowPlayingIdleWidth
        } else {
            return geometry.idleWidth
        }
    }

    private var restingHeight: CGFloat {
        if isDisplayingAlert {
            return geometry.effectiveAlertHeight
        } else if islandState.isExpanded {
            return expandedSize.height
        } else if isNowPlayingActive {
            return geometry.nowPlayingIdleHeight
        } else {
            return geometry.idleHeight
        }
    }

    private var topRadius: CGFloat {
        if isDisplayingAlert {
            return geometry.hasNotch ? 0 : 18
        }
        // The open island hangs from the top edge of the screen (or of the notch), so its top is square.
        return geometry.hasNotch || islandState.isExpanded ? 0 : (geometry.idleHeight / 2)
    }

    private var bottomRadius: CGFloat {
        if isDisplayingAlert {
            return 18
        }
        // 28 pt around the open island and its dock tray (22 pt, 6 pt in from the bottom edge); a page is a window, the same corners.
        if islandState.isExpanded { return 28 }
        return geometry.hasNotch ? 10 : (geometry.idleHeight / 2)
    }

    private var currentShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )
    }

    private var targetRimLightOpacity: Double {
        guard islandState.isRimLightVisible else { return 0.0 }
        if islandState.isDropTargeted {
            return 0.25
        } else if isDisplayingAlert {
            return 0.18
        } else {
            return 0.12
        }
    }

    public var body: some View {
        ZStack(alignment: .top) {
            islandContainer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Unified Morphing Container

    private var targetRimLightColor: Color {
        if let alert = islandState.activeAlert {
            return alert.resolvedColor
        }
        return Color.white
    }

    private var rimLightOverlay: some View {
        currentShape
            .strokeBorder(targetRimLightColor.opacity(targetRimLightOpacity), lineWidth: 0.5)
            .opacity(islandState.isRimLightVisible ? 1.0 : 0.0)
            .mask {
                if geometry.hasNotch {
                    // Strictly mask out top 0.75pt stroke line so no border leaks onto hardware notch bezel
                    Rectangle()
                        .padding(.top, 0.75)
                } else {
                    Rectangle()
                }
            }
    }

    private var islandContainer: some View {
        ZStack(alignment: .top) {
            if let alert = islandState.activeAlert {
                alertCapsuleView(alert)
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
            } else if islandState.isExpanded {
                expandedIslandContent
                    .transition(contentArrival)
            } else if let timer = islandState.focusTimer {
                IslandTimerCompactWings(snapshot: timer, geometry: geometry)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        islandState.activeTab = .widgets
                        islandState.open()
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the timer")
                    .transition(compactWingsTransition)
            } else if islandState.compactActivity == .nowPlaying, let track = islandState.nowPlayingTrack {
                nowPlayingIdleCapsule(track)
                    .transition(compactWingsTransition)
            } else if islandState.compactActivity == .aiAgent, let agent = islandState.workingAIAgent {
                AIAgentCompactWings(agent: agent, geometry: geometry)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        islandState.activeTab = .aiAgents
                        islandState.open()
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Shows the AI agents")
                    .transition(compactWingsTransition)
            } else if islandState.compactActivity == .keepAwake, let awake = islandState.keepAwake {
                IslandKeepAwakeCompactWings(snapshot: awake, geometry: geometry)
                    .transition(compactWingsTransition)
            }
        }
        .frame(width: currentWidth, height: currentHeight, alignment: .top)
        .background(Color.black)
        .overlay(rimLightOverlay)
        .clipShape(currentShape)
        .scaleEffect(islandState.isDropTargeted ? 1.015 : 1.0, anchor: .top)
        .animation(islandState.isExpanded ? ZenithIslandState.openingAnimation : ZenithIslandState.closingAnimation,
                   value: islandState.isExpanded)
        .animation(islandState.page != nil ? ZenithIslandState.openingAnimation : ZenithIslandState.closingAnimation,
                   value: islandState.page)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: islandState.currentTab)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: islandState.activeAlert)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isNowPlayingActive)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: islandState.focusTimer == nil)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: islandState.compactActivityUsesWideWings)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: islandState.workingAIAgent?.kind)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: islandState.isDropTargeted)
        .onChange(of: islandState.isDropTargeted) { _, targeted in
            if targeted {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
        }
    }

    // MARK: - Now Playing Idle Capsule (Wings on left & right of notch)

    private func nowPlayingIdleCapsule(_ track: NowPlayingTrack) -> some View {
        HStack {
            NowPlayingCompactDiscView(track: track)
                .padding(.leading, 6)

            Spacer()

            NowPlayingVisualizerView(brandColor: track.app.brandColor, isPlaying: track.isPlaying)
                .padding(.trailing, 6)
        }
        .padding(.top, geometry.hasNotch ? (geometry.notchRect.height / 2 - 8) : 5)
        .frame(width: geometry.nowPlayingIdleWidth, height: geometry.nowPlayingIdleHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            islandState.open()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now playing: \(track.title), \(track.artist)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the player")
    }

    // MARK: - Alert Capsule HUD

    /// What sits beside the notch while the island is closed grows in as before, but leaves at once when something else
    /// takes the island (it opening onto a card, a notice): a slow fade-out under the arriving card read as two cards
    /// overlapping.
    private var compactWingsTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.95, anchor: .top)),
            removal: AnyTransition.opacity.animation(.easeIn(duration: 0.08))
        )
    }

    /// The shape leads and the page follows: it waits for the island to be most of the way open, then comes into
    /// focus from the top edge. Leaving, it is gone before the shape has closed around it.
    private var contentArrival: AnyTransition {
        if islandState.prefersReducedMotion() { return .opacity }
        return .asymmetric(
            insertion: AnyTransition
                .modifier(active: IslandContentArrival(progress: 0), identity: IslandContentArrival(progress: 1))
                .animation(.easeOut(duration: 0.3).delay(0.1)),
            removal: AnyTransition.opacity.animation(.easeIn(duration: 0.12))
        )
    }

    private func alertCapsuleView(_ alert: IslandAlert) -> some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            Image(systemName: alert.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(alert.resolvedColor)
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if let subtitle = alert.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(width: geometry.alertWidth, height: geometry.alertHeight)
        .padding(.top, geometry.hasNotch ? geometry.notchRect.height : 0)
        .frame(width: geometry.alertWidth, height: geometry.effectiveAlertHeight, alignment: .top)
    }

    // MARK: - Expanded Dynamic Island (Tabbed Shelf or Now Playing)

    /// What the open island can show, as tabs. On a notched display the hardware notch hides the first
    /// `notchRect.height` pt of the panel, so the card starts below that (`ZenithIslandGeometry.tabStripHeight`), once,
    /// in `contextCard`. (Each piece used to add its own notch inset, which pushed the tab switcher up behind the notch
    /// and the rest off the bottom whenever both Now Playing and the shelf existed.)
    private var availableTabs: [IslandExpandedTab] {
        ZenithIslandState.availableTabs(
            hasTrack: islandState.nowPlayingTrack != nil,
            hasShelfItems: !islandState.droppedItems.isEmpty,
            showsWidgets: islandState.showsWidgets,
            showsAIAgents: islandState.showsAIAgentsTab
        )
    }

    private var currentTab: IslandExpandedTab {
        ZenithIslandState.resolvedTab(
            active: islandState.activeTab,
            hasTrack: islandState.nowPlayingTrack != nil,
            hasShelfItems: !islandState.droppedItems.isEmpty,
            showsWidgets: islandState.showsWidgets,
            showsAIAgents: islandState.showsAIAgentsTab,
            isDropTargeted: islandState.isDropTargeted
        )
    }

    @ViewBuilder
    private var expandedIslandContent: some View {
        if let page = islandState.page {
            IslandPageView(page: page, geometry: geometry, islandState: islandState)
                .frame(width: expandedSize.width, height: expandedSize.height, alignment: .top)
        } else {
            tabbedIslandContent
        }
    }

    /// What is going on (music, a timer, an agent, staged files) in the island's usual 380 × 130 pt, and under it the dock
    /// of tools. A file being dragged in gets the whole island: the dock steps aside for the drop.
    private var tabbedIslandContent: some View {
        VStack(spacing: 0) {
            contextCard
            if islandState.showsToolsTab {
                IslandDock(islandState: islandState)
                    .opacity(islandState.isDropTargeted ? 0.35 : 1)
            }
        }
        .frame(width: geometry.expandedWidth, height: expandedSize.height, alignment: .top)
    }

    private var contextCard: some View {
        let tabs = availableTabs
        let current = currentTab
        let hasTabs = tabs.count > 1 && !islandState.isDropTargeted

        return ZStack(alignment: .top) {
            // The card sits at the bottom of the area and the strip of tabs at the top, so the strip is clear of the
            // hardware notch whatever its height.
            VStack(spacing: 0) {
                Spacer(minLength: geometry.tabStripHeight)
                cardContent(current)
                    .frame(width: geometry.expandedWidth, height: ZenithIslandGeometry.cardHeight)
                Color.clear.frame(height: ZenithIslandGeometry.cardBottomGap)
            }

            if hasTabs {
                IslandTabSwitcher(islandState: islandState, geometry: geometry, tabs: tabs, current: current)
                    .frame(height: geometry.tabStripHeight, alignment: .center)
            }
        }
        .frame(width: geometry.expandedWidth, height: geometry.expandedHeight, alignment: .top)
    }

    @ViewBuilder
    private func cardContent(_ current: IslandExpandedTab) -> some View {
        switch current {
        case .nowPlaying:
            if let track = islandState.nowPlayingTrack {
                IslandPlayerCard(islandState: islandState, track: track)
            } else {
                IslandShelfView(islandState: islandState)
            }
        case .widgets:
            IslandWidgetsPanel(islandState: islandState)
        case .aiAgents:
            IslandAIAgentsPanel(islandState: islandState)
        case .shelf:
            IslandShelfView(islandState: islandState)
        }
    }
}

/// The player card with the position of the moment. Its own view, so that a moving position redraws this card and not
/// the whole island.
private struct IslandPlayerCard: View {
    let islandState: ZenithIslandState
    let track: NowPlayingTrack

    var body: some View {
        NowPlayingExpandedView(
            track: track.replacing(position: islandState.playbackPosition),
            onPrevious: { NowPlayingService.shared.previousTrack() },
            onTogglePlayPause: { NowPlayingService.shared.togglePlayPause() },
            onNext: { NowPlayingService.shared.nextTrack() },
            onSeek: { NowPlayingService.shared.seek(to: $0) }
        )
    }
}

/// How far the expanded island's page has arrived: 0 is out of focus, small and invisible; 1 is in place.
struct IslandContentArrival: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * 8)
            .scaleEffect(0.9 + 0.1 * progress, anchor: .top)
    }
}
