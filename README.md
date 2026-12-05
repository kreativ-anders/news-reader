# News Reader

Self-hosted, local-first RSS reader. **News** (`app/`) is the PWA for phone and desktop: every new post gets one decision – *read now*, *later* or *not interested*. The server is a small PHP front controller with three endpoints and no database. MIT, white-label.

```
app/            PWA – plain ES modules, IndexedDB, service worker (no build step)
api/index.php   front controller → /api/collect · /api/article · /api/sync
src/            resolver, parsers, http (SSRF-safe fetch), cache, readable, sync, ratelimit, gc, rules
var/            cache/ · sync/ · rate/ – written by PHP, never served
index.html …    project site (+ generated de/ fr/ it/ es/), docs/api/, i18n/
gherkin/        behaviour spec – descriptive features + executable/ (run by the tests), never served
```

| Endpoint | Purpose |
|---|---|
| `/api/collect` | **Collector** – any website or feed URL → normalized JSON entries |
| `/api/article` | Readable offline copies for the *Later* list |
| `/api/sync` | End-to-end encrypted sync – no accounts, one encrypted blob per group of devices |

## Quick start

1. Clone the repository into the web root; make `var/` (`cache/`, `sync/`, `rate/`) writable by PHP.
2. nginx: copy `nginx.conf.example` (production) or `wharf.conf.example` (local) and adjust domain and paths.
3. Enable HTTPS – needed for install, service worker, share target and WebCrypto (except on `localhost`).
4. Open `/app/` → *Settings → Advanced: server → Test*. The app uses the origin it is served from by default.

## Requirements

- PHP 8.5+ with `dom`, `libxml`, `mbstring`; `curl` recommended (fallback: stream wrapper with `openssl` + `allow_url_fopen`). Older PHP versions get `500 SERVER_MISCONFIGURED`.
- nginx (the example configs block `/src`, `/var`, `/tests`, `/tools`, `/gherkin`, dotfiles, config/doc files and `*.vault`, and answer every 404 with `404.html` in the language of the address, else the first browser language – `error_page 404 $news_reader_404`). **Other web servers:** replicate these deny rules and the error page – `var/` must never be served.
- Behind a reverse proxy: configure nginx `real_ip`, otherwise rate limits see the proxy.
- TLS trust: `NR_CA_BUNDLE` if set; otherwise the Windows certificate store (unless `curl.cainfo` is set) or PHP's defaults.

## Configuration (`src/config.php`)

| Setting | Default |
|---|---|
| `NR_CACHE_TTL` / `NR_STALE_TTL` (served while the source is down) / `NR_ERROR_TTL` | 24 h / 7 d / 1 h |
| `NR_TRANSIENT_ERROR_TTL` (fetch failures, upstream 5xx/429) / `NR_LOCK_WAIT` | 2 min / 20 s |
| `NR_REFRESH_MIN_AGE` (`refresh=1`) | 15 min |
| `NR_CACHE_GC_AGE` / `NR_CACHE_MAX_BYTES` / `NR_CACHE_MIN_FREE` (below: nothing is cached) | 14 d / 1 GB / 256 MB |
| `NR_MAX_ENTRIES` / `NR_SUMMARY_LENGTH` / `NR_MAX_PARSE_ITEMS` | 100 / 300 chars / 1000 |
| `NR_FULLTEXT_MIN_CHARS` / `NR_FULLTEXT_MAX_BYTES` (per entry) / `NR_FULLTEXT_BUDGET` (per feed) | 1200 / 100 KB / 1 MB |
| `NR_ARTICLE_TTL` / `NR_ARTICLE_ERROR_TTL` / `NR_ARTICLE_MAX_BYTES` | 7 d / 1 h / 400 KB |
| `NR_CONNECT_TIMEOUT` / `NR_REQUEST_TIMEOUT` / `NR_MAX_REDIRECTS` / `NR_MAX_BODY_BYTES` (also decompressed) / `NR_MAX_CHILD_SITEMAPS` | 5 s / 15 s / 5 / 5 MB / 3 |
| `NR_LOW_SPEED_LIMIT` / `NR_LOW_SPEED_TIME` (slow sources are aborted) | 1 KB/s / 10 s |
| `NR_TIME_BUDGET` (wall clock for all upstream requests of one API call) | 60 s |
| `NR_UPSTREAM_SLOTS` (all clients) / `NR_UPSTREAM_PER_CLIENT` – upstream fetches at once, more → `503 BUSY` | 8 / 4 |
| `NR_RATE_COLLECT_MISS` / `NR_RATE_ARTICLE_MISS` (upstream fetches; cache hits and `503 BUSY` answers are free) | 60 / 30 per 10 min |
| `NR_RATE_COLLECT_CLIENT` (`POST /api/collect`, bodies fetched by the app) | 60 per 10 min |
| `NR_RATE_*_48` (IPv6 only, per /48) | collect 240 · collect client 240 · article 120 per 10 min · sync create 20 per day |
| `NR_RATE_SYNC` / `NR_RATE_SYNC_CREATE` / `NR_RATE_SYNC_CREATE_ALL` (all clients) | 300 per 10 min / 5 per day / 500 per day |
| `NR_CLIENT_MAX_BYTES` (≤ nginx `client_max_body_size`) / `NR_CLIENT_REFRESH_AFTER` / `NR_CLIENT_WP_POSTS` – fetched by the app | 1 MB / 1 h / 20 |
| `NR_SYNC_MAX_BYTES` / `NR_SYNC_EXPIRE_DAYS` / `NR_SYNC_MAX_VAULTS` | 1 MB / 180 / 10 000 |
| `NR_SYNC_ENABLED` / `NR_SYNC_ALLOWED_NETS` | `true` / `[]` (everyone) |
| `NR_ALLOWED_PORTS` (upstream) | 80, 443, 8080, 8443 |
| `NR_ALLOW_PRIVATE_HOSTS` (also lifts the port check – local testing only) | `false` |
| `NR_CA_BUNDLE` / `NR_USER_AGENT` | `''` / `NewsReader-Collector/<version> (+https://news-reader.app)` |

