# Website design inputs

Material for iterating on the SyncDeck site (`website/`) in Claude Design.

| Path | What it is |
|---|---|
| [`PROMPT.md`](PROMPT.md) | The prompt to paste into a new Claude Design project |
| `html/syncdeck-site-tr.html`, `html/syncdeck-site-en.html` | The built page as a single file each, fonts embedded as data URIs, opens offline |
| `screenshots/before-*.png` | sidrelabs.com/syncdeck as it was live before the mobile update (version 0.3.3) |
| `screenshots/after-*.png` | The page after the mobile "coming soon" update (version 0.3.6) |
| `screenshots/iphone-profiles-empty-tr.png` | A real screen from the iPhone app |

Desktop shots are 1440 px wide, mobile shots are 390 px at 2x. All are full page.

## Regenerating

The HTML files come from `website/dist` after `BASE_PATH=/ npm run build`, with
the `/fonts/*.woff2` URLs swapped for base64 data URIs and the font preload
tags removed. Screenshots are taken with Playwright against a local
`npx serve website/dist`, scrolled once so the reveal animations finish.

When a Claude Design handoff comes back, keep its bundle next to these files
(as `docs/designs/splash/` does) and implement it in `website/src/`.
