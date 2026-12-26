---
paths:
  - "Sources/ZenithCore/Features/AIAgents/**"
  - "Sources/ZenithUI/Coordinators/AIAgentsCoordinator.swift"
  - "Sources/ZenithUI/Views/Settings/AIAgentsSettingsSection.swift"
  - "Sources/ZenithUI/Views/Island/AIAgentIslandViews.swift"
  - "Tests/ZenithCoreTests/SystemTests/{AIAgentTracking,ClaudeCodeStatusLineBridge}*.swift"
  - "Tests/ZenithIntegrationTests/SystemTests/AIAgentLiveLogTests.swift"
---

# AI agent tracking

- **Claude Code plan limits**: Claude Code writes its limits to no file; the only documented outlet is the JSON it sends a status line command. `ClaudeCodeStatusLineBridge` (Core) installs, only from the Settings switch under Claude Code (AI Agents), a `/bin/sh` script in `Application Support/Zenith/ClaudeCodeStatusLine` as `statusLine` in `~/.claude/settings.json` (backup `settings.json.zenith-backup`, the previous setting saved in `installed.json`; a previous command keeps running behind the script, which copies only `rate_limits` into `limits.json` with `plutil`). Removal puts the previous setting back only if `statusLine` still names the script; settings that are not a JSON object are never rewritten. `JSONLinesAgentSource.claudeCode(home:limits:)` reads it through `AIAgentRateLimitProviding` and watches that folder; a window past `resets_at` is dropped. Tests use a temp home (`CCB-*`); never point the bridge at the real home in a test. The undocumented `api/oauth/usage` endpoint (needs the user's OAuth token) was considered and not used.
- **Reading logs**: a day of logs can be hundreds of megabytes and is read again at every launch. `AIAgentLogTailer` holds one 256 KB piece at a time and hands lines to a closure (never collect them), with an autorelease pool per piece; the worker's queue has `autoreleaseFrequency: .workItem`, because its passes follow each other without the thread ever going idle. Lines over 4 KB go through `AIAgentJSON.withoutLongStrings` before decoding, so a field a parser needs must be shorter than 4 KB. `ALR-05` holds the peak.
