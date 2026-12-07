# PLIMSOLL project site

Static site for GitHub Pages. No build step.

1. Copy `index.html` and the `assets/` folder into the `docs/` folder of the repo (or the repo root).
2. On GitHub: Settings → Pages → Source: "Deploy from a branch" → branch `main`, folder `/docs` (or `/ (root)`).
3. The site appears at https://anay-a-joshi.github.io/anti-procyclical-margin/

Tabs are linkable: `#overview`, `#system`, `#math`, `#research`, `#slides`, `#demo`, `#report`, `#code`.
Every chart number is embedded from the research model's results (research/results/*.csv).
`index.template.html` is the same page with a `__DATA__` placeholder, for regenerating it after new results.
