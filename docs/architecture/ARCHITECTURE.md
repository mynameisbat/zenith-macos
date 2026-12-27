# Zenith architecture

This is the contract the code follows. `Tests/ZenithArchitectureTests` checks the parts a machine can check, so a
change that breaks a rule fails the test run instead of waiting for a review.

## Modules

Each arrow is a SwiftPM target dependency, so the compiler enforces the direction. Nothing points back.

```
ZenithApp (executable "Zenith")      main.swift only: command line flags, NSApplication
   └─> ZenithUI                      windows, controllers, SwiftUI views, the composition root
          └─> ZenithCore             features: domain models, services, OS adapters behind protocols
                 ├─> ZenithFoundation     configuration, logging, errors, security policies, processes, observation
                 └─> ZenithDisplayPrivate Objective-C bridge for CGVirtualDisplay

ZenithNowPlayingAdapter              loaded into /usr/bin/perl, never linked into the app
ZenithTestSupport ─> ZenithCore      mocks, fakes and test defaults; no shipping target may depend on it
```

| Target | May import | Must not contain |
|---|---|---|
| `ZenithFoundation` | Foundation, os, Synchronization, Darwin, Observation | AppKit, SwiftUI, any feature knowledge |
| `ZenithCore` | the above, AppKit and system frameworks | SwiftUI views, windows of a feature, mocks |
| `ZenithUI` | everything above, SwiftUI | file deletion, process launching, parsing, other business rules |
| `ZenithApp` | ZenithUI, ZenithFoundation, AppKit | anything but start-up |

### Folders

```
Config/                     Info.plist and other build configuration (not Swift)
Sources/ZenithFoundation/   Configuration, Diagnostics, Security, Process, Concurrency
Sources/ZenithCore/
   Features/<Feature>/      everything one feature needs: models, protocols, services, adapters
   Shared/                  small helpers used by three or more features
Sources/ZenithUI/           AppLifecycle, Controllers, Coordinators, ViewModels, Views/<Feature>
Tests/<Target>Tests/        one test target per shipping target, plus integration and architecture tests
```

A file belongs to the feature that would be deleted together with it. `Shared` is not a drawer for leftovers.

## Design rules

1. **One reason to change.** A type either decides (pure, no I/O), or talks to the system (an adapter behind a
   protocol), or coordinates the two. A type that parses, opens sockets and counts statistics is three types.
2. **Depend on a protocol at every system boundary** (files, network, processes, pasteboard, permissions, clock).
   The live implementation is the default argument of `init`; tests pass a fake from `ZenithTestSupport`.
3. **`shared` is for the composition root.** Existing singletons stay as default arguments; a new type takes what it
   needs in `init`. The number of `static let shared` may only go down.
4. **Extend by adding a type, not a case in five switches.** Tools, lifecycle steps and policies are lists of values.
5. **File length:** 600 lines in `Sources`. No file is over it; split by responsibility before one is (a type of its own
   first, a `Type+Topic.swift` extension only for what shares the type's private state).

Patterns in use: Adapter (OS services), Strategy (DoH providers, clean-up targets), Facade (`LocalProxyServer`),
Command (`AnnotationCommandStack`, `LifecycleStep`), Observer (`@Observable`), Composition Root (`AppComposition`).

## State and observation

- Observable types are `@MainActor @Observable final class`. `ObservableObject`, `@Published` and Combine are not used.
- `@Observable` tells nobody when a property is set to a value *equal* to the old one. A type whose `==` ignores small
  changes (`NowPlayingTrack` and its position) therefore cannot carry a value that has to be shown moving: give that
  value a property of its own (`ZenithIslandState.playbackPosition`).
- A view that owns a model holds it in `@State`; a view that is given one takes a plain `let`/`var`, or `@Bindable`
  when it needs a binding. `@State` evaluates its initial value on every `init` of the view, so a model's `init` must be
  cheap and free of side effects: start work in `.task` or `onAppear`.
- Code outside views observes with `ObservationSubscription` (ZenithFoundation). It wraps `withObservationTracking`,
  runs in a later main-actor job, skips values equal to the last one and stops when released. Code that must have
  acted before the writer goes on uses a synchronous hook of the type itself (`ZenithIslandState.onChange`,
  `SettingsStore.addChangeHandler`).
- Such a hook is called before the change begins for observers, or after it has ended, never from a `willSet`: that runs
  in the middle, and a view that is drawn there reads the old value and is not told of the new one.
- A store that is also written off the main thread is `@Observable final class …: Sendable`: its values live in one
  `Mutex<State>`, getters call `access(keyPath:)`, and changes are announced on the main thread with `withMutation`.

## Concurrency

In order of preference: a value type; `@MainActor`; an `actor`; a `final class … : Sendable` whose stored properties are
all `let` with mutable state in a `Mutex`. The compiler checks all four.

`@unchecked Sendable` is the exception, for a reference the framework does not mark `Sendable` or a type confined to one
serial queue. It needs a `// SAFETY:` comment directly above it naming what makes it safe, and an entry in
`ArchitectureBaseline.swift`. The same goes for `nonisolated(unsafe)`.

## Errors and logging

- Every error enum a feature throws conforms to `ZenithError`: a stable `code`, a `category`, a localized message for the
  user and a private detail for the log. `NSError(domain:code:)` is not created in new code.
- A failure that is not returned or thrown further goes to `ErrorReporter`. It logs, and shows the message when
  the user is waiting for the result. `try?` is for a failure that really does not matter.
- `ZenithLog` (os.Logger) is the only logger. Paths, host names, clipboard text and error descriptions that may contain
  them are `.private`; codes, counts and sizes are `.public`. `NSLog` and `print` are not used outside command line modes.

## Security

Checks live in one place each, are pure functions, and have their own tests.

| Boundary | Type | Rule |
|---|---|---|
| Starting a program | `ExecutablePolicy` | only listed absolute paths; every runner asks it |
| Deleting system junk | `DeletionGate` | every item of a System clean, right before it goes |
| Deleting with another Cleaner tool | the tool's own check (`isPathSafeForPurge`, `isSafeLeftoverPath`, …) | allows only what that tool is for, checked again right before it goes |
| The user's protected list | `CleanerWhitelistService` | an unreadable list protects everything |
| Proxy targets | `ProxyTargetPolicy` | no loop into the proxy, no link-local or cloud metadata address |
| Loopback clients | `LoopbackPolicy` | the proxy serves this Mac only |
| Updates | `UpdateInstallPolicy`, `SecurityFrameworkSignatureVerifier` | same signer, listed hosts, size limit |

## Tests

| Target | Kind | Touches the machine |
|---|---|---|
| `ZenithFoundationTests` | unit | no |
| `ZenithCoreTests` | unit, with fakes | no |
| `ZenithUITests` | view models, coordinators, key and pointer rules, lifecycle order; no window server | no |
| `ZenithIntegrationTests` | several real parts together: loopback sockets, temporary files; opt-in system tests | only when opted in |
| `ZenithArchitectureTests` | the rules in this document | reads the sources |

Run them with `./scripts/test_each_suite.sh`.
