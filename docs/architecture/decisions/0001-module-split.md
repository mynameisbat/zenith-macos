# 0001. Split the app into modules

## Context

Two targets held everything: `ZenithCore` mixed features, mocks, window controllers and shared plumbing, and nothing
in `ZenithApp` could be tested. Which code may use which was a matter of review.

## Decision

SwiftPM targets with one-way dependencies: `ZenithApp` → `ZenithUI` → `ZenithCore` → `ZenithFoundation` and
`ZenithDisplayPrivate`. Mocks and fakes go to `ZenithTestSupport`, which no shipping target may depend on. Inside
Core, a file lives with the feature it would be deleted with. See [ARCHITECTURE.md](../ARCHITECTURE.md#modules).

## Consequences

- The compiler enforces the direction, and UI code outside `main.swift` can be tested.
- Types used across a module boundary need wider access than before.
- Each shipping target has its own test target; `ZenithArchitectureTests` checks what the compiler cannot.
