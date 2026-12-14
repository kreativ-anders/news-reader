// Test coverage of the app (JS: unit tests + E2E in Chromium) and the server (PHP: unit + API + E2E, via pcov).
//
//   node tests/support/coverage.mjs --run              run all tests with coverage, then report (npm run coverage)
//   node tests/support/coverage.mjs <dir> [--base <ref>] [--summary <file>] [--update-baseline]
//
// Two rules fail the run (CI job "Coverage", required for every PR):
//   1. A code line changed against --base is not run by any test – new or changed code needs a test that runs it.
//   2. Line coverage of an area (js, php) drops more than TOLERANCE below tests/coverage-baseline.json.
//      The baseline only moves up: raise it with --update-baseline when coverage grows.
// Data: V8 coverage files ({ result: [{ url, functions }] }) from NODE_V8_COVERAGE and tests/e2e/fixtures.mjs,
// pcov files ({ file: { line: 0|1 } }) from tests/support/coverage-prepend.php. No dependencies.

import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { ROOT } from './servers.mjs';

const BASELINE = join(ROOT, 'tests/coverage-baseline.json');
const TOLERANCE = 0.5; // INFO: percentage points – E2E timing can shift a few lines between runs
const LIST_MAX = 60;

const jsFiles = () => [...readdirSync(join(ROOT, 'app/js')).filter((f) => f.endsWith('.js')).map((f) => `app/js/${f}`), 'app/sw.js'];
const phpFiles = () => ['api/index.php', ...readdirSync(join(ROOT, 'src')).filter((f) => f.endsWith('.php')).map((f) => `src/${f}`)];

// INFO: lines that hold code – blank lines, comments and lone closing brackets are not counted
export const isCode = (line) => {
  const s = line.trim();
  return s !== '' && !/^(\/\/|#|\*|\/\*)/.test(s) && !/^[\]})`;,]+$/.test(s) && s !== '<?php';
};

function lineStarts(src) {
  const starts = [0];
  for (let i = 0; i < src.length; i++) if (src[i] === '\n') starts.push(i + 1);
  return starts;
}

function readData(dir) {
  const v8 = [], php = [];
  const walk = (d) => {
    for (const e of readdirSync(d, { withFileTypes: true })) {
      const p = join(d, e.name);
      if (e.isDirectory()) walk(p);
      else if (e.name.endsWith('.json')) {
        const data = JSON.parse(readFileSync(p, 'utf8'));
        if (Array.isArray(data.result)) v8.push(data.result);
        else if (e.name.startsWith('php-')) php.push(data);
      }
    }
  };
  if (existsSync(dir)) walk(dir);
  return { v8, php };
}

// INFO: V8 lists a script's functions outer before inner and each function's ranges outer before inner, so
//       painting them in order leaves every character with the count of its innermost block
export function jsCoverage(file, snapshots) {
  const src = readFileSync(join(ROOT, file), 'utf8');
  const hit = new Uint8Array(src.length);
  const url = new URL(file, `file://${ROOT}/`).href;
  for (const result of snapshots) {
    for (const script of result) {
      if (script.url !== url && script.url !== join(ROOT, file)) continue; // INFO: vm.compileFunction reports a plain path
      const counts = new Uint32Array(src.length);
      for (const fn of script.functions) {
        for (const r of fn.ranges) counts.fill(r.count, r.startOffset, Math.min(r.endOffset, src.length));
      }
      for (let i = 0; i < counts.length; i++) if (counts[i] > 0) hit[i] = 1;
    }
  }
  const starts = lineStarts(src);
  const lines = src.split('\n');
  const code = new Map(); // line number → covered
  lines.forEach((line, i) => {
    if (!isCode(line)) return;
    let covered = false;
    for (let o = starts[i]; o < starts[i] + line.length; o++) if (line[o - starts[i]].trim() && hit[o]) { covered = true; break; }
    code.set(i + 1, covered);
  });
  return { code };
}

// INFO: pcov knows the executable lines (0 = not run) of every file a test loaded
function phpCoverage(file, dumps) {
  const exec = new Map();
  for (const d of dumps) for (const [n, h] of Object.entries(d[file] || {})) exec.set(+n, (exec.get(+n) || 0) | h);
  const code = new Map([...exec].sort((a, b) => a[0] - b[0]).map(([n, h]) => [n, h > 0]));
  return { code, loaded: dumps.some((d) => d[file]) };
}

function changedLines(base) {
  const out = new Map();
  const diff = execFileSync('git', ['diff', '--unified=0', '--no-color', `${base}...HEAD`, '--', 'app/js', 'app/sw.js', 'src', 'api'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 << 20 });
  let file = null;
  for (const line of diff.split('\n')) {
    if (line.startsWith('+++ ')) { file = line.startsWith('+++ b/') ? line.slice(6) : null; continue; }
    const m = file && line.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/);
    if (!m) continue;
    const from = +m[1], n = m[2] === undefined ? 1 : +m[2];
    if (!out.has(file)) out.set(file, []);
    for (let k = from; k < from + n; k++) out.get(file).push(k);
  }
  return out;
}

const pct = (a, b) => (b ? (100 * a) / b : 100);
const fmt = (x) => `${x.toFixed(1)} %`;

