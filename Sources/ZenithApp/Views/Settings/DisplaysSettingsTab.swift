import SwiftUI
import AppKit
import ZenithCore

/// Settings → Displays: per-display resolution, refresh rate and brightness controls with automatic 15-second safety revert.
public struct DisplaysSettingsTab: View {
    /// (Not `@State`: the SwiftUI macro plugin is not available to a Command Line Tools build.)
    private final class DisplaysTabState: ObservableObject {
        @Published var selectedDisplayID: UInt32 = 0
        @Published var showAllResolutions: Bool = false
    }

    @ObservedObject private var modeService: DisplayModeService
    @ObservedObject private var brightnessService: DisplayBrightnessService
    @ObservedObject private var virtualDisplayService: VirtualDisplayService
    @ObservedObject private var whiteBalanceMatcher = WhiteBalanceMatchController.shared
    @StateObject private var state = DisplaysTabState()

    public init(
        modeService: DisplayModeService = .shared,
        brightnessService: DisplayBrightnessService = .shared,
        virtualDisplayService: VirtualDisplayService = .shared
    ) {
        _modeService = ObservedObject(wrappedValue: modeService)
        _brightnessService = ObservedObject(wrappedValue: brightnessService)
        _virtualDisplayService = ObservedObject(wrappedValue: virtualDisplayService)
    }

    private var activeDisplayID: UInt32 {
        if state.selectedDisplayID != 0 && modeService.displays.contains(where: { $0.id == state.selectedDisplayID }) {
            return state.selectedDisplayID
        }
        return modeService.displays.first?.id ?? 0
    }

    private var currentDisplay: DisplayDescriptor? {
        modeService.displays.first { $0.id == activeDisplayID }
    }

    private var controlledDisplay: ControlledDisplay? {
        brightnessService.displays.first { $0.id == activeDisplayID }
    }

    public var body: some View {
        ZenithSettingsPage {
            if let pending = modeService.pendingRevert {
                safetyRevertBanner(pending: pending)
            }

            if modeService.displays.isEmpty {
                emptyState
            } else {
                if modeService.displays.count > 1 {
                    displayPicker
                }

                if let display = currentDisplay {
                    displayDetailSection(display: display)
                }

                virtualDisplaySection
            }
        }
        .onAppear {
            modeService.refreshDisplays()
            if state.selectedDisplayID == 0, let first = modeService.displays.first {
                state.selectedDisplayID = first.id
            }
        }
    }

    // MARK: - Safety Revert Banner