Cleanup needs no cron: every request checks the time of the last run (`var/{cache,sync,rate}/.gc`); once an hour, one request per directory deletes expired files after its response was sent – for the cache also the oldest files beyond `NR_CACHE_MAX_BYTES`. Expired vaults never count against `NR_SYNC_MAX_VAULTS`.

## Deploy and update

The generated language pages are committed. Re-run the build only after changing `index.html`, `privacy.html`, `imprint.html`, `thanks.html`, `404.html` or `i18n/*.json`, or to build for your own domain:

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

## App (`app/`)

Item flow: *Inbox* → *Read now* (opens the original in a new tab and files it under *Done*, undo toast) · *Later* · *Not interested*. *Read again* in *Done* opens the post again; it stays *done*. There is no *Read now* view: items in the legacy state `reading` (older devices may still sync it) are listed under *Later*, and `#reading` opens *Later*. *Later* → *Mark all done* (respects the feed filter). *Done* links to the *Not interested* list, where a post can go back to the inbox. *Clear list* in *Done* hides posts (`h:1`) but keeps them *done*, so the feed's read rate stays correct.

**First run** – the empty inbox explains the three decisions, links to *Add your first feed* (focuses the address field), OPML import and pairing. On touch screens a one-time toast explains swiping (`localStorage` `news.tip.swipe`).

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
- A source that turns the server away is fetched from the device itself (Collector step 6, `client`); the pill says *from your device*. Nothing changes in the sync data – each device does this on its own.
- The app fetches at most 4 feeds at once (`NR_UPSTREAM_PER_CLIENT`), and new posts show up while the others are still loading (one redraw per `PAINT_MS` = 600 ms at most). A feed answered with `BUSY` / `RATE_LIMITED` is fetched again automatically after `Retry-After` (doubling on repeats, at most 15 min; `retry`/`tries` in `fetchState`); *Refresh* skips it until then and says so.
- The Collector strategy is shown in plain words (*feed*, *sitemap*, *from the page*); the technical name is in the tooltip. Server errors are shown as friendly text in the app language (raw message in the tooltip).

**Refresh and sync timers** – opening the app (start or return, `OPEN_REFRESH_MS`: at most every 15 min) refreshes feeds like *Refresh*, without a toast, but only those whose last fetch is older than a quarter of their usual gap between posts (posts per week of the last 28 days; at least 15 min, at most 3 h – `openWait()` in `feeds.js`; nothing in the UI, the feed list shows each feed's last check): the header shows *Looking for new posts…* under the logo with a progress line, then the number of new posts for 4 s (within 15 min it only says when it last checked). Retries after `BUSY` / `RATE_LIMITED` skip feeds whose server copy cannot have changed yet (`meta.nextRefreshAfter`); *Refresh* / `r` forces all and reports the number of new posts in a toast. After a manual refresh the buttons pause for 60 s (`COOLDOWN_MS`, per feed for the feed list's *Refresh*; `aria-disabled`, a click explains the wait; after opening the app only if it fetched something) – the Collector ignores `refresh=1` for copies younger than 15 min anyway. Sync runs every 5 min while visible and 20 s after a local change (immediately when the tab is hidden or closed).

