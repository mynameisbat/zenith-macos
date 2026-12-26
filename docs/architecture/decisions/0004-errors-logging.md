# 0004. Central errors and logging

## Context

Each feature reported failures its own way, and a log line could contain a path, a host name or clipboard text.

## Decision

Feature errors conform to `ZenithError` (stable code, category, localized message, private detail). A failure that is
not passed on goes to `ErrorReporter`. `ZenithLog` (os.Logger) is the only logger; `NSLog` and `print` are kept for
command line modes. See [ARCHITECTURE.md](../ARCHITECTURE.md#errors-and-logging).

## Consequences

- Sensitive values are marked `.private` in one consistent way.
- A new error type has to supply a code and a message before it can be reported.
