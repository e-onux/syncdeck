# Claude Design prompt: SyncDeck website refresh

Paste everything below the line into a new Claude Design project. Attach
`html/syncdeck-site-tr.html` (or the `en` file) and the PNGs in `screenshots/`.

---

Redesign pass on the SyncDeck product site, live at
https://sidrelabs.com/syncdeck/ (Turkish is the default, English at `/syncdeck/en/`).

**What SyncDeck is.** A calm desktop app for rclone by Sidre Labs: sync any
local folder with any cloud without mounting a drive. Profiles hold source,
destination and mode, and run quietly at login or on a schedule. It ships for
macOS, Windows and Linux, open source on GitHub, with the rclone engine bundled.

**The goal of this pass.** Announce that the phone apps are coming:
iPhone and iPad (iOS 17+) and Android, both "coming soon". The iPhone app
already works in testing; Android is in development. Nothing is downloadable
for mobile yet, so there are no store badges and no dates.

**What the iPhone app does** (use for the mobile section, do not invent more):
- Free up space: uploads photos and videos to the cloud, checks every file
  against its cloud copy, and only offers verified items for removal from the
  phone. iOS still asks the person to confirm.
- Sync any folder from the Files app, iCloud Drive or a USB drive, including
  subfolders.
- No terminal: clouds are listed by name, OAuth sign-in is one tap, errors are
  explained in plain language.
- Same engine as desktop, so the same profiles, clouds and modes.
- Tabs in the app: Profiles, Clients, Settings. The empty state offers two
  buttons: "Free up space" and "Sync a folder" (see
  `screenshots/iphone-profiles-empty-tr.png`).

**Attached.**
- `html/syncdeck-site-tr.html`, `html/syncdeck-site-en.html`: the current page
  as one self-contained file each (fonts embedded). This is the starting point.
- `screenshots/before-*.png`: the site before this update.
- `screenshots/after-*.png`: the site after a first code pass, which added a
  "New: iPhone and Android apps coming soon" pill in the hero, a Mobile section
  with a phone mock, and five operation cards (mirror, copy, two-way, move,
  verify) instead of two.
- `screenshots/iphone-profiles-empty-tr.png`: a real iPhone app screen.

**Please design.**
1. The hero: keep the rotating word headline, decide how strongly the mobile
   announcement should show (pill, secondary line, or a phone next to the
   desktop window mock).
2. The Mobile section: a better phone mock that matches the real app screen,
   the three points above, and the iOS and Android "coming soon" cards. Optional:
   an email "notify me" field, but only as a visual idea (there is no backend).
3. The five operation cards so five reads well on desktop and mobile
   (the current 3 + 2 grid leaves a gap).
4. Mobile breakpoints at 390 px wide for every section.

**Keep.**
- The Sidre Labs design system: deep teal black canvas `oklch(0.17 0.018 172)`, mint
  accent `#5fd6b6`, brand teal `#1c4742`, oblique uppercase Archivo display
  headings, JetBrains Mono uppercase labels, square cards with thin mint lines,
  the dot field background, the three chevron logo.
- Speed-first build: one static HTML page per language with inlined CSS and a
  tiny bit of JS. No frameworks, no images heavier than inline SVG, no web
  fonts beyond Archivo and JetBrains Mono.
- Nine languages (tr, en, de, es, nl, ru, zh, ja, ar, with Arabic RTL), so
  avoid layouts that only work with short English words. Turkish uppercase
  turns "i" into "İ": brand names (iOS, iPhone, Windows, GitHub) must keep
  their own casing.
- Honest copy: no numbers, rankings or comparisons that are not measured.
  "70+ cloud backends" is the only figure on the page today.
- Never use long dashes (em dash) in any copy.

**Deliver** an HTML prototype of the full page, desktop and mobile.
