# Offline licensing

## Parts

| Path | Role | Shipped to customers |
|---|---|---|
| `packages/license_core` | Licence format, signatures, expiry, pricing, release manifests | Yes |
| `lib/features/licensing` | Activation, status, update verification | Yes |
| `android/.../LicensingChannel.kt`, `windows/runner/licensing_*` | Device key and protected state | Yes |
| `tools/license_admin` | Signing keys, ledger, issuing | **Never** |

## One-time setup

    cd tools/license_admin
    dart pub get
    dart run bin/license_admin.dart init --key-id 2027a

Copy the printed `id:key` list into the `INVENTRIX_PUBLIC_KEYS` repository
variable, and pass it to local builds:

    flutter run --dart-define=INVENTRIX_PUBLIC_KEYS="2027a:..."

A build without it cannot be activated. Back up the `vault/` folder and keep
the passphrase separately; losing either means no more licences for that key.

## Daily use

    issue   --request req.json --plan yearly --customer C001 --support --out lic.json
    issue   ... --replaces LIC-...     (new device or reinstall; same paid dates)
    support --license LIC-... --months 12 --out lic.json
    export  --license LIC-... --out lic.json
    release --package app.apk --platform android --version 1.1.0 --build 3 \
            --min-version 1.0.0 --notes "..." --out android-1.1.0.release.json

Running `issue` again for the same device and paid plan is a renewal: it adds
one period. Record the payment first.

## Rules

- Licence: Ed25519 over canonical JSON. Device: non-exportable ECDSA P-256
  (Keystore / CNG; TPM when present). The device signs each request, which the
  admin tool verifies.
- Enforcement: router redirect, plus a database write guard under every
  repository. Expired: read, export and back up. Never activated: licensing,
  export and backup only.
- Lifetime never expires and ignores the clock. Support never affects access.
- Monthly instalment: annual price / 12, rounded down to the paisa (416.58 +
  166.58 = 583.16). GST is extra, rounded half up.
- Trial: 14 days from the moment it is **issued**.

## Limits

- An offline licence cannot be revoked on a disconnected device.
- A patched app or a fully controlled OS can bypass any of this.
- Deleting the licence file and turning the clock back defeats rollback
  detection until the licence's own expiry is reached on that clock.
- A factory reset changes the trial hint; the ledger's customer records are
  the backstop.

## Not yet done

- Admin GUI (the tool is command line).
- Signed Windows installer, Android release keystore, website downloads.
- In-app download and install of updates (files are picked and verified).
- Device tests on real Android and Windows hardware.
