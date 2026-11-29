import type { Metadata } from "next";
import Link from "next/link";
import SiteNav from "@/components/SiteNav";
import SiteFooter from "@/components/SiteFooter";
import { macDownloadURL, macReleaseLabel } from "@/lib/mac-release";

export const metadata: Metadata = {
  title: "Download Verba for Mac, Windows and Linux",
  description: "Download the signed macOS app or the first Windows and Linux preview of Verba. Local voice dictation and AI rewriting with your own account.",
  alternates: { canonical: "/download" },
};
const desktopVersion = "0.9.111-beta.1";
const release = `https://github.com/agentik-os/Verba-releases/releases/download/desktop-v${desktopVersion}`;
export default async function Download() {
  const downloads = [
  { name: "macOS", label: await macReleaseLabel(), requirements: "Apple Silicon · macOS 14 or later", description: "The full native Verba app, with local dictation, Codex rewriting, Notes, Tasks and JARVIS.", links: [{name: "Download for Mac", href: macDownloadURL}], note: "Signed with Developer ID and notarized by Apple. Existing installations update through Sparkle." },
  { name: "Windows", label: `Preview · ${desktopVersion}`, requirements: "Windows 10 or later · x64", description: "The first Windows release: local dictation, text history, Codex or OpenAI rewriting, and your Verba Pro account.", links: [{name: "Download for Windows", href: `${release}/Verba-Windows-${desktopVersion}-Setup.exe`}], note: "Unsigned preview installer. Windows may display a security warning. Native Windows workflows have not yet been verified." },
  { name: "Linux", label: `Preview · ${desktopVersion}`, requirements: "x64 · Ubuntu 22.04 or compatible", description: "Local dictation and AI rewriting, with a recording shortcut, tray controls and text history on your device.", links: [{name: "Download AppImage", href: `${release}/Verba-Linux-${desktopVersion}-x86_64.AppImage`}, {name: "Debian package", href: `${release}/Verba-Linux-${desktopVersion}-amd64.deb`}], note: "Shortcut support depends on your desktop and Wayland portal. Native Linux workflows have not yet been verified." },
];

  return <main className="relative mx-auto max-w-6xl px-6">
    <SiteNav />
    <section className="pb-12 pt-20 text-center">
      <p className="mono-meta">Choose your platform</p>
      <h1 className="mt-5 text-4xl font-semibold tracking-tight sm:text-5xl">Bring your voice to your desktop.</h1>
      <p className="mx-auto mt-6 max-w-2xl text-lg muted">The native Mac app is available now. Windows and Linux start with a focused preview for dictation and rewriting.</p>
    </section>
    <section aria-label="Downloads" className="grid grid-cols-1 gap-4 lg:grid-cols-3 lg:gap-y-0">
      {downloads.map(platform=><article key={platform.name} className="card r-card flex min-w-0 flex-col p-7 lg:row-span-6 lg:grid lg:grid-rows-subgrid">
        <p className="mono-meta">{platform.label}</p>
        <h2 className="mt-4 text-2xl font-semibold">{platform.name}</h2>
        <p className="mt-2 text-xs muted">{platform.requirements}</p>
        <p className="mb-7 mt-5 text-sm leading-relaxed muted">{platform.description}</p>
        <div className="flex flex-col gap-2">{platform.links.map((link,i)=><a key={link.href} href={link.href} className={`${i===0?"btn-primary":"btn-ghost"} px-4 py-3 text-center text-sm`}>{link.name}</a>)}</div>
        <p className="mt-5 text-xs leading-relaxed muted">{platform.note}</p>
      </article>)}
    </section>
    <section className="my-12 grid gap-4 md:grid-cols-2">
      <div className="card r-card p-7"><h2 className="text-lg font-semibold">Getting started on Windows or Linux</h2><ol className="mt-4 list-decimal space-y-3 pl-5 text-sm leading-relaxed muted"><li>Run the installer. On Linux, install the Debian package or allow the AppImage to run as a program in its file properties.</li><li>Download Verba’s local speech model in Settings, about 148 MB, and allow microphone access.</li><li>Use Start recording or Ctrl+Shift+Space. Stop when finished, then paste the copied text with Ctrl+V.</li><li>For rewriting, install the <a className="underline" href="https://developers.openai.com/codex/cli">official Codex CLI</a> and connect ChatGPT in Settings, or add your own OpenAI API key.</li><li>Sign in to Verba to restore Pro. Raw dictation stays free.</li></ol></div>
      <div className="card r-card p-7"><h2 className="text-lg font-semibold">What the preview includes</h2><p className="mt-4 text-sm leading-relaxed muted">Windows and Linux include Raw, Polish, Translate and Prompt modes, local history, copy and export. Your audio is transcribed locally. Codex and OpenAI rewriting send text to OpenAI using your account.</p><p className="mt-3 text-sm leading-relaxed muted">JARVIS, connected apps, cloud sync, widgets, automatic paste and background updates are not in this preview. Download and install a newer package here to update. The Windows/Linux preview does not change the Mac update channel.</p><a className="mt-4 inline-block text-sm underline" href={`${release}/SHA256SUMS.txt`}>Download checksums</a></div>
    </section>
    <p className="mb-12 text-center text-sm muted">Already on Mac? Use Verba’s menu bar → Check for Updates. <Link className="underline" href="/docs#updates">Update instructions</Link></p>
    <SiteFooter />
  </main>;
}
