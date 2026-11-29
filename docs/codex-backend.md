# Codex backend

**Stable: macOS 0.9.111. Private candidate: 0.9.112, qualification in progress.**

The candidate defaults JARVIS to **GPT-5.6 Luna / Medium / Standard** in
**Settings ▸ Action mode**, independently of AI rewriting. The account catalog still
provides other model and reasoning choices. **Fast** requests Codex's Fast service tier;
it does not lower reasoning effort and can consume more credits. Standard explicitly
resets the tier instead of inheriting Fast from a profile. Availability depends on the
account/model. See [official OpenAI documentation](https://learn.chatgpt.com/docs/agent-configuration/speed).
The [Luna model page](https://developers.openai.com/api/docs/models/gpt-5.6-luna) documents Medium support;
energy consumption has not been measured. See [current qualification](../audits/2026-09-13/README.md).

The native Codex picker, connected account and sample rewrite were observed.
The user explicitly waived the remaining native acceptance suite for this release;
see the verification record for the exact coverage.

This backend connects the macOS app to the local Codex CLI through the official
stdio app-server protocol. It powers `Reprompter` (including transforms, notes
and Adapt) and the planning/resolve/argument-repair steps of `ActionAgentClient`.
It does not replace transcription or Verba's action executor.

## Setup

1. Install [Codex CLI](https://developers.openai.com/codex/cli). The implementation
   is developed against `codex-cli 0.154.0`; app-server is experimental.
2. Open **Settings ▸ AI rewriting ▸ Codex (ChatGPT account)**.
3. Use **Sign in with ChatGPT** to complete Codex's browser sign-in for Verba.
   The first connection is separate from the Codex CLI/editor, even when you use
   the same account. **Refresh** checks this connection; **Cancel** stops pending
   work. **Disconnect Codex from Verba** signs out only this app's Codex profile.
4. Pick an account-advertised model and reasoning effort. **Codex default** uses
   the CLI's default. Lower effort is usually preferable for short dictations.
5. **Test rewrite** sends a built-in sample and displays the actual answer.
   Normal modes, transforms and Adapt use the rewriting selection. In the private candidate, JARVIS has separate Action-mode model, reasoning and speed controls.

An API-key-only Codex session is rejected. This backend never switches to API
billing or another backend on failure. Account limits and connectivity still
apply. Verba's own feature entitlement is unchanged.

## Account and execution boundaries

- Codex owns credential storage, browser callbacks and token refresh. Verba does
  not read or copy `auth.json`, and does not include credentials in account sync.
- A dedicated Codex home at `~/Library/Application Support/Verba/Codex` keeps its
  account and configuration separate from coding clients. Verba sets `CODEX_HOME`
  only on its child processes; it never changes your shell or global Codex config.
  It removes inherited API keys and the shared SQLite-home override. Signing in
  or out in Verba does not sign your editor in or out.
- Rewriting model/effort preferences persist and join existing account settings sync. The new JARVIS preferences are local to each Mac. The Codex credential stays local.
- Each request has a private temporary working directory and an ephemeral thread.
  It does not reuse coding conversations or add transcripts to their history.
- The adapter verifies that the actual thread has no inherited instruction
  sources, uses OpenAI and has a read-only sandbox without sandbox network access.
  Inference still uses Codex's connection to OpenAI. A mismatch fails before the
  transcript is submitted. Verba does not modify global `AGENTS.md` files.
- Shell, code mode, plugins, hooks, apps, browser, image-generation and delegation tools are
  disabled. Inherited MCP servers are explicitly disabled by name. Every
  server-initiated tool/permission request is refused and terminates that request.
  Sessions use the read-only sandbox and retain managed Codex restrictions.
- JARVIS receives text/JSON plans. Its existing read filtering, schema validation,
  account-scoped connectors and write confirmations remain the execution boundary.
- Cancellation and deadlines stop the owned child process. Failed or empty
  completions throw instead of returning an empty replacement.

## Limitations

- Stable 0.9.111 is text-only. The candidate transports PNG images through official app-server image inputs and captures the target application window for Context. Unsupported vision engines report an error; they do not discard the image while claiming to have inspected it. Native Context acceptance is recorded separately.
- Local transcription can remain offline. Codex model inference requires OpenAI
  connectivity and uses the connected account's Codex limits.
- The model list is an account catalog, not a guarantee of remaining quota.
- Each independent operation starts a small local app-server process, keeping
  cancellation and concurrent dictations isolated. Multi-step planning can make
  several model calls and takes longer than a short rewrite.
- App-server protocol changes may require updating this adapter. Connection and
  model errors are surfaced in Settings or the existing workflow error UI.

## Verification

Run `Scripts/test-codex.sh` for isolated real-process protocol regression tests
(no network or account required). It exercises fragmented UTF-8 JSON, early
notifications, stderr backpressure, deadlines, cancellation and process cleanup,
tool-request refusal, empty output, quota failure, signed-out/API-key boundaries,
instruction/sandbox isolation, and final JSON output without intermediate commentary.

Run `Scripts/test-codex-isolation.sh` against the installed CLI to verify a real
thread in a disposable, signed-out profile without making a model call. Run
`Scripts/test-codex-live.sh` after connecting ChatGPT **in Verba** to make two
model calls with synthetic text: French rewriting and a JSON action plan. The
latter consumes the account's Codex allowance but executes no action.
With `--login-cancel`, that script instead checks real login initiation,
cancellation and signed-out readback without opening the browser or making any
model calls. It skips if the Verba profile already has an account.

Run `swift build --disable-keychain --force-resolved-versions -c release` and
`swift test --disable-keychain --force-resolved-versions -c release` for the app and existing
contract checks. `--disable-keychain` only prevents SwiftPM from requesting GitHub
download credentials for the public dependencies.

Native and live-account observations for this change are recorded separately in
[the verification record](verification/codex-backend.md).

## Local signing recovery

The development archive is not a replacement for the installed app: an ad-hoc
signature can lose the installed app's access to Fn and its shared container.
For the prepared `dist/codex-candidate/Verba.app` (0.9.111), run
`Scripts/sign-codex-preview.sh --prepare-only` to check the candidate against
`/Applications/Verba.app`. Then run `Scripts/sign-codex-preview.sh` from the Mac's
Terminal session if the build process cannot access the login keychain.

This helper uses the installed app's signing identity and exact entitlements,
preserves its already-signed Sparkle build after checking the dependency version,
and validates the result against its designated signing requirement. macOS may
ask the user to authorize the signing key. The helper never exports credentials,
changes keychain access controls, installs, launches or publishes the candidate.
It writes `dist/codex-candidate/signature-verified.json` only after successful
verification. Native acceptance must still follow before claiming the feature works.


### Optional screenshots per mode (private candidate)

Modes exposes a Screen capture switch for each AI mode. Context keeps its previous ON default;
Intent, Polish, Translate, Prompt and custom modes start OFF. Enabling observation preserves the
mode's instructions and does not enable action planning. The selected Codex model receives the
image through the existing image input. Permission/capability errors are explicit. Raw remains
without AI. Adapt can request a fresh target window; a saved history item has no original image
to replay. The switch and native screenshot journey still await signed candidate verification.
See [the test record](../audits/2026-09-13/mode-screen-capture.md).
