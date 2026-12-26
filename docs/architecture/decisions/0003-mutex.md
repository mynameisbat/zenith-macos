# 0003. `Mutex` over `@unchecked Sendable`

## Context

`@unchecked Sendable` turns the compiler's concurrency check off: nothing shows that the type is still safe after a
change.

## Decision

In order of preference: a value type, `@MainActor`, an `actor`, a `final class … : Sendable` with only `let`
properties and mutable state in a `Mutex`. `@unchecked Sendable` and `nonisolated(unsafe)` need a `// SAFETY:` comment
and an entry in `ArchitectureBaseline.swift`. See [ARCHITECTURE.md](../ARCHITECTURE.md#concurrency).

## Consequences

- The compiler checks the four preferred forms.
- Each exception is listed and explained: references a framework does not mark `Sendable`, or a type confined to one
  serial queue.
