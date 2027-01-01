# Signing the Windows app

## Current setup: self-signed, in the release workflow
`release.yml` signs `inventrix.exe` and the installer with the certificate in
the `WINDOWS_SIGNING_PFX_BASE64` and `WINDOWS_SIGNING_PASSWORD` secrets, then
publishes `Inventrix-vX-Windows.zip` (used by in-app updates) and
`Inventrix-Setup-vX.exe` (first installation, from the website).

- Run `release-job` on the ZIP exactly as published; do not re-sign it.
- Customers still see "unknown publisher" and SmartScreen warnings.
- Keep the same certificate, and an offline backup of it.
- The installer puts the app in Program Files, so an in-app update asks for
  administrator approval. The version shown in Windows "Installed apps" stays
  that of the installer last run.

The sections below are for later, when a certificate is bought.

Without a certificate the app works and updates are still protected by the
signed SHA-256, but Windows shows "unknown publisher" and SmartScreen warnings,
and Smart App Control may block it.

## Which certificate
- Microsoft's Artifact Signing (formerly Trusted Signing) does not currently
  accept developers or companies in India.
- Buy an OV (company) or IV (individual) code signing certificate from a public
  certificate authority, for example SSL.com, Sectigo or DigiCert. Expect a
  yearly fee and identity checks. The key is kept on a hardware token or the
  provider's cloud service; there is no key file to put in GitHub.
- A self-signed certificate is only for your own test PCs. Customers' PCs do
  not trust it.

Even a signed new app can show SmartScreen warnings until it builds reputation.

## Signing a release
Sign **before** running `release-job`, because the release manifest records the
hash of the ZIP. With the token connected or the provider's tool signed in, and
`signtool` from the Windows SDK, in PowerShell:

    Expand-Archive Inventrix-v1.1.0-Windows.zip -DestinationPath signing
    signtool sign /a /fd SHA256 /tr <your provider's timestamp URL> /td SHA256 signing\inventrix.exe
    signtool verify /pa signing\inventrix.exe
    Compress-Archive -Path signing\* -DestinationPath Inventrix-v1.1.0-Windows.zip -Force

Upload the new ZIP to the GitHub release in place of the old one, then draft,
sign and publish it in the panel as usual.

After the first signed version is installed, updates must be signed by the same
publisher name. Changing certificate provider is fine if the name is unchanged.
