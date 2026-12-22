# Changelog

All notable changes to clusage-menubar.

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioning: [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.13.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.12.1...clusage-menubar-v0.13.0) (2026-12-22)


### Features

* **clusage-menubar:** add cost stats to the Claude card ([e40072d](https://github.com/mlg87/lcj/commit/e40072d9e67989939da28d1d98e30bc02ba205b0))
* **clusage-menubar:** collapse card sections, remembered across restarts ([ab2b438](https://github.com/mlg87/lcj/commit/ab2b438b7e0e9a50db471013524691689570ebf8))
* **clusage-menubar:** explain the pace marker on hover ([62631c0](https://github.com/mlg87/lcj/commit/62631c0415808850d2331837d2efb4c63f53c3a3))
* **clusage-menubar:** live LiteLLM pricing, Claude cost stats, an issues surface and collapsible stats ([42b30eb](https://github.com/mlg87/lcj/commit/42b30eba2fbad4b78a5a8e98f46c55942c9c808c))
* **clusage-menubar:** price Codex usage from LiteLLM instead of a built-in table ([1607166](https://github.com/mlg87/lcj/commit/16071663ea5bebf0aea0e200015a73e21814929e))
* **clusage-menubar:** read Claude usage from Claude Code ([1e4a784](https://github.com/mlg87/lcj/commit/1e4a784e5d0343929dcd7eac9df554d02de914c5))
* **clusage-menubar:** read Claude usage from Claude Code ([42781bb](https://github.com/mlg87/lcj/commit/42781bbe3934b3e54b9b270351297670b59fb986))
* **clusage-menubar:** report fetch and scan failures in one place ([b15deb4](https://github.com/mlg87/lcj/commit/b15deb46c35dca9381b1e9eed04345994b85557e))


### Bug Fixes

* **clusage-menubar:** advise updating an old Claude Code, report bootstrap failures ([8551285](https://github.com/mlg87/lcj/commit/8551285e1f6a66eb98cb3c94c3ee9b5a97d1ff5c))
* **clusage-menubar:** harden price matching, log scans and pricing failures ([c58f603](https://github.com/mlg87/lcj/commit/c58f603abe2994c812641c6cb88e4167f009bdaf))
* **clusage-menubar:** keep live Codex limits when spend control is unreadable ([d0a1554](https://github.com/mlg87/lcj/commit/d0a155473d203bc7f0e1587f57cf5e3ece28d4d1))
* **clusage-menubar:** name the Center Dash values Wk and 5h ([96088ed](https://github.com/mlg87/lcj/commit/96088edce0155c34cde2e05ba86db308e9b86197))
* **clusage-menubar:** price long-context cache writes, keep readings through one failed fetch ([98d70ef](https://github.com/mlg87/lcj/commit/98d70ef812d632ca26a8c909cb6da869b5ceef83))
* **clusage-menubar:** read Codex 5-hour and weekly limits from ChatGPT ([a2c9d1b](https://github.com/mlg87/lcj/commit/a2c9d1b0c6dc17d2d86a7dfed4b9efbaf23e38bf))
* **clusage-menubar:** read Codex 5-hour and weekly limits from ChatGPT ([6038c55](https://github.com/mlg87/lcj/commit/6038c55a0ef53aa4e7d737c674a130eaebc2e1e8))
* **clusage-menubar:** read Codex windows by length, show reached limits ([5f034fe](https://github.com/mlg87/lcj/commit/5f034fe9e0e9f526286ee07261338b5adcdd86a9))
* **clusage-menubar:** show Codex 5-hour and weekly limits in the menu bar ([0494f03](https://github.com/mlg87/lcj/commit/0494f031e6ad324e856f6d5d5b0d7091e675eaab))

## [0.12.1](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.12.0...clusage-menubar-v0.12.1) (2026-12-04)


### Bug Fixes

* **clusage-menubar:** share the currency formatter for Codex limits and match Claude's spend meter ([0f811b0](https://github.com/mlg87/lcj/commit/0f811b089f43342f15226dc580547f07af846990))
* **clusage-menubar:** show the Codex monthly limit in dollars when ChatGPT reports USD ([2803d02](https://github.com/mlg87/lcj/commit/2803d02a3792f0e4d95b66c6600e9816c49b2d5d))

## [0.12.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.11.0...clusage-menubar-v0.12.0) (2026-12-04)


### Features

* **clusage-menubar:** week-first display for plans without a 5-hour limit ([5d0d7ae](https://github.com/mlg87/lcj/commit/5d0d7ae0a88619a284f635264672751483c35e05))
* **clusage-menubar:** week-first display for plans without a 5-hour limit ([b35e26d](https://github.com/mlg87/lcj/commit/b35e26dd20e3219e00fb1de9211d7ff4126dfd8e))

## [0.11.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.10.0...clusage-menubar-v0.11.0) (2026-12-03)


### Features

* **clusage-menubar:** publish a Homebrew cask ([5323ded](https://github.com/mlg87/lcj/commit/5323dedffcf7988266b4e96c616e274f29b16cff))
* **clusage-menubar:** update in-app with Sparkle ([00ffd15](https://github.com/mlg87/lcj/commit/00ffd158e0338d09c5897e98e09e7d04860f0f24))

## [0.10.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.9.0...clusage-menubar-v0.10.0) (2026-12-03)


### Features

* **clusage-menubar:** sign releases with Developer ID and notarize them ([5196fae](https://github.com/mlg87/lcj/commit/5196fae359947d71a9de404ac716adf41378efb0))
* **clusage-menubar:** sign releases with Developer ID and notarize them ([1150be9](https://github.com/mlg87/lcj/commit/1150be96d3d237becc3db6f4c09726025281719e))

## [0.9.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.8.0...clusage-menubar-v0.9.0) (2026-12-03)


### Features

* **clusage-menubar:** pace monthly budgets by working days ([0762e1b](https://github.com/mlg87/lcj/commit/0762e1bcfca860571ef5ec26457be26aeb7cd828))


### Bug Fixes

* **clusage-menubar:** address review findings on working-days pace ([d24f186](https://github.com/mlg87/lcj/commit/d24f18617341d24925a5305dac5238a2bd0bc40b))
* **clusage-menubar:** cap working-day window at the UTC month boundary ([6c6ae2c](https://github.com/mlg87/lcj/commit/6c6ae2cfbe7267979411a5911b67d0c6c80e0a54))

## [0.8.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.7.0...clusage-menubar-v0.8.0) (2026-12-01)


### Features

* **clusage-menubar:** menu bar monthly budgets, provider glyphs, readable labels ([b909aa0](https://github.com/mlg87/lcj/commit/b909aa00a437700bbdc9ee9ed7eb3e21159147de))
* **clusage-menubar:** move preferences into a Settings submenu ([2bb61b6](https://github.com/mlg87/lcj/commit/2bb61b698b9db8d64a3e9d01c2894821d85f3696))
* **clusage-menubar:** redesign the dropdown, add Center Dash layout and a Settings submenu ([d3a8c2e](https://github.com/mlg87/lcj/commit/d3a8c2e87bdbe137ef6baa5c27f3ce8ec096e0fa))
* **clusage-menubar:** show monthly spend for usage-based Claude orgs ([c369382](https://github.com/mlg87/lcj/commit/c369382d8163e768bae0b9b4a62573c6c68e2564))


### Bug Fixes

* **clusage-menubar:** address review findings on usage-based spend ([4bcf4d2](https://github.com/mlg87/lcj/commit/4bcf4d293d6100b000394c26626b9ce61ffcca78))
* **clusage-menubar:** address review findings on usage-based spend ([#45](https://github.com/mlg87/lcj/issues/45)) ([055febc](https://github.com/mlg87/lcj/commit/055febc0e866e966a7723a5cc6b6185c76389438))
* **clusage-menubar:** package the binary swift build just produced ([844efa4](https://github.com/mlg87/lcj/commit/844efa47b120e95e0abe6808f9da0c5035f96484))
* **clusage-menubar:** package the binary swift build just produced ([f4265d7](https://github.com/mlg87/lcj/commit/f4265d7b615854621690e2e7aec9f00c14993c47))
* **clusage-menubar:** round menu bar spend to whole dollars ([3f67894](https://github.com/mlg87/lcj/commit/3f6789419a1e60b9a1dd852fd0f00128f6171eb6))

## [0.7.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.6.0...clusage-menubar-v0.7.0) (2026-09-14)


### Features

* **clusage-menubar:** add Codex usage column ([d2ec6e8](https://github.com/mlg87/lcj/commit/d2ec6e8964c807053dee6c459c96e1830f866513))
* **clusage-menubar:** add Codex usage column + Remaining Capacity layout ([59c1e7f](https://github.com/mlg87/lcj/commit/59c1e7f1b9a0864d3b13c49772f6ad4182a70573))
* **clusage-menubar:** add Remaining Capacity menu bar layout ([8be8589](https://github.com/mlg87/lcj/commit/8be8589e80c3dc45ddd7a82ef2a1b19fe950ca9a))
* **clusage-menubar:** toggle Claude and Codex independently ([e290707](https://github.com/mlg87/lcj/commit/e2907073734276d88c13d5cc3f61013e1c20c4a8))


### Bug Fixes

* **clusage-menubar:** address review on [#40](https://github.com/mlg87/lcj/issues/40) ([f10f2da](https://github.com/mlg87/lcj/commit/f10f2da212b30af49d5e7376a3f44198b7b20b59))

## [0.6.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.5.0...clusage-menubar-v0.6.0) (2026-07-29)


### Features

* **clusage-menubar:** configurable refresh interval (1/2/3/5/8/13 min) ([72526e9](https://github.com/mlg87/lcj/commit/72526e92cff612347b8634e55ba4c8914f95badf))
* **clusage-menubar:** configurable refresh interval (1/2/3/5/8/13 min) ([f535f21](https://github.com/mlg87/lcj/commit/f535f210d636fefd1ed68e2a48790fc0133d47cf))

## [0.5.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.4.0...clusage-menubar-v0.5.0) (2026-07-11)


### Features

* **clusage-menubar:** two-column menu bar grid layout ([d4e1553](https://github.com/mlg87/lcj/commit/d4e155320bbf5c4d722981c212347a5143e27fe7))
* **clusage-menubar:** two-column menu bar grid layout ([1959f88](https://github.com/mlg87/lcj/commit/1959f88b2f087e344832115be730afaaee2f3cfc))

## [0.4.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.3.1...clusage-menubar-v0.4.0) (2026-07-11)


### Features

* **clusage-menubar:** stack menu bar gauges vertically ([c87df3c](https://github.com/mlg87/lcj/commit/c87df3c9258dae51310eb86f8c052c05a7171591))
* **clusage-menubar:** stack menu bar gauges vertically (Mockup D) ([15a138e](https://github.com/mlg87/lcj/commit/15a138e94b1edc713d3eff9eda529451fb4cf1ad))

## [0.3.1](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.3.0...clusage-menubar-v0.3.1) (2026-07-11)


### Bug Fixes

* **clusage-menubar:** make cookie field focusable for paste in Set Session Cookie dialog ([603c8ba](https://github.com/mlg87/lcj/commit/603c8ba4cf27b42426a10907aaa8a189b1110b33))

## [0.3.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.2.0...clusage-menubar-v0.3.0) (2026-07-11)


### Features

* **clusage-menubar:** distribute via install script + ad-hoc signing, dropping Apple Developer Program requirement ([0ca914f](https://github.com/mlg87/lcj/commit/0ca914ff7c145436aad15839fc4f54d20bf56510))
* **clusage-menubar:** distribute via install script + ad-hoc signing, dropping the Apple Developer Program requirement ([b7c243d](https://github.com/mlg87/lcj/commit/b7c243ddd26e4d4481ed3c143a80a8d5f1d72c69))

## [0.2.0](https://github.com/mlg87/lcj/compare/clusage-menubar-v0.1.2...clusage-menubar-v0.2.0) (2026-07-11)


### Features

* **clusage-menubar:** notarized releases + release-please automation ([54182fd](https://github.com/mlg87/lcj/commit/54182fd74ee72892798a15e8e69e99b821dff677))


### Bug Fixes

* **clusage-menubar:** sign and notarize release DMGs so downloads pass Gatekeeper ([be4af80](https://github.com/mlg87/lcj/commit/be4af807978116a47057b7644c965a8c2cb049ef))

## v0.1.2

### Changed
- New app icon: embroidered-patch "lcj/cm" artwork masked to the Apple-standard squircle (824×824 rounded-rect, radius 185.4, transparent margins on the 1024 canvas).

## v0.1.1

### Changed
- Auth via pasted claude.ai session cookie (ClaudeUsageBar-style): paste once from DevTools, stored in app preferences (`com.mlg87.clusage-menubar`, key `session_cookie`), `CLUSAGE_COOKIE` env override. No keychain access, no prompts.
- Removed all Keychain / credentials-file / OAuth-token auth paths (keychain ACL binds to the ad-hoc signature — re-prompts on every rebuild; unusable for end-users).

## v0.1.0

Initial release.

### Added
- Stats-style macOS menu bar display: three compact segments (5H / Fable / weekly-all) each with a mini progress bar, percentage, and thin vertical separators.
- 5-hour session reset time shown at the right of the menu bar label.
- Auth via pasted claude.ai session cookie (ClaudeUsageBar-style): paste once from DevTools, stored in app preferences (`com.mlg87.clusage-menubar`, key `session_cookie`), `CLUSAGE_COOKIE` env override. No keychain access, no prompts.
- Dynamic color bands: green (<70%), yellow (70–89%), red (≥90%).
- Dropdown menu: per-bucket detail rows with reset weekday + time, "Updated N min ago" timestamp, Refresh Now (⌘R), Launch at Login toggle, Quit (⌘Q).
- Degraded state: when the token is missing/expired or the API is unreachable, all bars show "–" and the dropdown explains why.
- Auto-refresh every 5 minutes + immediate refresh on system wake.
- 12/24-hour time format follows the machine's system preference via `.autoupdatingCurrent` locale.
- Universal binary (arm64 + x86_64) assembled via two SPM release builds + `lipo`.
- Ad-hoc code signing by default; `CODESIGN_IDENTITY` env enables notarization-ready signing.
- DMG distribution with drag-to-Applications layout.
- Automated releases: pushes to `main` touching `clusage-menubar/` run CI checks and, on a new `VERSION`, tag and publish the DMG release with notes from this file (GitHub Actions, macos-15).
