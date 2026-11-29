import type { Metadata } from "next";
import LegalDoc from "@/components/LegalDoc";

export const metadata: Metadata = {
  title: "Privacy Policy, Verba",
  description:
    "How the open-source Verba handles your data: no account, no Verba server, audio on-device by default, and AI only through the provider you choose.",
  alternates: { canonical: "/privacy" },
};

const MD = `## Verba Privacy Policy

**Effective date:** November 29, 2026

Verba is a free and open-source macOS dictation app, a product of Agentik {OS}, operated by Dafnck Studio (Entreprise Individuelle), founded by Gareth Simono and registered in France ("we", "us", "Verba"). The source code is public at https://github.com/agentik-os/verba, so every statement below can be checked.

We do not sell your personal information, and we do not use your voice, transcripts, or content to train AI models.

## 1. Summary

- **There is no Verba account and no Verba server.** The open-source app does not send your data to us.
- **Your audio stays on your Mac by default.** With on-device transcription (WhisperKit or Parakeet), your microphone audio is turned into text locally.
- **AI rewriting runs on the AI you choose:** your Claude plan through Claude Code, your ChatGPT plan through Codex, your own API key (Anthropic, OpenAI, OpenRouter), or a fully local model. Text goes only to the provider you pick, under its own privacy policy.
- **Transcripts, notes, tasks and settings are stored locally** on your Mac.

## 2. What leaves your device, and when

- **Only what you send to your own AI provider.** When you use AI rewriting with a hosted model, the transcript (and, for context modes, the screen text or image you allow) is sent directly from your Mac to that provider. Verba never uses a company key or a proxy of ours.
- **Software updates.** Verba checks GitHub Releases for new versions. GitHub sees a standard request from your Mac.
- **Nothing else.** No analytics, no crash reporting, no telemetry.

## 3. The website

verba.run is a static site hosted on Cloudflare Pages. It has no sign-in, no analytics and no advertising tags. Cloudflare processes standard request data (such as IP address) to serve the pages, under its own privacy policy.

## 4. Your rights and contact

Because we do not hold your app data, most requests can be handled on your Mac directly: deleting Verba's data in its settings or removing the app removes your content. Under applicable law (including the GDPR, as we are established in France) you may still contact us about any privacy question.

- General / privacy questions: **hello@agentik-os.com**
- Data-protection requests: **studio@dafnck.com**

Data controller: Dafnck Studio (Entreprise Individuelle), Gareth Simono, Paris, France.`;

export default function Page() {
  return <LegalDoc title="Privacy Policy" md={MD} />;
}
