// Generate an entirely static project site. No API requests or tokens in the browser.
const fs = require('node:fs');
const { execFileSync } = require('node:child_process');
const { releaseDownloads } = require('./update-readme-downloads.cjs');

const home = 'https://ckopoer.github.io/BiliSail/';
const feed = home + 'apps.json';
const icon = home + 'icon.png';
const ipaSuffix = 'ios-arm64-unsigned.ipa';
const title = '哔帆 BiliSail · 开源跨平台 B 站第三方客户端';
const description = '哔帆（BiliSail）是免费开源的哔哩哔哩（Bilibili）第三方客户端，支持多标签浏览、独立播放窗口、离线弹幕和电视遥控。下载 Windows、macOS、Linux、Android、Android TV 和 iOS 版。';

function verificationTags({ GOOGLE_SITE_VERIFICATION, BING_SITE_VERIFICATION }) {
  const tags = [];
  for (const [name, value] of [
    ['google-site-verification', GOOGLE_SITE_VERIFICATION],
    ['msvalidate.01', BING_SITE_VERIFICATION],
  ]) {
    if (!value) continue;
    const code = value.trim();
    if (!/^[A-Za-z0-9_-]+$/.test(code)) {
      throw new Error(`Expected only the content value of the ${name} meta tag.`);
    }
    tags.push(`<meta name="${name}" content="${code}">`);
  }
  return tags.join('\n  ');
}

function appSource(release, ipa, info) {
  const source = {
    name: '哔帆 BiliSail',
    identifier: 'dev.bilisail.source',
    sourceURL: feed,
    websiteURL: home,
    iconURL: icon,
    tintColor: 'EF547D',
    apps: [],
  };
  if (!ipa) return source;

  const [version, buildVersion] = release.tag_name.replace(/^v/, '').split('+');
  if (info.bundleIdentifier !== 'dev.bilisail.bilisail' ||
      info.version !== version || info.buildVersion !== buildVersion) {
    throw new Error('The released IPA does not match the BiliSail bundle ID or tag.');
  }
  if (!/^sha256:[a-f0-9]{64}$/.test(ipa.digest) || !Number.isSafeInteger(ipa.size) || ipa.size <= 0) {
    throw new Error('Expected a SHA-256 and byte length from GitHub.');
  }
  source.apps.push({
    name: '哔帆 BiliSail',
    bundleIdentifier: info.bundleIdentifier,
    developerName: 'CKopoer',
    subtitle: '跨平台 Bilibili 第三方客户端',
    localizedDescription: '浏览推荐和动态，观看视频、番剧、直播和课程。支持弹幕、字幕、播放队列和离线下载。',
    iconURL: icon,
    tintColor: source.tintColor,
    appPermissions: { entitlements: [], privacy: info.privacy },
    versions: [{
      version, buildVersion,
      // LiveContainer uses buildNumber for the version displayed in Sources.
      buildNumber: buildVersion,
      marketingVersion: version + '+' + buildVersion,
      date: new Date(release.published_at).toISOString().replace('.000Z', 'Z'),
      localizedDescription: release.body?.trim() || release.html_url,
      downloadURL: ipa.browser_download_url,
      size: ipa.size,
      sha256: ipa.digest.slice(7),
      minOSVersion: info.minOSVersion,
    }],
  });
  return source;
}

