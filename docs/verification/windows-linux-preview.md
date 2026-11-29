# Windows and Linux preview — September 12, 2026

Published version: **0.9.111-beta.1**, from source
`79a77d0004af2d794e973435d58b49405380b1b7`.

[Build and publication run](https://github.com/agentik-os/Verba/actions/runs/34718404816)
completed successfully on Windows and Ubuntu 22.04. Both runners compiled the
pinned whisper.cpp engine and packaged their installers. The separate publication
job created the [public prerelease](https://github.com/agentik-os/Verba-releases/releases/tag/desktop-v0.9.111-beta.1).
The earlier Debian packaging attempt failed because project homepage metadata was
missing; it was corrected before the successful build. No failed build was published.

## Public download integrity

All three files and `SHA256SUMS.txt` were fetched anonymously from the exact public
URLs used by the website. Once each download completed, `shasum -a 256 -c
SHA256SUMS.txt` reported **OK** for every installer. Files are retained under
`dist/desktop-0.9.111-beta.1/` (ignored by git).

| Installer | Bytes | SHA-256 |
| --- | ---: | --- |
| Windows x64 `.exe` | 111970183 | `0ccdfd820a04bcc78a8582065f727b35190a5cc5bb15b0c184ac990bfe0a9c6e` |
| Linux x64 `.AppImage` | 126072943 | `09279ce36946004aaa8acd0aa9cb0f7024e09b3508d9309693cf456d5296e751` |
| Linux amd64 `.deb` | 100049072 | `663e8f5137195ce16e0dcb26aec4a338f22630a5cd2eb96f306848ebb90206ae` |

GitHub's release API confirms `isDraft: false`, `isPrerelease: true`, and macOS
latest remains `v0.9.111`. The desktop release does not contain an appcast or DMG.
Windows signing is not configured; the installer is unsigned.

## Website delivery

Vercel production build `dpl_7uZAVyhJHSdZYPje6MQW9LCWs8Ws` succeeded, then was
promoted after the public installers passed the download integrity check.
`https://verba.run/download` was fetched again: its four installer links match
the public release assets, and it includes the setup instructions, preview limits
and unsigned Windows status. The live changelog includes the desktop preview and
macOS Codex entries. This is an HTTP content readback, not a rendered UI or account
journey pass. The site also includes the desktop account callback implementation.

## Verification boundaries

The user explicitly requested: “tqt fait pas les test just go release new version”.
No native Windows/Linux runtime suite was run. Packaging and download integrity
are observed; microphone permissions, recording, local inference, physical
shortcuts, clipboard, Codex sign-in/inference, API rewriting, Verba account
callback, secure storage and installing over an earlier version have **not**
been exercised on those operating systems. They are not reported as passed.

The preview's smaller feature set and these boundaries are recorded in its
README, release notes and the public download page. macOS has a separate
[verification record](codex-backend.md), including the observed native Codex
sample rewrite in the installed 0.9.111 app.
