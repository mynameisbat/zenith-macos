import ZenithCore
import ZenithFoundation

/// What each global shortcut does. The handlers are called off the main actor and hop to it.
@MainActor
enum GlobalHotKeyWiring {
    static func register(
        with configurator: HotKeyConfigurator,
        notify: @escaping @MainActor @Sendable (_ message: String.LocalizationValue, _ icon: String) -> Void = {
            ToastHUDController.shared.show(message: $0, icon: $1)
        },
        onUse: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        // Each action gets the shortcut saved in Settings, or its built-in one (see HotKeyConfigurator).
        let actions: [(HotKeyDefinition, @Sendable () -> Void)] = [
            // Toggle Clipboard History
            (HotKeyDefinition.defaultClipboard, { @Sendable in
                Task { @MainActor in
                    ClipboardPanelController.shared.toggle()
                }
            }),
            // Area Screen Capture
            (HotKeyDefinition.defaultAreaCapture, { @Sendable in
                Task { @MainActor in
                    CaptureOverlayController.shared.startAreaCapture { image in
                        guard let image = image else { return }
                        ZenithLog.logger(.capture).info(
                            "Area captured: \(image.width, privacy: .public)x\(image.height, privacy: .public)")
                        AnnotationWindowController.shared.present(image: image)
                    }
                }
            }),
            // Fullscreen Screen Capture
            (HotKeyDefinition.defaultFullscreenCapture, { @Sendable in
                Task { @MainActor in
                    CaptureOverlayController.shared.captureFullscreen { image in
                        guard let image = image else { return }
                        ZenithLog.logger(.capture).info(
                            "Fullscreen captured: \(image.width, privacy: .public)x\(image.height, privacy: .public)")
                        AnnotationWindowController.shared.present(image: image)
                    }
                }
            }),
            // Screen OCR & Barcode Recognition
            (HotKeyDefinition.defaultOCR, { @Sendable in
                Task { @MainActor in
                    ScreenOCRCoordinator.shared.startAreaOCR()
                }
            }),
            // Zenith Command: the search-first way to every tool
            (HotKeyDefinition.defaultCommandPalette, { @Sendable in
                Task { @MainActor in
                    CommandPaletteController.shared.toggle()
                }
            }),
            // Snippet menu
            (HotKeyDefinition.defaultSnippetsMenu, { @Sendable in
                Task { @MainActor in
                    SnippetPanelController.shared.toggle()
                }
            }),
            // Screen recording: start choosing, or stop the running recording
            (HotKeyDefinition.defaultRecordScreen, { @Sendable in
                Task { @MainActor in
                    ScreenRecordingCoordinator.shared.toggle()
                }
            }),
            // Scrolling capture: start, or finish the running one
            (HotKeyDefinition.defaultScrollingCapture, { @Sendable in
                Task { @MainActor in
                    ScrollingCaptureCoordinator.shared.toggle()
                }
            }),
            // Pin an area to the screen, where it was
            (HotKeyDefinition.defaultPinArea, { @Sendable in
                Task { @MainActor in
                    PinnedImageController.shared.pinArea()
                }
            })
        ]
        let failed = configurator.registerAll(actions.map { definition, action in
            (definition, { @Sendable in
                // A pressed shortcut says someone is there, whatever the screen last reported.
                Task { @MainActor in onUse() }
                action()
            })
        })

        // A key combination another app holds cannot be registered. Say so instead of leaving a dead shortcut.
        if !failed.isEmpty {
            let names = failed.map { "\($0.keyEquivalent) (\($0.name))" }.joined(separator: ", ")
            ZenithLog.logger(.hotKeys).error("Shortcuts not registered: \(names, privacy: .public)")
            Task { @MainActor in
                notify(
                    "Shortcut \(failed[0].keyEquivalent) is taken by another app. Change it in Settings → Shortcuts.",
                    "exclamationmark.triangle.fill"
                )
            }
        }
    }
}