function buildPages(release, inspect, verification = {}) {
  const { version, assets } = releaseDownloads(release);
  const ipa = assets.get(ipaSuffix);
  const source = appSource(release, ipa, ipa && inspect(ipa));
  const software = {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    name: 'BiliSail',
    alternateName: '哔帆',
    description,
    url: home,
    image: icon,
    screenshot: ['desktop-home.jpg', 'desktop-playback.jpg', 'android-playback.jpg'].map(file => home + file),
    sameAs: 'https://github.com/CKopoer/BiliSail',
    license: 'https://github.com/CKopoer/BiliSail/blob/master/LICENSE',
    applicationCategory: 'MultimediaApplication',
    operatingSystem: ['Windows', 'macOS', 'Linux', 'Android', 'Android TV', 'iOS'],
    softwareVersion: version,
    releaseNotes: release.html_url,
    downloadUrl: [...assets.values()].filter(asset => !asset.name.endsWith('.cer'))
      .map(asset => asset.browser_download_url),
    offers: { '@type': 'Offer', price: 0, priceCurrency: 'CNY', url: home + '#downloads' },
  };
  const values = {
    title, description, verification: verificationTags(verification),
    software: JSON.stringify(software).replaceAll('<', '\\u003c'),
    home, feed, tag: release.tag_name, release: release.html_url,
    date: new Date(release.published_at).toISOString().slice(0, 10),
    sourceURL: encodeURIComponent(feed),
    ipaURL: ipa?.browser_download_url,
    installURL: ipa && encodeURIComponent(ipa.browser_download_url),
  };
  // Keep free-form release notes out of the HTML and JSON-LD.
  const html = fs.readFileSync('site/index.html', 'utf8')
    .replace(/{{#ipa}}([\s\S]*?){{\/ipa}}/g, (_, block) => ipa ? block : '')
    .replace(/{{file ([\w.-]+)\|([^}]+)}}/g, (_, suffix, title) => {
      const asset = assets.get(suffix);
      if (!asset) return `<span class="missing">${title} · 暂未提供</span>`;
      const size = asset.size < 1024 * 1024
        ? Math.ceil(asset.size / 1024) + ' KB'
        : (asset.size / (1024 * 1024)).toFixed(1) + ' MB';
      return `<a class="file" href="${asset.browser_download_url}">${title} <small>${size}</small><svg aria-hidden="true"><use href="#down"/></svg></a>`;
    })
    .replace(/{{(\w+)}}/g, (_, key) => {
      if (typeof values[key] !== 'string') throw new Error('Invalid page variable: ' + key);
      return values[key];
    });
  if (html.includes('{{')) throw new Error('Unresolved page template placeholder');
  const sitemap = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${home}</loc></url>
</urlset>
`;
  return { html, source, sitemap };
}

if (require.main === module) {
  const [jsonPath, ipaPath] = process.argv.slice(2);
  const release = JSON.parse(fs.readFileSync(jsonPath, 'utf8'));
  const out = 'build/pages';
  // A clean checkout has no build directory for the temporary IPA either.
  fs.mkdirSync(out, { recursive: true });
  const { html, source, sitemap } = buildPages(release, (ipa) => {
    const path = ipaPath ?? 'build/pages-release.ipa';
    if (!ipaPath) {
      execFileSync('curl', ['--fail', '--location', '--silent', '--show-error', '--proto', '=https',
        '--retry', '2', '--max-time', '100', '--output', path, ipa.browser_download_url]);
    }
    return JSON.parse(execFileSync('python', ['tool/pages-ipa.py', path, String(ipa.size), ipa.digest.slice(7)]));
  }, process.env);
  fs.writeFileSync(out + '/index.html', html);
  fs.writeFileSync(out + '/sitemap.xml', sitemap);
  fs.writeFileSync(out + '/apps.json', JSON.stringify(source, null, 2) + '\n');
  for (const name of ['site.css', 'site.js', 'coast.svg']) fs.copyFileSync('site/' + name, out + '/' + name);
  for (const [name, width] of [['desktop-home.jpg', 1280], ['desktop-playback.jpg', 0], ['android-playback.jpg', 360]]) {
    const original = 'docs/screenshots/' + name;
    fs.copyFileSync(original, out + '/' + name);
    if (!width) continue;
    const preview = out + '/preview-' + name;
    try {
      // Ubuntu's ImageMagick 6 exposes convert. Windows' convert.exe is unrelated.
      execFileSync(process.platform === 'linux' ? 'convert' : 'magick',
        [original, '-thumbnail', width + 'x>', '-strip', '-quality', '84', preview]);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      fs.copyFileSync(original, preview);
    }
  }
  fs.copyFileSync('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png', out + '/icon.png');
  console.log('Built ' + release.tag_name + ' with ' + source.apps.length + ' iOS app(s).');
}
module.exports = { buildPages };
