# Release (TestFlight)

## App Store Connect
- Bundle ID `com.quinton.sift` (record `6J6F3ZV5C4`, registered with the API on 2026-12-09, team U7YDV678FK).
- App record "Sift Transcribe": Apple ID `6845278516`, SKU `sift-ios`, en-US. Q made it in the web UI on
  2026-12-09 (the API cannot create apps: `POST /v1/apps` answers 403).
- Internal tester group "Sift Internal" (`dd1ec0a7-1e4e-44aa-9eed-6912131edcf0`, made 2026-12-09 with `isInternalGroup: true`, `hasAccessToAllBuilds: true`; tester: Q).
  Apple adds each new build to it by itself, about 2 minutes after the build is VALID. Do not attach builds by
  hand: `POST .../relationships/builds` on an "all builds" internal group answers 422.
  Check with `GET /v1/betaGroups/<group>/builds`.

## Make a build (on the M1 Air)
```
ASC_KEY_ID=<id> ASC_ISSUER_ID=<issuer> ASC_P8_PATH=<AuthKey_<id>.p8> scripts/testflight.sh
```
It bumps `CURRENT_PROJECT_VERSION` in `project.yml`, runs `xcodegen generate`, archives Release with automatic
signing through the API key (keychain: the Air's `vocab-signing` keychain), checks the archive (bundle id,
version, build, export compliance, privacy manifest, iPhone only, background audio, usage texts, Inter font,
no DEBUG launch-arg strings, no API key in the binary), exports `build/testflight/export/Sift.ipa` and uploads
it with `xcrun altool`. Commit the bumped build number after. Options: `--no-upload`, `--unsigned`, `--no-bump`.

## Checks before a build
- `cd Packages/SiftCore && swift test` (model layer: folder tree, move, search, summary parsing, formats).
- UI screenshots on an iPhone 16e simulator (iOS 26, 390x844, the mockup size):
  `xcodebuild test -project Sift.xcodeproj -scheme Sift -destination 'id=<sim>' -only-testing:SiftUITests`.
  PNGs go to `~/tq-shots/sift/` on the Mac. Compare them with `design/mockup.html`.

- If the UI test runner stops with "Timed out waiting for AX loaded notification", erase the simulator
  (`xcrun simctl erase <sim>`), boot it, wait about a minute, then run the tests again.

## Not testable on the simulator
The microphone, live transcription (SpeechAnalyzer assets), recording with the screen locked, the
OpenAI call and the real ChatGPT sign-in need a real iPhone with iOS 26. See `docs/SIWC.md` for the
sign-in test steps.

## Status
- 2026-12-09: 0.1.0 (1) uploaded from the Air (tq1185). Build `3495794d-b6f2-44e0-b2a0-e6254f1e1544` is VALID and
  in "Sift Internal" by itself (internal state IN_BETA_TESTING). altool reported 1 warning with no text.
- 2026-12-09: 0.1.0 (2) uploaded from the Air (tq1187): Sign in with ChatGPT. Build
  `e2db6509-f489-4747-983c-7df9b4b9ec9a` is VALID and in "Sift Internal" by itself (IN_BETA_TESTING). Testers
  not changed.
- Next build number: 3 (`scripts/testflight.sh` bumps it; commit `project.yml` after).
