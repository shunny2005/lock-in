// Checks the extension in real Chrome: `node test/browser.mjs`. Headless, with its own temporary profile and a local
// web server; it never opens your Chrome profile, and the native host isn't registered there, so LockIn isn't contacted.
import { spawn } from 'node:child_process';
import { cpSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const tmp = mkdtempSync(join(tmpdir(), 'lockin-ext-'));
cpSync(new URL('..', import.meta.url).pathname.replaceAll('%20', ' '), join(tmp, 'ext'), { recursive: true });
const version = JSON.parse(readFileSync(join(tmp, 'ext/manifest.json'), 'utf8')).version;
const sleep = ms => new Promise(r => setTimeout(r, ms));

const hits = [];
const server = http.createServer((req, res) => {
  hits.push(req.headers.host + req.url);
  if (req.headers.host + req.url === 'start.test/hop') { res.writeHead(302, { location: 'http://blocked.test/hop' }); return res.end(); }
  res.setHeader('content-type', 'text/html');
  res.end('<title>loaded</title>');
}).listen(0, '127.0.0.1');
await new Promise(r => server.once('listening', r));

const chrome = spawn(CHROME, [
  '--headless=new', '--no-first-run', '--no-default-browser-check', '--disable-gpu', '--disable-background-networking',
  '--disable-sync', '--use-mock-keychain', `--user-data-dir=${join(tmp, 'profile')}`, '--remote-debugging-pipe',
  '--enable-unsafe-extension-debugging', `--host-resolver-rules=MAP * 127.0.0.1:${server.address().port}`, 'about:blank',
], { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'] });
const exited = new Promise(r => chrome.once('exit', r));
const watchdog = setTimeout(() => { console.error('timed out'); chrome.kill('SIGKILL'); process.exit(1); }, 60_000);

let nextId = 0, buffer = '';
const waiting = new Map();
chrome.stdio[4].on('data', d => {
  buffer += d;
  for (let i; (i = buffer.indexOf('\0')) >= 0; buffer = buffer.slice(i + 1)) {
    const m = JSON.parse(buffer.slice(0, i));
    waiting.get(m.id)?.(m); waiting.delete(m.id);
  }
});
const cdp = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
  const id = ++nextId;
  waiting.set(id, m => m.error ? reject(new Error(`${method}: ${m.error.message}`)) : resolve(m.result));
  chrome.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + '\0');
});
const attach = async targetId => (await cdp('Target.attachToTarget', { targetId, flatten: true })).sessionId;
const evaluate = async (session, expression) =>
  (await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }, session)).result.value;
async function open(url = 'http://start.test/') {
  const session = await attach((await cdp('Target.createTarget', { url })).targetId);
  await sleep(700);
  return session;
}
const href = async s => (await evaluate(s, 'location.href')).replace('?own=1', '');
async function follow(url) {
  const s = await open();
  await evaluate(s, `location.href = ${JSON.stringify(url)}`);
  await sleep(900);
  return href(s);
}
async function frameLoads(top, src) {
  const s = await open(top);
  await evaluate(s, `(() => { const f = document.createElement('iframe'); f.src = ${JSON.stringify(src)}; document.body.append(f); })()`);
  await sleep(700);
  return hits.includes(src.replace('http://', ''));
}

