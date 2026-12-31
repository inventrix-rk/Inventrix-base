# Android distribution

## Create the release keystore (once)

Run on your own computer (needs a JDK):

    keytool -genkeypair -v -keystore upload-keystore.jks -alias inventrix -keyalg RSA -keysize 4096 -validity 10000

Keep the file and passwords in two safe places outside the repository. If they
are lost, installed apps can never be upgraded.

Base64 for GitHub (PowerShell):

    [Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks")) | Set-Clipboard

## GitHub settings

Secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` (`inventrix`),
`KEY_PASSWORD`.

Variables: `INVENTRIX_PUBLIC_KEYS` (from `license_admin init`), and after the
Firebase setup `FIREBASE_API_KEY`, `FIREBASE_ANDROID_APP_ID`,
`FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID`.

A tag build now stops if a signing secret or the public keys are missing.
