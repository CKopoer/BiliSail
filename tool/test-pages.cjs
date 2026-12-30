const assert = require('node:assert/strict');
const { test } = require('node:test');
const { execFileSync, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { buildPages } = require('./build-pages.cjs');

const base = 'https://github.com/CKopoer/BiliSail/releases';
const ipa = {
  state: 'uploaded', size: 12345678, name: 'BiliSail-1.3.4+7-ios-arm64-unsigned.ipa',
  browser_download_url: base + '/download/v1.3.4%2B7/BiliSail-1.3.4%2B7-ios-arm64-unsigned.ipa',
  digest: 'sha256:' + 'a'.repeat(64),
};
const release = {
  tag_name: 'v1.3.4+7', html_url: base + '/tag/v1.3.4%2B7', published_at: '2026-12-27T07:27:33Z',
  assets: [ipa], body: '<script>alert(1)</script>',
};
const info = {
  bundleIdentifier: 'dev.bilisail.bilisail', version: '1.3.4', buildVersion: '7',
  minOSVersion: '15.0', privacy: { NSPhotoLibraryUsageDescription: '选择图片' },
};

function readSoftware(html) {
  const match = html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/);
  assert.ok(match, 'Expected software JSON-LD');
  return JSON.parse(match[1]);
}

test('release events refresh Pages from master without deploying a tag', () => {
  const pages = fs.readFileSync('.github/workflows/pages.yml', 'utf8');
  const readme = fs.readFileSync('.github/workflows/readme-downloads.yml', 'utf8');
  assert.doesNotMatch(pages, /^  release:/m);
  const upstream = /  workflow_run:\s+workflows: \[(.+)\]\s+types: \[completed\]/.exec(pages)[1];
  assert.equal(upstream, /^name: (.+)$/m.exec(readme)[1]);
  const types = /  release:\s+types: \[(.+)\]/.exec(readme)[1].split(/,\s*/);
  assert.deepEqual(types.sort(), ['deleted', 'edited', 'published', 'released', 'unpublished']);

  const condition = /  build:\s+if: >-\s+([\s\S]+?)\s+runs-on:/.exec(pages)[1];
  const build = new Function('github', `return (${condition});`);
  const master = { repository: 'CKopoer/BiliSail', ref: 'refs/heads/master' };
  const tag = 'refs/tags/v1.3.4+9';
  const refresh = { ...master, event_name: 'workflow_run', event: { workflow_run: { event: 'release' } } };
  assert.equal(build(refresh), true);
  assert.equal(build({ ...refresh, repository: 'other/BiliSail' }), false);
  assert.equal(build({ ...refresh, ref: tag }), false);
  assert.equal(build({ ...refresh, event: { workflow_run: { event: 'workflow_dispatch' } } }), false);
  assert.equal(build({ ...master, event_name: 'push' }), true);
  assert.equal(build({ ...master, event_name: 'workflow_dispatch' }), true);
  assert.equal(build({ ...master, event_name: 'workflow_dispatch', ref: tag }), false);
  assert.match(pages, /  deploy:\s+needs: build/);
});

