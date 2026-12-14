// The coverage report itself: V8 ranges become covered lines, the innermost block wins.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { isCode, jsCoverage } from '../support/coverage.mjs';
import { ROOT } from '../support/servers.mjs';

const FILE = 'app/js/util.js';
const src = readFileSync(join(ROOT, FILE), 'utf8');
const url = pathToFileURL(join(ROOT, FILE)).href;
const lineOf = (needle) => src.slice(0, src.indexOf(needle)).split('\n').length;

test('coverage: a script that ran counts all its code lines, an inner block that never ran does not', () => {
  const needle = src.split('\n').find((l) => isCode(l) && l.includes('=>'));
  const start = src.indexOf(needle), end = start + needle.length;
  const run = [{ url, functions: [{ ranges: [{ startOffset: 0, endOffset: src.length, count: 1 }, { startOffset: start, endOffset: end, count: 0 }] }] }];
  const { code } = jsCoverage(FILE, [run]);
  assert.equal(code.get(lineOf(needle)), false, 'the block that never ran stays uncovered');
  assert.ok([...code].filter(([, hit]) => hit).length >= code.size - 1, 'every other code line is covered');
});

test('coverage: runs merge – a line covered by any test counts', () => {
  const never = [{ url, functions: [{ ranges: [{ startOffset: 0, endOffset: src.length, count: 0 }] }] }];
  const once = [{ url, functions: [{ ranges: [{ startOffset: 0, endOffset: src.length, count: 1 }] }] }];
  assert.ok([...jsCoverage(FILE, [never]).code.values()].every((hit) => !hit));
  assert.ok([...jsCoverage(FILE, [never, once]).code.values()].every(Boolean));
  assert.ok([...jsCoverage(FILE, []).code.values()].every((hit) => !hit), 'a file no test loaded is not covered');
});

test('coverage: blank lines, comments and lone brackets are not code', () => {
  for (const l of ['', '   ', '// INFO: x', '  });', ']', '`;', ' * doc']) assert.equal(isCode(l), false, JSON.stringify(l));
  for (const l of ['const a = 1;', '  return x;', '}).catch(() => {});']) assert.equal(isCode(l), true, l);
});
