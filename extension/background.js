import { verdict, buildRules, effectivePolicy, originalUrl, wasSwept, withAlwaysBlocked } from './policy.js';

const HOST = 'dev.lockin.host';
// The fixed address, which tabs report. getURL() would give the per-browser-run one (manifest: use_dynamic_url), which
// wouldn't match open blocked tabs and would go stale in saved rules after a browser restart.
const BLOCKED = `chrome-extension://${chrome.runtime.id}/blocked.html`;

/** Asks the native host for the session. If it's unreachable, keeps enforcing the cached policy until it expires. */
async function refresh() {
  const now = Date.now();
  try {
    const incognitoAllowed = await chrome.extension.isAllowedIncognitoAccess();
    const policy = await chrome.runtime.sendNativeMessage(HOST, {
      type: 'state', incognitoAllowed, version: chrome.runtime.getManifest().version,
    });
    await chrome.storage.local.set({ policy, fetchedAt: now, hostError: null });
  } catch (e) {
    await chrome.storage.local.set({ hostError: String(e && e.message || e) });
  }
  return current();
}

async function current() {
  const { policy, fetchedAt } = await chrome.storage.local.get(['policy', 'fetchedAt']);
  return withAlwaysBlocked(effectivePolicy(policy, fetchedAt, Date.now()));
}

function blockedUrl(url, counted) {
  return BLOCKED + (counted ? '' : '?swept=1') + '#' + url;
}

async function apply(policy) {
  const existing = await chrome.declarativeNetRequest.getDynamicRules();
  await chrome.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: existing.map(r => r.id),
    addRules: buildRules(policy, BLOCKED),
  });
  for (const tab of await chrome.tabs.query({})) {
    if (!tab.url) continue;
    const original = originalUrl(tab.url, BLOCKED);
    if (original) {
      // Session over: reload only tabs that were open before it. A tab sent here later may have been steered by a
      // web page, so it waits for a click on "Open page".
      if (wasSwept(tab.url) && !verdict(original, policy)) chrome.tabs.update(tab.id, { url: original });
    } else if (verdict(tab.url, policy)) {
      // Already open when blocking began (not counted as an attempt).
      chrome.tabs.update(tab.id, { url: blockedUrl(tab.url, false) });
    }
  }
}

let applied = null;
let busy = null;

/** Rules and open tabs are only touched when the session actually changes. */
function sync() {
  busy ??= (async () => {
    const policy = await refresh();
    const signature = JSON.stringify(policy);
    if (signature !== applied) { await apply(policy); applied = signature; }
  })().finally(() => { busy = null; });
  return busy;
}

// Check every few seconds so a new session takes effect almost at once. Each check resets the service
// worker's idle timer; the 30 s alarm below restarts it if the browser ever stops it anyway.
setInterval(sync, 3000);
sync();

chrome.runtime.onInstalled.addListener(() => { chrome.alarms.create('sync', { periodInMinutes: 0.5 }); sync(); });
chrome.runtime.onStartup.addListener(() => { chrome.alarms.create('sync', { periodInMinutes: 0.5 }); sync(); });
chrome.alarms.onAlarm.addListener(a => { if (a.name === 'sync') sync(); });

// Single-page-app navigations (e.g. YouTube → Shorts) don't hit declarativeNetRequest; catch URL changes here.
chrome.tabs.onUpdated.addListener(async (tabId, change) => {
  if (!change.url) return;
  const policy = await current();
  if (verdict(change.url, policy)) chrome.tabs.update(tabId, { url: blockedUrl(change.url, true) });
});

chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
  if (msg && msg.type === 'attempt' && typeof msg.target === 'string') {
    chrome.runtime.sendNativeMessage(HOST, { type: 'attempt', target: msg.target }).catch(() => {});
  }
  if (msg && msg.type === 'sync') { sync().then(() => reply(true)); return true; }
});
