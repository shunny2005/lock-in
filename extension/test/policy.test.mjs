import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { verdict, buildRules, effectivePolicy, hostMatches, formatRemaining, STALE_OPEN_ENDED_MS, originalUrl, withAlwaysBlocked, wasSwept } from '../policy.js';

const studying = {
  active: true, intensity: 'focus', profile: 'Studying',
  domains: ['instagram.com', 'reddit.com'], paths: ['youtube.com/shorts', 'reddit.com/r/all'],
  allowed: ['docs.google.com'], allowOnly: false, endsAt: 2_000_000,
};
const deepWork = { active: true, domains: ['reddit.com'], paths: ['github.com/trending'], allowed: ['github.com', 'localhost'], allowOnly: true };

const BLOCKED = 'chrome-extension://lbcamdfholcbfgbichboahaklebfkblj/blocked.html';

/** Minimal declarativeNetRequest evaluator: highest-priority matching rule wins (ties: allow beats redirect). */
function simulate(rules, url) {
  const host = new URL(url).hostname;
  const hits = rules.filter(r => r.condition.regexFilter
    ? new RegExp(r.condition.regexFilter).test(url)
    : r.condition.requestDomains.some(d => host === d || host.endsWith('.' + d)));
  hits.sort((a, b) => b.priority - a.priority || (a.action.type === 'allow' ? -1 : 1));
  return hits[0]?.action.type ?? 'none';
}

test('host matching covers subdomains but not lookalikes', () => {
  assert.ok(hostMatches('m.youtube.com', 'youtube.com'));
  assert.ok(hostMatches('www.reddit.com', 'reddit.com'));
  assert.ok(!hostMatches('notreddit.com', 'reddit.com'));
  assert.ok(!hostMatches('reddit.com.evil.io', 'reddit.com'));
});

test('sections are blocked without blocking the whole site', () => {
  assert.equal(verdict('https://www.youtube.com/shorts/abc123', studying)?.target, 'youtube.com/shorts');
  assert.equal(verdict('https://www.youtube.com/shorts', studying)?.reason, 'section');
  assert.equal(verdict('https://www.youtube.com/watch?v=lecture', studying), null);
  assert.equal(verdict('https://www.youtube.com/shortsfoo', studying), null);
  assert.equal(verdict('https://www.YouTube.com/Shorts/x', studying)?.reason, 'section');
});

test('site blocks, allowlist exemptions, non-web URLs', () => {
  assert.equal(verdict('https://instagram.com/', studying)?.reason, 'site');
  assert.equal(verdict('https://docs.google.com/document/d/1', studying), null);
  assert.equal(verdict('chrome://extensions', studying), null);
  assert.equal(verdict('not a url', studying), null);
  assert.equal(verdict('https://instagram.com/', { active: false }), null);
});

test('allow-only mode blocks everything not allowed, and sections still win', () => {
  assert.equal(verdict('https://news.ycombinator.com/', deepWork)?.reason, 'not-allowed');
  assert.equal(verdict('https://github.com/user/repo', deepWork), null);
  assert.equal(verdict('http://localhost:3000/', deepWork), null);
  assert.equal(verdict('https://github.com/trending', deepWork)?.reason, 'section');
});

test('generated DNR rules agree with verdict()', () => {
  for (const policy of [studying, deepWork]) {
    const rules = buildRules(policy, BLOCKED);
    assert.deepEqual(rules.map(r => r.id), rules.map((_, i) => i + 1));
    for (const url of [
      'https://www.youtube.com/shorts/abc', 'https://youtube.com/watch?v=1', 'https://instagram.com/', 'https://m.reddit.com/r/all/top',
      'https://reddit.com/r/swift', 'https://docs.google.com/x', 'https://github.com/a/b', 'https://github.com/trending?since=daily',
      'https://news.ycombinator.com/', 'http://localhost:3000/', 'https://reddit.com:443/r/all',
      'https://evilreddit.com/', 'https://reddit.com.evil.io/', 'https://instagram.com.evil.io/x',
    ]) {
      const expected = verdict(url, policy) ? 'redirect' : (simulate(rules, url) === 'allow' ? 'allow' : 'none');
      assert.equal(simulate(rules, url), expected, `${policy.profile || 'deep'}: ${url}`);
    }
  }
});

test('redirect keeps the original URL for the blocked page', () => {
  const rule = buildRules(studying, BLOCKED).find(r => r.action.type === 'redirect');
  assert.equal(rule.action.redirect.regexSubstitution, BLOCKED + '#\\0');
  assert.deepEqual(buildRules({ active: false }, BLOCKED), []);
});

