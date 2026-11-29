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
   agent understands it however you phrase it, plans the steps, asks a quick
   question when something's ambiguous or missing, and acts — on your Mac and on
   your connected apps — always after your confirmation.

## Free and open source

Verba is free and open source under the MIT license. Every feature is included for everyone:
raw dictation, every AI mode, Notes, Tasks and custom modes. There is no account, no Verba
server and no telemetry. You bring the AI (see [AI backend](#ai-backend-byok)).

**JARVIS Action mode and connected apps are not in the open-source build yet.** They relied on
a hosted relay that held a shared Composio key. They are being rebuilt so each user plugs in
their own Composio key, with no server in between. Until then, Action mode shows a clear message
and the Connected apps page is hidden.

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

## JARVIS & connected apps

> Not in the open-source build yet; see [Free and open source](#free-and-open-source).


- Search the catalog in **Library ▸ Connected apps**, filter by category, and connect a supported account. The audit observed 989 catalog entries; a listing or Connected badge is not proof that its OAuth and actions work end to end.
- **Adaptive connect** — OAuth apps open a secure browser sign-in; the many
  API-key apps open a small in-app form asking for exactly the keys they need.
- **Tap any app** to see all its actions, each with example phrases you can say
  to JARVIS.
- **Multi-step + clarify + fill-in** — JARVIS reads context (read-only), asks
  when unsure, shows editable fields for missing details, and proposes a smart
  **post-action follow-up** ("Invite people to the event?").
- **Local, model-free action retrieval** (BM25) surfaces the right action fast —
  no embeddings, no extra tokens.
- Your connection keys stay on Verba's servers, never on your Mac.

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

JARVIS reads your calendar, then shows the exact event (title, time, invitees)
on a confirmation card. Nothing lands in your calendar until you confirm.

**Connect apps**: **Settings ▸ Connected apps**, search the catalog, connect in
one tap. OAuth apps open a browser sign-in; API-key apps show a small form
asking for exactly the keys they need. Tap any connected app to see its actions
with example phrases you can say.

> "Send Marie a Slack message saying the onboarding review moved to Thursday."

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
keeps control of its existing connected apps and action confirmations. The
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
