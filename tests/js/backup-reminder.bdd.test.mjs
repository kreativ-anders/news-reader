// Gherkin: gherkin/executable/backup_reminder.feature
// Source: app/js/feeds.js (feedSig, backupDue)
import assert from 'node:assert/strict';
import { backupDue, feedSig } from '../../app/js/feeds.js';
import { runFeature } from '../support/gherkin.mjs';

const NOW = 1_800_000_000_000;
const DAY = 864e5;
const A = { url: 'https://a.example/feed', title: 'A' };
const B = { url: 'https://b.example/feed', title: 'B', g: 'Tech' };
const C = { url: 'https://c.example/feed', title: 'C' };
const due = (w) => backupDue(w.state, w.sig ?? feedSig([A, B, C]), NOW, { paired: !!w.paired, off: !!w.off });

runFeature('gherkin/executable/backup_reminder.feature', (s) => {
  s.step('my last export was {int} days ago', (w, days) => { w.state = { at: NOW - days * DAY, sig: feedSig([A, B]) }; });
  s.step('my feeds changed since', (w) => { w.sig = feedSig([A, B, C]); });
  s.step('my feeds did not change since', (w) => { w.sig = feedSig([A, B]); });
  s.step('there is no backup state yet', (w) => { w.state = null; });
  s.step(/^I chose "Later" until (tomorrow|yesterday)$/, (w, when) => { w.state.snooze = NOW + (when === 'tomorrow' ? DAY : -DAY); });
  s.step('this device is paired', (w) => { w.paired = true; });
  s.step('the reminder is switched off', (w) => { w.off = true; });
  s.step('I follow no feeds', (w) => { w.sig = feedSig([]); });
  s.step(/^the reminder is (due|not due)$/, (w, v) => assert.equal(due(w), v === 'due'));
  s.step('the order of the feeds does not change the signature', () => assert.equal(feedSig([B, A]), feedSig([A, B])));
  s.step('a renamed feed does not change the signature', () => assert.equal(feedSig([{ ...A, title: 'New' }]), feedSig([A])));
  s.step('a feed moved to another folder changes the signature', () => assert.notEqual(feedSig([{ ...B, g: 'Other' }]), feedSig([B])));
  s.step('an added feed changes the signature', () => assert.notEqual(feedSig([A, C]), feedSig([A])));
});
