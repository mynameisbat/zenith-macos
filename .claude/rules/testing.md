---
paths:
  - "Tests/**"
  - "scripts/test_*"
  - "scripts/run_test_process.py"
  - ".github/workflows/tests.yml"
  - "Package.swift"
  - "Sources/ZenithTestSupport/**"
---

# Tests and CI

- Test targets: `ZenithFoundationTests`, `ZenithCoreTests` (unit, with fakes), `ZenithUITests` (view models, no window server), `ZenithIntegrationTests` (loopback sockets, temporary files, opt-in system tests) and `ZenithArchitectureTests` (module rules of `docs/architecture/ARCHITECTURE.md`). Suite names are unique across them (the runner keys by name). Mocks, fakes and helpers that two targets need are in `Sources/ZenithTestSupport`, which no shipping target may depend on.
- `.github/workflows/tests.yml` builds the app and runs `scripts/test_each_suite.sh` on GitHub's `xcode-27` runner (macOS 27 and its SDK; `macos-latest` is older) after checking for macOS and SDK 27+; `deploy-pages.yml` publishes `website/`. A plain `swift test` over all suites can stall (blocking tests in parallel starve the thread pool), so the script runs them all in one `--no-parallel` process. Only if that fails, crashes or passes `ALL_TIMEOUT` does it run one process per suite, and those runs decide the result (`PER_SUITE=1` goes there directly). A suite known to fail on one machine can be listed in the script's `EXPECTED_FAILING_SUITES`.
- CI skips four suites that create a menu-bar item or window (`SKIPPED_SUITES` in `tests.yml`): the runner's test process has no window-server connection and aborts with `CGSConnectionByID … is_initialized`. They only run on a Mac with a desktop session.
- CI fails early on older runner images.
- CI runs the Clean Photos steps only when `scripts/photo_changes.sh` says the change touches something they compile or read; add a new input of a photo script to its list.
- The `xcode-27` runner (a VM) refuses Vision's **accurate** text recognition (fast recognition and barcodes work), so a test that reads text with it needs `.needsAccurateTextRecognition` (`VisionTests/AccurateTextRecognition.swift`): skipped on GitHub while the probe fails, always run on a Mac. The runner also opens a hardened app whose ad hoc signed library a Mac refuses (`SLIM-11`). `test_each_suite.sh` names the tests a condition skipped. Run the Vision suites on a Mac before a release.
- A cold `swift test --filter` takes ~45 s, nearly all of it compiling.
- A stress or latency test that takes seconds gets the `.slowStress` trait (`SlowStressTests.swift`): it runs only with `ZENITH_STRESS=1`.
- `python3 -B Tests/PhotoCleanerUI/test_suite_runner.py` tests the script itself, with a stand-in `swift`.
- `--filter` matches test *function* and *suite* names, not the `"LP-07: …"` display names; a filter that matches nothing still prints a passing run, so check the test count.
- Test bodies are `async`, so blocking socket calls inside them starve the cooperative thread pool that the code under test also needs. Run blocking I/O with the `offPool { }` helper in `ZenithTestSupport/LoopbackSockets.swift`.