export function report(dir, { base = '', summary = '', updateBaseline = false } = {}) {
  const { v8, php } = readData(dir);
  const areas = {};
  const perFile = [];
  const units = new Map();
  if (v8.length) {
    let c = 0, t = 0;
    for (const f of jsFiles()) {
      const r = jsCoverage(f, v8);
      const cov = [...r.code.values()].filter(Boolean).length;
      c += cov; t += r.code.size;
      perFile.push([f, cov, r.code.size]);
      units.set(f, r);
    }
    areas.js = pct(c, t);
  }
  if (php.length) {
    let c = 0, t = 0;
    for (const f of phpFiles()) {
      const r = phpCoverage(f, php);
      // INFO: a file no test loaded has no pcov data – count its code lines as not covered
      const size = r.loaded ? r.code.size : readFileSync(join(ROOT, f), 'utf8').split('\n').filter(isCode).length;
      const cov = [...r.code.values()].filter(Boolean).length;
      c += cov; t += size;
      perFile.push([f, cov, size]);
      units.set(f, r);
    }
    areas.php = pct(c, t);
  }

  const problems = [];
  const md = ['## Test coverage', '', '| Area | Lines | Baseline |', '|---|---|---|'];
  const baseline = existsSync(BASELINE) ? JSON.parse(readFileSync(BASELINE, 'utf8')) : {};
  for (const [area, value] of Object.entries(areas)) {
    md.push(`| ${area} | ${fmt(value)} | ${baseline[area] !== undefined ? fmt(baseline[area]) : '–'} |`);
    if (baseline[area] !== undefined && value < baseline[area] - TOLERANCE) {
      problems.push(`${area}: line coverage ${fmt(value)} is below the baseline ${fmt(baseline[area])} – add tests for the code you changed`);
    }
  }
  for (const area of ['js', 'php']) if (!(area in areas)) md.push(`| ${area} | no data | ${baseline[area] !== undefined ? fmt(baseline[area]) : '–'} |`);

  if (base) {
    const untested = [];
    let changed = 0;
    for (const [file, nums] of changedLines(base)) {
      const r = units.get(file);
      if (!r) continue; // INFO: no data for this area (e.g. PHP without pcov locally)
      for (const n of nums) {
        if (!r.code.has(n)) continue;
        changed++;
        if (!r.code.get(n)) untested.push(`${file}:${n}`);
      }
    }
    md.push('', `**Changed code lines run by a test:** ${changed - untested.length} of ${changed} (${fmt(pct(changed - untested.length, changed))})`);
    if (untested.length) {
      problems.push(`${untested.length} changed code line(s) are not run by any test:\n  ${untested.slice(0, LIST_MAX).join('\n  ')}`);
      md.push('', '<details open><summary>Changed code no test runs (fails the check)</summary>', '', ...untested.slice(0, LIST_MAX).map((l) => `- \`${l}\``), '</details>');
    }
  }

  md.push('', '<details><summary>Per file</summary>', '', '| File | Lines |', '|---|---|', ...perFile.map(([f, c, t]) => `| ${f} | ${fmt(pct(c, t))} (${c}/${t}) |`), '</details>');
  if (problems.length) md.push('', '### ❌ Coverage check failed', '', ...problems.map((p) => `- ${p.split('\n')[0]}`));
  const text = md.join('\n') + '\n';
  if (summary) appendFileSync(summary, text);
  console.log(text);

  if (updateBaseline) {
    const next = { ...baseline };
    for (const [area, value] of Object.entries(areas)) next[area] = Math.max(baseline[area] || 0, Math.floor(value * 10) / 10);
    writeFileSync(BASELINE, JSON.stringify(next, null, 2) + '\n');
    console.log(`baseline written: ${JSON.stringify(next)}`);
  }
  for (const p of problems) console.error(`coverage: ${p}`);
  return problems.length ? 1 : 0;
}

function runAll(dir) {
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const php = spawnSync('php', ['-r', 'echo extension_loaded("pcov") ? 1 : 0;'], { encoding: 'utf8' }).stdout === '1';
  const ini = join(dir, 'ini');
  mkdirSync(ini);
  writeFileSync(join(ini, 'nr-coverage.ini'), `pcov.enabled=1\npcov.directory=/\nopcache.jit=disable\nauto_prepend_file=${join(ROOT, 'tests/support/coverage-prepend.php')}\n`);
  const env = { ...process.env, NR_COVERAGE: dir, ...(php ? { PHP_INI_SCAN_DIR: `:${ini}` } : {}) };
  if (!php) console.warn('coverage: pcov is not installed – PHP coverage is measured in CI only');
  const run = (cmd, args, extra = {}) => {
    const r = spawnSync(cmd, args, { cwd: ROOT, stdio: 'inherit', env: { ...env, ...extra } });
    if (r.status !== 0) throw new Error(`${cmd} ${args.join(' ')} failed`);
  };
  if (php) { run('php', ['tests/php/run.php']); run('php', ['tests/feed-rules-test.php']); run('node', ['--test', 'tests/api/*.test.mjs']); }
  run('node', ['--test', 'tests/js/*.test.mjs'], { NODE_V8_COVERAGE: join(dir, 'js-unit') });
  run('npx', ['playwright', 'test']);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const opt = (name) => { const i = args.indexOf(name); return i < 0 ? '' : args.splice(i, 2)[1]; };
  const base = opt('--base'), summary = opt('--summary');
  const update = args.includes('--update-baseline');
  const runFirst = args.includes('--run');
  const dir = args.find((a) => !a.startsWith('--')) || join(ROOT, 'var/coverage');
  if (runFirst) runAll(dir);
  process.exitCode = report(dir, { base: base || (runFirst ? 'origin/main' : ''), summary, updateBaseline: update });
  if (runFirst) console.log(`raw data: ${relative(ROOT, dir)}`);
}
