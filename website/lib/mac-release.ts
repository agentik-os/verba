const repository = "agentik-os/Verba-releases";

export const macDownloadURL = `https://github.com/${repository}/releases/latest/download/Verba.dmg`;

/** Match the download's latest pointer; a failed lookup must never invent a version. */
export async function macReleaseLabel(): Promise<string> {
  try {
    const response = await fetch(`https://api.github.com/repos/${repository}/releases/latest`, {
      headers: { Accept: "application/vnd.github+json" },
      next: { revalidate: 300 },
      signal: AbortSignal.timeout(4000),
    });
    if (!response.ok) return "Latest stable";
    const release = await response.json();
    const version = typeof release.tag_name === "string" ? release.tag_name.replace(/^v/, "") : "";
    if (release.draft || release.prerelease || !/^\d+\.\d+\.\d+$/.test(version)) return "Latest stable";
    return `Stable · ${version}`;
  } catch {
    return "Latest stable";
  }
}
