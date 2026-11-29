# Verba

A native macOS **menu-bar dictation app** — speak, and Verba transcribes you and
uses an LLM you control to turn your rambling stream-of-consciousness into clean,
well-ordered text. Then **JARVIS**, Verba's voice agent, can act on it across
a **connected-app catalog**. Think Wispr Flow, but local-first, BYO-AI, and with a
real agent behind it.

Website: **[verba.run](https://verba.run)** · Changelog: **[verba.run/changelog](https://verba.run/changelog)**

---

## What it does

1. **Dictate anywhere** — tap **Fn**, talk, tap again. Clean text lands right at
   your cursor in any app. No window, no copy-paste.
2. **AI rewriting** — your raw transcript is restructured by the model/backend
   you choose, using the active **mode** (see below).
3. **JARVIS — Action mode** (**Fn + X**) — speak a command and Verba's voice
   agent turns it into one action on your Mac (an event, a reminder, a Shortcut,
   an app or website…) and runs it after your confirmation.

## Free and open source

Verba is free and open source under the MIT license. Every feature is included for everyone:
raw dictation, every AI mode, Notes, Tasks and custom modes. There is no account, no Verba
server and no telemetry. You bring the AI (see [AI backend](#ai-backend-byok)).

**JARVIS runs locally.** Action mode (Fn+X) asks your own AI to turn what you say into one
concrete action, shows it, and runs it on your Mac after you confirm: calendar events, reminders,
email drafts, Messages, Music, Shortcuts, apps, websites and your Verba tasks. The old
connected-apps integration (which needed a hosted relay) has been removed.

## Modes

Every mode is an editable system prompt with app-bundle auto-matching. **Raw is
the default**; all of them are included:

- **Raw**: verbatim transcript, no rewriting. Free forever, unlimited.
- **Polish** — clean grammar, punctuation, structure.
- **Intent**: say your instruction, then the content to transform. Selecting existing text and speaking an instruction is also available across rewriting modes.
- **Translate** — to a target language.
- **Context** — reads your screen (vision) and writes from it (reply to the
  email in front of you, summarize a document…).
- **Prompt**: turns what you say into an optimized prompt for any AI.
- **Custom** — build your own; one tap to generate a friendly description.

## JARVIS (Action mode)

Press **Fn + X** and speak a command. Your AI plans one action, Verba shows a confirmation card,
and nothing runs until you confirm. Everything happens on your Mac; turn off any action category
in Settings ▸ Action mode.

## Everyday workflows

Every action that **writes** something shows a confirmation
card first and does nothing until you accept it; read-only lookups run without
asking. Full walkthrough: [verba.run/docs](https://verba.run/docs).

**Dictate a note**: `Fn + Z`, pick a format (Clean note, Meeting notes,
Journal, Summary…), talk for up to an hour, tap to stop.

> "Kickoff with the design team. We agreed to ship the onboarding rewrite first,
> Marie owns the copy, and we review Thursday. Tag it hashtag product."

**Create tasks**: `Fn + T` builds a project, tasks and subtasks from a sentence. JARVIS can complete an existing Verba task or set its reminder; task-tree creation uses the separate Tasks capture.

> "Make a Cooking project with a Chocolate cake task and the full shopping list
> as sub-tasks."

`⌥ + Fn` glances at today's to-dos; check them off by voice from there.

**Schedule a meeting**: `Fn + X` (Action mode). Times resolve in your timezone.

> "Find a free hour tomorrow afternoon and book a call with Marie about the
> onboarding rewrite."

JARVIS shows the exact event (title, date, time) on a confirmation card. Nothing lands in your calendar until you confirm.

> "Run my Morning Routine shortcut."

## Transcription

Your choice of:

- **Local, on-device** (free, offline, no size limit — handles 20-minute
  monologues) via **WhisperKit** or **NVIDIA Parakeet** (FluidAudio), or
- **Cloud** (OpenAI) for maximum accuracy.

## AI backend (BYOK)

Pick the engine that powers rewriting and JARVIS, per mode:

- **Local model** (Ollama): offline, no key, the private default,
- **Your Claude subscription** (via the Claude Code CLI) — no API key,
- **Your ChatGPT account via Codex (since 0.9.111)**: choose **Codex (ChatGPT account)** in
  **Settings ▸ AI rewriting**. Verba detects the local Codex CLI, offers browser
  sign-in, and lists your account's models and reasoning levels. Rewriting and
  JARVIS planning use your Codex access and limits; no OpenAI API key is required.
- **Your own API key**: Anthropic, OpenAI, or **OpenRouter** (any model).

Verba is strictly bring-your-own-AI: there is no company-hosted "included" AI
and Verba never makes a billed API call on your behalf. Keys live in the macOS
Keychain. Context mode and JARVIS use the same backend you selected, never a
stray API key.

The stable 0.9.111 Codex backend uses ephemeral text-only `codex app-server` sessions; the private 0.9.112 candidate adds image input. Verba
keeps control of its action confirmations. The
ChatGPT sign-in is separate from your other Codex clients; authentication remains
managed by Codex in Verba's own local profile. Audio transcription still uses its independently selected
engine. Screen images are not sent through this backend. Setup, verification
commands and limitations: [Codex backend](docs/codex-backend.md).

## Other

- **15 languages** — the whole UI translates; pick your language.
- **Voice notes & to-dos**, a **task glance** (⌥Fn), **gamification**
  (100 levels), and a synced **History**.
- **Shortcuts** are all rebindable in **Settings ▸ Shortcuts**.

## Build

```sh
swift build -c release      # or ./bundle.sh to assemble Verba.app
# release.sh prepares a signed, notarized candidate and Sparkle appcast; no publication
```

Requires macOS 14+, Swift 6 (Xcode 26). Local transcription downloads its model
on first use, then runs fully offline.

## Repo layout

- `Sources/Verba/` — the macOS app (SwiftUI / SwiftPM).
- `Localizations/` — `<lang>.lproj` strings for the 15 languages.
- `website/` — the Next.js site (verba.run), a static export for Cloudflare Pages.
- `bundle.sh` / `sign-and-notarize.sh` / `release.sh` — build a signed release candidate.
- [Release procedure](docs/CI-SETUP.md): native acceptance before promotion of the exact tested DMG.

## Permissions

- **Microphone** — to record you.
- **Accessibility** — to auto-paste (⌘V) into other apps; without it, Verba
  copies to the clipboard.

---

## License

MIT. See [LICENSE](LICENSE).