**App icon number** – the installed app shows the Inbox count on its icon (Badging API; *Settings → App icon*, `news.badge`, default on). Safari/iOS show it only with notification permission – a hint with an *Allow* button asks on click, News never sends notifications. Chromium additionally registers Periodic Background Sync (`badge`, `minInterval` 12 h, the browser may run it less often): `sw.js` reads `kv` (`lastRefresh`, `fetchState`, `server`, `badge`), skips the run within 30 min of a refresh, asks `/api/collect` without `refresh=1` for one feed at a time (only feeds whose copy may have changed and not waiting for a retry), stops at the first 429/503 or network error and sets the badge to the stored Inbox count plus posts newer than `lastRefresh` this device has not seen. It stores nothing; the app refreshes normally on its next start.

**Search and go to** (`/`, Ctrl/Cmd+K, search button): views, folders and feeds; with a query also every known post – title matches first, then newest. Picking a post jumps to its view and selects it.

**Storage**
- IndexedDB `news`: `records` (feeds, items, devices – synced), `outbox` (unsynced changes; none without a vault), `entries` (per device), `articles` (offline copies), `kv` (`vaultKey`, `deviceId`, `deviceKey`, `server`, `etag`, `lastSync`, `syncSize`, `carryAt`, `carrySent`, `lastRefresh`, `swipe`, `fetchState`, `pubPins`, `revoked`, `lastMaintain`, `badge`).
- `localStorage`: `nr.lang`, `nr.theme` (shared with the site), `news.density`, `news.acts`, `news.keys`, `news.badge`, `news.feedNav`, `news.folders.closed`, `news.tip.swipe`.

**Retention**
- A new subscription shows the last 14 days, at least the 3 newest posts. For feeds followed longer than 30 days the inbox starts at most 30 days back.
- Entries you never sorted are removed once they left the feed and are older than 30 days.
- Offline copies of done/dismissed items are dropped after 1 day.
- Pruning (once a day, also without sync): dismissed and untouched items after 30 days; done items, unfollowed feeds and device records after 180 days; *Later* (incl. legacy `reading`) never.

**Offline** – the service worker caches the app shell (never `/api/`, also when the app is served at the server root); changes are queued until the server is reachable. Posts moved to *Later* are saved once via `/api/article`; offline they open in a full-screen reader (scrolled to the end → *Done*).

**Input** – swipe (default right = *Later*, left = *Not interested*; configurable), keys `j`/`k`, `↓`/`↑` (once a card is selected), `o`/`Enter`, `l`, `x`, `d`, `u`, `r`, `1`–`4` (Inbox, Later, Done, Feeds), `/`, Ctrl/⌘ K, `v`, `Esc`, `?` (overview).

## Collector (`/api/collect`)

```
GET  /api/collect?url=<url>[&refresh=1][&limit=1..100]
POST /api/collect?url=<url>&from=<one of error.clientTry>[&limit=1..100]   body: raw response, ≤ NR_CLIENT_MAX_BYTES
```

`url` – page, section or feed (scheme defaults to `https://`); `refresh=1` bypasses the cache if it is older than 15 min; `limit` default/max 100. Without `url`: HTTP 400 with `{"name","service":"collector","version","sync":bool,"usage","example"}` (used by *Settings → Test*). `/api/?url=` is an alias.

Resolution order (`strategy`):

0. `rule` – platform rule maps known page URLs to the native feed without fetching the page (see *Platform rules*). Platforms without feeds (X, Meta, LinkedIn, TikTok, Spotify) → `PLATFORM_NO_FEED`.
1. `direct` – URL is RSS 2.0, RSS 1.0 (RDF) or Atom.
2. `discovered` – `<link rel="alternate">` or visible `…/rss.xml` links.
3. `guessed` – common paths (`/feed`, `/rss.xml`, `/feed.xml`, `/atom.xml`, `/index.xml`, …; at most 12 probes).
4. `sitemap` – `robots.txt` → `sitemap.xml` → `sitemap_index.xml` (at most 4 candidates, 3 child sitemaps), filtered to the path; accepted with ≥ 3 entries of which ≥ 50 % are dated; slug titles replaced by link titles from the page.
5. `html-jsonld` · `html-article` · `html-links` – extracted from the page (≥ 3 hits); `html-links` takes links below the listing path (`/news` → `/news/<slug>`), or, when the listing is a file (`/articles.html`), sibling files of the same type (`/essay.html`, not `index.*`); missing dates filled from the sitemap.
6. `client` – fetched by the app. If the source answers `401`/`403` (often a bot wall), the error carries `clientTry[]`: the rule feeds, the URL itself and, for a site root or its `/feed/`, the WordPress REST API (`/wp-json/wp/v2/posts?per_page=NR_CLIENT_WP_POSTS&_fields=…`, which answers browsers via CORS where the feed often does not). The app fetches them in order from the user's browser (`https` only, no cookies, no referrer, ≤ `NR_CLIENT_MAX_BYTES`) and posts the first body it gets to `POST /api/collect` with `from` = that address. The server only accepts a `from` from `clientTry` of the same `url`, fetches nothing, parses the body (feed, else WordPress post list → `type: wordpress`) and answers this caller alone (`Cache-Control: no-store`, `meta.cachedAt: null`, `meta.nextRefreshAfter` = now + `NR_CLIENT_REFRESH_AFTER`). **Nothing is cached or shared**: the server cannot tell a genuine body from a forged one, and a shared copy would let anyone plant entries for everyone. Every device repeats the fallback itself; the feed record stays the same (`{url,title,…}`, no new field), so a device that is still on an older version simply sees the blocked error. Entry ids come from the same parser – WordPress `guid.rendered` is the `<guid>` of the site's RSS feed – so reading states match across devices and when the server can read the feed again.