test('metadata and sitemap describe the canonical site and the same stable downloads', () => {
  const home = 'https://ckopoer.github.io/BiliSail/';
  const cert = {
    ...ipa, name: ipa.name.replace('ios-arm64-unsigned.ipa', 'windows-x64.cer'),
    browser_download_url: ipa.browser_download_url.replace('ios-arm64-unsigned.ipa', 'windows-x64.cer'),
  };
  const { html, sitemap } = buildPages({ ...release, assets: [ipa, cert] }, () => info);
  const app = readSoftware(html);
  assert.equal(app['@type'], 'SoftwareApplication');
  assert.equal(app.softwareVersion, '1.3.4+7');
  assert.equal(app.releaseNotes, release.html_url);
  assert.equal(app.url, home);
  assert.equal(app.offers.price, 0);
  assert.deepEqual(app.downloadUrl, [ipa.browser_download_url]);
  assert.ok(html.includes(`href="${cert.browser_download_url}"`));
  assert.ok(html.includes(`<link rel="canonical" href="${home}">`));
  assert.ok(html.includes(`<meta name="description" content="${app.description}">`));
  assert.match(html, /<title>[^<]*哔帆 BiliSail[^<]*B 站第三方客户端<\/title>/);
  assert.deepEqual([...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map(match => match[1]), [home]);
});

test('site verification tags are optional and accept only public codes', () => {
  const empty = { ...release, assets: [] };
  const { html } = buildPages(empty);
  assert.doesNotMatch(html, /google-site-verification|msvalidate\.01/);
  assert.deepEqual(readSoftware(html).downloadUrl, []);
  const verified = buildPages(empty, undefined, {
    GOOGLE_SITE_VERIFICATION: ' google_test-1 ', BING_SITE_VERIFICATION: 'AB0123',
  }).html.split('</head>')[0];
  assert.ok(verified.includes('<meta name="google-site-verification" content="google_test-1">'));
  assert.ok(verified.includes('<meta name="msvalidate.01" content="AB0123">'));
  assert.throws(() => buildPages(empty, undefined, {
    GOOGLE_SITE_VERIFICATION: '"><script>alert(1)</script>',
  }), /content value/);
});

test('one stable URL for README, site and both clients, including build-only updates', () => {
  const { html, source } = buildPages(release, () => info);
  assert.equal(source.sourceURL, 'https://ckopoer.github.io/BiliSail/apps.json');
  assert.ok(fs.readFileSync('README.md', 'utf8').includes(source.sourceURL));
  assert.equal(source.apps.length, 1);
  const app = source.apps[0];
  assert.equal(app.bundleIdentifier, info.bundleIdentifier);
  assert.deepEqual(app.appPermissions.privacy, info.privacy);
  assert.deepEqual(app.versions, [{
    version: '1.3.4', buildVersion: '7', buildNumber: '7', marketingVersion: '1.3.4+7',
    minOSVersion: '15.0', date: release.published_at, size: ipa.size, sha256: 'a'.repeat(64),
    localizedDescription: release.body, downloadURL: ipa.browser_download_url,
  }]);
  assert.ok(!html.includes(release.body));
  for (const scheme of ['sidestore', 'livecontainer']) {
    for (const [action, expected] of [['source', source.sourceURL], ['install', ipa.browser_download_url]]) {
      const prefix = scheme + '://' + action + '?url=';
      const href = html.split('href="' + prefix)[1].split('"')[0];
      assert.equal(new URL(prefix + href).searchParams.get('url'), expected);
    }
  }
  assert.ok(!html.includes('{{'));
});

test('incomplete releases never reuse an older IPA or publish an install link', () => {
  const partial = { ...release, assets: [
    { ...ipa, state: 'starter' }, { ...ipa, name: ipa.name.replace('+7', '+2') },
    { ...ipa, name: ipa.name.replace('ios-arm64-unsigned.ipa', 'android-arm64.apk'),
      browser_download_url: ipa.browser_download_url.replace('ios-arm64-unsigned.ipa', 'android-arm64.apk') },
  ] };
  const { html, source } = buildPages(partial);
  assert.deepEqual(source.apps, []);
  assert.deepEqual(readSoftware(html).downloadUrl, [partial.assets[2].browser_download_url]);
  assert.match(html, /android-arm64\.apk/);
  assert.doesNotMatch(html, /:\/\/install\?|\.ipa"/);
  assert.match(html, /未签名 IPA · 暂未提供/);
});

test('rejects mismatched release, IPA identity and malformed metadata', () => {
  for (const override of [{ draft: true }, { prerelease: true }, { html_url: release.html_url.replace('CKopoer', 'Other') },
    { assets: [{ ...ipa, digest: 'sha256:invalid' }] },
    { assets: [{ ...ipa, browser_download_url: ipa.browser_download_url + '?x=1' }] }]) {
    assert.throws(() => buildPages({ ...release, ...override }, () => info));
  }
  for (const override of [{ bundleIdentifier: 'other' }, { buildVersion: '2' }, { version: '1.3.4+7' }]) {
    assert.throws(() => buildPages(release, () => ({ ...info, ...override })));
  }
});

test('reads a binary plist only after verifying the release length and digest', (t) => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'bilisail-pages-'));
  const file = path.join(temp, 'sample.ipa');
  t.after(() => { fs.rmSync(file, { force: true }); fs.rmdirSync(temp); });
  execFileSync('python', ['-c', `
import sys, plistlib, zipfile
info = dict(CFBundleIdentifier="dev.bilisail.bilisail", CFBundleShortVersionString="1.3.4",
            CFBundleVersion="7", MinimumOSVersion="15.0", NSPhotoLibraryUsageDescription="选择图片")
with zipfile.ZipFile(sys.argv[1], 'w') as archive:
    archive.writestr("Payload/Runner.app/Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
`, file]);
  const data = fs.readFileSync(file);
  const hash = createHash('sha256').update(data).digest('hex');
  const inspect = (size, digest) => spawnSync('python', ['tool/pages-ipa.py', file, String(size), digest], { encoding: 'utf8' });
  const result = inspect(data.length, hash);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(result.stdout), info);
  assert.match(inspect(data.length + 1, hash).stderr, /length mismatch/);
  assert.match(inspect(data.length, '0'.repeat(64)).stderr, /SHA-256 mismatch/);
});
