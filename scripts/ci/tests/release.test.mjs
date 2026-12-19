import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { aggregate, assets, bodyFor, checkFloor, digest, releaseNotes, repository, root, sumsName, verifyBundle, verifyLinks, version, writePart } from '../release.mjs';
import { missingAssets, publishBundle } from '../publish.mjs';
import { checkCoverage } from '../coverage.mjs';

const notes = '# Pillxa\n\n## 待发布\n\n- 工程测试\n\n## 1.2.3+43\n\n- 稳定版变更\n\n## 1.2.2+42\n\n- 已发布的变更\n';
const app = { name: '1.2.3', code: 43 };
function release(tag, distribution = 'github') {
  const v = version(tag);
  return { ...v, commit: 'c'.repeat(40), sourceState: 'commit', buildNumber: app.code, distribution, notes: releaseNotes(v, notes, app) };
}

const stable = release('v1.2.3');
const preview = release('v1.2.3-pre.2+1', 'actions');
function workspace(t) {
  const parent = path.resolve(root, 'build', 'client-ci-tests');
  mkdirSync(parent, { recursive: true });
  const dir = mkdtempSync(path.join(parent, 'case-'));
  t.after(() => {
    assert.equal(path.dirname(path.resolve(dir)), parent);
    rmSync(dir, { recursive: true, force: true });
  });
  return dir;
}

function fixture(t, v) {
  const base = workspace(t);
  const parts = path.join(base, 'parts');
  for (const platform of ['android', 'windows']) {
    const folder = path.join(parts, platform);
    mkdirSync(folder, { recursive: true });
    for (const a of assets(v).filter((target) => target.platform === platform)) {
      writeFileSync(path.join(folder, a.filename), `fixture ${a.filename}\n`);
    }
    writePart(folder, platform, v, { signerSha256: 'a'.repeat(64), minSdk: 24 });
  }
  return { parts, out: path.join(base, 'out') };
}

test('all three tag forms retain separate tag, attachment and app versions', () => {
  assert.equal(stable.prerelease, false);
  assert.equal(version('v1.2.3-pre.2').version, '1.2.3-pre.2');
  assert.equal(preview.tag, 'v1.2.3-pre.2+1');
  assert.equal(preview.version, '1.2.3-pre.2.1');
  assert.equal(preview.appVersion, '1.2.3');
  for (const tag of ['1.2.3', 'v01.2.3', 'v1.2', 'v1.2.3+4', 'v1.2.3-pre.a', 'v1.2.3-pre.1+01', 'v1.2.3\n']) {
    assert.throws(() => version(tag), /Invalid Pillxa tag/);
  }
});

test('stable build numbers advance beyond historical devices and earlier notes', () => {
  for (const floor of [undefined, '', 'bad', '43', '44']) assert.throws(() => checkFloor(43, floor), /versionCode/);
  checkFloor(43, '42');
  assert.throws(() => releaseNotes(stable, notes.replace('1.2.2+42', '1.2.2+43'), app), /reused/);
  assert.throws(() => releaseNotes(stable, notes, { ...app, code: 44 }), /must match/);
  assert.equal(stable.notes, '- 稳定版变更');
  assert.equal(preview.notes, '- 工程测试');
});

for (const v of [stable, preview]) {
  test(`${v.tag} verifies five binaries, manifest, checksums and each download button`, (t) => {
    const { parts, out } = fixture(t, v);
    aggregate(parts, out, v);
    assert.equal(verifyBundle(out, v).length, 7);
    const manifest = JSON.parse(readFileSync(path.join(out, 'manifest.json')));
    assert.equal(manifest.files.length, 5);
    assert.equal(manifest.commit, v.commit);
    const body = readFileSync(path.join(out, 'release.md'), 'utf8');
    assert.ok(body.includes(v.notes));
    assert.ok(body.includes(v.distribution === 'actions' ? '](./Pillxa-' : `/releases/download/${v.tag}/Pillxa-`));
    verifyLinks(body, v);
  });
}

test('GitHub preview preserves + in the tag URL and uses a dot in the downloadable name', () => {
  const v = { ...preview, distribution: 'github' };
  const body = bodyFor(v);
  verifyLinks(body, v);
  assert.ok(body.includes('/releases/download/v1.2.3-pre.2+1/Pillxa-1.2.3-pre.2.1-windows-amd64-setup.exe'));
  for (const broken of [
    body.replace(/github\.com\/ma-jiale\/Pillxa\/releases/, 'github.com/other/project/releases'),
    body.replace('/download/v1.2.3-pre.2+1/', '/download/v1.2.3/'),
    body.replace('-windows-amd64-setup.exe)', '-windows-arm64-setup.exe)'),
    body.replace('[x64 安装器]', '[x64 便携 ZIP]'),
  ]) assert.throws(() => verifyLinks(broken, v), /Download links/);
});