```json
{
  "source":  { "inputUrl", "url", "type": "rss|rdf|atom|html|sitemap|wordpress", "strategy", "rule", "feedUrl", "title", "siteUrl", "icon" },
  "entries": [ { "id": "sha256", "url", "title", "publishedAt", "updatedAt", "summary", "image", "author" } ],
  "meta":    { "count", "fetchedAt", "cached", "stale", "cachedAt", "nextRefreshAfter", "version", "lastError?" }
}
```

- `id` = sha256 of the GUID, else of the normalized URL. Feeds/sitemaps newest first; HTML keeps page order. `feedUrl` is the feed or sitemap used (`null` for HTML strategies).
- `summary`: plain text, max. `NR_SUMMARY_LENGTH`; feed furniture is removed (*The post … appeared first on …*, *Continue reading*, `[…]`, a repeated title). Titles are capped at 500 characters.
- `author`: Atom `<author><name>` (feed-level as fallback), `dc:creator` / `<author>` (e-mail form → name), JSON-LD `author`; `null` if unknown.
- `source.siteUrl`: the feed's site link, or the page for HTML strategies. `source.icon`: `<link rel="icon">` of a fetched page (apple-touch-icon as fallback), else Atom `<icon>` / RSS `<image>`; `null` if unknown.
- `meta.lastError`: `{code, message, upstreamStatus?}`, set when a refresh failed and the stale copy is served. A stale copy without `lastError` means the source was not asked this time (rate limit, busy, another request fetching it).
- Cache: one entry per source, not per requested URL. Entries are stored under the address they were fetched from (the feed after redirects; the page for `html`/`sitemap`), and every requested URL keeps a small record `{key, source}` pointing there – so `blog.com`, `blog.com/?utm_source=x` and `blog.com/feed` share one copy, one `NR_CACHE_TTL` and one `refresh=1` window once each has been resolved. Only addresses the server fetched itself become keys (never `rel=canonical` or `atom:link rel=self`), and `source` (title, icon, site link – partly taken from the requested page) lives only in the record, so a page pointing at someone else's feed cannot change what that feed's readers see. Errors are cached per requested URL, in its record, never in a shared entry. No query parameters are stripped: a feed URL with extra parameters that the source does not redirect keeps its own entry.
- Headers: `X-Collector-Cache: HIT | MISS | STALE | REVALIDATED` (the source answered `304` to a conditional refresh), weak `ETag` on cached answers – `If-None-Match` → `304`.

| Status | Codes |
|---|---|
| 400 | `INVALID_URL`, `UNSUPPORTED_URL`, `FORBIDDEN_HOST`, `DNS_FAILED` |
| 413 | `PAYLOAD_TOO_LARGE` – `POST` body larger than `NR_CLIENT_MAX_BYTES` |
| 422 | `NO_FEED_DETECTED`, `PLATFORM_NO_FEED` (+ `rule`), `UPSTREAM_FETCH_FAILED`, `UPSTREAM_HTTP_ERROR` (+ `upstreamStatus`; `clientTry[]` for 401/403), `UPSTREAM_TOO_LARGE`, `TOO_MANY_REDIRECTS` – body may carry `tried[]` |
| 429 | `RATE_LIMITED` + `Retry-After` (a stale copy is served instead if one exists); only fetches that actually reach the source count |
| 503 | `BUSY` + `Retry-After` – another request fetches the same URL for longer than `NR_LOCK_WAIT`, or all upstream slots are taken |
| 404 / 405 / 500 | `NOT_FOUND` (unknown endpoint) / `METHOD_NOT_ALLOWED` / `SERVER_MISCONFIGURED` |

