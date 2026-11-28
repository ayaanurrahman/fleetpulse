/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@fleetpulse/shared', 'maplibre-gl'],
};

export default nextConfig;
