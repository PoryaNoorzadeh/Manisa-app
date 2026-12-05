# Signed app update pilot

The Android update client integrates with the [Manisa website release service](https://github.com/PoryaNoorzadeh/Manisa-website/blob/codex/lovable-catalog/docs/ADMIN_AND_RELEASES.md). The first pilot build is based on the integrated Direct Matter app at 0.31.1+38. The app package is `com.manisa.manisa_mobile` and the update variant is `arm64-v8a`.

Run the integrated Android workflow manually with the HTTPS update origin and trusted Ed25519 public keys. Supply each key as Base64-encoded DER SubjectPublicKeyInfo. Keep the Ed25519 private keys on the release signing machine.

## Android APK signing

Set `signed_release` when running the integrated Android workflow. Configure these GitHub Actions credentials for the existing Manisa Android signing key:

| Setting | Value |
|---|---|
| Secret `MANISA_ANDROID_KEYSTORE_B64` | Base64-encoded keystore holding the current signing key |
| Secret `MANISA_ANDROID_STORE_PASSWORD` | Keystore password |
| Secret `MANISA_ANDROID_KEY_ALIAS` | Manisa signing key alias |
| Secret `MANISA_ANDROID_KEY_PASSWORD` | Signing key password |
| Variable `MANISA_ANDROID_SIGNER_SHA256` | SHA-256 of the certificate from the APK already installed by users |

Read the installed release's fingerprint with `apksigner verify --print-certs previous-release.apk`. The workflow keeps the package ID `com.manisa.manisa_mobile` and verifies the final APK certificate before uploading it. Increase the Android build code for every subsequent release. ZIPs that contain a release APK also include the verified signing certificate fingerprint in their metadata. PR artifacts and manual builds without `signed_release` are labeled `test-only`.

For an in-place upgrade, the previously installed APK must have been signed by the same key. If a previous APK was signed with an unavailable CI debug key, Android cannot replace that installation in place using the release key. Verify an in-place upgrade and retained paired devices and settings with two builds signed by the controlled key before distributing them.

Use the website operator commands to provision a per-device Android token for this package and variant. In the app, go to **Settings → App update**, enter the token and check for a release. The app stores the token in Android secure storage under the configured origin and variant. It validates the signed descriptor, package, variant, newer build, size and digest. The native installer checks the downloaded APK package, version, build and certificate against the running APK. The operator or tester confirms the install in Android.

For the device acceptance test, publish a higher build to the enrolled pilot. Verify download, installer consent, retained app data and that the new build starts. Pause the release after downloading and verify that the app refuses to hand it to the installer. Resume for the pilot and verify that the app reports no remaining update after installation. In a separate test, cancel installation and check that the old build continues to run. To recover from a bad deployed APK, publish a corrected higher build under the same signing identity.

The Flutter tests exercise the website's canonical signed descriptor format, mismatched artifact rejection, authorization header and no-update responses. A device is needed to verify the Android installation and application-data migration.
