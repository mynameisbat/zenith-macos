import SwiftUI
import ZenithCore

// MARK: - Expanded Media Player View

/// The Now Playing card: a rounded card tinted with the colour of the cover at 10 %, the cover with a soft glow of its
/// own colours behind it, and beside it the title, the player, the progress bar and the controls.
///
/// The colour and the glow come from `IslandArtwork.palette(for:)`, worked out once per cover; this view is
/// re-evaluated about once a second while a track plays and only looks them up.
public struct NowPlayingExpandedView: View {
    public let track: NowPlayingTrack
    public var onPrevious: () -> Void
    public var onTogglePlayPause: () -> Void
    public var onNext: () -> Void
    public var onSeek: (TimeInterval) -> Void

    @State private var scrub = ScrubState()

    static let artworkSide: CGFloat = 60

    public init(
        track: NowPlayingTrack,
        onPrevious: @escaping () -> Void = {},
        onTogglePlayPause: @escaping () -> Void = {},
        onNext: @escaping () -> Void = {},
        onSeek: @escaping (TimeInterval) -> Void = { _ in }
    ) {
        self.track = track
        self.onPrevious = onPrevious
        self.onTogglePlayPause = onTogglePlayPause
        self.onNext = onNext
        self.onSeek = onSeek
    }

    /// Where the bar is drawn: under the pointer while it is being dragged, else where the track is.
    private var shownProgress: Double {
        scrub.fraction ?? track.progress
    }

    private var canScrub: Bool {
        track.canSeek && track.duration > 0
    }

    private var palette: ArtworkPalette? {
        track.artworkData.flatMap { IslandArtwork.palette(for: $0) }
    }

    /// The cover's colour; the player's own when there is no cover.
    private var tint: Color {
        palette?.color ?? track.app.brandColor
    }

    public var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return HStack(spacing: 10) {
            artworkView

            // The title and the controls share the first row and the progress bar runs under both, so the card stays
            // as tall as the cover.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    titleBlock
                    controlsRow
                }
                progressRow
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardShape.fill(tint.opacity(0.10)))
        .overlay(cardShape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .padding(.horizontal, 14)
    }

    // MARK: Pieces

    /// The title, and under it "Artist · Album" with the player's own symbol in front, so the player is named to
    /// VoiceOver and shown by its colour without a chip that would not fit. The line is cut at its end when it is
    /// too long, so the artist is what stays; the player's name is in the tooltip.
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: track.title)
                .font(.system(size: 14, weight: .semibold))
                .tracking(-0.15)
                .foregroundColor(.white)
                .lineLimit(1)

            HStack(spacing: 4) {
                Image(systemName: track.app.iconName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(track.app.brandColor)
                    .accessibilityHidden(true)
                Text(verbatim: subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.62))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .help(Text(verbatim: ([track.app.displayName] + [track.album].compactMap { $0 }).joined(separator: " · ")))
    }

    /// "Artist · Album", or the artist alone when the player does not say which album it is.
    private var subtitle: String {
        [track.artist, track.album ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var progressRow: some View {
        HStack(spacing: 6) {
            if track.duration > 0 {
                timeLabel(scrub.fraction.map { NowPlayingTrack.formatTime($0 * track.duration) } ?? track.formattedPosition)
                    .frame(minWidth: 26, alignment: .leading)
                progressBar
                timeLabel(track.formattedDuration)
                    .frame(minWidth: 26, alignment: .trailing)
            } else {
                // Audio detected from a browser has no known length or position.
                timeLabel(String(localized: "Playing now"))
                progressBar
            }
        }
    }

    /// A 4 pt bar (6 while it is dragged); the whole 16 pt row takes the drag.
    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))

                Capsule()
                    .fill(Color.white)
                    .frame(width: max(0, geo.size.width * CGFloat(shownProgress)))
            }
            .frame(height: scrub.fraction == nil ? 4 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard canScrub, geo.size.width > 0 else { return }
                        scrub.fraction = min(1, max(0, Double(value.location.x / geo.size.width)))
                    }
                    .onEnded { _ in
                        if let fraction = scrub.fraction, canScrub {
                            onSeek(fraction * track.duration)
                        }
                        scrub.fraction = nil
                    }
            )
            .animation(.easeOut(duration: 0.12), value: scrub.fraction == nil)
        }
        .frame(height: 16)
        .padding(.vertical, -4)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(Text(verbatim: track.formattedPosition))
        .accessibilityAdjustableAction { direction in
            guard canScrub else { return }
            onSeek(track.position + (direction == .increment ? 10 : -10))
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 0) {
            controlButton("backward.fill", label: "Previous track", isEnabled: track.canSkipPrevious, action: onPrevious)

            Button {
                onTogglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 32, height: 32)
                        .shadow(color: tint.opacity(0.35), radius: 7, x: 0, y: 2)
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.black)
                        .offset(x: track.isPlaying ? 0 : 1.2)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(track.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(track.isPlaying ? "Pause" : "Play")

            controlButton("forward.fill", label: "Next track", isEnabled: track.canSkipNext, action: onNext)
        }
        .fixedSize()
    }

    /// A command the player does not take stays in its place, dimmed, so the play button does not move.
    private func controlButton(_ symbol: String, label: LocalizedStringKey, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5))
                .foregroundColor(.white.opacity(isEnabled ? 0.85 : 0.22))
                .frame(width: 28, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func timeLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(.white.opacity(0.55))
            .lineLimit(1)
            .allowsHitTesting(false)
    }

    private var artworkView: some View {
        let side = Self.artworkSide
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return ZStack {
            // A soft glow in the cover's own colours: the cover reduced to 16 × 16, scaled up smoothly and faded out
            // towards its edge. No blur filter to run.
            if let glow = palette?.glow {
                Image(decorative: glow, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side + 18, height: side + 18)
                    .mask(
                        RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: side * 0.3, endRadius: (side + 18) / 2)
                    )
                    .opacity(0.75)
                    .accessibilityHidden(true)
            }

            ZStack {
                shape.fill(Color.white.opacity(0.06))
                if let data = track.artworkData, let nsImage = IslandArtwork.image(for: data) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: side, height: side)
                        .clipShape(shape)
                } else {
                    Image(systemName: track.app.iconName)
                        .font(.system(size: 24))
                        .foregroundColor(track.app.brandColor)
                }
            }
            .frame(width: side, height: side)
            .overlay(shape.strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Artwork")
    }
}

/// The position under the pointer while the progress bar is dragged, as a share of the track.
@MainActor
@Observable
final class ScrubState {
    var fraction: Double?
}
