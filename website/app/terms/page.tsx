import type { Metadata } from "next";
import LegalDoc from "@/components/LegalDoc";

export const metadata: Metadata = {
  title: "Terms of Service, Verba",
  description:
    "The Terms of Service for Verba, the free and open-source macOS dictation app: MIT license, your own AI provider, acceptable use.",
  alternates: { canonical: "/terms" },
};

const MD = `## Verba Terms of Service

**Effective date:** November 29, 2026

These terms cover the Verba macOS app and the verba.run website, provided by Dafnck Studio (Entreprise Individuelle), Paris, France, under the Agentik {OS} brand.

## 1. License

Verba is free and open source under the **MIT license** (https://github.com/agentik-os/verba/blob/main/LICENSE). You may use, copy, modify and distribute it under that license. There is no account, no subscription and no payment.

## 2. Your AI provider

AI features run on the provider you connect: your Claude or ChatGPT plan, your own API key, or a local model. Your use of those services is governed by their terms and billing, not ours. Verba never makes a billed call on a company key.

## 3. Acceptable use

Do not use Verba to break the law or the terms of the services you connect to. You are responsible for what you dictate, for the text Verba inserts, and for any action you confirm.

## 4. Disclaimer and liability

Verba is provided "as is", without warranty of any kind, as stated in the MIT license. To the fullest extent permitted by law, we are not liable for indirect or consequential damages arising from its use. Nothing in these terms limits rights you have under mandatory French or EU consumer law.

## 5. Changes and contact

We may update these terms; changes are dated above and visible in the public repository. Questions: **hello@agentik-os.com**.`;

export default function Page() {
  return <LegalDoc title="Terms of Service" md={MD} />;
}
