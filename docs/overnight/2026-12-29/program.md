# CotEditor Overnight Autonomous Ratchet Harness (`2026-12-29`)

- **Branch**: `overnight/2026-12-29` (branched from `main` at `72d6800d4`)
- **Baseline Tag**: `baseline/overnight-2026-12-29` (`72d6800d4`)
- **Max Rounds**: 24 atomic rounds across 4 orthogonal optimization tracks (6 rounds per track; auto-rotate track on 3 consecutive `discard` decisions).

## 1. Hard Interlocks & Anti-Gaming Bounds

1. **Frozen Evaluators & Gates**:
   - `Scripts/formal-verify.py`, `Scripts/perf-benchmark.py`, `Scripts/verify.sh`, and all existing `#expect` assertions under `Tests/` are strictly read-only.
   - New test files under `Tests/Sources/` may only *add* stricter characterization, performance, or memory-lifecycle assertions.
2. **Zero Exemption Policy**:
   - Adding any `// formal-verify: allow(...)` comment anywhere in the repository is strictly prohibited.
3. **Host Isolation**:
   - Never invoke or touch `Scripts/install-personal.sh` or `/Applications`.

## 2. Per-Round Keep-or-Reset Protocol

1. Select the highest-priority `"status": "pending"` item in the active track from `backlog.json` (strictly 1 atomic hypothesis per round).
2. Write or run Characterization Tests first whenever touching stateful core modules (`VimEngine.swift`, `EditorTextView.swift`, `DocumentViewController.swift`, `AnalyticsManager.swift`).
3. **Inner Gate**:
   - `./Scripts/verify.sh --quick`
   - `./Scripts/verify.sh --tests <verification_suite>`
   - `python3 Scripts/formal-verify.py --all`
4. **Pareto Dominance Decision**:
   - **KEEP**: 100% test pass (`FormalVerificationTests` + targeted suite), `formal-verify.py --all` reports `0` errors and total warnings monotonically non-increasing, and track objective improves (microbenchmark improvements verified via 5-run median >= 10%). Commit code atomically (`git commit`), capture exact commit SHA, and immediately record the SHA in `backlog.json` + `ledger.jsonl` (never leave `"commit": "pending"`).
   - **DISCARD**: Any build error, test regression, warning increase, or sub-threshold noisy metric. Execute `git checkout -- . && git clean -fd`, then record `"decision": "discard"` and failure reason in `backlog.json` + `ledger.jsonl` and commit the ledger.
5. **Milestone Full Checks (Every 6 Rounds + Final Round)**:
   - Run `./Scripts/verify.sh --all --strict` and `python3 Scripts/perf-benchmark.py --build` at Rounds 6, 12, 18, and 24 to verify 0 strict warnings and incremental build `wall_s` within `<= +5%` tolerance.

## 3. Four Orthogonal Optimization Tracks

- **Track 1 — Architectural Fitness Burn-Down (`--strict` Zero Warnings)**:
  Monotonically burn down all 52 baseline static warnings (`TYPOGRAPHY_TABULAR_DIGITS=9`, `PERF_NO_ANYVIEW_ERASE=4`, `ARCH_FUNCTION_LENGTH=39`) to `0` so `./Scripts/verify.sh --all --strict` exits `0`.
- **Track 2 — Deep Modules & SE-0395 Observation Radius Isolation**:
  Extract deep modules (`<= 3` public/internal interface entry points combining `nonisolated` deterministic engines with isolated leaf SwiftUI views) from `AnalyticsDashboardView.swift` (7,701L), `DocumentCenterView.swift` (5,858L), `ButlerCommandHubView.swift` (3,376L), `UserAvatarToolbarView.swift` (2,910L), and `CotLocalDatabase.swift` (3,653L). No shallow cross-file `extension` moves.
- **Track 3 — Main-Thread Hitch Budget & Cooperative Cancellation**:
  Lock core behavior with Characterization Tests, remove synchronous `@MainActor` SQLite/regex/sorting hot-path bottlenecks, and add cooperative `Task` cancellation handles + `Task.checkCancellation()` across document search, dashboard refresh, and AI session switching.
- **Track 4 — Physical Memory Footprint Residual & Lifecycle Hygiene**:
  Extend `RenderMotionMemoryGovernanceTests`-style tests and fix lifecycle retention across Document Center, Analytics Dashboard, Butler, Avatar/Todo Popovers, Settings, and WebUI across N consecutive open→close cycles (zero `WKScriptMessageHandler`, closure, observer, or idle `Timer` residue).
