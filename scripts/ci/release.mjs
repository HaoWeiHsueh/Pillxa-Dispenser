import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const root = fileURLToPath(new URL('../../', import.meta.url));
export const repository = 'ma-jiale/Pillxa';
const number = '(0|[1-9][0-9]*)';
const tagPattern = new RegExp(`^v${number}\\.${number}\\.${number}(?:-pre\\.${number}(?:\\+${number})?)?$`);
const read = (file) => readFileSync(file, 'utf8');
const readJson = (file) => JSON.parse(read(file));
const writeJson = (file, data) => writeFileSync(file, JSON.stringify(data, null, 2) + '\n');
const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8' }).trim();

export function requireThat(condition, message) {
  if (!condition) throw new Error(message);
}

export function version(tag) {
  const match = tagPattern.exec(tag);
  requireThat(match && match[0] === tag, `Invalid Pillxa tag: ${tag}`);
  const [, major, minor, patch, pre] = match;
  requireThat([major, minor, patch].every((part) => Number(part) <= 65535), `Windows version field exceeds 65535: ${tag}`);
  return { tag, version: tag.slice(1).replace('+', '.'), appVersion: [major, minor, patch].join('.'), prerelease: pre !== undefined };
}

function appBuild() {
  const match = /^version: (\d+\.\d+\.\d+)\+(\d+)\s*$/m.exec(read(path.join(root, 'apps/client/pubspec.yaml')));
  requireThat(match, 'Expected version: X.Y.Z+build in apps/client/pubspec.yaml');
  const code = Number(match[2]);
  requireThat(Number.isSafeInteger(code) && code > 0 && code <= 2100000000, `Invalid Android versionCode: ${match[2]}`);
  return { name: match[1], code };
}

