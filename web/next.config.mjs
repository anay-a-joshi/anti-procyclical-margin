// So, a static export, so the dashboard can live on GitHub Pages next to the project site
const basePath = process.env.NEXT_PUBLIC_BASE_PATH ?? "/anti-procyclical-margin/app";
export default {
  output: "export",
  basePath,
  assetPrefix: basePath,
  trailingSlash: true,
  images: { unoptimized: true },
  env: { NEXT_PUBLIC_BASE_PATH: basePath },
};
