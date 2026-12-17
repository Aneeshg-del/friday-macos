# Privacy

There is no analytics backend or mandatory account. Local commands use a fixed router. API credentials are stored in macOS Keychain, separate from preferences and conversation data. Remove keys under Intelligence before changing compatible endpoints. Deleting the app may leave data in the sandbox and Keychain.

When local history is enabled, up to 200 messages are stored in SQLite in the sandbox's Application Support/FRIDAY folder. This is not independently encrypted. Disabling history stops further saves and clears the view. Use Delete local conversation history to clear existing rows. Export creates a plain text copy at your destination. Backups, exports and provider retention are outside FRIDAY's control.

Dictation requires explicit activation. Speech sessions may reopen capture after a reply until stopped or timed out. Disable microphone in Privacy or revoke access in macOS. On-device English is preferred. The optional Apple fallback can send audio to Apple. No wake word runs.

Provider discovery contacts the selected server with its saved credential if present. Test Connection sends a fixed short prompt. Enabled chat sends the personality prompt, preferred names and up to 16 eligible messages for that provider including the current turn. Compatible servers receive only the current turn plus personality. Local command messages are excluded. Never put secrets in chat, greetings or style settings. Local server software may itself use remote models. Use an installed offline model if required.

Folder access uses user-selected bookmarks. Approved Shortcuts can access their own data and networks. Diagnostic switches are local. Developer profiling logs counts and timings, not message contents. Screenshots can show preferences. Capture only in a clean test profile.

The AIResponse category in macOS unified logging records attempt status, timing, finish category, token counts where available, event and character counts, reasoning presence and retry state. No prompt, answer, key or reasoning text is included. With confirmed free access a completed empty or reasoning-only stream may cause one non-streaming retry to the same model with the same messages. Visible partial answers, provider errors and rate limits are never retried automatically.

Voice Studio optionally pairs with a separate process on this Mac. FRIDAY stores the companion's public key in preferences. Each request encrypts only the spoken excerpt and pace for that key, using ephemeral X25519, HKDF and AES-GCM over loopback. No microphone audio, provider credentials or chat history are included. The companion keeps its private key in its local installation directory and does not log text or audio. Anyone with its public key on this Mac can request synthesis. Stop the companion when unused. Reset voice clears pairing. Setup requires Internet access for dependencies and model files. On-device dictation availability varies by selected language.

ElevenLabs speech is off until explicitly enabled with free access confirmed. FRIDAY checks subscription, voice and model access using a separate Keychain credential. Spoken sentences and preview text go to ElevenLabs for synthesis with the voice ID, model and optional controls. Microphone audio and conversation history are never attached to these requests. ElevenLabs retention policies apply. Daily character estimates are reserved before sending and may include failed attempts.

Hands-free mode automatically submits recognized turns after a pause. Cloud chat settings still apply. The microphone stops during replies and resumes after playback. End with “stop listening”, Stop or Escape. The dictation button keeps manual review.
