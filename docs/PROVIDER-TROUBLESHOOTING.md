# Provider Troubleshooting (Reproducible, Zero-Cost)

Reproduce model discovery, connection errors, rate limits, and stream failures without real API keys, paid calls, or external network access. Every behavior below matches `Sources/Core/Provider.swift` and `Sources/App/Views.swift`.

## Choose a local test method

FRIDAY validates endpoints strictly:

- **OpenAI compatible** (`ProviderKind.compatible`) requires `https://`, a non-empty host, a path ending in `/v1`, and **no** username, password, query string, fragment, or spaces. HTTP redirects are disabled (`NoRedirect`). Plain `http://127.0.0.1` URLs are rejected for this provider.
- **Ollama** (`ProviderKind.ollama`) connects to `http://127.0.0.1:11434/v1` with no API key required.

Because of those checks, use one of two zero-cost local options:

1. **Automated `URLProtocol` fixtures (fastest, zero ports, zero TLS):**
   ```sh
   swift test -c release --filter ProviderTests
   ```
   `Tests/FridayCoreTests/ProviderTests.swift` exercises catalog discovery, streaming content filtering, cancellation, timeout, HTTP `401`, HTTP `429`, empty replies, reasoning-only streams, malformed JSON, and bounded fallback.

2. **Synthetic loopback mock for Ollama (optional manual test):**
   > **Caution:** Port `11434` may already be occupied by a real local Ollama service. Stopping Ollama is **optional** and applies only if you choose to run this manual mock test; FRIDAY never stops or modifies any real service automatically. The snippet below returns **synthetic** responses only — it exercises mocked HTTP/SSE payloads and does **not** prove the end-to-end FRIDAY UI path or live provider behavior.

   To run it, bind the standard-library `python3` script below strictly to `127.0.0.1:11434` and select **Ollama** under **Settings → Intelligence**. It stores no data.

```python
#!/usr/bin/env python3
"""Minimal loopback-only mock for FRIDAY's Ollama provider."""
import json, sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer

MODE = sys.argv[1] if len(sys.argv) > 1 else "ok"

class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        print(f"[mock:{MODE}] {self.command} {self.path} -> {fmt % args}")

    def send_json(self, status, obj):
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path != "/v1/models":
            return self.send_json(404, {"error": {"message": "not found"}})
        if MODE == "auth":
            return self.send_json(401, {"error": {"code": 401}})
        if MODE == "rate-limit":
            return self.send_json(429, {"error": {"code": 429}})
        if MODE == "empty-catalog":
            return self.send_json(200, {"data": []})
        if MODE == "not-found":
            return self.send_json(404, {"error": {"code": 404}})
        if MODE == "malformed":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b"{not-json")
            return
        self.send_json(200, {"data": [{"id": "mock-local-model"}]})

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        req = json.loads(raw) if raw else {}
        stream = bool(req.get("stream", False))
        if self.path != "/v1/chat/completions":
            return self.send_json(404, {"error": {"code": 404}})
        if MODE == "timeout":
            time.sleep(65)
            return
        if MODE == "auth":
            return self.send_json(401, {"error": {"code": 401}})
        if MODE == "rate-limit":
            return self.send_json(429, {"error": {"code": 429}})
        if MODE == "not-found":
            return self.send_json(404, {"error": {"code": 404}})
        if MODE == "malformed":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream" if stream else "application/json")
            self.end_headers()
            self.wfile.write(b"data: broken\n\n" if stream else b"{broken")
            return
        if MODE == "empty":
            return self.send_json(200, {"choices": []})
        if MODE == "reasoning-only":
            if stream:
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                self.wfile.write(
                    b'data: {"choices":[{"delta":{"reasoning_content":"hidden"},"finish_reason":"length"}]}\n\n'
                    b"data: [DONE]\n\n"
                )
            else:
                self.send_json(200, {"choices": [{"message": {"reasoning_content": "hidden"}, "finish_reason": "stop"}]})
            return
        if stream:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(
                b'data: {"choices":[{"delta":{"content":"OK"},"finish_reason":"stop"}]}\n\n'
                b"data: [DONE]\n\n"
            )
        else:
            self.send_json(200, {"choices": [{"message": {"content": "OK"}, "finish_reason": "stop"}]})

if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 11434), Handler).serve_forever()
```

Run with `python3 mock_ollama.py <mode>` and press `Control-C` when finished. Valid modes: `ok`, `empty-catalog`, `empty`, `reasoning-only`, `rate-limit`, `auth`, `not-found`, `malformed`, `timeout`.

## 1. Model discovery (`Discover models`)

Implementation: `CloudProvider.models()` called from `SettingsView.connect(discover: true)`.

- Sends `GET <base>/models` with a **15 s** timeout.
- Sends `Authorization: Bearer <key>` only when a key is saved **and** provider is not Ollama.
- Expects HTTP `200` and JSON `{"data": [{"id": "..."}]}`.
- Drops empty IDs and IDs longer than 200 characters. For **OpenRouter**, keeps only `openrouter/free` and IDs ending in `:free`.
- Results are sorted alphabetically.
- **Settings → Intelligence** displays:
  - `No models listed` when the filtered list is empty (`empty-catalog` mode).
  - `Catalog available · select a model in Advanced` when one or more models remain (`ok` mode).
