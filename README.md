# Lock In

A macOS focus app that blocks distracting websites and desktop apps during a session, with a companion extension for Chromium browsers. No admin password and no changes to system files.

**Status: beta.** Built for personal use. It deters distraction; it is not a parental control or a security boundary.

## Requirements
- macOS 14 or later, with Xcode or a Swift 6 toolchain
- Chrome, Brave, Edge, Arc, Vivaldi or Chromium
- Node 20+ (only to run the extension tests)

## Install
```bash
scripts/make-app.sh install
.build/debug/lockinctl install-browser-host
```
Then open `chrome://extensions`, turn on **Developer mode**, choose **Load unpacked**, pick the `extension/` folder, and turn on **Allow in Incognito** in its details. More in [extension/README.md](extension/README.md).

The app is built and signed on your own Mac. There is no notarized download.

## Your own blocklist
Open Lock In, go to Profiles, and edit or add a profile: blocked websites, blocked sections (such as `youtube.com/shorts`), always-allowed sites, blocked apps and schedules. The built-in profiles are only a starting point.

The extension takes its list from the app. YouTube Shorts, Instagram Reels and Facebook Reels are also blocked all the time; change `ALWAYS_BLOCKED` in `extension/policy.js` to alter that.

## During a session
- Blocked apps are force-quit if launched. Ones already open are asked to quit.
- Safari, Firefox and other browsers without the extension are kept closed.
- Focus sessions need a two-step confirmation to end early. Lockdown cannot be ended early from the app.
- Emergency exit: `.build/debug/lockinctl recover`

## Known limits
- Guest windows and second browser profiles without the extension are not blocked.
- Moving the clock forward can end a session early.
- In Deep Work, sites on neither list can still load inside frames of other pages.
- Some unusual address spellings get past the rules.
- Some blocked visits, such as in Incognito, may not be counted.
- Very long blocklists may stop the browser rules from updating (suspected, not tested).

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Tests
```bash
swift test
cd extension && npm test
```

## License
MIT. See [LICENSE](LICENSE).
