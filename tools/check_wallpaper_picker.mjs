#!/usr/bin/env node
// Geometry and interaction checks for the wallpaper picker design. Local and disposable.
import {spawn} from 'node:child_process';
import {mkdtemp, readFile, rm} from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {createServer} from 'node:http';
import {createReadStream, statSync} from 'node:fs';
import {extname, join, normalize} from 'node:path';

const root = process.cwd();
const mime = {'.html':'text/html; charset=utf-8','.jpg':'image/jpeg','.png':'image/png','.svg':'image/svg+xml','.js':'text/javascript','.css':'text/css'};
const server = createServer((req, res) => {
  const pathname = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname);
  const file = normalize(join(root, pathname));
  if (!file.startsWith(root)) { res.writeHead(403).end(); return; }
  try {
    if (!statSync(file).isFile()) throw Error('not a file');
    res.writeHead(200, {'content-type': mime[extname(file)] || 'application/octet-stream'});
    createReadStream(file).pipe(res);
  } catch { res.writeHead(404).end(); }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const base = 'http://127.0.0.1:' + server.address().port + '/design/wallpaper-picker/index.html';
const profile = await mkdtemp(path.join(os.tmpdir(), 'lynk-picker-check-'));
const chrome = spawn('google-chrome', ['--headless=new', '--disable-gpu', '--no-sandbox', '--hide-scrollbars', '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=0', '--user-data-dir=' + profile, 'about:blank'], {stdio: ['ignore', 'ignore', 'pipe']});
let stderr = '';
chrome.stderr.on('data', chunk => { stderr += chunk; });
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const failures = [];
const check = (name, pass) => { if (!pass) failures.push(name); console.log((pass ? 'ok   ' : 'FAIL ') + name); };

try {
  let port;
  for (let i = 0; i < 120; i++) {
    try { port = (await readFile(path.join(profile, 'DevToolsActivePort'), 'utf8')).split('\n')[0]; break; } catch {}
    if (chrome.exitCode !== null) throw Error(stderr);
    await delay(100);
  }
  if (!port) throw Error('chrome did not expose a debugging port');
  const tab = await (await fetch('http://127.0.0.1:' + port + '/json/new?about:blank', {method: 'PUT'})).json();
  const ws = new WebSocket(tab.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { ws.addEventListener('open', resolve, {once: true}); ws.addEventListener('error', reject, {once: true}); });
  let seq = 0;
  const pending = new Map();
  const errors = [];
  ws.addEventListener('message', event => {
    const message = JSON.parse(event.data);
    const waiting = pending.get(message.id);
    if (waiting) {
      pending.delete(message.id);
      message.error ? waiting.reject(Error(JSON.stringify(message.error))) : waiting.resolve(message.result);
    }
    if (message.method === 'Runtime.exceptionThrown') errors.push(message.params.exceptionDetails.text);
  });
  const send = (method, params = {}) => new Promise((resolve, reject) => {
    const id = ++seq;
    pending.set(id, {resolve, reject});
    ws.send(JSON.stringify({id, method, params}));
  });
  const evaluate = async expression => {
    const result = await send('Runtime.evaluate', {expression, awaitPromise: true, returnByValue: true});
    if (result.exceptionDetails) throw Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
    return result.result.value;
  };
  await send('Page.enable');
  await send('Runtime.enable');
  await send('Emulation.setDeviceMetricsOverride', {width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false});

  const open = async query => {
    await send('Page.navigate', {url: base + '?export=1&' + query});
    for (let i = 0; i < 120; i++) {
      if (await evaluate("document.documentElement.dataset.ready === '1'")) break;
      await delay(50);
    }
    await evaluate("(async () => { await document.fonts.ready; await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); return true; })()");
  };

  const geometry = async label => {
    const result = await evaluate("(() => {" +
      "const app = document.querySelector('.app').getBoundingClientRect();" +
      "const nodes = [...document.querySelectorAll('.shell *')].filter(el => {" +
      "  const style = getComputedStyle(el);" +
      "  if (style.display === 'none' || style.visibility === 'hidden') return false;" +
      "  return el.getBoundingClientRect().width > 0;" +
      "});" +
      "const outside = nodes.filter(el => {" +
      "  const r = el.getBoundingClientRect();" +
      "  return r.left < app.left - 1 || r.right > app.right + 1 || r.top < app.top - 1 || r.bottom > app.bottom + 1;" +
      "}).map(el => (el.className || el.tagName) + ' ' + (el.id || ''));" +
      "const brokenImages = [...document.querySelectorAll('.thumb img')].filter(img => !img.complete || img.naturalWidth === 0).map(img => img.src);" +
      "const squeezed = [...document.querySelectorAll('.spec b, .detail-row b, .info-title, .nav-label')]" +
      "  .filter(el => getComputedStyle(el).display !== 'none' && el.scrollWidth > el.clientWidth + 2)" +
      "  .map(el => el.textContent.trim());" +
      "return {doc: {w: document.documentElement.scrollWidth, h: document.documentElement.scrollHeight}, outside, brokenImages, squeezed};" +
    "})()");
    check(label + ' fits 1920x1080', result.doc.w <= 1920 && result.doc.h <= 1080);
    check(label + ' no element outside canvas', result.outside.length === 0);
    check(label + ' thumbnails loaded', result.brokenImages.length === 0);
    if (result.outside.length) console.log('  outside: ' + result.outside.slice(0, 8).join(', '));
    if (result.brokenImages.length) console.log('  broken: ' + result.brokenImages.slice(0, 4).join(', '));
    if (result.squeezed.length) console.log('  ellipsized: ' + result.squeezed.join(' | '));
  };

  const states = [
    ['glass select', 'theme=glass&state=select'],
    ['glass preview', 'theme=glass&state=preview'],
    ['glass qr', 'theme=glass&state=qr'],
    ['night select', 'theme=night&state=select'],
    ['classic select', 'theme=classic&state=select'],
    ['glass transferred empty', 'theme=glass&state=select&folder=transferred'],
    ['glass images only', 'theme=glass&state=select&folder=image'],
    ['glass videos only', 'theme=glass&state=select&folder=video']
  ];
  for (const [label, query] of states) {
    await open(query);
    await geometry(label);
  }

  await open('theme=glass&state=select');
  await evaluate("document.querySelector('.file-card[data-id=warm-dawn]') || 0; true");
  await evaluate("document.querySelectorAll('.file-card')[5].click(); true");
  check('card click updates inspector', await evaluate("document.querySelector('#infoName').textContent === 'warm-dawn.jpg'"));
  check('image hides video transport', await evaluate("document.querySelector('#heroPlay').classList.contains('hidden')"));
  check('image spec labels switch to format and ratio', await evaluate("document.querySelector('#specGrid').children[1].querySelector('span').textContent === '格式'"));
  await evaluate("document.querySelector('[data-filter=video]').click(); true");
  check('video filter narrows grid to 3', await evaluate("document.querySelectorAll('.file-card').length === 3"));
  await evaluate("document.querySelector('[data-folder=transferred]').click(); true");
  check('empty folder shows empty state', await evaluate("document.querySelector('#emptyState').classList.contains('show')"));
  check('empty folder idles inspector', await evaluate("document.querySelector('.inspector').classList.contains('is-idle')"));
  check('nav counts keep local totals', await evaluate("document.querySelector('[data-count=all]').textContent === '9'"));
  await evaluate("document.querySelector('#emptyQr').click(); true");
  check('empty state opens transfer sheet', await evaluate("document.querySelector('#qrOverlay').classList.contains('show')"));
  await evaluate("document.querySelector('#qrDone').click(); true");
  check('transfer completion lands in transferred folder', await evaluate("S.overlay === 'select' && S.folder === 'transferred'"));
  await open('theme=glass&state=select');
  await evaluate("document.querySelectorAll('.file-card')[0].dispatchEvent(new MouseEvent('dblclick', {bubbles: true})); true");
  check('double click opens preview', await evaluate("document.querySelector('#previewOverlay').classList.contains('show')"));
  await evaluate("document.querySelector('#previewClose').click(); true");
  check('preview close returns to selection', await evaluate("S.overlay === 'select'"));
  await evaluate("document.querySelector('[data-theme=night]').click(); true");
  check('theme switch re-skins canvas', await evaluate("document.querySelector('#app').dataset.theme === 'night'"));
  check('no runtime errors', errors.length === 0);
  if (errors.length) console.log(errors.join('\n'));

  console.log(failures.length ? failures.length + ' failure(s)' : 'all checks passed');
  if (failures.length) process.exitCode = 1;
} finally {
  if (chrome.exitCode === null) chrome.kill('SIGTERM');
  await delay(150);
  await rm(profile, {recursive: true, force: true}).catch(() => {});
  server.close();
}