- Does **not** require checking `I’ve verified local or free access`. A catalog entry is not a billing guarantee.

## 2. Connection test (`Test Connection`)

Implementation: `SettingsView.connect(discover: false)` calling `CloudProvider.streamed(...)`.

- Disabled until **I’ve verified local or free access** is checked.
- Requires a non-empty saved model ID (under **Settings → Advanced**, e.g. `mock-local-model`).
- Sends `POST <base>/chat/completions` with `stream: true`, `Accept: text/event-stream`, a **60 s** request timeout (**120 s** resource timeout), and the fixed prompt `Reply with OK only.`.
- Expected happy-path progression (`ok` mode):
  1. `Checking…`
  2. `First token · <ms> ms`
  3. `Connected · First token · <ms> ms`
- Cancelling mid-request shows `Cancelled`.

## 3. Error messages and `AIResponse` log categories

| Condition | Mode / test fixture | User-visible message | `category` in log |
|---|---|---|---|
| Invalid compatible base URL | `BetaTests.testEndpointBoundaries` | `Use an HTTPS base URL ending in /v1 without credentials, query or fragment.` | `endpoint` |
| Missing key (non-Ollama) | `CommandRouterTests.testProviderSecurityAndWireFormat` | `No API key saved. Local commands still work. Add a free-tier key in Settings.` | `no_key` |
| Non-free OpenRouter model | `CommandRouterTests.testProviderSecurityAndWireFormat` | `OpenRouter is restricted to openrouter/free or models ending in :free.` | `paid_model` |
| Empty or >200-char model ID | `BetaTests.testEndpointBoundaries` | `Choose an available model in Settings → Advanced.` | `model` |
| HTTP `401` or `403` | `auth` / `unauthorized` | `Provider rejected the credential or access. Check Settings.` | `auth` |
| HTTP `404` | `not-found` | `Model or endpoint unavailable. Check Advanced.` | `http` |
| HTTP `429` | `rate-limit` / `limited` | `Provider rate limit reached. Try later; local commands still work.` | `rate_limit` |
| Other non-200 HTTP | — | `Provider unavailable (HTTP <code>). Try later.` | `http` |
| No visible text | `empty` | `The model finished without visible text. Try a shorter prompt or check the model settings.` | `empty` |
| Reasoning only | `reasoning-only` / `reasoningOnly` | `Only reasoning was returned. Increase the completion budget in Advanced.` | `reasoning_only` |
| Token budget hit | `visibleLimit` | `The completion limit was reached. Increase the budget in Advanced or ask for a shorter answer.` | `token_limit` |
| Invalid JSON / SSE | `malformed` | `The response format was invalid. Check the chat completions endpoint.` | `malformed` |
| Stream ended early | `AnswerParser` | `The stream ended early. Check your connection and try again.` | `incomplete` |
| Content filter / refusal | `AnswerParser` | `The provider stopped generation. Rephrase the request.` | `filtered` |
| Stream error / tool call | `ProviderTests.testFailureCategories` | `The provider reported a stream error. Check access and quota before trying again.` | `provider` |
| Response exceeds size limit | `AnswerParser` (>96 KB text / >256 KB SSE line) | `The answer exceeded the display limit. Ask for a shorter reply.` | `size_limit` |
| Request timeout (`URLError.timedOut`) | `timeout` | `Test timed out. Check your network or model.` | `timeout` |
| Other transport / Keychain error | — | `Check your network, selected model and Keychain access.` | `network` |

Note: If `malformed` hits `Discover models` directly with invalid JSON, `JSONDecoder` throws a decoding error rather than `ProviderError.malformed`, so the UI falls back to `Check your network, selected model and Keychain access.`.

## 4. Rate limits and automatic retry policy

- **HTTP `429` is never retried automatically.** Local commands remain available; wait for provider quota to reset before trying again.
- A single non-streaming retry (`retry=true`) to the exact same model and messages occurs **only** when all of these hold:
  1. `allowFreeRetry` is enabled (**I’ve verified local or free access** checked).
  2. The stream completed normally (`complete == true`) with no visible text delivered and no tool/action fields.
  3. The failure reason is `empty`, `reasoningOnly`, or `truncated`.
- Partial visible answers, `401`/`403`, `404`, `429`, `malformed`, `incomplete`, timeouts, and cancellations are **never** retried automatically.

## 5. Privacy-safe diagnostic logging

`AttemptMetrics.log()` writes to macOS unified logging under category `AIResponse` with fixed keys only (`stream`, `retry`, `http`, `ms`, `firstVisibleMS`, `finish`, `events`, `chars`, `reasoning`, `promptTokens`, `completionTokens`, `reasoningTokens`, `totalTokens`, `category`). Prompts, replies, API keys, and raw error objects are never logged.

```sh
log stream --predicate 'category == "AIResponse"' --level info
```
