import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { root, requireThat } from './release.mjs';

export function checkCoverage(lcov, limits, sourceModules) {
  const lines = new Map();
  let file;
  for (const row of lcov.split(/\r?\n/)) {
    if (row.startsWith('SF:')) {
      file = row.slice(3).replaceAll('\\', '/').replace(/^.*\/apps\/client\//, '');
      if (!file.startsWith('lib/') || /(?:^|\/)generated\/|(?:\.g|\.freezed)\.dart$/.test(file)) file = null;
    } else if (file && row.startsWith('DA:')) {
      const match = /^DA:(\d+),(\d+)(?:,.*)?$/.exec(row);
      requireThat(match, `Malformed LCOV line in ${file}: ${row}`);
      const key = `${file}:${match[1]}`;
      lines.set(key, (lines.get(key) ?? 0) + Number(match[2]));
    } else if (row === 'end_of_record') {
      file = null;
    }
  }
  const configured = Object.keys(limits.modules).sort();
  requireThat(JSON.stringify(configured) === JSON.stringify([...sourceModules].sort()), `Coverage modules differ: configured ${configured}, source ${sourceModules}`);
  const counts = new Map(['total', ...configured].map((name) => [name, { hit: 0, found: 0 }]));
  for (const [name, hit] of lines) {
    const parts = name.split('/');
    const module = parts.length === 2 ? '.' : parts[1];
    requireThat(counts.has(module), `No coverage threshold for ${module}`);
    for (const group of [module, 'total']) {
      counts.get(group).found++;
      if (hit > 0) counts.get(group).hit++;
    }
  }
  for (const [name, { hit, found }] of counts) {
    requireThat(found > 0, `Empty coverage for ${name}`);
    const percent = 100 * hit / found;
    const floor = name === 'total' ? limits.total : limits.modules[name];
    requireThat(Number.isFinite(floor) && floor > 0 && percent >= floor, `${name}: ${hit}/${found} (${percent.toFixed(2)}%) below ${floor}%`);
  }
  return Object.fromEntries(counts);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const app = path.join(root, 'apps/client');
  const names = readdirSync(path.join(app, 'lib'), { withFileTypes: true }).filter((f) => f.isDirectory() && f.name !== 'generated').map((f) => f.name);
  const counts = checkCoverage(readFileSync(path.join(app, 'coverage/lcov.info'), 'utf8'), JSON.parse(readFileSync(new URL('coverage.json', import.meta.url))), ['.', ...names]);
  console.table(counts);
}
