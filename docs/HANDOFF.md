# Agent Handoff Log

Lightweight coordination record for multi-agent work (Antigravity, Codex, ChatGPT) and maintainer review. Do not record credentials, personal data, private paths, or fabricated test results.

## Repository conventions

- Default branch: `main` (protected by maintainer review; agents never merge or push releases).
- Verification baseline: `Scripts/test.sh` (and `Scripts/build.sh` for app/Xcode changes).
- Contribution rules: see [CONTRIBUTING.md](../CONTRIBUTING.md) and [AGENTS.md](../AGENTS.md).

## Handoff entry template

Copy and fill this block at the end of each task session:

```markdown
### YYYY-MM-DD — <Short session title>

- **Base commit:** `<sha>`
- **Environment:** macOS `<version>` (`<arch>`), `<RAM>`, Swift `<version>`
- **Branches & PRs:**
  - `<branch>` (`<sha>`) — PR URL / status
- **Changes implemented:**
  - Concise list per issue/branch
- **Tests run (actual results):**
  - Command -> pass/fail counts & notable output
- **Known limitations & manual checks not performed:**
  - Explicitly call out VoiceOver, mic hardware, sleep/wake, notarization, etc.
- **Decisions requiring maintainer approval:**
  - Merge order, policy/UX questions, follow-up issues
- **Items for Codex / ChatGPT review:**
  - Specific files, edge cases, or concurrency/accessibility details to double-check
- **Rollback notes:**
  - Per-PR rollback command (`git revert <sha>` or close PR without merging)
```

## Active handoffs

_Record completed task sessions in PR descriptions and append summaries here once merged or during maintainer coordination._
