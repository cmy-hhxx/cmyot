# Overnight Autonomous Ratchet Loop Contract (`2026-12-24`)

- **Branch**: `overnight/2026-12-24` (isolated from `main`; baseline tag `baseline/overnight-2026-12-24`)
- **Target**: Up to 24 scoped rounds across 3 mutually exclusive tracks (up to 8 rounds per track; stop a track early after 3 consecutive discards).
- **Read-Only Evaluator Guard (Anti-Reward-Hacking)**:
  - `Tests/Sources/Models/OvernightEvaluationOracleTests.swift` and `Scripts/formal-verify.py` are frozen once baseline Round 0 is captured (new additive contract tests in Track C may only *strengthen* assertions, never weaken existing ones).
  - Adding `formal-verify: allow(...)` to bypass UI/UX/perf rules during overnight rounds is forbidden.
  - Every round runs `./Scripts/verify.sh --quick` + `xcodebuild test` (`FormalVerificationTests` + `OvernightEvaluationOracleTests`).
  - **Ratchet Rule**: Keep (`git commit`) ONLY when static gate is 0 errors, all tests pass, AND the track-specific objective improves (Track A: blind Pairwise MLLM-as-a-Judge prefers candidate over baseline in both A/B and B/A orderings; Track B: p95 benchmark / line count / frame-layout metric improves with zero regressions; Track C: offline AI context/tool contract tests pass and end-to-end news↔editor↔memory wiring strengthens). Otherwise discard (`git checkout -- .` / `git clean -fd` on untracked files).

## Tracks

1. **Track A — UI / UX & Apple-Native Craft (`DashboardNewsCenterView` & News Cards, up to 8 rounds)**
   - Align news cards, top bars, editorial reader, and immersive reel with Apple HIG (Semantic Materials & Vibrancy, SF Symbols rendering modes, Progressive Disclosure, disciplined typography & whitespace, eliminating duplicated no-cover watermarks and cheap visual chrome).
   - Anchor every round against both the previous kept snapshot AND Round 0 baseline to prevent aesthetic drift.

2. **Track B — Strangler Fig Decomposition & Performance (`DashboardNewsCenterView` & `AIHotNewsService`, up to 8 rounds)**
   - Carve monolithic 3,194-line `DashboardNewsCenterView.swift` and 3,863-line `AIHotNewsService.swift` into cohesive vertical slices (`NewsEditorialCardView`, `NewsReaderPanes`, `NewsMarkdownRenderer`, `NewsSearchIndex`, `NewsArticleExtractor`, etc.).
   - Eliminate per-render PNG/base64 avatar re-encoding, O(N) string lowercasing on every keystroke, repeated regex allocations, and layout/mount overhead.

3. **Track C — AI Wiring & Context Unification (News ↔ Editor ↔ Memory ↔ Companion, up to 8 rounds)**
   - Introduce a unified MCP-inspired `CotAIContextBus` (Resources / Prompts / Tools primitives) so News Companion receives real `contextSources` (active article, quoted excerpt, related stories, relevant `CotMemoryStore` entries, active editor document context) and dynamic `suggestions`, plus seamless actions (`Send Excerpt to Editor`, `Save Insight to Memory`, `Add to Weekly Report`, `Ask AI on Highlight`) verified by deterministic offline contract tests.
