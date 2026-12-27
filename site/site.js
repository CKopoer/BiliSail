const platforms = [...document.querySelectorAll('.platforms a')];
const packages = [...document.querySelectorAll('.packages section')];

function suggestedPlatform() {
  const ua = navigator.userAgent;
  if (/iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return '#ios';
  if (/Android/.test(ua)) return '#android';
  if (/Macintosh/.test(ua)) return '#macos';
  if (/Linux/.test(ua)) return '#linux';
  return '#windows';
}

function showPlatform(hash) {
  for (const link of platforms) {
    if (link.hash === hash) link.setAttribute('aria-current', 'true');
    else link.removeAttribute('aria-current');
  }
  for (const section of packages) section.hidden = '#' + section.id !== hash;
}

// Keep all packages available to readers without JavaScript, and support links to a platform.
function followHash() {
  if (!platforms.some(link => link.hash === location.hash)) return;
  showPlatform(location.hash);
  document.querySelector('#downloads').scrollIntoView();
}
showPlatform(suggestedPlatform());
followHash();
window.addEventListener('hashchange', followHash);
for (const link of platforms) {
  link.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    showPlatform(link.hash);
    history.replaceState(null, '', link.hash);
  });
}

const menu = document.querySelector('.menu');
function setMenu(open) {
  menu.setAttribute('aria-expanded', String(open));
  document.querySelector('nav').classList.toggle('open', open);
}
menu.addEventListener('click', () => setMenu(menu.getAttribute('aria-expanded') !== 'true'));
document.addEventListener('click', event => {
  if (!menu.contains(event.target)) setMenu(false);
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
    setMenu(false);
    menu.focus();
  }
});

const notice = document.querySelector('#notice');
let timer;
for (const button of document.querySelectorAll('[data-copy]')) {
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(button.dataset.copy);
      notice.textContent = '已复制到剪贴板';
      clearTimeout(timer);
      timer = setTimeout(() => { notice.textContent = ''; }, 2200);
    } catch {
      window.prompt('请手动复制链接', button.dataset.copy);
    }
  });
}

const shots = [
  ['desktop-home.jpg', '桌面端 · 首页推荐'],
  ['desktop-playback.jpg', '桌面端 · 视频播放'],
  ['android-playback.jpg', '手机端 · 合集选集'],
];
const dialog = document.querySelector('dialog');
const image = dialog.querySelector('img');
const [closePreview, previous, next] = dialog.querySelectorAll('button');
let index;
function displayShot(position) {
  index = (position + shots.length) % shots.length;
  const [url, title] = shots[index];
  image.src = url;
  image.alt = title;
  dialog.querySelector('span').textContent = title + '　' + (index + 1) + ' / ' + shots.length;
}
for (const link of document.querySelectorAll('[data-preview]')) {
  link.addEventListener('click', event => {
    if (!dialog.showModal || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    displayShot(Number(link.dataset.preview));
    dialog.showModal();
  });
}
previous.onclick = () => displayShot(index - 1);
next.onclick = () => displayShot(index + 1);
closePreview.onclick = () => dialog.close();
dialog.addEventListener('click', event => {
  if (event.target === dialog) dialog.close();
});
dialog.addEventListener('keydown', event => {
  if (event.key === 'ArrowRight') next.click();
  if (event.key === 'ArrowLeft') previous.click();
});