export function releaseNotes(v, changelog, app) {
  changelog = changelog.replaceAll('\r\n', '\n');
  const sections = [...changelog.matchAll(/^## (.+?)\r?\n([\s\S]*?)(?=^## |(?![\s\S]))/gm)];
  const history = sections.filter(([, title]) => title !== '待发布');
  let previousCode = Infinity;
  let previousVersion;
  for (const [, title, notes] of history) {
    const [name, build] = title.trim().split('+');
    const { appVersion, prerelease } = version(`v${name}`);
    const parts = appVersion.split('.').map(Number);
    const difference = previousVersion?.findIndex((part, index) => part !== parts[index]);
    requireThat(!prerelease && (!previousVersion || (difference >= 0 && previousVersion[difference] > parts[difference])), `Unordered release version: ${title}`);
    const code = Number(build);
    requireThat(title.trim() === `${name}+${code}` && Number.isInteger(code) && code > 0 && code <= 2100000000 && code < previousCode && notes.trim(), `Invalid or reused changelog build: ${title}`);
    previousVersion = parts;
    previousCode = code;
  }
  const section = v.prerelease ? sections.find(([, title]) => title.trim() === '待发布') : history[0];
  if (!v.prerelease) {
    requireThat(v.appVersion === app.name && section?.[1].trim() === `${app.name}+${app.code}`, `${v.tag} must match pubspec and the newest CHANGELOG.md entry`);
  }
  requireThat(section?.[2].trim(), `Missing release notes for ${v.tag}`);
  return section[2].trim();
}

export function isReleaseTagPush(env) {
  return env.GITHUB_EVENT_NAME === 'push' && env.GITHUB_REF_TYPE === 'tag' && env.GITHUB_REPOSITORY === repository;
}

export function context(tag, commit) {
  requireThat(/^[a-f0-9]{40}$/.test(commit), `Invalid commit: ${commit}`);
  const v = version(tag);
  const app = appBuild();
  const notes = releaseNotes(v, read(path.join(root, 'CHANGELOG.md')), app);
  const distribution = isReleaseTagPush(process.env) ? 'github' : 'actions';
  const changed = git('status', '--porcelain', '--', 'apps/client', 'packages', 'scripts/ci', '.github', 'CHANGELOG.md', 'LICENSE');
  requireThat(!changed || process.env.GITHUB_ACTIONS !== 'true', `Client sources changed after checkout:\n${changed}`);
  const sourceState = changed ? 'working-tree' : 'commit';
  return { ...v, commit, sourceState, buildNumber: app.code, distribution, notes };
}

// The launcher and CMake build currently support Windows x64. Android uses Flutter's three standalone ABIs.
export function assets(v) {
  const targets = [
    ['windows', 'amd64', 'setup', 'windows-amd64-setup.exe', 'x64 安装器'],
    ['windows', 'amd64', 'portable', 'windows-amd64-portable.zip', 'x64 便携 ZIP'],
    ['android', 'arm64', 'apk', 'android-arm64.apk', 'ARM64 · arm64-v8a', 'arm64-v8a'],
    ['android', 'armv7', 'apk', 'android-armv7.apk', 'ARMv7 · armeabi-v7a', 'armeabi-v7a'],
    ['android', 'amd64', 'apk', 'android-amd64.apk', 'x64 · x86_64', 'x86_64'],
  ];
  return targets.map(([platform, arch, format, suffix, label, abi]) => ({
    platform, arch, format, label, ...(abi && { abi }), filename: `Pillxa-${v.version}-${suffix}`,
  }));
}

export const sumsName = (v) => `Pillxa-${v.version}-SHA256SUMS`;
export const digest = (file) => createHash('sha256').update(readFileSync(file)).digest('hex');
function record(folder, target, v, apk) {
  const { label, ...spec } = target;
  const file = path.join(folder, spec.filename);
  requireThat(existsSync(file) && statSync(file).isFile() && statSync(file).size > 0, `Missing or empty asset: ${file}`);
  const entry = { ...spec, version: v.version, commit: v.commit, sourceState: v.sourceState, size: statSync(file).size, sha256: digest(file) };
  if (target.platform === 'android') {
    requireThat(/^[0-9a-f]{64}$/.test(apk?.signerSha256 ?? '') && Number.isInteger(apk.minSdk) && apk.minSdk > 0, `Missing verified APK metadata: ${target.filename}`);
    return { ...entry, packageName: 'com.pillxai.pillxai_client' + (v.prerelease ? '.development' : ''), versionCode: v.buildNumber, minSdk: apk.minSdk, signerSha256: apk.signerSha256 };
  }
  return entry;
}

function sameNames(actual, expected, description) {
  const a = [...actual].sort();
  const b = [...expected].sort();
  requireThat(JSON.stringify(a) === JSON.stringify(b), `${description}: expected [${b.join(', ')}], found [${a.join(', ')}]`);
}

export function writePart(folder, platform, v, apk) {
  const targets = assets(v).filter((asset) => asset.platform === platform);
  requireThat(targets.length, `Unsupported platform: ${platform}`);
  sameNames(readdirSync(folder).filter((n) => n !== 'part.json'), targets.map((a) => a.filename), folder);
  writeJson(path.join(folder, 'part.json'), targets.map((a) => record(folder, a, v, apk)));
}

function url(v, filename) {
  if (v.distribution === 'actions') return `./${filename}`;
  return `https://github.com/${repository}/releases/download/${v.tag}/${filename}`;
}
const historyUrl = (v) => `https://github.com/${repository}/blob/${v.commit}/CHANGELOG.md`;
export function verifyLinks(body, v) {
  const rows = body.split('\n').filter((line) => /^\| (Android|Windows) \|/.test(line));
  const targets = assets(v);
  for (const platform of ['Android', 'Windows']) {
    const row = rows.filter((line) => line.startsWith(`| ${platform} |`));
    requireThat(row.length === 1, `Missing or duplicate download row: ${platform}`);
    const expected = targets.filter((a) => a.platform === platform.toLowerCase())
      .map((a) => `[${a.label}](${url(v, a.filename)})`);
    sameNames(row[0].match(/\[[^\]\n]+\]\([^)\n]+\)/g) ?? [], expected, `Download links for ${v.tag}`);
  }
  requireThat(body.includes(`**List of all changes:** [ChangeLog](${historyUrl(v)})`), 'Incorrect changelog link');
}

