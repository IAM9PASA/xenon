# Xenon docs site

English at `/`, Thai at `/th/`. Every page exists in both: change one, change the other.

```
npm ci
npm run dev      # live preview
npm run build    # what CI runs; fails on dead links
```

`.github/workflows/docs.yml` builds on every push that touches `website/` and publishes `main` to GitHub Pages.
The repo needs **Settings → Pages → Source: GitHub Actions** once.
