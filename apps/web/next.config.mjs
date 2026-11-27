/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@fleetpulse/shared'],
  // Repo-level `eslint .` already covers linting; don't re-lint on build.
  eslint: { ignoreDuringBuilds: true },
};

export default nextConfig;