export function bodyFor(v) {
  const targets = assets(v);
  const buttons = (platform) => targets.filter((a) => a.platform === platform).map((a) => `[${a.label}](${url(v, a.filename)})`).join('<br>');
  const groups = { Features: [], 'Bug Fixes': [], Performance: [] };
  let category = 'Features';
  for (const line of v.notes.split('\n')) {
    const heading = /^### (Features|Bug Fixes|Performance)\s*$/.exec(line);
    if (heading) category = heading[1];
    else groups[category].push(line);
  }
  const values = {
    FEATURES: groups.Features.join('\n').trim(),
    BUG_FIXES: groups['Bug Fixes'].join('\n').trim(),
    PERFORMANCE: groups.Performance.join('\n').trim(),
    CHANNEL: v.prerelease ? '候选包供工程验证。Android 使用开发包名，仅供模拟器安装。' : 'Android 请按设备处理器选择 APK。Windows 安装器支持覆盖升级。',
    WINDOWS: buttons('windows'), ANDROID: buttons('android'), HISTORY: historyUrl(v),
  };
  const template = read(path.join(root, '.github/release_template.md')).replaceAll('\r\n', '\n');
  const downloads = template.replace(/\{\{(\w+)\}\}/g, (_, key) => {
    requireThat(Object.hasOwn(values, key), `Unknown Release template field: ${key}`);
    return values[key];
  });
  const metadata = JSON.stringify({ tag: v.tag, commit: v.commit, notes: v.notes }).replaceAll('<', '\\u003c').replaceAll('>', '\\u003e').replaceAll('--', '\\u002d\\u002d');
  return `${downloads.trim()}\n\n<!-- pillxa-release ${metadata} -->\n`;
}

export function aggregate(parts, out, v) {
  const targets = assets(v);
  const seen = new Map();
  for (const partDir of readdirSync(parts)) {
    const folder = path.join(parts, partDir);
    const entries = readJson(path.join(folder, 'part.json'));
    requireThat(Array.isArray(entries) && entries.length, `Empty manifest in ${folder}`);
    sameNames(readdirSync(folder), ['part.json', ...entries.map((e) => e.filename)], folder);
    for (const entry of entries) {
      const target = targets.find((a) => a.filename === entry.filename);
      requireThat(target && !seen.has(entry.filename), `Unexpected version, architecture or duplicate: ${entry.filename}`);
      const actual = record(folder, target, v, entry);
      requireThat(Object.keys(actual).every((key) => actual[key] === entry[key]), `Incorrect metadata or SHA-256: ${entry.filename}`);
      seen.set(entry.filename, { file: path.join(folder, entry.filename), actual });
    }
  }
  sameNames(seen.keys(), targets.map((a) => a.filename), 'Combined asset list');
  mkdirSync(out, { recursive: true });
  requireThat(!readdirSync(out).length, `Output must be empty: ${out}`);
  const files = targets.map(({ filename }) => {
    const { file, actual } = seen.get(filename);
    copyFileSync(file, path.join(out, filename));
    return actual;
  });
  writeJson(path.join(out, 'manifest.json'), { ...v, files });
  const sums = [...files.map((e) => e.filename), 'manifest.json'].sort().map((name) => `${digest(path.join(out, name))}  ${name}\n`).join('');
  writeFileSync(path.join(out, sumsName(v)), sums);
  writeFileSync(path.join(out, 'release.md'), bodyFor(v));
  verifyBundle(out, v);
}

export function verifyBundle(out, v) {
  const reported = readJson(path.join(out, 'manifest.json'));
  const files = assets(v).map((a) => record(out, a, v, reported.files?.find((f) => f.filename === a.filename)));
  requireThat(new Set(files.filter((f) => f.platform === 'android').map((f) => f.signerSha256)).size === 1, 'APK signing identities differ across ABIs');
  const manifest = { ...v, files };
  requireThat(JSON.stringify(reported) === JSON.stringify(manifest), 'manifest.json does not match the tagged files or commit');
  const names = [...files.map((e) => e.filename), 'manifest.json'].sort();
  sameNames(readdirSync(out), [...names, sumsName(v), 'release.md'], 'Release directory');
  const sums = names.map((n) => `${digest(path.join(out, n))}  ${n}\n`).join('');
  requireThat(sums === read(path.join(out, sumsName(v))), `Invalid ${sumsName(v)}`);
  const body = read(path.join(out, 'release.md'));
  verifyLinks(body, v);
  requireThat(body === bodyFor(v), 'release.md differs from tagged notes or template');
  return [...names, sumsName(v)];
}

