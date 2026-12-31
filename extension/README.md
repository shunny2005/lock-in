# Lock In browser extension (Chrome, Brave, Edge, Arc, Vivaldi, Chromium)

This extension is how Lock In blocks websites. No admin password, no system files.
- Blocks YouTube Shorts, Instagram Reels and Facebook Reels **all the time**, even with no session (`ALWAYS_BLOCKED` in `policy.js`).
- Blocks listed **sites**.
- Blocks **sections** of sites (`youtube.com/shorts`, `instagram.com/reels`), including in-app navigations on single-page sites.
- **Allow-only mode** (Deep Work): every site except the profile's allowlist.
- Redirects **already-open tabs** when a session starts. They aren't closed, and they reload their original page when the session ends. A tab sent to a blocked address during the session stays on the blocked page until you click **Open page**.
- A blocked page showing time remaining. Each blocked navigation is counted in Lock In's stats.
- Keeps enforcing the last known session, until it expires, if Lock In or its helper is unreachable.

## Install (one time per browser)

1. Build: `swift build`.
2. Register the native helper: `.build/debug/lockinctl install-browser-host`. It writes `dev.lockin.host.json` into each installed Chromium browser's `NativeMessagingHosts` folder and points it at this `lockinctl` binary. If you move the project folder, run it again.
3. Open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked** and pick this `extension/` folder. The ID must be `lbcamdfholcbfgbichboahaklebfkblj`; it's fixed by the `key` in `manifest.json`.
4. Open the extension's **Details** and turn on **Allow in Incognito**. Without it, Lock In reports the browser as not enforcing.

There's nothing to tick in the app. During a session, a Chromium browser without this extension live (and allowed in incognito) is asked to quit, and Safari, Firefox and other browsers are kept closed.

Uninstall: remove the extension, then run `.build/debug/lockinctl uninstall-browser-host`.

## How it works
`background.js` asks the native host (`lockinctl`, run by the browser) for the session every 3 s, with a 30 s alarm as a backstop. The host reads `~/Library/Application Support/LockIn/state.json` but never writes it, appends attempts to `attempts.jsonl` (the app drains it), and writes a per-browser heartbeat. Rules come from `policy.js` → `declarativeNetRequest` dynamic rules.

## Limits
- The browser check is per browser, not per Chrome profile. A second Chrome profile without the extension is **not blocked**.
- Only browsers are covered. A desktop app that shows a website isn't affected unless you add it to the profile's blocked apps.
- A browser Lock In doesn't know about isn't closed. Add it to the profile's blocked apps.

Tests: `cd extension && npm test` (Node 20+). `npm run test:browser` checks blocking in real Chrome, headless with a temporary profile (about 40 s); your own Chrome isn't touched.
