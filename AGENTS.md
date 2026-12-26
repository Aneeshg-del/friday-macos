# AGENTS.md

Shared instructions for coding and review agents (Antigravity, Codex, ChatGPT) collaborating on `Aneeshg-del/friday-macos`. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [PRIVACY.md](PRIVACY.md) before making changes.

## Project boundaries

- Target platform: macOS 14+ (primary test target: Apple Silicon Mac, 8 GB RAM).
- Architecture: local-first Swift/SwiftUI/AppKit app (`Sources/Core`, `Sources/App`, `Tests/FridayCoreTests`, `Scripts/`). Keep dependencies zero-bloat and avoid speculative abstractions.
- Safety invariants:
  - No mandatory account, telemetry, or automatic provider fallback.
  - New local commands must use exact matching and tests; models cannot execute actions or shell commands.
  - Never expose API keys, Keychain items, personal data, local absolute paths, or raw user prompts in code, tests, logs, docs, or PRs.
  - Never make paid API calls or trigger releases during automated work.
  - Never merge PRs, push to `main`, or publish releases without explicit maintainer approval.

## Repository map (read only what you need)

| Area | Files |
|---|---|
| Local command routing & arithmetic | `Sources/Core/CommandRouter.swift`, `Tests/FridayCoreTests/CommandRouterTests.swift`, `Tests/FridayCoreTests/BetaTests.swift` |
| Providers, model discovery & streaming | `Sources/Core/Provider.swift`, `Tests/FridayCoreTests/ProviderTests.swift` |
| UI & accessibility | `Sources/App/Views.swift`, `Sources/App/FridayApp.swift` |
| Speech & hands-free session | `Sources/App/Voice.swift`, `Sources/App/AssistantModel.swift`, `Scripts/session-check.swift` |
| Persistence & local actions | `Sources/App/Storage.swift`, `Sources/App/LocalActions.swift` |
| Orb checks & rendering | `Tests/FridayCoreTests/OrbTests.swift`, `Scripts/check-orb.sh`, `Scripts/orb-check.swift` |
| Verification & build | `Scripts/test.sh`, `Scripts/build.sh`, `.github/workflows/ci.yml` |
| User docs | `README.md`, `docs/FAQ.md`, `docs/BETA-TESTING.md`, `docs/HANDOFF.md` |

## Branching & PR workflow

1. Start every independent task from an up-to-date `main` on its own feature branch (`test/issue-<n>-...`, `a11y/issue-<n>-...`, `docs/issue-<n>-...`, `fix/...`, `chore/...`).
2. Keep diffs minimal and scoped strictly to the assigned issue. Do not bundle unrelated refactors or reformatting.
3. Preserve existing user configuration and uncommitted work.
4. Run deterministic local verification before committing:
   - `Scripts/test.sh` (Release `swift test`, `session-check`, `check-orb.sh`)
   - `Scripts/build.sh` (only when app code or project settings change, or when explicitly requested — saves RAM/CPU on 8 GB Macs)
5. Open a PR using `.github/PULL_REQUEST_TEMPLATE.md` containing:
   - Changed files and summary
   - Exact environment (macOS version, architecture, Swift version) and real test results (never fabricated)
   - Known limitations and manual checks not performed
   - Rollback notes (typically `git revert <sha>` or closing the unmerged PR)
6. Update [docs/HANDOFF.md](docs/HANDOFF.md) when handing off work between agents or requesting maintainer / reviewer input.

## Resource discipline (8 GB Apple Silicon & AI budget)

- Read targeted files and line ranges rather than re-indexing the whole repo.
- Prefer deterministic scripts (`swift test`, `Scripts/test.sh`, `python3` mock servers) over live LLM or network calls.
- Prefer efficient models for routine edits, tests, and documentation; escalate architecture, concurrency, security, or billing questions to the maintainer or stronger review model (Codex / ChatGPT).
- If a check fails due to a genuine blocker (missing SDK, permissions, network, signing), stop after diagnosing it and escalate instead of looping.
