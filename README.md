![FRIDAY, native macOS assistant](docs/hero.svg)

# FRIDAY for macOS

[![Native build](https://github.com/Aneeshg-del/friday-macos/actions/workflows/ci.yml/badge.svg)](https://github.com/Aneeshg-del/friday-macos/actions/workflows/ci.yml)

Ask for the time, open a project or check your battery from a floating orb. FRIDAY runs these commands on your Mac without an account. Add a voice or connect a model when you want a conversation.

**0.5.0 · Review candidate** · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Contribute](CONTRIBUTING.md)

<p><img src="docs/Panel.png" alt="Conversation with local command suggestions" width="39%"> <img src="docs/Focus.png" alt="Focus window with the particle orb" width="54%"></p>

## A local session in 12 seconds

<img src="docs/Local.gif" width="400" alt="Local time, a calculation and cancellation before a volume change">

Scripted inputs drive the real native conversation view, local router and confirmation flow in an isolated harness. Playback follows the observed timestamps. No volume change, microphone or cloud request was made.

<details><summary>Watch the native state preview at capture speed</summary>

![Timed recording of the nine states](docs/Lifecycle.gif)

The app rendered these state previews locally. Frame delays follow capture timestamps rounded to GIF precision. This silent demonstration cycles through visual states. It does not show a provider response or voice recognition. The screenshots use an empty profile in a separate app sandbox.

</details>

## Build and open

Target macOS 14 or newer. Tested on an Apple Silicon MacBook Air M2 with 8 GB of memory running a macOS 27.3 beta. Earlier macOS releases and Intel Macs still need testing. Use a full Xcode installation with Swift 6 and select its command-line tools. The test machine used Xcode 27.2. No package downloads or local models are required by FRIDAY.

1. Download the source archive, expand it and open the folder in Terminal. You can also open FRIDAY.xcodeproj in Xcode and run the FRIDAY scheme.
2. From the source directory run the commands below. Quit any existing copy first.

```sh
./Scripts/build.sh
open build/Build/Products/Release/FRIDAY.app
```

The local build is ad-hoc signed, sandboxed and unnotarized. A downloaded beta binary may be blocked by Gatekeeper. Prefer building from source and keep macOS security protections enabled. For a packaged download, run `shasum -a 256 -c SHA256SUMS` in a folder containing the listed artifacts. A matching checksum verifies integrity only.

## Your first minute

Skip optional setup or choose a name, voice and display mode. Use **Control–Option–Space** for chat. Try **calculate 12 * 4**. Click the sparkle in the menu bar to open Settings or stop an interaction. Right-click the orb for Focus or conversation. Drag to reposition. A normal click requests dictation or interrupts speech.

| Try saying or typing | What happens |
|---|---|
| help, hello, are you there | Local guidance and status |
| time, date, battery status, available storage, system info | Reads the corresponding local information |
| open Finder, open Xcode, open Chrome, open Outlook | Opens an approved app if installed |
| open Apple, open GitHub, open NVIDIA, open Google | Opens one of four fixed websites |
| calculate 42 / 6 | Two numbers separated by a spaced +, -, * or / |
| mute, unmute, set volume to 30% | Asks before changing output |
| open folder Work, open project Demo | Opens a directory previously selected under General |
| run shortcut Morning | Asks before launching an approved Shortcut by name |
| cancel | Stops the current interaction where input is available |

Choose a directory and an alias under **General → Local actions**. A project is a saved directory. For Shortcuts, first review the entire shortcut in Apple's app. Enter its exact name in General and approve it. Recheck the shortcut after edits. A launch request cannot prove that the shortcut completed. FRIDAY does not execute AI-generated tools or shell text.

## Optional intelligence

1. Pick a provider in Intelligence. For a compatible server, save a trusted HTTPS base ending in `/v1` in Advanced before saving a credential. Keys are scoped to that base. Remove the previous key before changing it.
2. Save your own key in Intelligence for a remote provider. **Discover models** requests the catalog. In Advanced choose a discovered model or type an exact ID, then save it.
3. Verify that the model is local or free for your account. Confirm access and use **Test Connection** to send a short generic request. Enable chat only after reviewing data sharing. No automatic provider fallback. A catalog listing is not a billing guarantee.

| Provider | Setup notes |
|---|---|
| [NVIDIA](https://build.nvidia.com/nvidia/nemotron-3.5-lightning-30b-a3b) | Default model nvidia/nemotron-3.5-lightning-30b-a3b. Routine responses use direct mode. Verify entitlement first. |
| [OpenRouter](https://openrouter.ai/docs/api/reference/overview) | Only openrouter/free and IDs ending in :free are accepted. |
| OpenAI-compatible | Requires model and bearer token. Supports chat completions streamed over SSE. Custom servers receive only the current turn plus the personality instructions. |
| [Ollama](https://docs.ollama.com/api/openai-compatibility) | Optional existing service at 127.0.0.1 port 11434. Select a model already installed locally. No key or automatic model installation. |

## Optional ElevenLabs speech

In Voice Studio save a restricted ElevenLabs key in Keychain, supply a voice ID and select Flash v2.5 or Multilingual v2. Allow User, Voices and Models read access and Text to Speech access. Confirm free access and enable cloud speech before Test Voice. The daily local cap is an estimate in characters and resets at midnight UTC. A zero cap blocks requests. A failed eligibility check uses local speech. No model or voice assets ship with the app.

## Optional local neural speech

With uv and Python 3.12 available, run `Scripts/setup-voice.sh` once. This downloads the runtime dependencies and about 92 MB of model and voice data. Open `~/Library/Application Support/FridayVoice/StartVoice.command`, then use **Voice Studio → Pair local voice** and choose **FridayVoice.pub** from that directory. Only pair your own companion. Preview or stop speech there. The English model uses a British voice. The companion runs while the terminal is open. Control-C stops it. Reopen the command when needed. No login item is created. For Apple speech alone, leave Kokoro off.

## Voice and privacy

<p><img src="docs/General.png" alt="Ambient modes and local actions" width="48%"> <img src="docs/Voice.png" alt="Voice Studio controls" width="48%"></p>

Select and preview an installed voice in Voice Studio. Automatic selection prefers enhanced feminine Irish or British voices, then Irish English. Explicit Apple selections remain saved. Telugu text uses a Telugu voice when installed. Dictate with one click and finish with another. Review before sending. Choose **Hands-free** or right-click the orb and select **Start hands-free conversation** to send turns after a pause. Say “stop listening” to end. Click the orb during a reply to interrupt and resume. The microphone button retains manual review. Use General to adjust silence and timeout. Stop from the menu bar, or use Escape while FRIDAY has focus. No always-on wake word.

Speech recognition prefers on-device English. The Apple remote fallback is opt-in. Under Privacy you can disable the mic or history, export selected messages, or delete local history. Credentials live in Keychain. No telemetry. Cloud chat includes personality and eligible context. See [data handling](PRIVACY.md).

## Verification and limitations

An M2 Release candidate sampled 63 MB process memory at idle with CPU at 0.0% at top precision across four two-second intervals. A preview with PNG capture used 88–99 MB and 36–44% CPU in five samples. Capture adds overhead. In one instrumented onboarding run, collapse took 35 ms and the first Settings open took 288 ms from action dispatch to a queued display flush. The earlier local source checkout passed 26 XCTest cases and separate AppKit and simulated session checks. On December 26, 2026 the hosted [native build](https://github.com/Aneeshg-del/friday-macos/actions/runs/51942148780) passed 38 XCTest cases with zero failures, the scripted checks, and the Xcode Release build. Opening the extracted ZIP through completion of the built-in local checks took 1.648, 0.424 and 0.375 seconds. These include time, date, storage, battery and history checks. The built app occupied 5,460 KiB on disk. The executable includes arm64 and x86_64 slices. Only Apple Silicon was run. These are short observations, not performance guarantees. Real screen presentation, microphone accuracy, sleep recovery, authenticated AI latency and earlier OS compatibility require further testing.

If the orb flickers, compare Reduce orb motion in General and the plain static orb in Advanced. For a missing shortcut use the sparkle menu. If speech fails, check macOS Privacy & Security permissions and local speech resources. For provider errors check the saved URL, model, entitlement and free quota. On rate limits wait before retrying. Local commands remain available. See [troubleshooting](docs/FAQ.md).

## Development

From a new clone run `Scripts/test.sh` for Release unit tests, the isolated synthetic session and AppKit replay. Use `Scripts/package.sh` to build the app and generate a ZIP, DMG where supported, and checksums under dist. The version source is Resources/Info.plist. Update the numeric version, increasing build number and BetaVersion together. The manual workflow creates a prerelease draft only when dispatched. The native CI workflow has passed on a hosted macOS runner; the packaging workflow is separate and should be verified before distributing binaries.

Try the [beta testing checklist](docs/BETA-TESTING.md) and report reproducible problems. See [contributing](CONTRIBUTING.md), the [roadmap](ROADMAP.md), [Apache-2.0 license](LICENSE) and [third-party inventory](THIRD_PARTY_NOTICES.md).
