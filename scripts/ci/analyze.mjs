import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { root, requireThat } from './release.mjs';

// Machine diagnostics keep gates independent of the analyzer's translated human output.
// Only exact, already measured diagnostics from the pinned SDK have an allowance.
const baseline = JSON.parse(readFileSync(new URL('analyzer-baseline.json', import.meta.url)));
const dart = process.env.FLUTTER_ROOT
  ? path.join(process.env.FLUTTER_ROOT, 'bin/cache/dart-sdk/bin', process.platform === 'win32' ? 'dart.exe' : 'dart')
  : 'dart';
const result = spawnSync(dart, ['analyze', '--fatal-infos', '--format', 'machine', '.'], {
  encoding: 'utf8', shell: process.platform === 'win32' && dart === 'dart',
});
if (result.error) throw result.error;
const lines = (result.stdout + '\n' + result.stderr).split(/\r?\n/).filter((line) => line.trim());
const violations = [];
for (const line of lines) {
  const [severity, , code, file, lineNumber, , , ...message] = line.split('|');
  const rel = file ? path.relative(root, file).replaceAll('\\', '/') : '';
  const source = rel && !rel.startsWith('..') ? readFileSync(path.join(root, rel), 'utf8').split(/\r?\n/)[Number(lineNumber) - 1]?.trim() : '';
  const known = baseline.find((entry) => entry.code === code && entry.message === message.join('|') && entry.source === source && entry.files.includes(rel));
  if (severity === 'ERROR' || !known) {
    violations.push(`${rel}:${lineNumber} ${line}`);
  } else {
    known.files.splice(known.files.indexOf(rel), 1);
  }
}
requireThat(result.status === 0 || ([1, 2].includes(result.status) && lines.length > 0), `Analyzer failed (${result.status}): ${lines.join('\n')}`);
requireThat(violations.length === 0, violations.join('\n'));
console.log(`Analysis passed (${lines.length} existing SDK diagnostics).`);
