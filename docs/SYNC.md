# Sync (iCloud)

Build 3 syncs folders, recordings, transcripts, summaries and audio between the user's devices.
It uses SwiftData with CloudKit mirroring, in the private database of the container `iCloud.com.quinton.sift`.
Docs checked: 2026-12-09.

## Code
- `Packages/SiftCore/Sources/SiftCore/Store/`
  - `SchemaV1.swift`: the builds 1-2 model, frozen. Do not edit it.
  - `SchemaV2.swift`: the CloudKit model. Every attribute is optional or has a default. No unique constraints.
    Every relationship is optional and has an inverse. New entity `AudioAsset`.
  - `SiftMigrationPlan.swift`: one lightweight stage, V1 to V2.
  - `SiftStore.swift`: the on-disk open (backup, flags, CloudKit, local fallback).
  - `SyncRules.swift`: the recovery rule and the audio rule. Tests: `SyncRulesTests`.
- `App/Audio/AudioSync.swift`: audio upload, download and backfill.
- `App/Audio/AppLaunch.swift`: launch recovery and the orphan sweep.
- `App/Audio/DeviceID.swift`: the device id.
- `App/Model/SyncStatus.swift`: the Settings row state.

## First launch of build 3
1. The default store exists and `sift.storeV2Ready` is not set (an upgrade from build 1 or 2):
   - Copy `default.store`, `-wal`, `-shm` and `.default_SUPPORT` to `Application Support/Backup-v1/`.
     The app keeps this backup. A second try keeps the first backup.
   - Set `sift.legacyOwner = true`.
2. Open the V2 store with CloudKit. If that open throws, open the store with no CloudKit and keep the error.
   The app works, and Settings shows "Error". The app never deletes the store.
3. Set `sift.storeV2Ready = true`.

A fresh install makes no backup, and `sift.legacyOwner` stays false.
With no iCloud account, the store opens and works. Mirroring starts when an account signs in.

## What syncs
| Entity | Data |
|---|---|
| Folder | name, color, order, parent |
| Recording | title, date, duration, transcript, levels, summary, key points, action items, status, folder |
| AudioAsset | the m4a file (one per recording, external storage, a CloudKit asset) |

Tokens do not sync. The ChatGPT session, the API key and the device id stay in the Keychain
(`AfterFirstUnlockThisDeviceOnly`, not synchronizable). Sign in to ChatGPT again on each device.
Conflicts: last writer wins per record. The action items are one value, so the last writer wins for the list.

## Audio
- The local file stays in `Documents/Audio/<name>.m4a`. The synced copy is `AudioAsset.data`.
- Upload: when a recording is done, the Finisher copies the file into its AudioAsset.
  A backfill does the same for older done recordings at launch, on foreground and on an account change.
  It does one recording at a time.
- The app uploads only when the store has CloudKit and an iCloud account is available.
- A file over 200 MB stays on its device (about 9 hours). Its text still syncs.
- Download: on demand. Play, share and transcribe call `ensureLocal`, which writes the asset to `Documents/Audio`.
- Size: AAC 48 kbps mono at 24 kHz is about 21.6 MB per hour of audio.

## Launch recovery
Launch recovery finishes or discards a recording that is not done. A second device must not do this to a
recording that the first device still records. The rule (`SyncRules.shouldRecover`):

recover = status is not done AND (the pending file is on this device OR this device recorded it OR
(the row has no origin AND this install had builds 1-2 data))

New rows get `originDevice` (the device id). A row in "recording" state does not show in lists on any device.

## Orphan audio
1. An m4a in `Documents/Audio` that no row uses, older than 1 hour, moves to `Documents/Orphans/`.
2. An orphan older than 30 days (from the move) is deleted.
3. If a row needs the file again, `ensureLocal` moves it back.

Reason: an iCloud account change can remove local rows. Their audio must stay for a time.

## Settings
One row, "iCloud":
- Off: no iCloud account, or the store has no CloudKit.
- On: an account is signed in and the last sync event succeeded.
- Syncing: a CloudKit setup, import or export event is running.
- Error: the CloudKit open failed, or the last event failed.

## DEBUG launch arguments
- `-uiNoCloud`: open the on-disk store with no CloudKit.
- `-uiCKSchemaDryRun`: write the model and the `initializeCloudKitSchema([.dryRun, .printSchema])` result to
  `Documents/ck-schema-dryrun.txt`. The CloudKit part needs an iCloud account.

Release builds leave out both. `scripts/testflight.sh` checks this.

## Steps before sync works in TestFlight
TestFlight builds use the Production environment. Production needs the container and a deployed schema.

### 1. Create the container (Apple Developer web site, once)
1. Open Certificates, Identifiers & Profiles, then Identifiers.
2. Click +, select "iCloud Containers", then click Continue.
3. Type the description "Sift" and the identifier `iCloud.com.quinton.sift`. Click Continue, then Register.
4. In Identifiers, select the App ID `com.quinton.sift`.
5. iCloud is on (CloudKit). Click Edit next to iCloud.
6. Select `iCloud.com.quinton.sift`. Click Continue, then Save.

Push Notifications is already on for the App ID. Automatic signing then makes new profiles.

### 2. Make the schema in Development
`docs/cloudkit/schema.ckdb` is hand-written (see its header). The container is new and empty, so an import is safe.
1. In CloudKit Console, make a management token.
2. On a Mac, run `xcrun cktool save-token --type management`. Paste the token at the prompt.
3. Run `xcrun cktool validate-schema --team-id <team> --container-id iCloud.com.quinton.sift --environment development --file docs/cloudkit/schema.ckdb`.
4. Run the same command with `import-schema`.

### 3. Deploy to Production
1. In CloudKit Console, open `iCloud.com.quinton.sift`.
2. Click "Deploy Schema Changes", then Deploy.

Sync then starts by itself. No new build is necessary.

If Core Data writes a field that the file does not have, Production refuses that record and Settings shows "Error".
To fix it, add the field in Development and deploy again.
Another way: a TestFlight build with `com.apple.developer.icloud-container-environment` set to Development.
CloudKit adds missing fields there. Then deploy, and remove the entitlement before the next build.
After the first good sync, run `xcrun cktool export-schema` and replace `schema.ckdb` with the export.

## Limits
- No simulator or Mac here has an iCloud account. Two-device sync, the schema run and the asset upload are not
  tested. Test them on an iPhone and an iPad with the same Apple Account.
- If a device stops during a recording and never opens again, its row stays unfinished on the other devices.
  Delete it by hand.
- Synced audio takes about two times the space on the device that recorded it (the file and the asset).
- No CloudKit field encryption. The private database is encrypted at rest.

## Tests
- `cd Packages/SiftCore && swift test`:
  - `StoreMigrationTests`: a real build-2 store (`Fixtures/build2`, seed data only) opens as V2 with all data.
    It also checks the backup and the flags.
  - `SchemaRulesTests`: V2 follows the CloudKit rules, and V1 is the build-2 model.
  - `SyncRulesTests`: the recovery rule and the audio rule.
- Upgrade test, simulator (2026-12-09): install build 2 with the fixture data, then install the new build over it.
  The same list shows, `Backup-v1` exists, the flags are set, and the pending audio files stay.
