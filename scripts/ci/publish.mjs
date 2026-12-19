import { execFileSync } from 'node:child_process';
import { readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkFloor, context, isReleaseTagPush, digest, repository, requireThat, verifyBundle } from './release.mjs';

// Compare before writing, including on a retry after some draft uploads succeeded.
export function missingAssets(expected, remote, draft) {
  const remaining = new Map(expected.map((file) => [file.name, file]));
  for (const asset of remote) {
    const local = remaining.get(asset.name);
    requireThat(local && asset.state === 'uploaded' && asset.size === local.size && asset.digest === `sha256:${local.sha256}`, `Existing Release asset differs: ${asset.name}`);
    remaining.delete(asset.name);
  }
  requireThat(draft || remaining.size === 0, `Published Release lacks: ${[...remaining.keys()].join(', ')}`);
  return [...remaining.keys()];
}

function publish(folder) {
  const env = process.env;
  requireThat(isReleaseTagPush(env), 'GitHub Releases is disabled for this event or repository');
  const sha = execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
  const v = context(env.GITHUB_REF_NAME, sha);
  if (!v.prerelease) checkFloor(v.buildNumber, env.PILLXA_ANDROID_VERSION_FLOOR);
  const gh = (...args) => execFileSync('gh', args, { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 }).trim();
  publishBundle(folder, v, gh);
}

export function publishBundle(folder, v, gh) {
  requireThat(v.distribution === 'github' && v.sourceState === 'commit', 'GitHub Release requires GitHub distribution and a clean commit');
  const local = verifyBundle(folder, v).map((name) => ({
    name, size: statSync(path.join(folder, name)).size, sha256: digest(path.join(folder, name)),
  }));
  const api = `repos/${repository}`;
  const releases = () => JSON.parse(gh('api', '--paginate', '--slurp', `${api}/releases?per_page=100`)).flat();
  const checkRef = () => requireThat(gh('api', `${api}/commits/${v.tag}`, '--jq', '.sha') === v.commit, `Remote tag moved: ${v.tag}`);
  const bodyFile = path.join(folder, 'release.md');
  const body = readFileSync(bodyFile, 'utf8').trim();
  const title = `Pillxa ${v.tag}`;
  const all = releases();
  let release = all.find((r) => r.tag_name === v.tag);
  checkRef();
  if (!v.prerelease && (!release || release.draft)) {
    for (const old of all.filter((r) => !r.draft && !r.prerelease && r.tag_name !== v.tag)) {
      if (!old.assets.some((a) => /^Pillxa-.+-android-arm64\.apk$/.test(a.name))) continue;
      const manifest = old.assets.find((a) => a.name === 'manifest.json');
      if (!manifest) continue; // Earlier distribution is covered by the operator's installed-version floor.
      const previous = JSON.parse(gh('api', '-H', 'Accept: application/octet-stream', `${api}/releases/assets/${manifest.id}`));
      requireThat(previous.tag === old.tag_name && Number.isSafeInteger(previous.buildNumber) && v.buildNumber > previous.buildNumber, `versionCode must exceed ${old.tag_name} (${previous.buildNumber})`);
    }
  }
  if (!release) {
    gh('release', 'create', v.tag, '--repo', repository, '--draft', '--verify-tag', '--target', v.commit, '--title', title, '--notes-file', bodyFile, ...(v.prerelease ? ['--prerelease'] : []));
    release = releases().find((r) => r.tag_name === v.tag);
  }
  requireThat(release && release.name === title && release.prerelease === v.prerelease && release.body?.replaceAll('\r\n', '\n').trim() === body.replaceAll('\r\n', '\n'), `Existing Release notes or channel differ: ${v.tag}`);
  const remoteAssets = () => JSON.parse(gh('api', '--paginate', '--slurp', `${api}/releases/${release.id}/assets?per_page=100`)).flat();
  const missing = missingAssets(local, remoteAssets(), release.draft);
  if (!release.draft) {
    console.log(`Verified existing Release ${v.tag}.`);
    return;
  }
  for (const name of missing) gh('release', 'upload', v.tag, path.join(folder, name), '--repo', repository);
  missingAssets(local, remoteAssets(), false);
  checkRef();
  gh('release', 'edit', v.tag, '--repo', repository, '--draft=false', v.prerelease ? '--latest=false' : '--latest');
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { publish(process.argv[2]); }
  catch (error) { console.error(error.message); process.exitCode = 1; }
}
