# Backup reminder – design

Date: 2026-12-05 · Status: approved by Manuel

## Intent

Reading data lives only on the device. If the browser clears its storage or the phone is lost, an unpaired user
loses their feed list. The OPML export exists (Feeds → Import & export), but nobody remembers to use it. A rare,
friendly reminder asks for a fresh export when the last one is out of date.

## Goals / non-goals / anti-goals

- Goal: one dialog, only when a backup would actually be stale.
- Non-goal: backing up reading states, Later / Read now, settings. Feed list (OPML, with folders) only.
- Anti-goal: nagging. A reminder that comes too often gets dismissed unread.

## Approaches

1. **Fixed interval** (every 4 or 6 months): simple, but reminds people whose list has not changed. Rejected.
2. **Stale backup** (chosen): ≥ 4 months since the last export (or since the reminder started tracking) **and** the
   followed feeds differ from what was exported.
3. **Full backup format** incl. reading states: much bigger, not wanted.

## Rules

- Due when all hold: reminder switched on, device not paired (no `vaultKey`), ≥ 1 live feed, now ≥ last export
  (or baseline) + 120 days, now ≥ snooze, and the feed signature differs from the exported one.
- Feed signature: sorted live feed URLs with their folder. Added, removed or re-filed feeds count as a change;
  renames do not. *(my call)*
- Baseline: on the first start of this version the state is `{ at: now, sig: '' }`, so any feed list counts as
  "not backed up". *(my call: existing users get their first reminder four months after updating; the app is
  younger than four months, so nobody misses out)*
- Any OPML export (from the dialog or Feeds) sets `{ at: now, sig: current }` and clears the snooze.
- "Later" sets the snooze to now + 30 days.
- Checked once per app start, after the first render, never during first run (no feeds) and never while another
  dialog is open.

## UI

- Existing app dialog (`dialog()`): title, short text, buttons "Export now" / "Later". Export now runs
  `exportOpml()`.
- Settings → the "on this device" panel gets a switch "Remind me to back up my feeds" (default on). *(my call: the
  panel is about data on this device)*
- Texts in en/de/fr/it/es, plain words, "Feeds" terminology.

## Storage

- `kv` store in IndexedDB, key `backup`: `{ at, sig, snooze }`. Local only, never synced, never sent.
- Switch: `localStorage` `news.backupReminder` = `off`, like `news.keys`.
- Privacy texts: nothing leaves the device; README *Storage* lists the new key.

## Spec and tests

- Pure rule `backupDue(state, feeds, now, paired)` + `feedSig(feeds)` in `app/js/feeds.js`, specified in
  `gherkin/executable/backup_reminder.feature` with `tests/js/backup-reminder.bdd.test.mjs`.
- Dialog and switch: scenario in `gherkin/feeds.feature`, E2E test with a fixed clock.
- Bump `VERSION` in `app/js/app.js` and `app/sw.js`.
