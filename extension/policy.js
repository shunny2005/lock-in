// Pure policy logic shared by the service worker and the blocked page. No chrome.* APIs here, so it's unit-testable.

/** Cached policies without an end time (stopwatch) stop being trusted after this long without the host. */
export const STALE_OPEN_ENDED_MS = 12 * 60 * 60 * 1000;

export function normalizeHost(host) {
  let h = String(host || '').trim().toLowerCase().replace(/\.$/, '');
  // Entries typed with non-ASCII letters (IDN) match the punycode hostname the browser reports.
  if (/[^\x00-\x7f]/.test(h)) { try { h = new URL('http://' + h).hostname; } catch { /* keep as typed */ } }
  if (h.startsWith('www.')) h = h.slice(4);
  return h;
}

export function hostMatches(host, domain) {
  const h = normalizeHost(host), d = normalizeHost(domain);
  return d !== '' && (h === d || h.endsWith('.' + d));
}

/**
 * The policy to enforce now. `cached` is the host's last answer, `fetchedAt` when it arrived.
 * Expired sessions are inactive even if the app/host is unreachable.
 */
export function effectivePolicy(cached, fetchedAt, now) {
  if (!cached || !cached.active) return { active: false };
  if (cached.endsAt != null && now >= cached.endsAt) return { active: false };
  if (cached.endsAt == null && now - (fetchedAt || 0) > STALE_OPEN_ENDED_MS) return { active: false };
  return cached;
}

/** Sections blocked all the time, with or without a session. Edit this list, then reload the extension. */
export const ALWAYS_BLOCKED = [
  'youtube.com/shorts',
  'instagram.com/reels',
  'facebook.com/reel',
];

/** The session policy plus the always-blocked sections. With no session, only those sections apply. */
export function withAlwaysBlocked(policy) {
  if (!policy || !policy.active) return { active: true, always: true, paths: ALWAYS_BLOCKED };
  return { ...policy, paths: [...new Set([...(policy.paths || []), ...ALWAYS_BLOCKED])] };
}

/** Host and (percent-encoded) path of a section rule such as "reddit.com/r/日本", as the browser reports them. */
export function splitRule(rule) {
  const r = String(rule || '').trim();
  const i = r.indexOf('/');
  if (i < 0) return null;
  try { const u = new URL('https://' + r); return { host: normalizeHost(u.hostname), path: u.pathname.replace(/\/+$/, '') }; }
  catch { return { host: normalizeHost(r.slice(0, i)), path: r.slice(i).replace(/\/+$/, '') }; }
}

/** Why `url` is blocked under `policy` ({reason, target}), or null. Path rules beat the allowlist. */
export function verdict(url, policy) {
  if (!policy || !policy.active) return null;
  let u;
  try { u = new URL(url); } catch { return null; }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
  const host = normalizeHost(u.hostname);
  const path = u.pathname.toLowerCase();
  for (const rule of policy.paths || []) {
    const sr = splitRule(rule);
    if (!sr) continue;
    const rHost = sr.host, rPath = sr.path.toLowerCase();
    if (hostMatches(host, rHost) && (path === rPath || path.startsWith(rPath + '/'))) return { reason: 'section', target: rule };
  }
  if ((policy.allowed || []).some(d => hostMatches(host, d))) return null;
  const d = (policy.domains || []).find(d => hostMatches(host, d));
  if (d) return { reason: 'site', target: d };
  if (policy.allowOnly) return { reason: 'not-allowed', target: host };
  return null;
}

const esc = s => s.replace(/[.*+?^${}()|[\]\\\/-]/g, '\\$&');
const HOST_PREFIX = '^https?://([^/?#]*\\.)?';
const TAIL = '([/?#].*)?$';

/**
 * declarativeNetRequest dynamic rules equivalent to `verdict` for top-level navigations.
 * Redirects carry the original URL in the hash (regexSubstitution \0) so the blocked page can show and count it.
 * Priorities: section block 3 > allow 2 > site block / allow-only catch-all 1.
 */
/** Whether this blocked-page tab was already open when blocking began (not sent there afterwards). */
export function wasSwept(tabUrl) {
  return new URLSearchParams(tabUrl.split('#')[0].split('?')[1] || '').has('swept');
}

/** The address a blocked-page tab was trying to reach, or null if this tab isn't our blocked page. */
export function originalUrl(tabUrl, blockedPage) {
  if (!tabUrl.startsWith(blockedPage)) return null;
  const hash = tabUrl.indexOf('#');
  const url = hash < 0 ? '' : tabUrl.slice(hash + 1);
  return /^https?:\/\//i.test(url) ? url : null;
}

export function buildRules(policy, blockedPageUrl) {
  if (!policy || !policy.active) return [];
  const redirect = { type: 'redirect', redirect: { regexSubstitution: blockedPageUrl + '#\\0' } };
  const frame = ['main_frame'];
  const rules = [];
  const add = (priority, action, condition, frames = true) => {
    rules.push({ id: rules.length + 1, priority, action, condition: { resourceTypes: frame, ...condition } });
    // Embedded frames of a blocked page are blocked outright (no redirect page inside a frame); allow rules cover them too.
    if (frames) rules.push({ id: rules.length + 1, priority, action: action.type === 'allow' ? action : { type: 'block' }, condition: { resourceTypes: ['sub_frame'], ...condition } });
  };

  for (const rule of policy.paths || []) {
    const sr = splitRule(rule);
    if (sr) add(3, redirect, { regexFilter: HOST_PREFIX + esc(sr.host) + '(:[0-9]+)?' + esc(sr.path) + TAIL });
  }
  const allowed = (policy.allowed || []).map(normalizeHost).filter(Boolean);
  if (allowed.length) add(2, { type: 'allow' }, { requestDomains: allowed });
  for (const d of policy.domains || []) {
    add(1, redirect, { regexFilter: HOST_PREFIX + esc(normalizeHost(d)) + '(:[0-9]+)?' + TAIL });
  }
  // Allow-only keeps top-level scope: blocking every embed on allowed pages (video, auth, fonts frames) would break them.
  if (policy.allowOnly) add(1, redirect, { regexFilter: '^https?://.*' }, false);
  return rules;
}

export function formatRemaining(ms) {
  const s = Math.max(0, Math.floor(ms / 1000));
  const p = n => String(n).padStart(2, '0');
  return `${p(Math.floor(s / 3600))}:${p(Math.floor((s % 3600) / 60))}:${p(s % 60)}`;
}
