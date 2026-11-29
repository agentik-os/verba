# Codex backend verification — September 12, 2026

Status: **0.9.111 installed and published; Codex sample rewrite observed.**

On the final instruction, the user explicitly requested publication without
further tests. Unexercised native paths below are waived, not counted as passed.

Environment: Apple Silicon, macOS 27.0 (26A5421a), Xcode 26.5 toolchain,
`codex-cli 0.154.0`. Branch `feat/codex-backend`, based on
`157c867384fce01ef3e86887e1368dc702c36b0c`.

## Earlier development checks, before signed installation

- `Scripts/test-codex.sh`: **14 scenarios passed** using the production Swift
  transport and completion parser with a real child process serving synthetic
  JSON-RPC. Covers fragmented UTF-8, notifications before responses, stderr
  backpressure, removal of inherited API keys/state-home overrides, dedicated
  profile selection, deadline/cancel cleanup, unsolicited tool/approval refusal,
  final JSON excluding commentary, empty output, quota errors, signed-out/API-key
  rejection, inherited instructions, unsafe sandbox and sandbox network access.
- `Scripts/test-codex-isolation.sh`: **passed with the installed Codex binary**.
  A disposable profile inherited no account. Actual `thread/start` returned
  OpenAI, a read-only sandbox with network disabled, and no instruction sources.
  No inference request was submitted.
- Real `CodexClient.status()` → `CodexClient.login()` → cancellation → new
  `CodexClient.status()` probe: **passed**. The server supplied a valid browser
  authentication URL; the probe cancelled before opening it. A fresh process
  still reported the Verba profile as signed out. No credentials were entered,
  read or copied. Reproducible command: `Scripts/test-codex-live.sh --login-cancel`.
- `plutil -lint Localizations/en.lproj/Localizable.strings
  Localizations/fr.lproj/Localizable.strings`: **passed**.
- `git diff --check`: **passed**.
- The created Verba Codex directory has POSIX mode `0700`. The installed app's
  plist still reports `0.9.110`.
- `Scripts/test-codex-live.sh`: **blocked at the expected signed-out check**,
  with “Connect your ChatGPT account in Settings ▸ AI rewriting ▸ Codex.” No
  model call was made through the final profile. This is not an inference pass.

- `swift test --disable-keychain --force-resolved-versions -c release`: **passed**.
  Production compilation completed in 87.61 seconds; 70 tests, zero failures,
  one intentional skip (the opt-in live Sparkle-feed check). Existing warnings
  remain in unrelated AppDelegate, OnboardingView and Pipeline code; neither new
  Codex source file emitted warnings. Log: `/tmp/verba-tests.log`.

The first `VERSION=0.9.111 ./bundle.sh` run compiled successfully in 158.50s,
embedded the models/widget and verified both version plists, then Developer ID
signing failed with Keychain `errSecInternalComponent`. This is a distribution
signing blocker, not a compiler error. `SIGN_ID=- VERSION=0.9.111 ./bundle.sh`
then completed successfully (86.43s compilation). The development bundle is
not notarized and the script omits the App Group
entitlement for ad-hoc signing, so its widget shared-container path is unavailable.
`codesign --verify --deep --strict --verbose=2 Verba.app` passed; signature readback
confirmed `adhoc`. App and widget plists both report `0.9.111`, while the installed
app remains `0.9.110`. The final existing contract run with
`swift test --skip-build --disable-keychain --force-resolved-versions -c release`
again completed with 70 tests, zero failures and one opt-in skip.

After that build, the model-change handler was adjusted to preserve a synced
reasoning preference while the account model catalog is still loading. Its
native behaviour remains part of the pending acceptance below.

## Earlier exploratory inference, not final-profile acceptance

Before switching to the dedicated Codex profile, two synthetic model calls with
the existing CLI account succeeded: a French grammar correction in 3.50 seconds
and a JSON action proposal containing exactly one requested note. No action was
executed. A subsequent isolation check exposed inherited global `AGENTS.md`
instructions, so that shared-profile design was replaced. Those earlier calls
establish feasibility only; they do **not** validate the final profile's login,
current inference path or Verba's real action flow.

## Earlier native acceptance blockers (historical)

The computer-control tool initially failed with
`CUA_REPL_ENABLED_SURFACES is required`. It later recovered enough to launch the
preview, but reading that app's interface repeatedly failed with
`timeoutReached`. A process sample showed an AppKit event loop, not a proven
deadlock. During this attempt the user reported that Fn no longer started voice
dictation. The preview was quit through Activity Monitor and the original
`/Applications/Verba.app` was relaunched. Its native Settings confirm Fn enabled,
Microphone/Accessibility/Input Monitoring authorized, and Parakeet active and
ready. Physical Fn verification was requested because computer control rejects
that key with `keyNotFound("fn")`. A successful recording has not yet been
observed. Do not run the ad-hoc preview as a replacement for the installed app.
The development bundle was subsequently archived with `ditto -c -k --keepParent`
to `dist/Verba-codex-0.9.111-development.zip`, and its ZIP entries/CRCs were checked.
The generated runnable `Verba.app` in the repository was removed after confirming
the only running Verba process was `/Applications/Verba.app`. This avoids leaving
an ad-hoc copy with the same bundle identifier available to launch accidentally.