    private func safetyRevertBanner(pending: PendingRevertState) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 20))

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Confirm Display Setting"))
                    .font(.system(size: 13, weight: .bold))
                Text(String(format: String(localized: "Reverting in %d seconds…"), pending.secondsLeft))
                    .font(.system(size: 11.5))
                    .foregroundColor(ZenithTheme.Island.textSecondary)
            }

            Spacer()

            Button(String(localized: "Revert")) {
                modeService.revertChanges()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(String(localized: "Keep Changes")) {
                modeService.confirmKeepChanges()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.orange.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.3), lineWidth: 1))
        )
        .padding(.horizontal, 2)
    }

    // MARK: - Display Picker

    /// Which display the rest of the page is about. The page title already says "Displays", so the picker has no
    /// heading or label of its own (VoiceOver still names it).
    private var displayPicker: some View {
        Picker("Display", selection: $state.selectedDisplayID) {
            ForEach(modeService.displays) { display in
                Text(display.name).tag(display.id)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: .infinity)
    }

    // MARK: - Detail Section

    private func displayDetailSection(display: DisplayDescriptor) -> some View {
        let modes = modeService.modes(for: display.id)
        let currentMode = modeService.currentMode(for: display.id)

        return Group {
            ZenithSettingsSection(
                title: Text(verbatim: display.name),
                footer: Text(display.isBuiltIn ? String(localized: "Built-in Apple display.") : String(localized: "External monitor connected over cable."))
            ) {
                ZenithSettingsRow(
                    title: Text("Resolution"),
                    subtitle: Text(verbatim: currentMode?.resolutionString ?? "–"),
                    symbol: display.isBuiltIn ? "laptopcomputer" : "display",
                    tint: ZenithTint.displays
                ) {
                    resolutionPicker(displayID: display.id, modes: modes, current: currentMode)
                }

                ZenithSettingsDivider(inset: 44)

                ZenithSettingsRow(
                    title: Text("Refresh Rate"),
                    subtitle: Text(verbatim: currentMode?.refreshRateString ?? "–"),
                    symbol: "speedometer",
                    tint: ZenithTint.displays
                ) {
                    refreshRatePicker(displayID: display.id, modes: modes, current: currentMode)
                }

                ZenithSettingsDivider(inset: 44)

                ZenithSettingsRow(
                    "Show all resolutions",
                    subtitle: "Show low resolution and scaled modes",
                    symbol: "list.bullet.rectangle",
                    tint: ZenithTint.displays
                ) {
                    Toggle("Show all resolutions", isOn: $state.showAllResolutions)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            if let controlled = controlledDisplay {
                brightnessSection(controlled: controlled)
            }
        }
    }

    // MARK: - Resolution Picker

    private func resolutionPicker(displayID: UInt32, modes: [DisplayModeDescriptor], current: DisplayModeDescriptor?) -> some View {
        let filtered: [DisplayModeDescriptor] = {
            if state.showAllResolutions {
                return modes
            }
            // By default, prefer HiDPI modes or unique resolution strings
            var seen = Set<String>()
            var list: [DisplayModeDescriptor] = []
            for m in modes where m.isHiDPI || !modes.contains(where: { $0.width == m.width && $0.height == m.height && $0.isHiDPI }) {
                if seen.insert(m.resolutionString).inserted || m.isCurrent {
                    list.append(m)
                }
            }
            return list.isEmpty ? modes : list
        }()

        let selectedID = current?.id ?? (filtered.first?.id ?? 0)

        return Menu {
            ForEach(filtered) { mode in
                Button {
                    modeService.applyMode(mode, for: displayID)
                } label: {
                    HStack {
                        Text(mode.fullTitle)
                        if mode.id == selectedID {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(current?.fullTitle ?? String(localized: "Default for display"))
                .frame(minWidth: 160, alignment: .trailing)
        }
    }

    // MARK: - Refresh Rate Picker

    private func refreshRatePicker(displayID: UInt32, modes: [DisplayModeDescriptor], current: DisplayModeDescriptor?) -> some View {
        guard let current else {
            return AnyView(Text(verbatim: "–").foregroundColor(ZenithTheme.Island.textSecondary))
        }

        // Available refresh rates for the current width x height
        let matchingModes = modes.filter { $0.width == current.width && $0.height == current.height && $0.isHiDPI == current.isHiDPI }
        let rates = matchingModes.isEmpty ? [current] : matchingModes

        return AnyView(
            Menu {
                ForEach(rates) { mode in
                    Button {
                        modeService.applyMode(mode, for: displayID)
                    } label: {
                        HStack {
                            Text(mode.refreshRateString)
                            if mode.id == current.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(current.refreshRateString)
                    .frame(minWidth: 80, alignment: .trailing)
            }
        )
    }

    // MARK: - Brightness Section

    private func brightnessSection(controlled: ControlledDisplay) -> some View {
        ZenithSettingsSection("Brightness & Picture") {
            ZenithSettingsRow(
                title: Text("Brightness"),
                subtitle: Text(verbatim: controlled.backend == .gamma ? String(localized: "Software dimming") : "\(Int(controlled.brightness * 100))%"),
                symbol: "sun.max.fill",
                tint: ZenithTint.displays
            ) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { controlled.brightness },
                            set: { brightnessService.setBrightness($0, for: controlled.id) }
                        ),
                        in: 0...1
                    )
                    .frame(width: 140)

                    Text("\(Int(controlled.brightness * 100))%")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(ZenithTheme.Island.textSecondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }

            if !controlled.isBuiltIn, brightnessService.builtInSource != nil {
                ZenithSettingsDivider(inset: 44)
                followBuiltInRow(controlled: controlled)
            }

            if let volume = controlled.volume {
                ZenithSettingsDivider(inset: 44)

                ZenithSettingsRow(
                    title: Text("Volume"),
                    subtitle: Text(verbatim: "\(Int(volume * 100))%"),
                    symbol: "speaker.wave.2.fill",
                    tint: ZenithTint.audio
                ) {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { volume },
                                set: { brightnessService.setVolume($0, for: controlled.id) }
                            ),
                            in: 0...1
                        )
                        .frame(width: 140)

                        Text("\(Int(volume * 100))%")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(ZenithTheme.Island.textSecondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            }

            if controlled.backend == .ddc, controlled.inputSource != nil {
                ZenithSettingsDivider(inset: 44)
                inputRow(controlled: controlled)
            }

            if controlled.backend == .ddc, !controlled.isBuiltIn, brightnessService.builtInSource != nil {
                ZenithSettingsDivider(inset: 44)
                whiteBalanceRow(controlled: controlled)
            }
        }
    }

    /// Match White: the external display's white matched by eye to the built-in display's (`WhiteBalanceMatchController`).
    private func whiteBalanceRow(controlled: ControlledDisplay) -> some View {
        // Read again whenever a session ends or an original is put back (`revision`).
        _ = whiteBalanceMatcher.revision
        return ZenithSettingsRow(
            title: Text("White Balance"),
            subtitle: Text("Match this display's white to the built-in display's, by eye."),
            symbol: "circle.lefthalf.filled",
            tint: ZenithTint.displays
        ) {
            HStack(spacing: 8) {
                if brightnessService.hasSavedWhiteBalance(for: controlled.id) {
                    Button("Restore Original") { whiteBalanceMatcher.restoreOriginal(displayID: controlled.id) }
                        .controlSize(.small)
                        .help("Put back the colour mode and colours this display had before Zenith first changed them.")
                }
                Button("Match…") { whiteBalanceMatcher.start(displayID: controlled.id) }
                    .controlSize(.small)
                    .disabled(whiteBalanceMatcher.isRunning)
            }
            .disabled(whiteBalanceMatcher.isRunning)
        }
    }

    /// The monitor's input over DDC: a menu of the inputs it lists, and a confirmation before switching away.
    private func inputRow(controlled: ControlledDisplay) -> some View {
        ZenithSettingsRow(
            title: Text("Input"),
            subtitle: Text("Switch the cable this display shows. To come back, use the display's own buttons."),
            symbol: "cable.connector.horizontal",
            tint: ZenithTint.displays
        ) {
            Menu {
                ForEach(controlled.inputMenu, id: \.self) { code in
                    Button {
                        DisplayInputSwitcher.choose(code, for: controlled, service: brightnessService)
                    } label: {
                        if code == controlled.inputSource {
                            Label(DisplayInputSource.name(for: code), systemImage: "checkmark")
                        } else {
                            Text(verbatim: DisplayInputSource.name(for: code))
                        }
                    }
                }
                if controlled.inputSources == nil {
                    Divider()
                    Text("This display does not list its inputs: some of these may show nothing.")
                }
            } label: {
                Text(verbatim: controlled.inputSource.map(DisplayInputSource.name(for:)) ?? "–")
                    .frame(minWidth: 120, alignment: .trailing)
            }
            .fixedSize()
            .accessibilityLabel(Text("Input of \(controlled.name)"))
        }
    }

    /// External displays follow the built-in one's brightness, through a curve this display learns from the user.
    private func followBuiltInRow(controlled: ControlledDisplay) -> some View {
        ZenithSettingsRow(
            title: Text("Follow Built-in Display"),
            subtitle: Text("Changes with the built-in display's brightness, automatic brightness included. Set this display by hand and Zenith remembers that level for that brightness."),
            symbol: "sun.max.circle",
            tint: ZenithTint.displays
        ) {
            HStack(spacing: 10) {
                if brightnessService.followsBuiltInDisplay, brightnessService.learnedDisplayIDs.contains(controlled.id) {
                    Button("Reset") { brightnessService.resetSyncCurve(for: controlled.id) }
                        .controlSize(.small)
                        .help("Forget what this display learned from your adjustments.")
                }
                Toggle("Follow Built-in Display", isOn: Binding(
                    get: { brightnessService.followsBuiltInDisplay },
                    set: { brightnessService.setFollowsBuiltInDisplay($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
    }

    // MARK: - Virtual Display Section

    private var virtualDisplaySection: some View {
        let candidates = modeService.displays.filter { !$0.isBuiltIn && !$0.isZenithVirtualDisplay }
        let target = virtualDisplayService.targetDisplay()
        let isOn = virtualDisplayService.isActive || virtualDisplayService.isWaitingForDisplay
        return ZenithSettingsSection(
            "Virtual Display & HiDPI",
            footer: "macOS draws the screen at twice the resolution on a virtual display, and the external display shows it scaled down, so text and icons on a 1080p or 1440p monitor look as smooth as on a Retina screen. It uses a little more graphics power, and ends when Zenith quits or the display is disconnected."
        ) {
            ZenithSettingsRow(
                title: Text("Sharper Text (HiDPI)"),
                subtitle: virtualDisplaySubtitle(candidates: candidates, target: target),
                symbol: "sparkles.tv",
                tint: ZenithTint.displays
            ) {
                Toggle(
                    "Sharper Text (HiDPI)",
                    isOn: Binding(
                        get: { isOn },
                        set: { _ in virtualDisplayService.toggle() }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!isOn && (candidates.isEmpty || !virtualDisplayService.isSupported))
            }

            if candidates.count > 1 {
                ZenithSettingsDivider(inset: 44)

                ZenithSettingsRow(
                    "Show On",
                    symbol: "display",
                    tint: ZenithTint.displays
                ) {
                    Picker("Show On", selection: Binding(
                        get: { target?.key ?? "" },
                        set: { key in
                            guard let display = candidates.first(where: { $0.key == key }) else { return }
                            if let widest = modeService.modes(for: display.id).map(\.pixelWidth).max() {
                                virtualDisplayService.resolution = .matching(pixelWidth: widest)
                            }
                            if isOn { virtualDisplayService.start(on: display) } else { virtualDisplayService.select(display) }
                        }
                    )) {
                        if target == nil { Text("Choose…").tag("") }
                        ForEach(candidates) { display in
                            Text(verbatim: display.name).tag(display.key)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if virtualDisplayService.isActive {
                ZenithSettingsDivider(inset: 44)

                ZenithSettingsRow(
                    "Drawn At",
                    subtitle: LocalizedStringKey(virtualDisplayService.resolution.descriptionTitle),
                    symbol: "aspectratio",
                    tint: ZenithTint.displays
                ) {
                    Picker("Drawn At", selection: $virtualDisplayService.resolution) {
                        ForEach(VirtualDisplayResolution.allCases) { res in
                            Text(LocalizedStringKey(res.descriptionTitle)).tag(res)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: virtualDisplayService.resolution) {
                        if virtualDisplayService.isActive { virtualDisplayService.start() }
                    }
                }
            }
        }
    }

    private func virtualDisplaySubtitle(candidates: [DisplayDescriptor], target: DisplayDescriptor?) -> Text {
        if let error = virtualDisplayService.errorMessage {
            return Text(verbatim: error).foregroundColor(.red)
        }
        if !virtualDisplayService.isSupported {
            return Bundle.main.bundleURL.pathExtension == "app"
                ? Text("This Mac does not offer virtual displays.")
                : Text("Works only when Zenith runs as Zenith.app.")
        }
        if virtualDisplayService.isActive {
            let shownOn = candidates.first { $0.id == virtualDisplayService.mirroredDisplayID }
            if let shownOn {
                return Text("On \(shownOn.name)")
            }
            return Text("Starting…")
        }
        if virtualDisplayService.isWaitingForDisplay {
            return Text("Waiting for the external display to connect.")
        }
        if candidates.isEmpty {
            return Text("Connect an external display first.")
        }
        if target == nil {
            return Text("Choose the display below, then turn this on.")
        }
        return Text("Off")
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 36))
                .foregroundColor(ZenithTheme.Island.textSecondary)
            Text(String(localized: "No displays found"))
                .font(.system(size: 14, weight: .semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }
}
