# PLIMSOLL Dashboard

Next.js 15 + TypeScript + viem. A static site with 4 tabs: **Borrow** (connect MetaMask, mint test tokens, open and close a repo with a live haircut quote), **Risk Monitor** (every repo in both vaults), **Oracle Watch** (the 3 sources, median, breaker, haircut breakdown) and **Side by Side** (the oracle-attack result).

## Run
```bash
npm install
npm run sync                     # copies ABIs, deployments and demo runs into public/
npm run dev                      # http://localhost:3000/?network=local  (Sepolia is the default)
```

## Publish to GitHub Pages
```bash
NEXT_PUBLIC_BASE_PATH=/anti-procyclical-margin/app npm run build
rm -rf ../docs/app && cp -r out ../docs/app
```
Live at https://anay-a-joshi.github.io/anti-procyclical-margin/app/

### Thank You!
