# FAQ and installation help

**Can I use it for free?** Local commands need no API plan. External providers decide their own eligibility and limits. Never enable a provider until you have verified its billing terms.

**Is there an AI model in the download?** No. Use optional hosted chat or an existing local Ollama server. FRIDAY never downloads model weights.

**Why isn't there a Dock icon?** This is a menu-bar app. Look for the sparkle. Use General to select the orb, an edge or menu-only mode. If a second copy is running, quit it before opening another.

**Why is the download blocked?** The beta has no Apple notarization. Build from the inspected source using full Xcode. If xcodebuild cannot find an SDK, select Xcode's command-line tools in Xcode settings. Resolve license prompts directly in Xcode. Keep Gatekeeper enabled.

**Why is my microphone unavailable?** Check the FRIDAY privacy switch, Speech Recognition and Microphone permissions in System Settings. Ad-hoc rebuilds can require renewed permissions. Reconnect the input device and start a new session. Text works without speech.

**Why doesn't my model respond?** Discovery uses the server's models route. Some services omit it. Verify the exact model ID and endpoint, save your key in Intelligence, confirm free access and try Test Connection. A 401 or 403 usually means the credential or permission was rejected. For 429, wait for quota to reset. See [reproducible provider troubleshooting](PROVIDER-TROUBLESHOOTING.md) to test errors locally without real credentials.

**Can I remove data?** Delete selected exported files separately. Clear conversation history and forget folder aliases in Settings. Remove each provider key in Intelligence before changing compatible servers. Reset preferences keeps history, saved keys, the compatible address and privacy blocks.