test('cached policy expires with the session even if the app is unreachable', () => {
  assert.equal(effectivePolicy(studying, 0, 1_999_999).active, true);
  assert.equal(effectivePolicy(studying, 0, 2_000_000).active, false);
  const stopwatch = { ...studying, endsAt: undefined };
  assert.equal(effectivePolicy(stopwatch, 1000, 1000 + STALE_OPEN_ENDED_MS - 1).active, true);
  assert.equal(effectivePolicy(stopwatch, 1000, 1000 + STALE_OPEN_ENDED_MS + 1).active, false);
  assert.equal(effectivePolicy(undefined, 0, 0).active, false);
});

test('remaining time formatting', () => {
  assert.equal(formatRemaining(3_725_000), '01:02:05');
  assert.equal(formatRemaining(-5), '00:00:00');
});

test('blocked tabs remember the page to reload', () => {
  const page = 'chrome-extension://abc/blocked.html';
  assert.equal(originalUrl(`${page}#https://youtube.com/watch?v=1#t=5`, page), 'https://youtube.com/watch?v=1#t=5');
  assert.equal(originalUrl(`${page}?swept=1#https://reddit.com/`, page), 'https://reddit.com/');
  assert.equal(originalUrl(`${page}#javascript:alert(1)`, page), null);
  assert.equal(originalUrl('https://youtube.com/#https://a.com', page), null);
});

test('short-video sections stay blocked without a session', () => {
  const idle = withAlwaysBlocked({ active: false });
  assert.equal(verdict('https://www.youtube.com/shorts/abc', idle)?.reason, 'section');
  assert.equal(verdict('https://www.youtube.com/watch?v=1', idle), null);
  assert.equal(verdict('https://www.instagram.com/', idle), null);
  assert.equal(simulate(buildRules(idle, BLOCKED), 'https://www.instagram.com/reels/x'), 'redirect');
  assert.ok(withAlwaysBlocked(studying).paths.includes('reddit.com/r/all'));
});

test('blocked sites are also blocked inside frames, allowed ones stay allowed', () => {
  const rules = buildRules(studying, BLOCKED);
  const sub = rules.filter(r => r.condition.resourceTypes[0] === 'sub_frame');
  assert.ok(sub.length > 0 && sub.every(r => r.action.type !== 'redirect'));
  assert.ok(sub.some(r => r.action.type === 'block' && r.condition.regexFilter?.includes('instagram')));
  assert.ok(sub.some(r => r.action.type === 'allow'));
});

test('entries with non-ASCII letters or stray spaces still match', () => {
  assert.ok(hostMatches('xn--bcher-kva.example', 'Bücher.example '));
  const p = { active: true, domains: [' Bücher.example'], paths: [], allowed: [] };
  assert.ok(verdict('https://xn--bcher-kva.example/x', p));
});

test('section rules with non-ASCII paths or spaces match the encoded URL', () => {
  const p = { active: true, domains: [], paths: ['reddit.com/r/日本', 'example.com/a b'], allowed: [] };
  assert.ok(verdict('https://www.reddit.com/r/%E6%97%A5%E6%9C%AC/top', p));
  assert.ok(verdict('https://example.com/a%20b', p));
  assert.equal(verdict('https://reddit.com/r/other', p), null);
  const rules = buildRules(p, BLOCKED);
  assert.ok(rules.some(r => r.condition.regexFilter && new RegExp(r.condition.regexFilter).test('https://reddit.com/r/%E6%97%A5%E6%9C%AC')));
});

test('rule count stays small: at most two rules per entry plus the catch-all', () => {
  const rules = buildRules(studying, BLOCKED);
  const entries = studying.domains.length + studying.paths.length + studying.allowed.length;
  assert.ok(rules.length <= entries * 2);
  assert.equal(new Set(rules.map(r => r.id)).size, rules.length);
});

test('allow-only keeps its catch-all top-level only', () => {
  const rules = buildRules(deepWork, BLOCKED);
  const all = rules.filter(r => r.condition.regexFilter === '^https?://.*');
  assert.equal(all.length, 1);
  assert.deepEqual(all[0].condition.resourceTypes, ['main_frame']);
});

// Redirects from links need blocked.html web-accessible; the dynamic URL stops web pages opening or detecting it.
// Checked in real Chrome by test/browser.mjs.
test('blocked page is web-accessible only through its dynamic URL', () => {
  const m = JSON.parse(readFileSync(new URL('../manifest.json', import.meta.url), 'utf8'));
  assert.deepEqual(m.web_accessible_resources, [{ resources: ['blocked.html'], matches: ['<all_urls>'], use_dynamic_url: true }]);
});

test('only tabs swept at session start reload by themselves', () => {
  const page = 'chrome-extension://abc/blocked.html';
  assert.equal(wasSwept(page + '?swept=1#https://a.com/'), true);
  assert.equal(wasSwept(page + '?own=1#https://a.com/'), false);
  assert.equal(wasSwept(page + '#https://a.com/?swept=1'), false);
});
