# Backup Reminder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A rare dialog asks unpaired users to export their feeds (OPML) when the last export is ≥ 4 months old and the feed list has changed since.

**Architecture:** Pure rule `feedSig()` / `backupDue()` in `app/js/feeds.js`, specified as an executable Gherkin feature. `app/js/app.js` keeps `{ at, sig, snooze }` in the IndexedDB `kv` store under `backup`, checks once after boot, and records every export. A switch in Settings → "on this device" turns it off (`localStorage` `news.backupReminder`).

**Tech Stack:** plain ES modules, node test runner + `tests/support/gherkin.mjs`, Playwright E2E.

**Spec:** `docs/superpowers/specs/2026-12-05-backup-reminder-design.md`

## Global Constraints

- Worktree `../nr-backup-reminder`, branch `feat/backup-reminder`. LOCK line already written in the main checkout's `.agents/LOCK`.
- Interval 120 days; snooze 30 days. Nothing synced, nothing sent.
- Every new string in `app/i18n/{en,de,fr,it,es}.json`; informal du/tu, French vous; term "Feeds".
- Bump `VERSION` in `app/js/app.js` and `app/sw.js` to `0.8.27` (or next free after rebasing on main – `claude-discover` PR #22 also takes 0.8.27).
- No `// ` comments except `// INFO:` / `// WARNING:` / `// TODO:`.
- `npm test` green at the end.

## Review Focus

- Paired device: never shows the dialog, even when everything else is due.
- Another dialog already open at boot (e.g. pairing link `handleIncoming`): reminder must not open on top – skip.
- First run with zero feeds: no dialog and no stale baseline that fires the moment the first feed is added (baseline `at` is first start, so adding a feed on day 1 waits 120 days).
- Storage blocked (private mode): `db.kvGet` failing must not break boot – reminder silently skipped.
- Export from Feeds (not the dialog) also resets the state.

---

### Task 1: Pure rule + executable spec

**Files:**
- Create: `gherkin/executable/backup_reminder.feature`
- Create: `tests/js/backup-reminder.bdd.test.mjs`
- Modify: `app/js/feeds.js` (after `buildOpml`)
- Modify: `gherkin/README.md` (row for the new feature)

**Interfaces:**
- Produces: `export const BACKUP_EVERY_MS = 120 * 864e5;` `export const BACKUP_SNOOZE_MS = 30 * 864e5;`
  `export function feedSig(feeds: Array<{url: string, g?: string}>): string` – sorted `url + '\t' + (g || '')`, joined by `'\n'`.
  `export function backupDue(state: {at: number, sig: string, snooze?: number} | null, sig: string, now: number, { paired, off }: {paired: boolean, off: boolean}): boolean`

- [ ] **Step 1: Write the feature** (headers `# Source: app/js/feeds.js`, `# Implementation: app/js/feeds.js`, `# Executable: tests/js/backup-reminder.bdd.test.mjs`, tags `@executable @feeds`). Scenarios:
  - Outline: last export `<days>` days ago, feeds changed → `<due>`: 119 → not due, 120 → due, 400 → due.
  - 200 days ago, feeds unchanged → not due.
  - Order of feeds does not matter for the signature; a changed folder does; a renamed title does not.
  - 200 days, changed, but snoozed until tomorrow → not due; snooze ended yesterday → due.
  - Paired → not due. Switched off → not due. No feeds (sig `''`) → not due.
  - No state yet → not due (the baseline is written first).
- [ ] **Step 2: Write step definitions** in the bdd test (pattern: `tests/js/idle-devices.bdd.test.mjs`, `NOW = 1_800_000_000_000`).
- [ ] **Step 3: Run** `node --test tests/js/backup-reminder.bdd.test.mjs` → FAIL (exports missing).
- [ ] **Step 4: Implement** `feedSig`, `backupDue` in `app/js/feeds.js`. `backupDue` is false when `off`, `paired`, `!state`, `!sig`, `sig === state.sig`, `now < state.at + BACKUP_EVERY_MS`, or `now < (state.snooze || 0)`.
- [ ] **Step 5: Run** the bdd test and `node --test tests/js/gherkin.test.mjs` → PASS.
- [ ] **Step 6: Commit** `✨ Rule for when a feed backup is due`.

### Task 2: Dialog, export bookkeeping, switch

**Files:**
- Modify: `app/js/app.js` – import from `feeds.js`; `exportOpml()` (~L1698); new `backupTip()` next to `swipeTip()` (~L2075); `boot()` (~L2098); Settings "local" panel (~L1155); change handler (~L1557 area); `VERSION`.
- Modify: `app/sw.js` (`VERSION`)
- Modify: `app/i18n/{en,de,fr,it,es}.json`
- Modify: `gherkin/feeds.feature` (new scenario), `gherkin/settings.feature` header only if needed
- Test: `tests/e2e/feeds.spec.mjs`

**Interfaces:**
- Consumes: `feedSig`, `backupDue`, `BACKUP_SNOOZE_MS` from Task 1.
- Produces: `const currentSig = () => feedSig(liveFeeds().map((f) => f.data))`; `async function markBackup()` sets kv `backup` to `{ at: Date.now(), sig: currentSig() }`; `async function backupTip()`.

- [ ] **Step 1: Scenario in `gherkin/feeds.feature`** "Reminder to back up the feeds": Given this device is not paired and my feed list changed since my last export four months ago / When I open the app / Then a dialog suggests exporting my feeds / And "Later" asks again in a month, an export from anywhere resets it, Settings can switch it off, and paired devices never see it.
- [ ] **Step 2: E2E tests** in `tests/e2e/feeds.spec.mjs` (marker already present):
  - `backup reminder appears after four months and export resets it`: follow a fixture feed, `page.clock.install()`, reload → no `#dlg[open]`; `page.clock.setSystemTime(+121 days)`, reload → dialog visible with `t('backup.title')` text; click "Export now" → download event; reload → no dialog.
  - `backup reminder can be switched off`: same setup, toggle `#backupReminder` in Settings, advance 121 days, reload → no dialog.
- [ ] **Step 3: Run** `npx playwright test tests/e2e/feeds.spec.mjs -g backup` → FAIL.
- [ ] **Step 4: Texts** (en, then de/fr/it/es): `backup.title` "Back up your feeds?", `backup.body` "<p>Your feeds live only on this device. Save a file with your list now – if this browser ever loses its data, you can import it again under Feeds.</p>", `backup.ok` "Export now", `backup.later` "Later", `settings.backup_reminder` "Remind me to back up my feeds".
- [ ] **Step 5: Implement.**
  - `exportOpml()` calls `markBackup()` after `a.click()`.
  - `backupTip()`: return if `$('#dlg')?.open`; `try` read kv `backup`; if missing → write `{ at: now, sig: '' }` and return; if `backupDue(state, currentSig(), now, { paired: !!await db.kvGet('vaultKey'), off: store.get('news.backupReminder') === 'off' })` → `dialog({ title, body, ok: t('backup.ok'), cancel: t('backup.later') })`; ok → `exportOpml()`; cancel → kv `backup` = `{ ...state, snooze: now + BACKUP_SNOOZE_MS }`. Whole body in `try/catch` (storage blocked).
  - `boot()`: call `backupTip()` after `swipeTip()`, not awaited, `.catch(() => {})`.
  - Settings local panel: a checkbox `#backupReminder` labelled `settings.backup_reminder`, checked unless `off`; change handler stores `'off'` / removes. Follow the markup of an existing checkbox if one exists, else a `<label class="field">` with `<input type="checkbox">`.
- [ ] **Step 6: Bump `VERSION`** in both files.
- [ ] **Step 7: Run** the E2E tests → PASS; `node --test tests/js/i18n.test.mjs tests/js/gherkin.test.mjs` → PASS.
- [ ] **Step 8: Commit** `✨ Remind to back up the feeds after four months`.

### Task 3: Docs, privacy, full test run, PR

**Files:**
- Modify: `README.md` (*Storage*: kv `backup`, `localStorage` `news.backupReminder`)
- Modify: `i18n/*.json` `privacy.*` only if they list local keys; otherwise none (nothing leaves the device) – decide by reading them.
- Modify (main checkout): `.agents/LOCK` (remove line), `.agents/LOG.md` (append line)

- [ ] **Step 1:** Update README; check privacy texts.
- [ ] **Step 2: Run** `npm test` → all green.
- [ ] **Step 3: Commit**, push `feat/backup-reminder`, open PR (body ends with the Claude Code line). Do not merge.
- [ ] **Step 4:** Remove LOCK line, append LOG line.
