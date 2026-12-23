# News Reader

**News** is a calm, local-first RSS reader for phone and desktop: every new post gets one decision – *read now*, *later* or *not interested*. No account, no algorithm; reading data stays on the device, and paired devices sync end-to-end encrypted. Open it at [news-reader.app/app](https://news-reader.app/app/). MIT, white-label.

This README describes the app and how it is built. **Running your own server** (Collector, offline articles, sync – setup, configuration, API, security, white-label) is covered in the **[self-hosting wiki](https://github.com/kreativ-anders/news-reader/wiki)**, checked out here as the `wiki/` submodule.

```
app/            PWA – plain ES modules, IndexedDB, service worker (no build step)
api/index.php   front controller → /api/collect · /api/article · /api/sync
src/            resolver, parsers, http (SSRF-safe fetch), cache, readable, sync, ratelimit, gc, rules
var/            cache/ · sync/ · rate/ – written by PHP, never served
index.html …    project site (+ generated de/ fr/ it/ es/), docs/api/, i18n/
gherkin/        behaviour spec – descriptive features + executable/ (run by the tests), never served
wiki/           self-hosting guide = the GitHub wiki (submodule), checked by the tests
```

## App (`app/`)

Item flow: *Inbox* → *Read now* (opens the original in a new tab and files it under *Done*, undo toast) · *Later* · *Not interested*. *Read again* in *Done* opens the post again; it stays *done*. There is no *Read now* view: items in the legacy state `reading` (older devices may still sync it) are listed under *Later*, and `#reading` opens *Later*. *Later* → *Mark all done* (respects the feed filter). *Done* links to the *Not interested* list, where a post can go back to the inbox. *Clear list* in *Done* hides posts (`h:1`) but keeps them *done*, so the feed's read rate stays correct.

**First run** – the empty inbox explains the three decisions, links to *Add your first feed* (focuses the address field), OPML import and pairing. On touch screens a one-time toast explains swiping (`localStorage` `news.tip.swipe`).

**Backup reminder** – on a device that is not paired, one dialog suggests an OPML export once the last export (or the first start) is 120 days old and the followed feeds changed since (addresses and folders, not titles; `feedSig`/`backupDue` in `feeds.js`). *Later* waits 30 days, any export starts anew (`kv` `backup` = `{ at, sig, snooze }`), *Settings → On this device* switches it off (`news.backupReminder`). Nothing is sent.

**List**
- Posts grouped by day, newest first (sticky header with count; *Inbox* by publication date, the other views by last change); 150 per page with *Show more*.
- Card actions appear on hover, focus and keyboard selection; always visible on touch, in forced colours / *more contrast* and with *Settings → Card actions → Always* (`news.acts`). The main action keeps its label.
- Teasers are clamped to two lines; a chevron (and a click on the teaser) expands them when text is cut off.
- Images a feed repeats on several posts (logos, placeholders) are hidden. Saved offline copies show the reading time.
- *Layout*: comfortable or compact (headlines only), per device (`news.density`, key `v`).

**Accessibility**
- DOM order title → meta → teaser → actions; the card is named by its title and described by its meta line; actions carry `aria-keyshortcuts`.
- `j`/`k` move the real focus; after an action focus goes to the card that takes the place. Redraws keep the focused control (or fall back to the view heading); background redraws never touch Feeds/Settings while you type.
- View changes focus the view heading, set the page title and add a history entry (Back works).
- Single-key shortcuts can be switched off (*Settings → Keyboard shortcuts*, `news.keys`); `Ctrl/⌘ K` always works.
- The undo toast stays 10 s, pauses on hover/focus; `u` undoes until the next action. It sits in the flow below the view (sticky at the bottom, its slot always reserved): while scrolling it floats over the list, at the end of a list it stays below *Clear all* / *Show more* instead of covering them.
- The offline reader makes the page behind it `inert`.

**Sources** (sidebar on desktop, drawer on narrow screens)
- Folders and feeds of the current view with counts; feeds with nothing in the view fold behind *+ n more*; hidden with a single feed. Filter = one feed or one folder.
- Filtered Inbox: at the end of the list *Up next* names the next source with new posts (order of the Sources list – folders by name, then feeds without folder; a feed filter walks feeds; wraps around). Clearing a filtered Inbox shows *Nothing new left in …* with the rest of the Inbox, focus on *Next* (Enter moves on, no automatic switch) and *Show whole Inbox*; *Inbox zero* only when nothing is left anywhere.
- Narrow screens: the bottom bar starts with *Sources* (highlighted while a filter is on). It opens a modal drawer (`<dialog>`, Esc/backdrop close) with *All feeds* plus the same tree and counts for the current view (from Feeds/Settings: the inbox); focus starts on the current filter.
- Favicon: Collector `source.icon`, else `/favicon.ico` of `source.siteUrl`, else a monogram. Feed titles drop platform wording (*Stories by X on Medium* → *X*). Names are sorted with the app language's collation.
- Folders: *Feeds* → folder button (free text, existing folders suggested); synced as `g` in the feed record; OPML import reads the enclosing outline, export nests by folder.
- Feed context (filtered to one feed, also in *Feeds*): posts per week (last 28 days; below one a week and nothing for 30 days: date of the last post) and read rate (*later/read now/done* vs. *not interested*, decisions of the last 30 days – *not interested* is pruned after that –, from 5 decisions on), folder / rename / unfollow. Filtered to a folder: the same summed over its feeds. The *Feeds* header shows posts per week over all feeds, *Later* the reading time of its offline copies (220 words a minute). Everything is computed on the device from data it already has.

**Feeds**
- Adding: address field (`https://` optional), Web Share Target (installed app on Android), bookmarklet (`?add=<url>`), OPML import/export. A page and its feed resolve to the same feed – following both is refused.
- OPML import adds feeds even when the server is busy or unreachable; the next refresh fills them.
- A source that turns the server away is fetched from the device itself ([Collector](https://github.com/kreativ-anders/news-reader/wiki/Collector-API) step 6, `client`); the pill says *from your device*. Nothing changes in the sync data – each device does this on its own.
- The app fetches at most 4 feeds at once (`NR_UPSTREAM_PER_CLIENT`), and new posts show up while the others are still loading (one redraw per `PAINT_MS` = 600 ms at most). A feed answered with `BUSY` / `RATE_LIMITED` is fetched again automatically after `Retry-After` (doubling on repeats, at most 15 min; `retry`/`tries` in `fetchState`); *Refresh* skips it until then and says so.
- The Collector strategy is shown in plain words (*feed*, *sitemap*, *from the page*); the technical name is in the tooltip. Server errors are shown as friendly text in the app language (raw message in the tooltip).

**Refresh and sync timers** – opening the app (start or return, `OPEN_REFRESH_MS`: at most every 15 min) refreshes feeds like *Refresh*, without a toast, but only those whose last fetch is older than a quarter of their usual gap between posts (posts per week of the last 28 days; at least 15 min, at most 3 h – `openWait()` in `feeds.js`; nothing in the UI, the feed list shows each feed's last check): the header shows *Looking for new posts…* under the logo with a progress line, then the number of new posts for 4 s (within 15 min it only says when it last checked). Retries after `BUSY` / `RATE_LIMITED` skip feeds whose server copy cannot have changed yet (`meta.nextRefreshAfter`); *Refresh* / `r` forces all and reports the number of new posts in a toast. After a manual refresh the buttons pause for 60 s (`COOLDOWN_MS`, per feed for the feed list's *Refresh*; `aria-disabled`, a click explains the wait; after opening the app only if it fetched something) – the Collector ignores `refresh=1` for copies younger than 15 min anyway. Sync runs every 5 min while visible and 20 s after a local change (immediately when the tab is hidden or closed).

**App icon number** – the installed app shows the Inbox count on its icon (Badging API; *Settings → App icon*, `news.badge`, default on). Safari/iOS show it only with notification permission – a hint with an *Allow* button asks on click, News never sends notifications. Chromium additionally registers Periodic Background Sync (`badge`, `minInterval` 12 h, the browser may run it less often): `sw.js` reads `kv` (`lastRefresh`, `fetchState`, `server`, `badge`), skips the run within 30 min of a refresh, asks `/api/collect` without `refresh=1` for one feed at a time (only feeds whose copy may have changed and not waiting for a retry), stops at the first 429/503 or network error and sets the badge to the stored Inbox count plus posts newer than `lastRefresh` this device has not seen. It stores nothing; the app refreshes normally on its next start.

**Search and go to** (`/`, Ctrl/Cmd+K, search button): views, folders and feeds; with a query also every known post – title matches first, then newest. Picking a post jumps to its view and selects it.

**Storage**
- IndexedDB `news`: `records` (feeds, items, devices – synced), `outbox` (unsynced changes; none without a vault), `entries` (per device), `articles` (offline copies), `kv` (`vaultKey`, `deviceId`, `deviceKey`, `server`, `etag`, `lastSync`, `syncSize`, `carryAt`, `carrySent`, `lastRefresh`, `swipe`, `fetchState`, `pubPins`, `revoked`, `lastMaintain`, `badge`, `backup`).
- `localStorage`: `nr.lang`, `nr.theme` (shared with the site), `news.density`, `news.acts`, `news.keys`, `news.badge`, `news.feedNav`, `news.folders.closed`, `news.tip.swipe`, `news.backupReminder`.

**Retention**
- A new subscription shows the last 14 days, at least the 3 newest posts. For feeds followed longer than 30 days the inbox starts at most 30 days back.
- Entries you never sorted are removed once they left the feed and are older than 30 days.
- Offline copies of done/dismissed items are dropped after 1 day.
- Pruning (once a day, also without sync): dismissed and untouched items after 30 days; done items, unfollowed feeds and device records after 180 days; *Later* (incl. legacy `reading`) never.

**Offline** – the service worker caches the app shell (never `/api/`, also when the app is served at the server root); changes are queued until the server is reachable. Posts moved to *Later* are saved once via `/api/article`; offline they open in a full-screen reader (scrolled to the end → *Done*).

**Input** – swipe (default right = *Later*, left = *Not interested*; configurable), keys `j`/`k`, `↓`/`↑` (once a card is selected), `o`/`Enter`, `l`, `x`, `d`, `u`, `r`, `1`–`4` (Inbox, Later, Done, Feeds), `/`, Ctrl/⌘ K, `v`, `Esc`, `?` (overview).

## Native app (`flutter/`)

A first, slim Flutter app for iOS and Android (issue #3), one Flutter project – desktop targets can be added to it later with `flutter create --platforms=macos,windows,linux .`. It is not served: the example configs and `tests/support/router.php` answer `/flutter` with 404.

- `lib/core/` – pure Dart, no Flutter imports: `feed_id.dart` (bit-identical port of `normalizeUrl`, `feedId`, `cleanTitle` from `app/js/feeds.js`), `records.dart` (the PWA's feed and item record shapes), `store.dart` (one JSON file per device, written atomically), `collector.dart` (`/api/collect` over `dart:io`), `reader.dart` (Inbox, Later, Done rules of `app/js/app.js`, OPML import incl. *busy server → add anyway*), `vault.dart` (sealing of `sync.js` byte for byte: HKDF-SHA256, AES-256-GCM, gzip with a size cap, ECDH P-256 key wrap; pinned vectors in `tests/fixtures/sync/vectors.json` are opened by both `tests/js/sync-vectors.test.mjs` and `flutter/test/vault_test.dart`, regenerated with `node tools/sync-vectors.mjs` + `NR_WRITE_VECTORS=1 flutter test test/vault_test.dart`), `sync_rules.dart` (`validRecord`, `prunable`, `slim`, `carried`, `syncFill`, `isIdleDevice` – run from the same executable features), `sync.dart` (the sync round of `sync.js`: join, leave, follow a forward, 412 retry, 413 shrink; no key rotation yet), `opml.dart` (`parseOpml` of `feeds.js`, reads only `outline` tags because the SDK has no XML parser; files over 2 MB are refused).
- `lib/ui/home.dart` – the PWA's layout with as few platform idioms as possible: top bar *News* · Search · sync status · Refresh · Settings, bottom bar Sources · Inbox · Later · Done · Feeds, Sources drawer (folder/feed filter with counts, `Reader.postsIn`/`perFeed`), search dialog like the palette (`Reader.search`). Every swipe is also a button.
- `lib/ui/mark.dart` – the logo (`.nr-mark`) drawn with a `CustomPainter`, so no SVG package. App icons come from `app/icons/news.svg`: iOS sizes without alpha (the stores refuse them otherwise), Android as an adaptive vector icon inside the 66 dp safe zone plus PNGs for API 24–25; `test/release_test.dart` checks sizes and that it is not Flutter's default icon.
- `lib/i18n.dart` – reads `assets/i18n/*.json`, a copy of `app/i18n/*.json` (`dart run tool/copy_i18n.dart`; a test fails while they differ).
- Packages: only the Flutter SDK and the Flutter team's own plugins (`path_provider`, `url_launcher`, `file_selector`, `flutter_localizations`) plus Google's `webcrypto` (BoringSSL via Dart native assets) for the sync encryption; no third-party SDKs, no analytics.
- Not yet: pairing in the screens (the sync core is there), OPML export, folders, offline copies, share sheet, background refresh.

`cd flutter && flutter test` runs the app's tests, including `gherkin/executable/feed_identity.feature` through a small Dart runner (`test/support/gherkin.dart`), so PWA and app compute the same feed ids. `flutter run` starts it on a simulator or device.

**Release:** Actions → *Mobile release* → patch, minor or major (`.github/workflows/mobile-release.yml`). After the Flutter checks it raises the version in `pubspec.yaml` and `lib/main.dart` plus the build number, tags `mobile-vX.Y.Z`, publishes a GitHub pre-release, starts the store uploads on the tag and opens the version PR.

**Store uploads:** `.github/workflows/mobile-store.yml` runs `flutter/fastlane/Fastfile` (`bundle exec fastlane ios beta` → TestFlight, `android beta` → Google Play internal testing). Going live for everyone stays a manual step in App Store Connect and the Play Console. Version and build number come only from `pubspec.yaml`; Flutter and Ruby versions are pinned in `flutter/.flutter-version` and `flutter/.ruby-version`, the gems in `flutter/Gemfile.lock` (Dependabot keeps pub, bundler and actions current). fastlane's usage reporting is off. Setup, once:

1. GitHub → Settings → Environments → **app-stores**: deployment rule *tags* `mobile-v*`, optionally yourself as required reviewer. All secrets below go into this environment, not into the repository.
2. **Android:** create an upload key (`keytool -genkeypair -keystore upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000`), keep it in your password manager, and enrol in Play App Signing. Secrets `ANDROID_UPLOAD_KEYSTORE_BASE64` (`base64 -i upload.jks`), `ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS`, `ANDROID_UPLOAD_KEY_PASSWORD`, and `PLAY_SERVICE_ACCOUNT_JSON` (a service account with release rights for this app only). The very first bundle has to be uploaded by hand in the Play Console; uploads stay drafts until the variable `PLAY_RELEASE_STATUS` is `completed`.
3. **iOS:** an App Store Connect API key with role *App Manager* → `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the .p8 contents); variable `APPLE_TEAM_ID`. Signing via fastlane match: a private, empty repository for the encrypted certificate; run `bundle exec fastlane match appstore` once locally (also to renew it yearly), then `MATCH_GIT_URL`, `MATCH_PASSWORD` and `MATCH_GIT_BASIC_AUTHORIZATION` (base64 of `user:token`, a fine-grained token with read access to that repository only). CI uses match read-only.

Without these secrets the workflow skips the platform with a notice. Locally, release builds without `NR_UPLOAD_KEYSTORE` are signed with the debug key (`flutter run --release`), and the Android lane refuses to upload them.

## Build and release

The generated language pages are committed. Re-run the build only after changing `index.html`, `feeds.html`, `tools/discover-feeds.json`, `privacy.html`, `imprint.html`, `thanks.html`, `404.html` or `i18n/*.json`, or to build for another domain ([self-hosting](https://github.com/kreativ-anders/news-reader/wiki/Installation#update)):

```
php tools/build-i18n.php --site=https://news-reader.app/
```

It writes the English text from `i18n/en.json` into the site pages, generates `<lang>/<page>`, refreshes `hreflang`, canonical, FAQ structured data and `sitemap.xml` (index/privacy/imprint per language + `app/` + `docs/api/`; `thanks.html` is `noindex`). `404.html` is the error page: absolute links into its language, no canonical, no sitemap entry. Links starting with `./` stay in the page's language, other relative links point to the root. CLI only. Never edit `de/ fr/ it/ es/` by hand.

The share images (1200×630) are committed too: `og-image.png` (English) and `og-image-<lang>.png`, one per language, with the hero headline and `meta.og_image_tagline`. The build points each page's `og:image` / `twitter:image` at its image. Re-render them after changing the headline, the tagline, the domain or `brand/news-icon.svg`, then run the build (uses the Playwright Chromium from the test tooling – `npm ci` and `npx playwright install chromium` first):

```
node tools/build-og-images.mjs --site=https://news-reader.app/
```

- After changing an inline `<script>` of a site page: recompute the CSP hashes in `nginx.conf.example` / `wharf.conf.example` (command in the config comment). After changing the inline script of `app/index.html`: update the hash in its `<meta>` CSP.
- After changing app files: bump `VERSION` in `app/js/app.js` **and** `app/sw.js` (the service worker caches the shell). Installed apps look for a new `sw.js` on every start and every return to the app (iOS only resumes a paused app); the new worker takes over at once and the app offers *Reload* (toast and Settings).
- After changing the cache entry format: bump `NR_CACHE_SCHEMA`.

## Site and i18n

`en`, `de`, `fr`, `it`, `es` – loader `app/js/i18n.js`, shared by site and app.

- Files: `i18n/<lang>.json` (site), `app/i18n/<lang>.json` (app). Nested keys; `en.json` is complete and the source of all text; other languages fall back to English per key.
- `{name}` placeholders (numbers are formatted for the language); plurals `key_one` / `key_other` via `Intl.PluralRules` when `n` is passed.
- Markup: `data-i18n="key"` (innerHTML), `data-i18n-attr="aria-label:key;title:key"`.
- Site: one static URL per language (`/` = `en`, `x-default`), no redirects – except `thanks.html` (Stripe return URL): saved choice → browser language, in the page script and in nginx (`Accept-Language` map; `?lang=en` = explicit English). Missing addresses get `404.html` in the language of the address (`/de/…`), else the first browser language (nginx `map $news_reader_404`, mirrored by `tests/support/router.php`); its language switch leads to `<lang>/404.html`. *Open News* on a language page carries that language into the app. App (`/app/`, one URL for all languages): saved choice (`localStorage` `nr.lang`) → browser languages → English.
- The site header shows all section links (second, scrollable row on narrow screens); animations stop by themselves and can be paused (footer).
- Site events (`track.js`, one delegated listener; values are fixed and language-neutral, never visitor input): *Open app*, *Self-host*, *GitHub*, *Support*, *API docs* `{position, lang}` · *Install app* `{position, way}` (`prompt` = the browser’s own dialog, else the steps shown: `ios`, `mac`, `android`, `chrome`) · *FAQ* `{question}` · *Collector strategy* `{strategy}` · *Language* `{from, to}` · *Theme* `{mode}` · *Animations* `{state}` · *Add feed* `{category}` (feeds.html, never which feed) · *Bookmark* `{way}` (`copy`, `drag`) · *Not found* (404 page, via `<body data-track-view>`).
- Discover feeds (`feeds.html`): the list lives in `tools/discover-feeds.json` and is rendered per language by the build: three feeds per topic, global sources for `en`, the sources of one country for the others (`de` Germany, `fr` France, `it` Italy, `es` Spain). A paid place is set with `"sponsored": true` and its last booked day `"until": "YYYY-MM-DD"`: the entry gets a visible "Ad" label, stands last in its topic, each topic allows one running ad, and from the day after `until` the build leaves it out (`tools/discover-render.php`). An expired ad fails `npm test` until it is removed and the pages are rebuilt; the check script below names ads that end within 30 days. Before changing it, run every address through a local Collector: `php tools/check-discover-feeds.php --api=http://127.0.0.1:8080/api/` (fails on errors, empty feeds and feeds whose newest post is older than 14 days).
- Voice: app and site user sections are friendly and plain (informal *du/tu*; French *vous*), no jargon; *Collector*/*Self-host* sections and this README are technical.
- New language: copy both `en.json` files to `xx.json`; add `xx` to `LANGS` in `app/js/i18n.js`, `LANGS`/`LOCALES` in `tools/build-i18n.php`, the inline list in `thanks.html`, the language map in `nginx.conf.example` / `wharf.conf.example` and `LANGS` in `tests/e2e/site.spec.mjs`; add an `<option>` to the site switcher; run the build.

## Development and tests

`.github/workflows/ci.yml` runs on every push and pull request – fully offline: `tests/fixtures/` plays "the internet" (feeds, sitemaps, article pages, redirects, errors); the API runs in a throw-away copy of the repo (`tests/support/servers.mjs`), so the working tree, `var/` and real vaults are never touched. Actions are pinned to commit SHAs; `.github/dependabot.yml` proposes updates for them and the npm test tooling weekly.

| Suite | Command | Covers |
|---|---|---|
| PHP unit + rules | `npm run test:php` | parsers, SSRF checks, URL helpers, sanitizer, article extraction, sync helpers, DoS limits; every platform rule's `examples` |
| API | `npm run test:api` | `/api/collect` (all strategies, errors, cache, 304), `/api/article`, `/api/sync` protocol (executable feature), rate limits, fetch slots, SSRF with production config, blocked paths |
| JS | `npm run test:js` | syntax, executable features (`feedId()` stability, record validation, pruning, URL guard), OPML, translations, service-worker shell, manifests, Gherkin ↔ code/tests links |
| Docs | part of `npm run test:js` | the `wiki/` submodule names every `NR_*` setting and every server error code, its links resolve, and links into it from README, site, API docs and `llms.txt` point to existing pages |
| nginx | part of `npm run test:api` | the three example configs under a real nginx (skipped without one): localized 404 page, blocked paths |
| E2E | `npm run test:e2e` | Playwright/Chromium desktop + mobile: every view and language, onboarding, item flow, keyboard, swipe, OPML, share target, two-device sync incl. hardening, offline reader, service worker, site pages – any JS exception, `console.error` or error inside the service worker fails |
| Coverage | `npm run coverage` | runs the suites above with coverage and reports it per file (JS: unit + E2E via V8; PHP: unit + API + E2E via pcov, CI only without a local pcov) |

**Coverage** – the CI job `Coverage` merges what the other jobs collected (`tests/support/coverage.mjs`) and fails a PR when a changed code line in `app/js/`, `app/sw.js`, `src/` or `api/` is run by no test, or when line coverage drops more than 0.5 points below `tests/coverage-baseline.json`. The baseline only moves up: `node tests/support/coverage.mjs var/coverage --update-baseline` after `npm run coverage`. The report is in the job summary of each PR.

**Native app** – `cd flutter && flutter analyze && flutter test` (Flutter stable); its tests link to features with `// Gherkin:` like the others.

**Behaviour spec** – `gherkin/` describes what the app, the API and the site do as Gherkin scenarios; `gherkin/README.md` is the index. Features in `gherkin/executable/` run step by step in `npm run test:js` / `test:api` through a small dependency-free runner (`tests/support/gherkin.mjs`, `*.bdd.test.mjs`). `tests/js/gherkin.test.mjs` fails when a feature names a missing file, a test marker (`// Gherkin: gherkin/<x>.feature`) points nowhere, a feature has no covering test, a module is in no feature's `# Source:`, or the index is out of date.

CI runs on PHP 8.5 (the minimum), treats deprecations in the lint as errors, adds one run without ext-curl and fails if the site pages, `de/ fr/ it/ es/`, the canonicals of `app/` and `docs/api/` or `sitemap.xml` were not regenerated. Local: PHP 8.5+, Node 22+, `git submodule update --init && npm ci && npx playwright install chromium && npm test`. Known bugs are added as `{ todo: true }` tests (reported, not failing).

## Contributing

Keep the suites green, add a test for every fix, keep `gherkin/` in line with the behaviour, regenerate the language pages when site texts change, keep `README.md`, the wiki, `docs/api/`, `llms.txt` and the site texts in line with the code. Conventions for code and texts: [`CLAUDE.md`](CLAUDE.md).

**Wiki changes** (server settings, API, limits, error codes, security): edit the pages in `wiki/`, commit and push them in the submodule (`git -C wiki push`, they are live at once), then commit the new submodule pointer together with the code change. The pointer is what the tests check.

## License

MIT – see `LICENSE`. Fonts: SIL OFL 1.1.