test('missing platform, duplicate upload and altered bytes block aggregation', (t) => {
  for (const cause of ['missing', 'duplicate', 'changed', 'wrong commit', 'old filename']) {
    const { parts, out } = fixture(t, stable);
    const folder = path.join(parts, 'windows');
    const setup = path.join(folder, assets(stable)[0].filename);
    if (cause === 'missing') rmSync(setup);
    if (cause === 'duplicate') cpSync(folder, path.join(parts, 'duplicate'), { recursive: true });
    if (cause === 'changed') writeFileSync(setup, 'tampered');
    if (cause === 'old filename') renameSync(setup, setup.replace('1.2.3', '1.2.2'));
    if (cause === 'wrong commit') {
      const part = path.join(folder, 'part.json');
      writeFileSync(part, readFileSync(part, 'utf8').replace(stable.commit, 'd'.repeat(40)));
    }
    assert.throws(() => aggregate(parts, out, stable), /Pillxa-1\.2\.3-windows-amd64-setup\.exe/);
  }
});

test('publish re-reads the final bytes, release body and checksum file', (t) => {
  for (const file of ['release.md', 'manifest.json', sumsName(stable), assets(stable)[2].filename]) {
    const { parts, out } = fixture(t, stable);
    aggregate(parts, out, stable);
    writeFileSync(path.join(out, file), file === 'manifest.json' ? '{}' : 'incorrect');
    assert.throws(() => verifyBundle(out, stable));
  }
});

test('a matching Release is a no-op, partial drafts resume and differing bytes never overwrite', () => {
  const file = { name: 'Pillxa.apk', size: 5, sha256: 'a'.repeat(64) };
  const uploaded = { ...file, state: 'uploaded', digest: `sha256:${file.sha256}` };
  assert.deepEqual(missingAssets([file], [uploaded], false), []);
  assert.deepEqual(missingAssets([file], [], true), [file.name]);
  assert.throws(() => missingAssets([file], [], false), /lacks/);
  for (const edit of [{ size: 6 }, { digest: null }, { state: 'new' }, { name: 'other' }]) {
    assert.throws(() => missingAssets([file], [{ ...uploaded, ...edit }], true), /differs/);
  }
});

for (const channel of [stable, { ...preview, distribution: 'github' }]) {
  test(`draft upload resumes and publishes ${channel.tag} in its channel`, (t) => {
    const { parts, out } = fixture(t, channel);
    aggregate(parts, out, channel);
    const releases = [];
    const uploads = [];
    let latest = false;
    let interrupt = true;
    function gh(...args) {
      if (args[0] === 'api') {
        if (args.includes('--jq')) return channel.commit;
        if (args.at(-1).includes('/assets?')) return JSON.stringify([uploads]);
        return JSON.stringify([releases]);
      }
      assert.equal(args[0], 'release');
      switch (args[1]) {
        case 'create':
          assert.ok(args.includes('--draft') && args.includes('--verify-tag'));
          assert.equal(args[args.indexOf('--target') + 1], channel.commit);
          releases.push({ id: 1, tag_name: channel.tag, name: `Pillxa ${channel.tag}`, body: readFileSync(path.join(out, 'release.md'), 'utf8'), assets: uploads, draft: true, prerelease: args.includes('--prerelease') });
          break;
        case 'upload': {
          assert.ok(!args.includes('--clobber'));
          if (interrupt && uploads.length === 1) throw new Error('connection interrupted');
          const file = args[3];
          uploads.push({ name: path.basename(file), state: 'uploaded', size: readFileSync(file).length, digest: `sha256:${digest(file)}` });
          break;
        }
        case 'edit':
          assert.equal(uploads.length, 7);
          assert.ok(args.includes('--draft=false') && args.includes(channel.prerelease ? '--latest=false' : '--latest'));
          releases[0].draft = false;
          latest = !channel.prerelease;
          break;
        default: assert.fail(`Unexpected gh command: ${args}`);
      }
      return '';
    }
    assert.throws(() => publishBundle(out, preview, gh), /GitHub distribution/);
    assert.throws(() => publishBundle(out, channel, gh), /interrupted/);
    assert.equal(latest, false);
    assert.equal(releases[0].draft, true);
    interrupt = false;
    publishBundle(out, channel, gh);
    assert.equal(latest, !channel.prerelease);
    publishBundle(out, channel, gh);
    assert.equal(uploads.length, 7);
    assert.equal(releases.length, 1);
    uploads[0].digest = 'changed';
    assert.throws(() => publishBundle(out, channel, gh), /differs/);
  });
}

test('coverage gates reject empty reports, absent and unregistered modules and decreases', () => {
  const input = 'SF:lib/model/data.dart\nDA:1,1\nDA:2,0\nend_of_record\n';
  const limits = { total: 50, modules: { model: 50 } };
  checkCoverage(input + 'SF:lib/model/data.g.dart\nDA:1,0\n', limits, ['model']);
  assert.throws(() => checkCoverage('', limits, ['model']), /Empty/);
  assert.throws(() => checkCoverage(input, limits, ['model', 'new']), /modules differ/);
  assert.throws(() => checkCoverage(input, { total: 50, modules: { model: 50, new: 50 } }, ['model', 'new']), /Empty/);
  assert.throws(() => checkCoverage(input, { ...limits, total: 51 }, ['model']), /below/);
});

