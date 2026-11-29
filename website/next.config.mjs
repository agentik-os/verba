/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  // Fully static site, served by Cloudflare Pages. (The www → apex redirect lives in Cloudflare.)
  output: "export",
  images: { unoptimized: true },
};
export default nextConfig;