Errors are JSON `{"error":{"code","message",…}}`. Cached errors: `NO_FEED_DETECTED` / `PLATFORM_NO_FEED` and sources answering `401`/`403` (with `clientTry`) for `NR_ERROR_TTL`, temporary upstream failures for `NR_TRANSIENT_ERROR_TTL`.

### Platform rules

`src/feed-rules.php`: curated snapshot (2026-09-25) of 66 URL → native feed rules for ~30 platforms (Medium, Substack, YouTube, Reddit, Mastodon, Bluesky, GitHub, arXiv, …) and single sites whose feed is not announced (cio.de) plus 5 platforms without feeds. Native feeds only, no bridges; cross-checked against [get-rss-feed-url-extension](https://github.com/shevabam/get-rss-feed-url-extension) (MIT) and [RSSHub Radar](https://github.com/DIYgod/RSSHub-Radar) (AGPL-3.0, consulted only). Failed rules fall through to step 1.

- Own rules: `src/feed-rules.local.php` (same format, gitignored, checked first).
- After changes: `php tests/feed-rules-test.php` (runs each rule's `examples`).

## Articles (`/api/article`)

```
GET /api/article?url=<article>[&feed=<feed>&id=<entry id>]
```

1. `feed` given and the cached feed carries full text (≥ `NR_FULLTEXT_MIN_CHARS`) for `id` or the same URL → served from cache (`source: "feed"`, no upstream request). `/api/collect` strips full texts.
2. Otherwise the page is fetched and reduced to its main content (`src/readable.php`: JSON-LD/meta, Readability-style scoring, `articleBody` for script-rendered pages; description as last resort).

Response `{ "article": { url, title, byline, siteName, lang, publishedAt, image, content, words, source, partial }, "meta": { cached, cachedAt, version } }`. `partial: true` when less than 400 characters of text were found. `content` is whitelisted HTML (text, headings, lists, quotes, code, tables, `a[href]` with http/https/mailto, `img[src|alt]` absolute http(s)); the app sanitizes again. The URL needs a scheme.

Headers `X-Article-Source: feed|page`, `X-Collector-Cache`, weak `ETag` (`304` on `If-None-Match`). Errors as for the Collector, plus `422 NOT_AN_ARTICLE` / `NO_CONTENT`. A failed fetch keeps and serves an existing copy; while another request fetches the same page, the stale copy is served at once. Failures are cached for `NR_ARTICLE_ERROR_TTL` (transient ones for `NR_TRANSIENT_ERROR_TTL`).

## Sync (`/api/sync`)

One encrypted blob per vault (one group of paired devices); the server has no schema and no merge logic.

```
vault key (32 random bytes, base64url; shown to users as the "sync key" – copied and pasted,
           or app/#pair=<key>&server=<url> when a custom server has to travel along)
  ├─ HKDF-SHA256 "newsreader-sync-v1 auth" → bearer token
  └─ HKDF-SHA256 "newsreader-sync-v1 enc"  → AES-256-GCM key (never leaves the device)
```

| Request | Semantics |
|---|---|
| `GET` | blob + `ETag`; `304` on `If-None-Match`; `404 NOT_FOUND` if none. Refreshes the expiry at most once a day |
| `PUT` | `If-Match: "<etag>"` (update → `200`) or `If-None-Match: *` (create → `201`), answer `{ok,etag,bytes}`; `412 CONFLICT`, `428 PRECONDITION_REQUIRED`, `410 FORWARDED` if the location holds a forward |
| `DELETE` | remove vault (`204`), optional `If-Match` (`412`); `404` if none; `410 FORWARDED` for a forward |

Other answers: `401 UNAUTHORIZED` (token must be 43 chars base64url), `400 INVALID_BODY` (magic `NRS1`/`NRF1`, ≥ 33 bytes), `413 PAYLOAD_TOO_LARGE`, `429 RATE_LIMITED`, `403 FORBIDDEN_NETWORK` (`NR_SYNC_ALLOWED_NETS`), `404 SYNC_DISABLED`, `507 SERVER_FULL`, `500 SYNC_WRITE_FAILED` / `SERVER_MISCONFIGURED`.

Every answer carries `X-Sync-Max-Bytes: <NR_SYNC_MAX_BYTES>` (exposed via CORS). The app remembers the size of the last blob it read or wrote together with this limit (`kv` `syncSize`, 1 MB for servers without the header) and shows the fill level in *Settings → Sync*, with a hint from 75 %. Over the limit, `413` makes the app drop its oldest finished items and retry once.

- Auth `Authorization: Bearer <token>`; file `var/sync/<2 hex>/<sha256(token)>.vault`; atomic writes under a per-vault stripe lock (global lock only when a vault is created).
- Blob: `"NRS1"` · flags (bit 0 = gzip) · 12-byte IV · ciphertext (AAD `newsreader-sync-v1`). Plaintext `{v:1, at, records:[{kind,id,data,updatedAt}]}`:
  - `feed` → `{url,title,since,added,d?,g?}` (`d:1` = unfollowed, `g` = folder)
  - `item` → `{s,t,u,f,p,i?,h?}` (state, title, url, feed, published, image, `h:1` = cleared from *Done*); in the vault dismissed items carry only `{s,f,t,u}`, untouched ones only `{s}`. Unsorted posts of the last 14 days (newest 1 000, with a date not after the device first saw them) travel as `{s:"new",c:1,f,u,p,t?,i?}` with `updatedAt` = published time – built from `entries` at upload, never stored as a record; the receiver adds them to `entries` (followed feeds, no decision, no own entry). A decision made after seeing the post always wins, also on older versions that merge them as plain records. Because a source only lists its newest posts, a device that checks it later would otherwise miss the older ones
  - `device` → `{name,platform,since,seen,pub,r?}`
- Forward after a key change: `"NRF1"` · flags · IV · ciphertext under the old key (AAD `newsreader-sync-v1 forward`), plaintext `{v:1, at, envelopes:[{id,epk,iv,ct}]}`.
- Client: GET → decrypt (decompression capped at 32 MB) → validate every record (shape per kind, `updatedAt` at most 1 day in the future – invalid records are dropped) → merge (last write wins per record) → PUT full snapshot if newer; retry on `412` (max. 5). On `413` the oldest finished items are pruned and the upload is retried once.
- Server receives: the bearer token (stored only as its SHA-256 file name), the encrypted blob and its size, timestamps; the client IP in the web-server log and as a salted hash for rate limiting.
- *Copy sync key* copies the bare key, or the pairing link `app/#pair=<key>&server=<url>` when a custom server is set; the join field (with a *Paste* button) accepts both, and opened `#pair=` links still work. There is no QR code: a scanned link opens the browser, and on iOS that storage is separate from the installed app.
- A sync key or pairing link is the key: joining a foreign one merges your data into that vault (and may switch the server). Only confirm links you created yourself. The app moves `#pair=…` out of the address bar before anything else runs.
- Paired devices (*Settings → Paired devices*): every device keeps one encrypted `device` record (random id, editable name, platform, paired since, last active – refreshed at most hourly) with its ECDH P-256 public key; the private key is non-extractable. Public keys are pinned on first sight (`pubPins`); a device whose key changes is flagged and gets no new key. A device other than this one whose last activity (or, without it, pairing date) is at least 365 days old (`isIdleDevice`) is marked in the list and puts a red dot on the sync status; clicking it opens the list with focus on the hint. Nothing is removed automatically, and nothing new is stored.
- Removing a device (or *Change key*) rotates the vault key: full snapshot to the new location, then the old location is replaced (`If-Match`) by an `NRF1` forward holding the new key wrapped for every remaining device (ephemeral ECDH → HKDF-SHA256 → AES-GCM, device id bound in info and AAD). Removed devices (`revoked`) and their public keys are excluded, whatever a merge says. The removal dialog names every other device that gets the new key. This protects against a device running the published app; if a device may have been tampered with while it was paired, start over instead: unpair the other devices, delete the server copy on the last one and unpair it, then set up sync again and pair your devices with the new key. Remaining devices follow automatically; the removed device and stale pairing links find no envelope and unpair. A forward is final: the server refuses to replace or delete it (`410`). Forwards expire with the old vault (180 days after the last read).
- *Unpair this device* announces itself (`r:1`) before leaving.

## Security

- Only `http(s)` without credentials, only `NR_ALLOWED_PORTS`; every redirect hop re-validated (`Location` is used as sent).
- SSRF: loopback, private, link-local, site-local, CGNAT, benchmark, multicast, reserved, ULA, documentation (`3fff::/20`), SRv6 (`5f00::/16`) and embedded IPv4 (mapped, SIIT, compatible, NAT64 incl. `64:ff9b:1::/48`, 6to4) rejected (`NR_ALLOW_PRIVATE_HOSTS = false`). Connections are pinned to the validated IPs (curl `CURLOPT_RESOLVE` plus a `CURLOPT_PREREQFUNCTION` check that aborts a connection to any other address before the request is sent, stream fallback via IP + `Host`/SNI) – no DNS rebinding; environment proxies are ignored.
- Upstream: body and gzip output capped, slow transfers aborted, wall-clock budget per API call, global and per-client fetch slots, parse work capped; HTML is parsed without `LIBXML_PARSEHUGE` (depth limit ~256).
- Disk: cache size budget and a free-space floor; per-feed full-text budget.
- XML: `LIBXML_NONET`, no `LIBXML_NOENT` / `LIBXML_PARSEHUGE` (entity-expansion protection stays on).
- Rate limits: fixed windows per salted IP hash (`var/rate/`, IPv6 per /64 and additionally per /48), `429` + `Retry-After`.
- `POST /api/collect`: `from` must be one of `clientTry` for `url` (the endpoint is no general parser), own rate limit, body cap, no upstream request, nothing written to the cache.
- Entries: only `http(s)` links and images leave the Collector; the app re-checks every URL before `href`, `src` or `window.open` and sanitizes article HTML again.
- App: no third-party scripts (no analytics), Content Security Policy (`app/index.html`), `no-referrer`, external links `noopener noreferrer`. Site pages: CSP header from the nginx config (hashed inline scripts). API: `Content-Security-Policy: default-src 'none'`, `nosniff`, no cookies (CORS `*` is intentional).
- Logs: the example configs log `/api/` requests without the query string – feed and article URLs are never stored next to an IP.
- Files in `var/` are never served (nginx `location` rules).

## Site and i18n

`en`, `de`, `fr`, `it`, `es` – loader `app/js/i18n.js`, shared by site and app.

- Files: `i18n/<lang>.json` (site), `app/i18n/<lang>.json` (app). Nested keys; `en.json` is complete and the source of all text; other languages fall back to English per key.
- `{name}` placeholders (numbers are formatted for the language); plurals `key_one` / `key_other` via `Intl.PluralRules` when `n` is passed.
- Markup: `data-i18n="key"` (innerHTML), `data-i18n-attr="aria-label:key;title:key"`.
- Site: one static URL per language (`/` = `en`, `x-default`), no redirects – except `thanks.html` (Stripe return URL): saved choice → browser language, in the page script and in nginx (`Accept-Language` map; `?lang=en` = explicit English). Missing addresses get `404.html` in the language of the address (`/de/…`), else the first browser language (nginx `map $news_reader_404`, mirrored by `tests/support/router.php`); its language switch leads to `<lang>/404.html`. *Open News* on a language page carries that language into the app. App (`/app/`, one URL for all languages): saved choice (`localStorage` `nr.lang`) → browser languages → English.
- The site header shows all section links (second, scrollable row on narrow screens); animations stop by themselves and can be paused (footer).
- Site events (`track.js`, one delegated listener; values are fixed and language-neutral, never visitor input): *Open app*, *Self-host*, *GitHub*, *Support*, *API docs* `{position, lang}` · *Install app* `{position, way}` (`prompt` = the browser’s own dialog, else the steps shown: `ios`, `mac`, `android`, `chrome`) · *FAQ* `{question}` · *Collector strategy* `{strategy}` · *Language* `{from, to}` · *Theme* `{mode}` · *Animations* `{state}` · *Not found* (404 page, via `<body data-track-view>`).
- Voice: app and site user sections are friendly and plain (informal *du/tu*; French *vous*), no jargon; *Collector*/*Self-host* sections and this README are technical.
- New language: copy both `en.json` files to `xx.json`; add `xx` to `LANGS` in `app/js/i18n.js`, `LANGS`/`LOCALES` in `tools/build-i18n.php`, the inline list in `thanks.html`, the language map in `nginx.conf.example` / `wharf.conf.example` and `LANGS` in `tests/e2e/site.spec.mjs`; add an `<option>` to the site switcher; run the build.

## White-label

- Colours, fonts, `--radius` / `--radius-lg` (controls / containers, default `6px` / `10px`, `0` for square corners): `app/theme.css` (site + app). Palette 3b.1: `#FFA500` · `#000000` · `#FFFFFF` · `#292929`, plus `#858585` for the grey lines of the logo (`--logo-2`).
- Theme: follows the OS; override via site toggle / *Settings → Appearance* (`html[data-theme]`, `localStorage` `nr.theme`; `applyTheme()` also sets `<meta name="theme-color">`).
- Name and icons: `app/manifest.webmanifest`, `app/index.html`, `app/icons/`, `brand/` (`news-mark[-dark].svg` for logo and favicon, inline `.nr-mark` follows the theme). The mark is an Inbox in three lines: an orange square and a black bar for the newest post, two thinner grey lines below. It is drawn with the app's own geometry – small corner radii like `--radius`, no pills or circles – so logo and interface read as one. The square sits on the left so the iOS badge (top right) never covers it.
- App icon: one for iOS and Android – `brand/news-icon.svg` (rounded, `icon-192/512.png`) and `brand/news-icon-full.svg` (full bleed, `apple-touch-icon.png` 180 px – in the app `icons/apple-touch-icon-v5.png`, renamed because iOS and the 30-day image cache keep an icon under its old name; give it a new name whenever the design changes – `maskable-512.png`; mark inside the 80 % safe circle). Render all PNGs with `node tools/build-icons.mjs`. Neither iOS nor the manifest supports a separate dark icon for web apps (as of iOS 27), and iOS's dark and tinted Home Screen modes recolour a bright tile themselves – the orange tile with a black mark came out as a grey, embossed mark. So the tile is graphite `#292929` with a white bar, grey lines and an orange square: already dark, it has little for iOS to change. No transparency – iOS fills it with black.
- Favicons: `favicon.svg` follows the OS colour scheme; PNG fallbacks `favicon-32.png` (light) / `favicon-32-dark.png` (dark) via `media` (root and `app/icons/`), rendered by `node tools/build-icons.mjs` from `news-mark[-dark].svg`.
- Fonts (self-hosted, `app/fonts/`): Newsreader (titles), Source Sans 3 (text).
- Operator-specific parts of news-reader.app – remove or replace them on your own instance:
  - Pirsch Analytics – site pages only, the app loads no analytics: `<script id="pianjs" … data-disable-query data-strip-anchor data-disable-outbound-links>` in every site page, `https://api.pirsch.io` in the nginx CSP, and `track.js` (site events, see below). Keep those attributes if you keep Pirsch.
  - The Stripe *pay what you want* link (`buy.stripe.com`, site footer + `final.support`).
  - `privacy.html` / `imprint.html` / `thanks.html` (legal texts of kreativ-anders; `privacy.*`, `imprint.*`, `thanks.*` in `i18n/*.json`).
  - Domain references: `--site` of the build, `robots.txt` (sitemap URL), `llms.txt`, og:image / JSON-LD URLs in `index.html`, `NR_USER_AGENT`.

## Development and tests

`.github/workflows/ci.yml` runs on every push and pull request – fully offline: `tests/fixtures/` plays "the internet" (feeds, sitemaps, article pages, redirects, errors); the API runs in a throw-away copy of the repo (`tests/support/servers.mjs`), so the working tree, `var/` and real vaults are never touched.

| Suite | Command | Covers |
|---|---|---|
| PHP unit + rules | `npm run test:php` | parsers, SSRF checks, URL helpers, sanitizer, article extraction, sync helpers, DoS limits; every platform rule's `examples` |
| API | `npm run test:api` | `/api/collect` (all strategies, errors, cache, 304), `/api/article`, `/api/sync` protocol (executable feature), rate limits, fetch slots, SSRF with production config, blocked paths |
| JS | `npm run test:js` | syntax, executable features (`feedId()` stability, record validation, pruning, URL guard), OPML, translations, service-worker shell, manifests, Gherkin ↔ code/tests links |
| nginx | part of `npm run test:api` | the three example configs under a real nginx (skipped without one): localized 404 page, blocked paths |
| E2E | `npm run test:e2e` | Playwright/Chromium desktop + mobile: every view and language, onboarding, item flow, keyboard, swipe, OPML, share target, two-device sync incl. hardening, offline reader, service worker, site pages – any JS exception or `console.error` fails |

**Behaviour spec** – `gherkin/` describes what the app, the API and the site do as Gherkin scenarios; `gherkin/README.md` is the index. Features in `gherkin/executable/` run step by step in `npm run test:js` / `test:api` through a small dependency-free runner (`tests/support/gherkin.mjs`, `*.bdd.test.mjs`). `tests/js/gherkin.test.mjs` fails when a feature names a missing file, a test marker (`// Gherkin: gherkin/<x>.feature`) points nowhere, a feature has no covering test, a module is in no feature's `# Source:`, or the index is out of date.

CI runs on PHP 8.5 (the minimum), treats deprecations in the lint as errors, adds one run without ext-curl and fails if the site pages, `de/ fr/ it/ es/`, the canonicals of `app/` and `docs/api/` or `sitemap.xml` were not regenerated. Local: PHP 8.5+, Node 22+, `npm ci && npx playwright install chromium && npm test`. Known bugs are added as `{ todo: true }` tests (reported, not failing).

## Contributing

Keep the suites green, add a test for every fix, keep `gherkin/` in line with the behaviour, regenerate the language pages when site texts change, keep `README.md`, `docs/api/`, `llms.txt` and the site texts in line with the code. Conventions for code and texts: [`CLAUDE.md`](CLAUDE.md).

## License

MIT – see `LICENSE`. Fonts: SIL OFL 1.1.
