# CI / cloud-macOS release setup

macOS **and** iOS apps can only be built, signed and notarized on **macOS with Xcode** — never on
Linux (Apple toolchain). To release without this Mac, the build runs on a **cloud macOS runner**:

- **macOS desktop** (this repo) → GitHub Actions macOS runner (`.github/workflows/release.yml`).
- **Windows/Linux preview** (this repo, `desktop/`) → Windows and Ubuntu runners (`.github/workflows/desktop.yml`).
- **Mobile** (`VerbaMobile`) → EAS Build (Expo's macOS cloud). See `docs/MOBILE-CI.md` there.

From your VPS you only ever run `git` / `gh` / `eas` — the actual compile happens on a cloud Mac.

## macOS release: candidate first

Run the existing workflow on the branch to validate:

```bash
gh workflow run release.yml --repo agentik-os/Verba --ref main -f version=0.9.112
```

The workflow builds, signs with Developer ID, notarizes, verifies the Sparkle
signature, runs tests, and saves `Verba-<version>-candidate` as a private Actions
artifact. Version tags also prepare candidates. **Neither trigger publishes or
moves the public update feed.**

Download the artifact with `gh run download <run-id> --repo agentik-os/Verba`.
`candidate.json` records the source commit, executable SHA-256 and asset hashes.
Install from the signed DMG and follow `RULES.md` native acceptance, including
existing dictation and permissions. Record evidence against this exact candidate.
Promotion must upload these same DMG and appcast bytes, without rebuilding.
`Scripts/publish-release.sh` handles the separate promotion and public readback.
It defaults to checks only, requires a native acceptance receipt tied to the DMG,
and refuses missing observations or a changed build. The receipt fields are
listed in `Scripts/publish-release.py` (`CHECKS`). A failed or inaccessible check
must remain unverified and prevents promotion.

```bash
# Validate hashes, feed, Sparkle signature and the completed native receipt.
Scripts/publish-release.sh dist/downloaded-candidate /path/to/native-receipt.json
# Only after the above native checks passed: publish those exact bytes.
Scripts/publish-release.sh dist/downloaded-candidate /path/to/native-receipt.json \
  --publish --notes-file /path/to/release-notes.md
```

Publication stages a draft, reads its uploaded bytes back, then makes it latest
and re-downloads the public versioned DMG, website DMG and feed. It never
rebuilds or overwrites an already-public release. A retry against a public
version only checks that its bytes match. Run the existing `verify-release.yml`
workflow after promotion for an additional clean Mac install/launch check.

`python3 Scripts/test-release-promotion.py` exercises rejection of incomplete
Fn/rewrite observations, mismatched installed paths, rebuilt/tampered DMGs and
wrong feed versions/URLs using disposable fixtures, without publication.
The website and Sparkle continue to use the stable `releases/latest/download/`
URLs; do not point them at a development archive.

## Windows and Linux preview releases

The separate `desktop.yml` workflow builds the pinned local speech engine and
packages Windows x64 NSIS, Linux x64 AppImage and Debian installers. It publishes
only after both platforms package successfully. These are prereleases in
`Verba-releases`, with `desktop-v<version>` tags and SHA-256 checksums; macOS
`latest` and Sparkle stay on the stable DMG.

Bump `desktop/package.json` and its lockfile before a new public version, update
`desktop/RELEASE-NOTES.md`, both changelogs and the website download version, then
push a matching `desktop-v<version>` tag. Alternatively dispatch `desktop.yml`
on the intended ref. Ordinary branch pushes do not publish. An existing release
is never overwritten. Windows signing is not configured, so the preview is
unsigned. See [desktop documentation](../desktop/README.md) for its feature and
verification boundaries; packaging success is not native runtime acceptance.

## GitHub Secrets (repo `agentik-os/Verba`) — ALL ALREADY SET

| Secret | What | Source |
|---|---|---|
| `APPLE_CERT_P12_BASE64` | Developer ID Application cert + private key, `.p12`, base64 | exported from the Mac login keychain |
| `APPLE_CERT_PASSWORD` | password for that `.p12` | random, stored alongside |
| `APPLE_DEVID` | `Developer ID Application: Gareth Moison (975755H4ZC)` | the signing identity name |
| `NOTARY_KEY_BASE64` | App Store Connect API key `.p8`, base64 | `~/.omega/appstore/AuthKey_J9GPQFGN66.p8` |
| `NOTARY_KEY_ID` | `J9GPQFGN66` | the key id |
| `NOTARY_ISSUER_ID` | `8943ce0e-1693-4846-87d8-cb26e08f5e52` | App Store Connect issuer |
| `SPARKLE_ED_PRIVATE_KEY` | Sparkle EdDSA private key (matches `SUPublicEDKey` in `bundle.sh`) | `generate_keys -x` from the keychain |
| `RELEASES_TOKEN` | token with `contents:write` on `agentik-os/Verba-releases` | currently the operator's `gh` token |

### Re-creating a secret (if you ever rotate the Mac / keys)

```bash
REPO=agentik-os/Verba
# Developer ID cert → .p12 → secret
P12PASS=$(uuidgen)
security export -k login.keychain-db -t identities -f pkcs12 -P "$P12PASS" -o /tmp/devid.p12
base64 -i /tmp/devid.p12 | gh secret set APPLE_CERT_P12_BASE64 --repo $REPO
gh secret set APPLE_CERT_PASSWORD --repo $REPO --body "$P12PASS"; rm /tmp/devid.p12
# App Store Connect API key → secret
base64 -i ~/.omega/appstore/AuthKey_J9GPQFGN66.p8 | gh secret set NOTARY_KEY_BASE64 --repo $REPO
# Sparkle EdDSA private key → secret (public key must equal SUPublicEDKey in bundle.sh)
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x /tmp/sk && gh secret set SPARKLE_ED_PRIVATE_KEY --repo $REPO < /tmp/sk && rm /tmp/sk
```

## Security note on `RELEASES_TOKEN`

It's currently the operator's broad `gh` token (works, turnkey). For tighter scope, replace it with a
**fine-grained PAT** limited to `agentik-os/Verba-releases` → `Contents: Read and write`, then
`gh secret set RELEASES_TOKEN --repo agentik-os/Verba --body <pat>`.

## The Parakeet model in CI

The bundled on-device speech model (`parakeet-tdt-0.6b-v3`, ~461 MB) isn't committed; the workflow
`git lfs clone`s it from `https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml` and points
`PARAKEET_SRC` at it so `bundle.sh` embeds it. The Whisper tokenizer IS committed (`WhisperTokenizer/`).

An explicit user instruction can waive the native suite for a release. Record
that instruction verbatim in `nativeVerificationWaiver` and supply the same
text through `--native-checks-waived`. This exception never disables asset,
version, Sparkle signature or public download checks, and never counts native
checks as passed.
