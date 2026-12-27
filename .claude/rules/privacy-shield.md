---
paths:
  - "Sources/ZenithCore/Features/PrivacyShield/**"
  - "Sources/ZenithUI/PrivacyShield/**"
  - "Sources/ZenithUI/Views/Settings/PrivacySettingsTab*.swift"
  - "Sources/ZenithUI/ViewModels/PrivacyTabViewModel.swift"
  - "Tests/ZenithCoreTests/PrivacyShieldTests/**"
  - "Tests/ZenithIntegrationTests/PrivacyShieldTests/**"
---

# Privacy Shield and tracker blocking

- **Where the proxy's parts are**: `LocalProxyServer` is the facade over `Features/PrivacyShield/Proxy/`: `ProxyListener` (the `NWListener`: binding, readiness, replacement, the loopback check on each connection), `ProxyConnectionRegistry` (open connections, the limit, sweeps and draining), `ProxyRequestHandler` (request head, policy checks, DoH lookup, upstream), `ProxyTunnel` (the relay and `upstreamTCPParameters`), `ProxyTargetPolicy` (loop and metadata guards), `ProxyAccessPolicy` (blocklist and filtering resolver), `HTTPProxyRequest` (parsing). Where a rule below says `LocalProxyServer`, look in the part that does it.
- **Privacy Shield**: `LocalProxyServer` listens on `127.0.0.1:8080` (the `NWListener` has `requiredLocalEndpoint` 127.0.0.1: an interface restriction alone left it on `*:port`, which `LP-14b` checks with lsof; the non-loopback rejection stays as a second layer) and `SystemProxyManager` points the macOS system proxy at it with `/usr/sbin/networksetup`, after saving the user's previous proxy and bypass settings (also persisted in `UserDefaults`).
- Disable restores them, and only for settings that still point at Zenith.
- A run that was killed is repaired on the next launch (`recoverFromUncleanShutdown`, called from `AppComposition`).
- The proxy is switched on only after `startAndAwaitReady` confirms the port is bound.
- Turning the shield off from the UI calls `LocalProxyServer.stop(gracePeriod: 30)` (`PrivacyShieldController.stop()`, only when the proxy settings were restored): the listener is cancelled so nothing new arrives, connections already open keep relaying and `closeDrained` cuts what is left after 30 s; `stop()` still closes everything at once.
- Quitting with the shield on ends every connection through it (they live in Zenith's process).
- Upstream connections use `upstreamTCPParameters` (no system proxy, 20 s connect timeout) and a `.waiting` upstream (refused, unreachable) answers the client 502 at once instead of leaving both sockets waiting for the idle sweep.
- The loop and metadata guards parse addresses (`IPAddressBytes`, `inet_pton`), so `::ffff:7f00:1` and `0::0` are loopback too.
- A listener's state handler ignores a listener that is no longer `_listener`, and a new start cancels the one it replaces.
- When restoring the system proxy fails, `PrivacyShieldController` leaves the listener up (the proxy may still point at it).
- Upstream connections are one-request-per-connection for plain HTTP (`Connection: close`); don't let a `.failed` upstream state cancel a tunnel that is already piping, or in-flight response bytes are lost.
- **Privacy Shield limits and input**: an app started from Finder has 256 open files, and a tunnel uses two, so `LocalProxyServer` raises the limit (`FileDescriptorLimit`, 10 240). The port the user types goes through `PrivacyShieldStatistics.validPort` (a bare `UInt16(port)` traps on 70000), and a typed DoH resolver goes through `DoHProvider.custom(urlString:bootstrapIP:)` / `nextDNS(profileID:)` and is applied when editing ends, not on every key.
- **If the app dies with the shield on**: `ProxyWatchdog` (started by the real `SystemProxyManager` when it enables the proxy, stopped when it restores) is a `/bin/sh` child that outlives the app, waits for its PID, and then switches the proxy off only if it still points at Zenith's port and nothing listens there; the next launch still restores the user's settings. Do not rely on an unmount notification or a view's `onDisappear` for this: `willUnmount` also arrives for an eject that fails, and the process dies with SIGBUS (exit 138) right after a forced one. `AppLocation.isOnMountedVolume` drives the warning when the shield is turned on from a disk image or external drive.
- **Tracker blocking**: `TrackerBlocklist` (Core, lock-protected, shared with the proxy's connection threads) is checked in `LocalProxyServer` before the DoH lookup in both the CONNECT and plain-HTTP paths; a hit gets `403`. A filtering resolver (`DoHProvider.blocksAdsItself`: AdGuard, a NextDNS profile) is the second layer: an answer of `0.0.0.0` / `::` (`DoHResolver.isBlockingAnswer`) also gets `403` and is counted as blocked, and a name on the never-block list (`TrackerBlocklist.isNeverBlocked`, kept even while blocking is off) is asked of `DoHProvider.neverBlockResolver` instead. The DNS cache is keyed by provider for that reason. The proxy resolves through its injectable `resolver` (tests use a fake). `TrackerBlockingSettings` owns the lists (no built-in list since the filtering resolver took that role; imported file in Application Support + user entries + never-block), is off by default and empties the blocklist while off. `normalize` refuses one-word names and public suffixes, which is what keeps an imported list from blocking everything.
