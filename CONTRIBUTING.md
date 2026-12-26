# Contributing to Zenith

## Set up

- A Mac with macOS 27 or later and Xcode 27 (Swift 6.2 or later). The Command Line Tools alone are not enough: SwiftUI's
  `@State` is a macro whose plugin only Xcode has.
- No Xcode project and no third-party packages: everything is SwiftPM (`Package.swift`).
- Optional, once per Mac: `./scripts/setup_signing.sh` creates a local signing identity, so macOS keeps the
  permissions you granted between builds.

## Build and run

```bash
swift build                  # debug build; run it before `swift run`, which does not build the Now Playing adapter
swift run Zenith             # run the menu-bar app
./scripts/bundle_app.sh      # release build -> Zenith.app
```

Zenith changes real things on your Mac (system proxy, displays, clipboard, files). See [SECURITY.md](SECURITY.md).

## Test

```bash
swift build --build-tests
./scripts/test_each_suite.sh                           # every suite in its own process, as CI does
ONLY_SUITES="A B" ./scripts/test_each_suite.sh         # only these suites
swift test --filter SuiteName                          # one suite; check that the test count is not 0
./scripts/lint.sh                                      # files changed against origin/main; --all for everything
```

Do not run a bare `swift test` over all suites: it can stall.

Tests must not change the machine that runs them. The ones that do are opt-in: `ZENITH_E2E_SYSTEM=1` changes the real
system proxy, `ZENITH_E2E_NETWORK=1` uses the internet, `ZENITH_E2E_SIGNING=1` creates a throwaway keychain file.

## Where code goes

Read [docs/architecture/ARCHITECTURE.md](docs/architecture/ARCHITECTURE.md): modules, folders and the rules that code
follows. The reasons for the larger choices are in [docs/architecture/decisions](docs/architecture/decisions).
Notes on behaviour that was hard to get right are in `.claude/rules/`, one file per area: read the one for the area
you change.

## Definition of done

- The build has no errors and no new warnings.
- The suites for what you touched pass; new behaviour has a test. No test is weakened or skipped to make it pass.
- `./scripts/lint.sh` passes.
- New user-facing text is localized in every `Localization/*.lproj`; check with `./scripts/check_localization.sh`.
- Anything that deletes, uninstalls or quits something asks first and lists what goes.
- Documentation that the change makes wrong is updated.
