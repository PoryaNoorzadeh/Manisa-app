import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../design/manisa_localization.dart';
import '../matter/direct_device_store.dart';
import 'firmware_updates.dart';
import 'update_client.dart';

const firmwareNotificationChannel = MethodChannel(
  'com.manisa/firmware_notifications',
);

Future<void> showFirmwareNotification(
  MethodChannel channel,
  DirectMatterDevice device,
  SignedUpdate update,
  ManisaCopy copy,
) => channel.invokeMethod<void>('notifyFirmware', {
  'nodeId': device.nodeId,
  'digest': update.digest,
  'title': copy.text('به‌روزرسانی دستگاه در دسترس است'),
  'body': '${device.name} · ${copy.text('نسخهٔ جدید')} ${update.version}',
});

Future<void> checkFirmwareInBackground() async {
  UpdateClient? client;
  try {
    final config = UpdateConfiguration.fromEnvironment();
    if (config == null) return;
    client = UpdateClient(config);
    const storage = FlutterSecureStorage();
    final deviceStore = PreferencesDirectDeviceStore();
    final copy = ManisaCopy(await PreferencesLocaleStore().load() ?? 'fa');
    for (final device in await deviceStore.load()) {
      try {
        final enrollmentKey = FirmwareUpdates.enrollmentKey(
          config,
          device.nodeId,
        );
        final buildKey = FirmwareUpdates.buildKey(config, device.nodeId);
        final pendingKey = FirmwareUpdates.pendingKey(config, device.nodeId);
        final pending = await storage.read(key: pendingKey);
        final decoded = pending == null ? null : jsonDecode(pending);
        if (decoded case {'deadline': final int deadline}
            when DateTime.now().millisecondsSinceEpoch < deadline) {
          continue;
        }
        final text = await storage.read(key: enrollmentKey);
        final buildText = await storage.read(key: buildKey);
        final build = int.tryParse(buildText ?? '');
        if (text == null || build == null || build < 0 || build > 2100000000)
          continue;
        final enrollment = FirmwareEnrollment.parse(text);
        final update = await client.checkFirmware(
          target: enrollment.target,
          variant: enrollment.variant,
          installedBuild: build,
          token: enrollment.token,
        );
        // Foreground installation or deprovisioning can finish during the request.
        if (await storage.read(key: buildKey) != buildText ||
            await storage.read(key: enrollmentKey) != text ||
            await storage.read(key: pendingKey) != pending)
          continue;
        if (update == null) {
          await firmwareNotificationChannel.invokeMethod<void>(
            'clearFirmwareNotification',
            {'nodeId': device.nodeId},
          );
        } else {
          await showFirmwareNotification(
            firmwareNotificationChannel,
            device,
            update,
            copy,
          );
        }
      } catch (_) {
        // One unavailable release service or device enrollment cannot block the rest.
      }
    }
  } finally {
    client?.close();
    await firmwareNotificationChannel.invokeMethod<void>('finished');
  }
}
