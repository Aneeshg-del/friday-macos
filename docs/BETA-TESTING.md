# Beta testing FRIDAY

FRIDAY 0.5.0 is a review candidate, not a finished product. The public prerelease contains source; build with Xcode using the README instructions. Do not disable Gatekeeper or other macOS safeguards. Start with cloud chat off and a clean test profile.

## Manual checklist

- Build from a fresh checkout and run Scripts/test.sh.
- Try local time, battery, storage, and arithmetic; cancel a volume action before confirmation.
- Verify orb mode, Focus mode, and Reduce Motion; note the macOS version and Mac architecture.
- Test microphone permission denial and explicit Stop. Only test hands-free capture after opting in; use synthetic phrases.
- If you already have a trusted local or free model configured, test a short synthetic prompt. Never send personal data or credentials; provider eligibility and quotas vary.
- Observe whether sleep/wake, cancellation and window focus behave as expected.

Use the GitHub bug template for failures. Include expected versus actual behavior, the version and reproducible steps; remove personal data, local paths, logs containing prompts, and credentials. Security problems should be reported privately through Security. No external test results are claimed until actual reports are received.
