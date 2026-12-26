# 0002. `@Observable` instead of `ObservableObject`

## Context

Stores were `ObservableObject`: every mutation had to send `objectWillChange` by hand, and code outside views
subscribed with Combine.

## Decision

Observable types are `@MainActor @Observable final class`. `ObservableObject`, `@Published` and Combine are not used.
Code outside views observes with `ObservationSubscription`. A store that is also written off the main thread keeps its
values in a `Mutex` and announces changes on the main thread. See
[ARCHITECTURE.md](../ARCHITECTURE.md#state-and-observation).

## Consequences

- No hand-written change notifications; views update for the properties they read.
- `@State` runs a model's `init` on every `init` of the view, so it must be cheap and free of side effects.
- Building needs Xcode: the Command Line Tools have no plugin for the `@State` macro of the macOS 27 SDK.
