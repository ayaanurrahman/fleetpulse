/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@fleetpulse/shared', 'maplibre-gl'],
  eslint: { ignoreDuringBuilds: true },
};

export default nextConfig;