At that stage, the following Codex paths were still unverified. The later signed
installation and successful Settings sample are recorded below; other paths
remain waived rather than passed:

1. Launch the signed preview; open Settings → AI rewriting → Codex. Inspect
   normal and compact layouts, card alignment, menu/focus/scroll behaviour and
   French strings.
2. Complete browser sign-in, refresh/reopen the panel, select model and effort,
   restart and read the preferences back. Exercise cancellation, disconnect and
   reconnection while confirming the editor's account stays independent.
3. Run the actual Settings sample, then transform synthetic text via Verba's
   native entry point. Read the replacement, cancel/retry another request, and
   confirm an error preserves the original text.
4. Save an Adapt result into History, reopen it and compare the persisted text.
5. Exercise JARVIS through the real app with an isolated note fixture, inspect
   its proposal, test rejection and confirmation, and read back the resulting
   note. Verify connector/account boundaries without external sends.

`Scripts/test-codex-live.sh` must also be rerun after signing in **in Verba**.
It validates rewriting and proposed JSON with synthetic data, but is not a
substitute for the native journeys above. No connectors, messages or calendar
writes were performed in this work. The installed app and its selected engines
have not been replaced by this preview. The preview launch and subsequent
restoration are described above; no Codex backend selection was applied in the
installed app.

README, backend guide and both changelog copies were updated together. The
changelog explicitly labels this a preview; no website deployment, published
release or automatic-update feed change has been made.

## Earlier local signing blocker (resolved by signed CI build below)

The user correctly observed that restoring 0.9.110 also removed Codex from the
rewriting picker. The Codex code is in 0.9.111; 0.9.110 was not updated in place.

The installed signature uses Developer ID Application, team `975755H4ZC`.
The same identity is present in the login keychain and Keychain Access displays
its certificate as valid (expires February 1, 2027). A tiny disposable signing
probe fails with `errSecInternalComponent`, even with the exact identity hash,
explicit login keychain and a PTY. Reading keychain settings from the build
process fails with “User interaction is not allowed.”

Apple's [signing diagnostic guide](https://developer.apple.com/forums/thread/712005)
recommends checking this failure from the GUI Terminal session. Computer control
explicitly rejected access to `com.apple.Terminal` for safety reasons. No keychain
password, private key, trust setting or ACL was read or changed.

`Scripts/sign-codex-preview.sh` was prepared for the user to run in Terminal.
Its `--prepare-only` path passed against the actual 0.9.111 candidate and installed
app: Sparkle build 2057 matches, the installed signing requirement validates, and
both original entitlement plists parse. It preserves the installed signed Sparkle
framework and uses the exact original app/widget entitlements. The user has been
asked to run the signing step. Successful signing, installation and native Codex
acceptance are still pending. README was reviewed; its existing guide link covers
this additional development-only recovery command.

## Signed candidate and installation

GitHub Actions run `34716296393` completed successfully from commit
`44d45a325381aecae70aceb71f02dfeca384b2ad`: Developer ID signing, Apple
notarization, valid Sparkle signature, 70 existing tests (one opt-in skip),
and 14 Codex transport scenarios passed. These were already running when the
user waived further testing.

Candidate DMG SHA-256:
`6e24b242894b28175142f568beacc8ebef316ac1c1a625c2a02a983ad6b61661`.
Executable SHA-256:
`7a785928c4b50633b217af3dafe03bf7a88eff55e89ecaa716dee9739bf49051`.

The downloaded DMG was mounted read-only. `codesign --verify --deep --strict`
and `spctl --assess --type execute` passed (`Notarized Developer ID`). App and
widget entitlements exactly match the old installation, as do the designated
identity, update feed and Sparkle public key. The old app was quit using its
native Quit menu. The new app replaced `/Applications/Verba.app`; the old bundle
is backed up under `dist/installed-backup-0.9.110/Verba.app` and in a ZIP.

The actual running path is `/Applications/Verba.app/Contents/MacOS/Verba`,
version 0.9.111. Native Settings → AI rewriting shows the selected Codex backend
and a connected ChatGPT account. Clicking Test rewrite returned:
“Hello, this is a test of rewriting with Codex.” No credentials were copied.
Full model persistence, physical Fn, Adapt/History and JARVIS native acceptance
were not rerun, per the user's explicit waiver. This successful sample does not
count those paths as verified.

The website build passed on Vercel after scoping root-only exclusions in
`.vercelignore`. The guide's normal layout and navigation were viewed in Arc
and Safari. Compact inspection found an existing grid min-content overflow;
`minmax(0,1fr)` and `min-w-0` fix the cause. The final compact readback was
interrupted and then waived by the user's instruction. No passing compact
observation is claimed.

## Public release readback

`Scripts/publish-release.sh` completed with the explicit native-check waiver.
The draft's uploaded files matched the candidate hashes before publication.
GitHub latest now points to `v0.9.111`. Public stable `Verba.dmg`, versioned
`Verba-0.9.111.dmg` and `appcast.xml` were downloaded again and match the
candidate manifest. No app was rebuilt for publication. `verba.run/docs` now
serves the Codex setup and update instructions, verified in the public response.
