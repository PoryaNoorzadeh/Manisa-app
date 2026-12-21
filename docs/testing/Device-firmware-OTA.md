# Matter device firmware updates

The Android app checks Manisa's signed firmware feed for each enrolled Matter device. The home screen links to available versions and release notes. The device update screen starts installation after user confirmation and verifies the installed build and version name by reading Matter Basic Information after the device reconnects.

## Prepare a pilot device

1. Build the integrated Android app using the workflow inputs for the update origin and trusted Ed25519 public keys. Use the same HTTPS origin and trust keys as the Manisa website's release service.
2. Commission the device and the official Matter OTA Provider on the same fabric used by the app. The app controller needs permission to read the provider endpoint and invoke `AnnounceOTAProvider` on the requestor. The requestor needs access to the provider's OTA cluster. Limit provider access to the enrolled requestor. Keep the provider off the requestor's default provider list if updates should start only when the customer confirms them.
3. Issue a scoped `firmware` token for the exact model and hardware variant. Configure the [website's supervised pilot provider](https://github.com/PoryaNoorzadeh/Manisa-website/blob/codex/lovable-catalog/docs/M9_OTA_PILOT.md) with that same token, target and variant, and the requestor's current Matter software build. The provider verifies the signed image, Matter VID/PID, build, version name and applicable build range before serving it. Start the provider for the offered release and refresh its configuration with the new installed build before the next rollout. Restart it when the supervised process exits after a release change. During an installation, keep this provider scoped to the offer selected for the pilot.
4. Send the customer's device enrollment privately. In Manisa, open **Settings → Device updates**, select a device, and paste the enrollment JSON under **Enroll for device updates**. You can also reach the same screen through **Device update** on the device detail. Use the requestor's actual Basic Information values and the provider's address on this fabric. The token below is illustrative.

   ```json
   {
     "target": "switch-9",
     "variant": "rev-a",
     "token": "<the 64-character firmware token>",
     "vendorId": 65521,
     "productId": 32769,
     "hardwareVersion": 2,
     "providerNodeId": 23,
     "providerEndpoint": 0,
     "providerVendorId": 65521
   }
   ```

5. Enable **Device update notifications** on the update screen and allow notifications in Android. Foreground checks read the device's live firmware. Android also schedules a periodic release check using the last verified installed build. Android determines when background jobs run and may defer them when the phone is idle, offline or battery restricted. Opening the app rechecks the live version.

## Verify the rollout

- Publish a compatible signed Matter OTA image with release notes and a higher Matter build. Verify the home notice, Android notification and release notes. Confirm that no update is initiated before the confirmation button is tapped.
- Pause the release before tapping install. Verify that the app rechecks availability and the provider stops serving the image. Repeat with an incompatible hardware revision and a token scoped to another model.
- Resume with the matching provider and image. Confirm the request, watch the requestor download and reboot, and verify that the app confirms the expected version and the device still responds to basic commands. An offline device remains in the waiting state until it reconnects or the verification window expires.
- On a separate test device, interrupt the transfer or restart it during installation. Verify the vendor's recovery and rollback behavior.
- Leave the enrolled phone app in the background with notification permission granted. Publish another eligible release and verify the Android notification after a scheduled check. Tap it to open the app and confirm that the live device version and current offer are rechecked before allowing installation.

## Manual switch pilot

Use only a lab phone and an isolated switch. Leave Android notifications off for
this exercise. Open the enrolled switch's Device update screen and tap
**بررسی نسخه جدید**. A live compatible requestor with an eligible signed build
should show its model and offered version. **بعداً** dismisses the prompt for that
device, model, revision and build during the current controller session. Manual
review stays available. **به‌روزرسانی** opens a second confirmation. Cancel it
to exercise the UI without invoking Matter. Repeat with the release paused.

Run `flutter test test/firmware_updates_test.dart test/update_client_test.dart`
from `apps/mobile` for simulated checks. Never pass the web test fixture to Matter.
The deployment target is https://updates.manisa-co.com once provisioned. Do not
configure APK enrollment for this exercise.