export function checkFloor(code, floor) {
  requireThat(/^(0|[1-9][0-9]*)$/.test(floor ?? '') && code > Number(floor), `versionCode ${code} must exceed PILLXA_ANDROID_VERSION_FLOOR (${floor ?? 'unset'})`);
}

function checkTag(tag, sha) {
  requireThat(git('rev-parse', `refs/tags/${tag}^{commit}`) === sha, `Moved tag or wrong checkout: ${tag}`);
  if (version(tag).prerelease) return;
  try { git('merge-base', '--is-ancestor', sha, 'refs/remotes/origin/main'); }
  catch { throw new Error(`Stable tag ${tag} must point to a commit on origin/main`); }
  const code = appBuild().code;
  for (const earlier of git('tag', '--merged', sha, '--list', 'v*').split('\n')) {
    if (earlier === tag || !/^v\d+\.\d+\.\d+$/.test(earlier)) continue;
    if (!git('ls-tree', '--name-only', earlier, '.github/workflows/client.yml')) continue;
    const heading = git('show', `${earlier}:CHANGELOG.md`).split(/\r?\n/).find((s) => s.startsWith(`## ${earlier.slice(1)}+`));
    requireThat(heading && code > Number(heading.split('+')[1]), `Android versionCode ${code} must exceed earlier client tag ${earlier} (${heading ?? 'missing changelog entry'})`);
  }
}

function cli([command, tag, ...args]) {
  const sha = git('rev-parse', 'HEAD');
  if (command === 'plan') {
    const env = process.env;
    const pushedTag = isReleaseTagPush(env);
    const manual = env.GITHUB_EVENT_NAME === 'workflow_dispatch';
    const selected = pushedTag ? env.GITHUB_REF_NAME : `v${appBuild().name}-pre.${env.GITHUB_RUN_NUMBER}`;
    if (pushedTag || manual) context(selected, sha);
    if (pushedTag) {
      checkTag(selected, sha);
      if (!version(selected).prerelease) checkFloor(appBuild().code, env.PILLXA_ANDROID_VERSION_FLOOR);
    }
    const kind = pushedTag && !version(selected).prerelease ? 'stable' : (pushedTag || manual ? 'candidate' : 'check');
    appendFileSync(env.GITHUB_OUTPUT, `tag=${selected}\ncommit=${sha}\nkind=${kind}\n`);
    console.log(`${kind}: ${selected} @ ${sha}`);
    return;
  }
  const v = context(tag, sha);
  switch (command) {
    case 'info': console.log(JSON.stringify({ ...v, assets: assets(v) })); break;
    case 'preview-body': console.log(bodyFor({ ...v, distribution: 'github' })); break;
    case 'prepare': {
      requireThat(args.every((a) => ['--create-tag', '--push'].includes(a)), 'Unknown prepare option');
      console.log(`${v.tag} @ ${sha}\nAndroid ${v.appVersion} (${v.buildNumber})\n${v.notes}\n${assets(v).map((a) => a.filename).join('\n')}`);
      if (!args.length) break;
      // Tag only a committed release definition. Unrelated local drafts are outside the client pipeline.
      requireThat(!git('status', '--porcelain', '--', 'apps/client', 'packages', 'scripts/ci', '.github', 'CHANGELOG.md'), 'Commit client and release changes before tagging');
      if (!v.prerelease) git('merge-base', '--is-ancestor', sha, 'refs/remotes/origin/main');
      if (git('tag', '--list', tag)) checkTag(tag, sha);
      else git('tag', '-a', tag, '-m', `Pillxa ${tag}`, sha);
      if (args.includes('--push')) git('push', 'origin', `refs/tags/${tag}`);
      break;
    }
    case 'check-tag': checkTag(tag, sha); break;
    case 'part': writePart(args[1], args[0], v, { signerSha256: args[2], minSdk: Number(args[3]) }); break;
    case 'merge': aggregate(args[0], args[1], v); break;
    case 'verify': verifyBundle(args[0], v); break;
    default: throw new Error('Expected plan, info, prepare, check-tag, part, merge or verify');
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { cli(process.argv.slice(2)); }
  catch (error) { console.error(error.message); process.exitCode = 1; }
}
