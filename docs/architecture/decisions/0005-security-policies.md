# 0005. Central security policies

## Context

Zenith starts programs, deletes files, runs a local proxy and installs its own updates. A check repeated at each call
site can be forgotten at one of them.

## Decision

Each boundary has one place with a pure, tested check: `ExecutablePolicy`, `DeletionGate`, `ProxyTargetPolicy`,
`LoopbackPolicy`, `UpdateInstallPolicy` with `SecurityFrameworkSignatureVerifier`. See the table in
[ARCHITECTURE.md](../ARCHITECTURE.md#security).

## Consequences

- There is no way around a gate: a new program path or clean-up target is added to the policy.
- The rules can be reviewed and tested without touching the machine.
