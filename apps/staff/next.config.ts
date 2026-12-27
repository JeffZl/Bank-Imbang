import type { NextConfig } from "next";
import createNextIntlPlugin from "next-intl/plugin";

const isDevelopment = process.env.NODE_ENV === "development";

const nextConfig: NextConfig = {
  devIndicators: { position: "bottom-right" },
  // Files named *.dev.tsx become routes only in development, so the preview
  // page is never part of a production build.
  pageExtensions: isDevelopment ? ["tsx", "ts", "dev.tsx"] : ["tsx", "ts"],
  turbopack: {
    rules: {
      "*.css": { loaders: ["@tailwindcss/turbopack"], as: "*.css" },
    },
  },
};

export default createNextIntlPlugin("./i18n/request.ts")(nextConfig);
