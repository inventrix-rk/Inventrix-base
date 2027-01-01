# How the app checks for and installs updates

At each start, after the window is on screen, the app reads the published
release records and policy for its platform. Nothing waits for it, no login is
needed and it only reads. A new release is mentioned once; the screen is under
Licence > Check for updates. Nothing is downloaded or installed unless the
user asks.

## Set up
In the project folder:

    dart pub global activate flutterfire_cli
    flutterfire configure --platforms=android,windows

Choose the same Firebase project as the admin panel. This replaces
`lib/firebase_options.dart`; commit it and any other files the command changes.
The values identify the project and are not secrets; access is controlled by
the Firestore rules. Release builds also need
`--dart-define=INVENTRIX_PUBLIC_KEYS=...`, or nothing can be verified.

| Build value | Meaning | Default |
| --- | --- | --- |
| `INVENTRIX_VERSION` | installed version | `pubspec.yaml` |
| `INVENTRIX_BUILD` | installed build number | `pubspec.yaml` |
| `INVENTRIX_CHANNEL` | `stable`, or `beta` (also follows stable) | `stable` |

Release CI sets all three; a tag containing `-` builds the beta channel.

## Rules the app applies
- Only signed manifests and policies count. Plain database fields are ignored.
  A record with a bad signature, another application, platform or channel,
  invalid values, or a download address that is not a GitHub release asset is
  dropped. The signature context (`...-v1`) is the manifest's schema version.
- Newer means a higher version, or the same version with a higher build number.
- Offered: the newest newer release published before the licence's support end.
- Minimum version: from the newest signed statement, a policy or a release.
- Required: below the minimum, a covered release reaches it, and the statement
  is a release or a policy marked mandatory. Unticking "mandatory" leaves the
  minimum advisory.
- An older policy is never accepted again, also after withdrawal.
- Offline, the last verified records are used. A failed check by itself never
  requires an update and never affects the licence.

## Download
Only over HTTPS from GitHub (redirects included), into the app's private
folder, named by the signed hash. A partial file is resumed. Size and SHA-256
must equal the signed values, and are checked again just before installing.

## Installation
**Android.** The app checks the package's application ID, version code (the
release's build number), signing certificate and SHA-256, then hands it to
Android, which asks the user to confirm. The first time, the user must allow
installs from Inventrix. `REQUEST_INSTALL_PACKAGES` is meant for apps
distributed outside Google Play.

**Windows.** The release ZIP replaces the program folder. A PowerShell process
waits for the app to close, checks the ZIP again, refuses unsafe paths, swaps
the files (restoring the old ones on any failure) and starts the app. It asks
for administrator rights only if the folder needs them. Files that are not in
the ZIP are left alone. Once the installed `inventrix.exe` is code-signed, an
update must be signed by the same publisher. Company policy or antivirus may
block scripts; the user then installs from the ZIP by hand.

## Data safety
The database and licence are outside the program folder. Before a schema
upgrade the app copies the database; if the upgrade fails or is interrupted the
copy is put back. After success the old one stays beside it as
`*.previous-version`. This does not replace the user's own backups.

## Required updates
While one is required only the update, licence, backup and export screens open.

## Where it reads
Android uses the Firebase SDK with App Check (not enforced on Firestore).
Windows uses the Firestore REST API. Records are kept in `updates.json` in the
app support folder and verified again when loaded.

## Code
`packages/license_core/lib/src/updates.dart` (rules),
`lib/features/updates/` (service, sources, download, installers, screen),
`lib/core/database/migration_safety.dart`,
`android/app/src/main/kotlin/com/rk/inventrix/Installer*.kt`,
`lib/app/runtime/create_update_service.dart` (wiring).