function versionRepo(t) {
  const dir = workspace(t);
  const git = (...args) => execFileSync('git', ['-c', 'user.name=Pillxa Test', '-c', 'user.email=ci@example.invalid', '-c', 'core.autocrlf=false', '-c', 'commit.gpgSign=false', '-c', 'tag.gpgSign=false', ...args], { cwd: dir, encoding: 'utf8' }).trim();
  for (const sub of ['scripts/ci', 'apps/client']) mkdirSync(path.join(dir, sub), { recursive: true });
  const script = path.join(dir, 'scripts/ci/release.mjs');
  for (const name of ['release.mjs', 'android.ps1', 'sdk.ps1']) cpSync(path.join(root, 'scripts/ci', name), path.join(dir, 'scripts/ci', name));
  writeFileSync(path.join(dir, 'apps/client/pubspec.yaml'), 'version: 1.2.3+43\n');
  writeFileSync(path.join(dir, 'CHANGELOG.md'), notes);
  git('init', '-q', '-b', 'main');
  git('add', '.');
  git('commit', '-qm', 'fixture');
  git('update-ref', 'refs/remotes/origin/main', 'HEAD');
  return { dir, script, git };
}

test('event gates use the checked-out tag commit, with local Git fixtures only', (t) => {
  const { dir, script, git } = versionRepo(t);
  git('tag', '-a', stable.tag, '-m', 'annotated stable');
  git('tag', preview.tag);
  const output = path.join(dir, 'outputs');
  function plan(event, type, ref, repo = repository, floor = '42') {
    writeFileSync(output, '');
    const result = spawnSync(process.execPath, [script, 'plan'], { encoding: 'utf8', env: {
      ...process.env, GITHUB_EVENT_NAME: event, GITHUB_REF_TYPE: type, GITHUB_REF_NAME: ref, GITHUB_REPOSITORY: repo,
      GITHUB_RUN_NUMBER: '5', GITHUB_OUTPUT: output, PILLXA_ANDROID_VERSION_FLOOR: floor,
    } });
    return { status: result.status, error: result.stderr, output: readFileSync(output, 'utf8') };
  }
  assert.match(plan('push', 'branch', 'main').output, /kind=check/);
  assert.match(plan('pull_request', 'branch', 'x').output, /kind=check/);
  assert.match(plan('workflow_dispatch', 'tag', stable.tag).output, /kind=candidate/);
  assert.match(plan('push', 'tag', stable.tag, 'fork/Pillxa').output, /kind=check/);
  assert.match(plan('push', 'tag', stable.tag).output, /kind=stable/);
  assert.match(plan('push', 'tag', preview.tag).output, /kind=candidate/);
  assert.match(plan('push', 'tag', 'v1.x').error, /Invalid Pillxa tag/);
  assert.notEqual(plan('push', 'tag', stable.tag, repository, '').status, 0);
  git('checkout', '-qb', 'side');
  git('commit', '--allow-empty', '-qm', 'off main');
  assert.match(plan('push', 'tag', stable.tag).error, /Moved tag or wrong checkout/);
  git('tag', '-f', stable.tag, 'HEAD');
  assert.notEqual(plan('push', 'tag', stable.tag).status, 0);
});

test('removing an older changelog entry cannot reuse a tagged Android versionCode', (t) => {
  const { dir, script, git } = versionRepo(t);
  mkdirSync(path.join(dir, '.github/workflows'), { recursive: true });
  writeFileSync(path.join(dir, '.github/workflows/client.yml'), 'name: fixture');
  git('add', '.github');
  git('commit', '-qm', 'adopt client workflow');
  git('tag', stable.tag);
  writeFileSync(path.join(dir, 'CHANGELOG.md'), '## 1.2.4+43\n\n- new\n');
  writeFileSync(path.join(dir, 'apps/client/pubspec.yaml'), 'version: 1.2.4+43\n');
  git('commit', '-qam', 'accidentally reuse the previous build');
  git('update-ref', 'refs/remotes/origin/main', 'HEAD');
  git('tag', 'v1.2.4');
  const result = spawnSync(process.execPath, [script, 'check-tag', 'v1.2.4'], { encoding: 'utf8' });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /must exceed earlier client tag v1\.2\.3/);
});

test('an unsigned production build fails before starting Flutter or Gradle', (t) => {
  const { dir } = versionRepo(t);
  const env = { ...process.env, PILLXAI_SIGNING_CERT_SHA256: 'a'.repeat(64) };
  for (const key of ['STORE', 'KEY_ALIAS', 'STORE_PASSWORD', 'KEY_PASSWORD']) delete env['PILLXAI_SIGNING_' + key];
  const result = spawnSync('pwsh', ['-NoProfile', '-File', path.join(dir, 'scripts/ci/android.ps1'), '-Tag', stable.tag], { env, encoding: 'utf8' });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /Missing release signing input: PILLXAI_SIGNING_STORE/);
});
