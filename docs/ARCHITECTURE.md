# Lock In — Feasibility, Architecture, Plan

Evidence labels: **VERIFIED** (built/tested here), **INFERRED** (from my knowledge of Apple/Google docs, not re-checked against current docs this session — re-verify before each phase), **UNVERIFIED**.

## 1. Enforcement feasibility (macOS first)

| Capability | Mechanism | Needs | Limits |
|---|---|---|---|
| Domain blocking | Browser extension; browsers it can't control are closed like blocked apps. **No `/etc/hosts`, no admin password** (decision 2026-12-10: no password prompts or system changes) | Extension installed per browser | Per browser, not per Chrome profile. A NE filter would be stronger but needs a paid account |
| Path/section blocking (YouTube Shorts), close open tabs | Chrome MV3 extension (declarativeNetRequest + tabs API); Safari Web Extension (packaged in app, Xcode) | User enables extension; Chrome policy-install needs managed-profile plist | Extension can be disabled unless force-installed via managed policy. INFERRED |
| System-wide enforcement, no browser dependence | NEPacketTunnel/NEFilter content filter (System Extension) | Network Extension entitlement + Developer ID/notarization | Heavy; Phase 2+ option. INFERRED |
| App blocking | `NSWorkspace` launch notifications + polite quit (`terminate()`, never `forceTerminate` while docs dirty); Endpoint Security client is the "prevent launch" route | ES needs restricted entitlement (Apple approval) | Without ES, app flashes before being asked to quit. INFERRED |
| Persistence vs. quitting the app | Optional user LaunchAgent | — | Can be removed by the user. A root daemon is ruled out by the no-admin decision |
| Timer accuracy | Absolute `endsAt` + high-water mark (clock rollback can't extend/shorten; a forward jump can end a session early — accepted limitation, future fix: monotonic clock) | — | **VERIFIED** (tests) |

Honest ceiling: a macOS admin with physical access can always boot Recovery or delete the daemon. "Lockdown" = defeat impulsive circumvention, not a determined attacker; essential apps (Finder, System Settings, Terminal-for-recovery) are never blocked.

## 2. Mobile — decision: iOS first (native Swift)

Verified against Apple docs on 2026-12-07 ([Requesting the Family Controls entitlement](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement), [WWDC22 Screen Time API](https://developer.apple.com/videos/play/wwdc2022/110336/)):
- Individuals can authorize Family Controls for their own device (`AuthorizationCenter.requestAuthorization(for: .individual)`, iOS 16+). **VERIFIED (docs)**
- Distribution needs the Family Controls entitlement requested by the Account Holder; each extension (Device Activity Monitor, Shield Configuration, Shield Action, Report) needs the same request. Forum reports describe approval taking weeks. **VERIFIED (docs)** / delays anecdotal
- Free Personal Teams **cannot** use the Family Controls capability. Xcode reports "Personal development teams do not support the Family Controls (Development) capability" ([forum thread](https://developer.apple.com/forums/thread/735123)). **VERIFIED (Apple forums, DTS)**
- **Decision (2026-12-07): the iOS companion is blocked** without a paid Apple Developer Program membership ($99/yr). No fake or partial blocking will ship in the meantime: Focus modes and Shortcuts can't shield apps, and no API lets the Mac set the iPhone's Screen Time limits.
- Interim (manual): use iOS's built-in Screen Time > App Limits with a passcode. Lock In can't see or control it.

Companion design (Phase 4):
- `FamilyActivityPicker` → opaque app/category/web-domain tokens (we never see app names; we can't preload "Instagram" — you pick it once).
- `ManagedSettingsStore.shield.applications / applicationCategories / webDomains` applies real system shields.
- `DeviceActivityMonitor` extension with a schedule ending at `endsAt` clears shields even if the app was killed or the phone rebooted.
- Shield Configuration extension shows the remaining time on the shield screen.
- Known escape hatch: you can revoke Screen Time access for Lock In in Settings. Apple doesn't let apps block this; it gets documented, not hidden. Shield behavior on reinstall and token stability across OS updates are **UNVERIFIED**.
- Must be tested on a physical device; the Simulator can't verify enforcement.

## 3. Architecture

```
 LockIn.app (SwiftUI, menu bar) ── SessionEngine ── state.json      LockInCore (pure, tested)
   │  closes blocked apps and uncovered browsers          │
   │                                                      ▼  read-only
   └── heartbeats / attempts ◄── lockinctl (native host) ◄── browser extension
 Later: iOS companion (ManagedSettings shield), sync
```
Modules map to the Swift package: `LockInCore` (session, store, matching), `LockIn` (UI), `lockinctl` (CLI + recovery). The CLI is not named `lockin`: on case-insensitive APFS it would overwrite the `LockIn` app binary.

## 4. Phases & acceptance criteria
1. **Timer + storage + website blocking**: start/end per intensity rules; remaining time correct across restart/sleep/clock rollback (a forward clock jump can end a session early; accepted limitation). Websites are blocked by the extension. Focus ends after two confirmations, with no wait or written reason.
2. **App/game blocking + persistence** — *Status: done (logic tested, live behavior unverified).*
   - `AppPolicy` (tested): blocked bundle IDs → violations. Essential apps (Finder, System Settings, Terminal, Activity Monitor, Dock…) and Lock In itself can never be blocked.
   - `AppEnforcer`: apps opened during a session are force-quit at launch (nothing unsaved yet). Apps already open when it starts get `terminate()` (polite; the app shows its own save prompt), then `hide()` if they linger. Each launch counts as a blocked attempt.
   - Quit protection: Cmd-Q/menu Quit is refused in Focus/Lockdown; logout/restart/shutdown always proceed.
   - Optional LaunchAgent `dev.lockin.guard` (toggle in UI): relaunches at login and after a kill (non-zero exit). Remove it with the toggle or by deleting `~/Library/LaunchAgents/dev.lockin.guard.plist`.
   - Steam games are covered by blocking Steam and any game bundles you pick. Bare executables with no bundle ID aren't covered.
   - The Minecraft game (a Java process) is matched by its runtime path.
3. **Profiles, schedules, Pomodoro, analytics** — *Status: done (logic tested; UI builds and launches, not visually checked).*
   - `Profile`: its own blocklist (domains + apps), allowlist, default duration, intensity and schedules. Stored in `library.json`, seeded with Studying, Coding, Deep Work and Sleep. A session snapshots the profile's effective blocklist, so editing a profile mid-session can't weaken it.
   - Allowlist = domains subtracted from the blocklist. Allow-only mode (Deep Work) is enforced by the extension.
   - `Schedule`: weekday set plus a start/end minute, crossing midnight allowed. A due window auto-starts the profile once (recorded in `handledWindows`) and ends at the window's end. Schedules are opt-in; none of the seeded profiles has one.
   - Pomodoro (`.pomodoro(work:rest:cycles:)`): the phase is derived from elapsed time, so it survives restarts. App blocking pauses during breaks; websites stay blocked.
   - `Analytics` (pure): today/week/month totals, completed and abandoned counts, longest session, focus by profile and by task, top attempted distractions (per-target counts), 14-day trend, daily goal and streak. Sessions count toward the day they started. Pomodoro breaks are excluded.
   - Backward compatible: Phase 1/2 state files decode (tested).
**Browser extension** — *Status: built. Logic tested (Node, plus a DNR-rule simulator) and native host tested end to end; and checked in headless Chrome (`extension/test/browser.mjs`).*
   - Chrome-family MV3 extension (`extension/`), fixed ID `lbcamdfholcbfgbichboahaklebfkblj`. Section rules, allow-only mode, open-tab redirect, blocked page with time remaining, attempt counting. See `extension/README.md`.
   - Native messaging host = `lockinctl` (detects Chrome's `chrome-extension://` argument). It reads state and never writes it. Attempts go to an append-only log the app drains via rename. Heartbeats are per browser, identified by walking up the parent processes.
   - Tamper response: during sessions, a Chromium browser without a live, incognito-allowed extension for 20 s is asked to quit; Safari, Firefox and other uncovered browsers are kept closed.
   - Profile blocklists gained `paths`, `allowOnly` and `allowed`; weakening any of them mid-session is refused.
4. Mobile companion. 5. Sync. 6. Security review, polish, notarized distribution.

## 5. Bypass analysis
| Bypass | Preventable? |
|---|---|
| Quit app | Menu/Cmd-Q refused in Focus/Lockdown. The extension keeps the cached session until it expires, but apps are no longer closed |
| Kill the app (Activity Monitor, Terminal) | No. The optional LaunchAgent relaunches it |
| Change clock | Rollback: yes (high-water mark). Forward jump: no, ends the session early (accepted; monotonic clock would fix) |
| Edit or delete the state file | No: it belongs to the user |
| Edit profile mid-session | Yes: sessions snapshot the blocklist |
| Disable the extension / block incognito | Partly: the browser is asked to quit while the app runs |
| Second Chrome profile without the extension | **No** |
| Deep Work (allow-only): a `data:` page framing a blocked-but-not-listed site | **No**: allow-only catches top-level navigations only (extension 0.3.1) |
| Safari / Firefox | Closed during sessions |
| Other device | Needs mobile + sync |
| Reboot / sleep | Yes (absolute timestamps) |

## 6. Emergency recovery
`.build/debug/lockinctl recover` stops the app and its relaunch agent and ends the session. No `sudo`. Lockdown is capped by the session's expiry; there is no permanent lockout.

## Running the app

`scripts/make-app.sh` builds `LockIn.app` in the project folder; open it with `open LockIn.app`. Prefer this over `swift run LockIn`, which has no app bundle and may not get a visible window.

## Known limitations
- Blocking is per Chrome profile where the extension is installed. A second profile or a Guest window without the extension is not blocked while the normal profile keeps checking in.
- A forward clock jump can end a session early; rollback is prevented (F1).
