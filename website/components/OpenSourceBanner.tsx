// Site-wide notice for the open-source release.
export default function OpenSourceBanner() {
  return (
    <div className="relative z-50 border-b border-[var(--border)] bg-[var(--tint)] px-4 py-2 text-center text-[13px] muted">
      Verba is now free and open source.{" "}
      <a href="https://github.com/agentik-os/verba" className="font-medium text-[var(--fg)] underline underline-offset-2">
        View it on GitHub
      </a>
      . JARVIS Action mode and connected apps are being rebuilt to run on your own keys.
    </div>
  );
}
