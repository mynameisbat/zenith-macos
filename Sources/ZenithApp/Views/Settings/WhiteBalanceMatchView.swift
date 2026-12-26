import SwiftUI
import ZenithCore

/// The panel of Match White (`WhiteBalanceMatchController`): one question at a time about how the external display's
/// white looks next to the built-in one, the patch to compare on, factory presets, and sliders for adjusting by hand.
struct WhiteBalanceMatchView: View {
    static let width: CGFloat = 460

    @ObservedObject var session: DisplayWhiteBalanceSession
    @ObservedObject var ui: WhiteBalanceMatchUIState
    @ObservedObject var brightness: DisplayBrightnessService
    let displayID: UInt32
    var drawsBackground = true
    let onDone: () -> Void
    let onCancel: () -> Void
    let onRestoreOriginal: () -> Void

    private var name: String { session.displayName }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            switch session.phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the display's colours…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            case .unsupported:
                Text("This display does not let Zenith change its colours.")
                    .fixedSize(horizontal: false, vertical: true)
            case .presetsOnly:
                Text("This display only lets Zenith pick one of its factory colour presets.")
                    .fixedSize(horizontal: false, vertical: true)
                presetsRow
            case .ready:
                readyContent
            }

            Divider()
            footer
        }
        .font(.system(size: 13))
        .padding(20)
        .frame(width: Self.width)
        .background {
            if drawsBackground {
                // Solid, not a material: over the patch a translucent panel turns grey and tints what is compared.
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            ZenithIconTile(systemName: "circle.lefthalf.filled", tint: ZenithTint.displays, size: 32, cornerRatio: 0.3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Match White")
                    .font(.system(size: 15, weight: .semibold))
                Text(verbatim: name)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: Questions

    @ViewBuilder
    private var readyContent: some View {
        if !session.isInUserMode, let preset = session.preset {
            VStack(alignment: .leading, spacing: 10) {
                Text("“\(name)” is set to \(DisplayColorPreset.name(for: preset)). Its colours can only be matched in its User mode.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Switch to User Mode") { session.switchToUserMode() }
                    .controlSize(.large)
                    .disabled(session.isBusy)
            }
        } else if session.isAdjustedByHand {
            Text("Adjusted by hand. Start Over asks the questions again from these colours.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            switch session.search.stage {
            case .temperature:
                question(
                    Text("Next to the built-in display, the white on “\(name)” looks:"),
                    answers: [
                        (.warmer, Text("Warmer"), Text("More yellow")),
                        (.same, Text("The Same"), nil),
                        (.cooler, Text("Cooler"), Text("More blue"))
                    ]
                )
            case .tint:
                question(
                    Text("And its tint looks:"),
                    answers: [
                        (.greener, Text("Greener"), nil),
                        (.same, Text("The Same"), nil),
                        (.pinker, Text("Pinker"), Text("Or purple"))
                    ]
                )
            case .done:
                Label {
                    Text("Matched. Look at the grey patches too, then click Done.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
        }

        HStack(spacing: 8) {
            Button("Undo") { session.undo() }
                .disabled(!session.search.canUndo || session.isAdjustedByHand || session.isBusy)
            Button("Start Over") { session.startOver() }
                .disabled((!session.search.hasStarted && !session.isAdjustedByHand) || session.isBusy)
            Spacer()
            if session.canAnswer {
                Text("Question \(session.search.answeredInStage + 1) of up to \(WhiteBalanceSearch.stepsPerStage)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)

        HStack {
            Text("Patch")
            Spacer()
            Picker("Patch", selection: $ui.patch) {
                ForEach(WhiteBalanceMatchUIState.Patch.allCases) { patch in
                    Text(verbatim: patch.title).tag(patch)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }

        presetsRow

        DisclosureGroup(isExpanded: $ui.showsManual) {
            manualControls
                .padding(.top, 8)
        } label: {
            Text("Adjust by Hand")
        }

        Text("Turn off True Tone and Night Shift first, and give both displays a similar brightness.")
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func question(_ prompt: Text, answers: [(WhiteBalanceSearch.Answer, Text, Text?)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            prompt
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(answers.indices, id: \.self) { index in
                    let (answer, title, caption) = answers[index]
                    Button {
                        session.answer(answer)
                    } label: {
                        VStack(spacing: 2) {
                            title.font(.system(size: 13, weight: .semibold))
                            (caption ?? Text(verbatim: " "))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
            .disabled(!session.canAnswer)
        }
    }

    // MARK: Presets and sliders

    @ViewBuilder
    private var presetsRow: some View {
        let presets = session.referencePresets
        if !presets.isEmpty {
            HStack {
                Text("Factory Presets")
                Spacer()
                ForEach(presets, id: \.self) { code in
                    Button {
                        session.applyPreset(code)
                    } label: {
                        if code == session.preset {
                            Label(DisplayColorPreset.name(for: code), systemImage: "checkmark")
                        } else {
                            Text(verbatim: DisplayColorPreset.name(for: code))
                        }
                    }
                    .controlSize(.small)
                    .disabled(session.isBusy)
                    .help("Use the colours the display's maker set for this preset.")
                }
            }
        }
    }

    private var manualControls: some View {
        VStack(spacing: 6) {
            gainSlider(.red, title: Text("Red"), tint: .red)
            gainSlider(.green, title: Text("Green"), tint: .green)
            gainSlider(.blue, title: Text("Blue"), tint: .blue)
            if let controlled = brightness.displays.first(where: { $0.id == displayID }) {
                HStack(spacing: 8) {
                    Text("Brightness").frame(width: 80, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { controlled.brightness },
                            set: { brightness.setBrightness($0, for: displayID) }
                        ),
                        in: 0...1
                    )
                    .accessibilityLabel(Text("Brightness"))
                    Text(verbatim: "\(Int(controlled.brightness * 100))%")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }

    private func gainSlider(_ channel: WhiteBalanceChannel, title: Text, tint: Color) -> some View {
        HStack(spacing: 8) {
            title.frame(width: 80, alignment: .leading)
            Slider(
                value: Binding(
                    get: { Double(session.gains[channel]) },
                    set: { session.setGain(UInt16($0.rounded()), for: channel) }
                ),
                in: 0...Double(max(session.maximum, 1))
            )
            .tint(tint)
            .accessibilityLabel(title)
            Text(verbatim: String(session.gains[channel]))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if session.hasSavedOriginal {
                Button("Restore Original", action: onRestoreOriginal)
                    .help("Put back the colour mode and colours this display had before Zenith first changed them.")
                    .disabled(ui.isClosing || session.isBusy)
            }
            Spacer()
            if ui.isClosing || session.isBusy {
                ProgressView().controlSize(.small)
            }
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
                .help("Put back the colours this display had when you began.")
                .disabled(ui.isClosing)
            Button("Done", action: onDone)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(ui.isClosing)
        }
    }
}
