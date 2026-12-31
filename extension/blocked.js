import { effectivePolicy, formatRemaining, verdict, withAlwaysBlocked } from './policy.js';

// A redirect counts as opened by the web page, and Chrome refuses to reload it for that page (manifest: use_dynamic_url).
// Reopening once from here makes the extension the opener, so reload and back/forward work. Nothing below runs until then.
if (!location.search) {
  location.replace('?own=1' + location.hash);
  await new Promise(() => {});
}

const original = decodeURIComponentSafe(location.hash.slice(1));
const swept = new URLSearchParams(location.search).has('swept');
const $ = id => document.getElementById(id);

function decodeURIComponentSafe(s) { try { return decodeURI(s); } catch { return s; } }

// Count once per blocked navigation (not on reload, not for tabs closed by the session-start sweep).
if (!swept && !sessionStorage.getItem('counted')) {
  sessionStorage.setItem('counted', '1');
  chrome.storage.local.get(['policy', 'fetchedAt']).then(({ policy, fetchedAt }) => {
    const v = verdict(original, withAlwaysBlocked(effectivePolicy(policy, fetchedAt, Date.now())));
    if (v) chrome.runtime.sendMessage({ type: 'attempt', target: v.target });
  });
}

$('url').textContent = original;
$('back').onclick = () => (history.length > 1 ? history.back() : window.close());

async function render() {
  const { policy, fetchedAt } = await chrome.storage.local.get(['policy', 'fetchedAt']);
  const p = withAlwaysBlocked(effectivePolicy(policy, fetchedAt, Date.now()));
  if (p.always && verdict(original, p)) {
    $('label').textContent = 'Always blocked';
    $('time').textContent = '';
    $('objective').textContent = '';
    $('resume').hidden = true;
    return;
  }
  if (!verdict(original, p)) {
    $('label').textContent = 'Session over';
    $('time').textContent = '00:00:00';
    $('objective').textContent = '';
    const a = $('resume'); a.href = original; a.hidden = !/^https?:/.test(original);
    return;
  }
  $('label').textContent = `${p.intensity} · ${p.profile || 'Lock In'}`;
  $('objective').textContent = p.objective || '';
  $('time').textContent = p.endsAt != null ? formatRemaining(p.endsAt - Date.now()) : formatRemaining(Date.now() - p.startedAt);
}

render();
setInterval(render, 1000);