let failures = 0;
const check = (name, ok, detail = '') => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${ok ? '' : `  (${detail})`}`); if (!ok) failures++; };

try {
  const { id } = await cdp('Extensions.loadUnpacked', { path: join(tmp, 'ext') });
  const page = `chrome-extension://${id}/blocked.html`;
  await sleep(1500);
  const worker = await attach((await cdp('Target.getTargets')).targetInfos.find(t => t.type === 'service_worker' && t.url.includes(id)).targetId);
  // With no native host the extension keeps its cached policy, so a session can be set from here.
  const setPolicy = async policy => {
    await evaluate(worker, `chrome.storage.local.set({ policy: ${JSON.stringify(policy)}, fetchedAt: Date.now() })`);
    await sleep(4000);
  };
  const session = { active: true, intensity: 'soft', endsAt: Date.now() + 3_600_000, paths: ['news.test/section'], allowed: [], domains: ['blocked.test'] };
  let r;

  console.log(`extension ${version}, ${(await cdp('Browser.getVersion')).product}`);
  r = await evaluate(worker, 'chrome.declarativeNetRequest.getDynamicRules().then(x => x.length)');
  check('always-blocked sections are active without a session', r === 6, r);
  r = await follow('http://blocked.test/before');
  check('no session: site loads', r === 'http://blocked.test/before', r);

  const alreadyOpen = await open('http://blocked.test/already-open');
  await setPolicy(session);
  r = await href(alreadyOpen);
  check('session start: open tab is swept', r === `${page}?swept=1#http://blocked.test/already-open`, r);
  r = await follow('http://blocked.test/link');
  check('link to a blocked site shows the blocked page', r === `${page}#http://blocked.test/link`, r);
  const reloaded = await open();
  await evaluate(reloaded, `location.href = 'http://blocked.test/link'`);
  await sleep(900);
  await cdp('Page.reload', {}, reloaded);
  await sleep(900);
  r = await evaluate(reloaded, `document.getElementById('label')?.textContent`);
  check('reloading the blocked page keeps it', r === 'soft · Lock In', r);
  await evaluate(reloaded, 'history.back()');
  await sleep(700);
  await evaluate(reloaded, 'history.forward()');
  await sleep(700);
  r = await evaluate(reloaded, `document.getElementById('label')?.textContent`);
  check('back and forward to the blocked page keeps it', r === 'soft · Lock In', r);
  r = await evaluate(reloaded, 'sessionStorage.getItem("counted")');
  check('the attempt is counted', r === '1', r);
  r = await follow('http://start.test/hop');
  check('server redirect to a blocked site shows the blocked page', r === `${page}#http://blocked.test/hop`, r);
  r = await href(await open('http://blocked.test/typed'));
  check('typed address shows the blocked page', r === `${page}#http://blocked.test/typed`, r);
  r = await follow('http://news.test/section/1');
  check('blocked section shows the blocked page', r === `${page}#http://news.test/section/1`, r);
  r = await follow('http://news.test/other');
  check('rest of that site loads', r === 'http://news.test/other', r);
  const spa = await open('http://news.test/app');
  await evaluate(spa, `history.pushState({}, '', '/section/spa')`);
  await sleep(900);
  r = await href(spa);
  check('in-page navigation to a section is caught', r === `${page}#http://news.test/section/spa`, r);
  check('blocked site inside a frame does not load', !await frameLoads('http://start.test/', 'http://blocked.test/frame'));
  check('other sites inside a frame load', await frameLoads('http://start.test/', 'http://news.test/frame'));

  r = await follow(`${page}#http://elsewhere.test/`);
  check('a web page cannot open the blocked page itself', !r.startsWith(page), r);
  r = await evaluate(await open(), `fetch('${page}').then(() => 'readable', () => 'refused')`);
  check('a web page cannot detect the extension', r === 'refused', r);

  await setPolicy({ ...session, domains: [], allowed: ['start.test'], allowOnly: true });
  r = await follow('http://unlisted.test/x');
  check('allow-only: unlisted site shows the blocked page', r === `${page}#http://unlisted.test/x`, r);
  check('allow-only: embedded frame on an allowed page loads', await frameLoads('http://start.test/', 'http://embed.test/login'));

  check('blocked addresses never reached the server', !hits.some(h => /^blocked\.test\/(link|hop|typed|frame)|\/section|^unlisted/.test(h)), hits.join(' '));

  await setPolicy({ active: false });
  r = await href(alreadyOpen);
  check('session over: blocked tab returns to its page', r === 'http://blocked.test/already-open', r);
  r = await href(reloaded);
  check('session over: a tab blocked from a link waits for a click', r === `${page}#http://blocked.test/link`, r);
  r = await evaluate(reloaded, `document.getElementById('resume').hidden ? 'hidden' : document.getElementById('resume').href`);
  check('that tab offers "Open page"', r === 'http://blocked.test/link', r);
} catch (e) { failures++; console.error(e); }

clearTimeout(watchdog);
await Promise.race([cdp('Browser.close').catch(() => {}), sleep(3000)]);
await Promise.race([exited, sleep(5000)]);
chrome.kill('SIGKILL');
server.close();
rmSync(tmp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
