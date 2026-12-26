---
paths:
  - "Sources/**"
  - "Package.swift"
---

# Architecture

Read `docs/architecture/ARCHITECTURE.md` before adding or moving code.

- Dependencies go one way: `ZenithApp` → `ZenithUI` → `ZenithCore` → `ZenithFoundation`, `ZenithDisplayPrivate`.
  Mocks and fakes live in `ZenithTestSupport`, which no shipping target depends on.
- `ZenithApp` is start-up only. No SwiftUI views in Core; no file deletion, process launching or parsing in UI.
  Foundation imports no AppKit or SwiftUI and knows no feature.
- Core is organised as `Features/<Feature>/`; `Shared/` only for helpers used by three or more features.
- Every system boundary is behind a protocol; the live adapter is the default argument of `init`.
- No new `static let shared`: take what you need in `init`.
- Files stay under 600 lines; ceilings in `ArchitectureBaseline.swift` only go down.
- Observable types are `@MainActor @Observable final class`. No `ObservableObject`, `@Published` or Combine.
- Concurrency: value type, `@MainActor`, `actor`, or `Sendable` class with a `Mutex`, in that order.
  `@unchecked Sendable` and `nonisolated(unsafe)` need `// SAFETY:` and a baseline entry.
- Errors conform to `ZenithError`, unhandled ones go to `ErrorReporter`. Log only with `ZenithLog`; paths, hosts and
  clipboard text are `.private`. No `NSLog` or `print` outside command line modes.
- Security checks are never bypassed: `ExecutablePolicy`, `DeletionGate`, `ProxyTargetPolicy`, `LoopbackPolicy`,
  `UpdateInstallPolicy`.
- `Tests/ZenithArchitectureTests` checks these rules. Fix the code, do not loosen the test.
