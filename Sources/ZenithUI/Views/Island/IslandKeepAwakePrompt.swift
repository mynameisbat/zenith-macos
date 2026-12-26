import SwiftUI
import ZenithCore

/// Whether the island is asking how long Keep Awake should hold (the dock, or the Tools page's strip, then shows
/// the choices in place of its icons).
@MainActor
@Observable
final class IslandKeepAwakePrompt {
    static let shared = IslandKeepAwakePrompt()
    var isShowing = false
}

/// The answer to "for how long?": the preset times and "until turned off" as buttons, and a way out.
struct IslandKeepAwakeChoices: View {
    private let prompt = IslandKeepAwakePrompt.shared

    var body: some View {
        HStack(spacing: 6) {
            ForEach(KeepAwakeMode.quickChoices, id: \.self) { mode in
                Button {
                    KeepAwakeService.shared.start(mode)
                    prompt.isShowing = false
                } label: {
                    Group {
                        if mode == .indefinite {
                            // "Until Turned Off" does not fit beside four times in the dock: the infinity sign, named by its tooltip.
                            Image(systemName: "infinity")
                                .font(.system(size: 12, weight: .bold))
                        } else {
                            Text(verbatim: mode.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    // Dark on the yellow: white on it was about 1.6:1; black is above 10:1.
                    .foregroundColor(Color.black.opacity(0.88))
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(ZenithTint.keepAwake))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: mode.title))
                .accessibilityLabel(Text(verbatim: mode.title))
            }
            Spacer(minLength: 0)
            Button {
                prompt.isShowing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.78))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Cancel")
            .accessibilityLabel("Cancel")
        }
    }
}
