# 0.5.0 — beta / review candidate

- Explicit hands-free sessions, with opt-in automatic submission after pauses and stop controls.
- Improved streaming speech, ordered spoken replies, and recovery from speech capture failures.
- Optional voice/provider integrations remain off unless configured; use local commands without an account.
- Hosted native CI on December 26, 2026 passed 38 XCTest cases with zero failures, separate scripted checks, and the Xcode Release build.
- Initial public source prerelease. Physical microphone, sleep and display behavior, provider access, minimum macOS compatibility, and notarized distribution still need verification. No stable signed/notarized binary is provided.

# 0.4.0-beta.3

Metal renders active particles with a Canvas fallback. Idle motion uses a cached Core Animation layer. Streamed text updates separately. Spoken replies use a short lead or a conversational cue for visual material. Voice Studio adds optional local Kokoro playback, English or Telugu dictation preferences and Apple fallback. Personality adds adjustable dry wit, warmth and professionalism.

Run `Scripts/workload.sh` on an unlocked Mac for synthetic streaming and speech. Compare `--canvas` and `--neural` with the local companion running. Panel times end at Core Animation flush. Display-link gaps measure main-thread scheduling. Only Metal reports drawable presentation timestamps. A zero timestamp means no recorded presentation. Estimated misses use a 60 Hz target. Voice timings from `Scripts/voice-bench.swift` cover host-side buffers and exclude system voice services.

# 0.4.0-beta.2

NVIDIA Lightning now uses direct answers with a configurable 4,096-token default budget. The provider consumes final messages and optional usage, separates reasoning and visible text, reports truncation distinctly, and retries eligible empty streams once only with confirmed free access. Context includes completed pairs plus the current question. See PRIVACY.md for diagnostic fields.

# 0.4.0-beta.1

First public candidate for review. Native ambient orb and Focus, guided setup, local commands, named Shortcuts, selected folders, local voice, conversation controls and optional streamed providers. History is optional and selected messages can be exported.

This is a testing release. Direct downloads are ad-hoc signed and unnotarized. Prefer a source build. Live provider entitlement, microphone behavior and animation continuity need further physical testing. No accounts or subscriptions are required for local use.
