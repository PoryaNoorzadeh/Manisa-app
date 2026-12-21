import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manisa_mobile/src/design/manisa_theme.dart';
import 'package:manisa_mobile/src/matter/firmware_update_controller.dart';
import 'package:manisa_mobile/src/updates/firmware_update_screen.dart';
import 'package:manisa_mobile/src/updates/firmware_updates.dart';
import 'package:manisa_mobile/src/updates/update_client.dart';

class _Matter implements MatterFirmwareController {
  int build = 39;
  int hardware = 2;
  int state = 1;
  bool offline = false;
  final announcements = <List<int>>[];

  @override
  Future<MatterFirmwareInfo> readFirmware(int nodeId) async {
    if (offline) throw StateError('device is restarting');
    return MatterFirmwareInfo(
      vendorId: 65521,
      productId: 32769,
      hardwareVersion: hardware,
      build: build,
      version: build == 39 ? '0.1.0' : '0.2.0',
      requestorEndpoint: 0,
      updateState: state,
    );
  }

  @override
  Future<void> announceFirmware({
    required int nodeId,
    required int requestorEndpoint,
    required int providerNodeId,
    required int providerEndpoint,
    required int providerVendorId,
  }) async {
    announcements.add([
      nodeId,
      requestorEndpoint,
      providerNodeId,
      providerEndpoint,
      providerVendorId,
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final keyId = 'c' * 64;
  final token = 'a' * 64;
  final enrollment = jsonEncode({
    'target': 'switch-9',
    'variant': 'rev-a',
    'token': token,
    'vendorId': 65521,
    'productId': 32769,
    'hardwareVersion': 2,
    'providerNodeId': 23,
    'providerEndpoint': 0,
    'providerVendorId': 65521,
  });
  const nodeId = 4;
  final algorithm = Ed25519();
  late FirmwareUpdates updates;
  late UpdateClient client;
  late _Matter matter;
  late Map<String, Object> response;
  late Map<String, Object> manifest;
  late KeyPair keys;
  late bool published;
  late bool networkDown;

  Future<Map<String, Object>> sign(Map<String, Object> manifest) async {
    final signature = await algorithm.sign(
      utf8.encode(jsonEncode(manifest)),
      keyPair: keys,
    );
    return {
      'manifest': {...manifest}..remove('schema'),
      'signature': base64.encode(signature.bytes),
      'download': 'https://updates.manisa.test/api/updates/artifacts/12345678-1234-1234-1234-123456789abc?build=39',
    };
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    keys = await algorithm.newKeyPairFromSeed(List<int>.filled(32, 3));
    manifest = {
      'schema': 1,
      'kind': 'firmware',
      'target': 'switch-9',
      'variant': 'rev-a',
      'version': '0.2.0',
      'build': 40,
      'notes': 'تغییرات نسخه',
      'sha256': 'b' * 64,
      'size': 400,
      'keyId': keyId,
    };
    response = await sign(manifest);
    published = true;
    networkDown = false;
    matter = _Matter();
    client = UpdateClient(
      UpdateConfiguration(
        origin: Uri.parse('https://updates.manisa.test'),
        variant: 'arm64-v8a',
        keys: {keyId: await keys.extractPublicKey() as SimplePublicKey},
      ),
      client: MockClient((request) async {
        if (networkDown) throw http.ClientException('offline');
        expect(request.headers['authorization'], 'Bearer $token');
        expect(request.followRedirects, isFalse);
        expect(request.url.path, '/api/updates/check');
        return published && request.url.queryParameters['build'] == '39'
            ? http.Response.bytes(utf8.encode(jsonEncode(response)), 200)
            : http.Response('', 204);
      }),
    );
    updates = FirmwareUpdates(matter, client);
    addTearDown(updates.dispose);
  });

  test('shows signed notes, announces only on consent, and verifies the installed build', () async {
    await updates.enroll(nodeId, enrollment);
    await updates.check(nodeId);
    final state = updates.of(nodeId);
    final release = state.available!;
    expect(release.notes, 'تغییرات نسخه');
    expect(matter.announcements, isEmpty);

    await updates.install(nodeId, release, active: () => true);
    expect(matter.announcements.single, [4, 0, 23, 0, 65521]);
    expect(state.pending, isTrue);
    matter.offline = true;
    await updates.check(nodeId);
    expect(state.pending, isTrue);

    final reopened = FirmwareUpdates(matter, UpdateClient(client.config));
    addTearDown(reopened.dispose);
    await reopened.check(nodeId);
    final resumed = reopened.of(nodeId);
    expect(resumed.pending, isTrue);

    matter.offline = false;
    matter.build = 40;
    await reopened.check(nodeId);
    expect(resumed.pending, isFalse);
    expect(resumed.installed!.version, '0.2.0');
    expect(resumed.available, isNull);
  });

  test('network failure clears a verified offer without an announcement', () async {
    await updates.enroll(nodeId, enrollment);
    await updates.check(nodeId);
    expect(updates.of(nodeId).available, isNotNull);
    networkDown = true;
    await updates.check(nodeId, manual: true);
    expect(updates.of(nodeId).available, isNull);
    expect(updates.of(nodeId).status, isNotNull);
    expect(matter.announcements, isEmpty);
  });

  testWidgets('manual check offers once and later does not install', (tester) async {
    await tester.runAsync(() async {
      await updates.enroll(nodeId, enrollment);
    });
    var active = false;
    await tester.pumpWidget(MaterialApp(
      theme: ManisaTheme.light,
      home: FirmwareUpdateScreen(updates: updates, nodeId: nodeId,
          name: 'کلید', active: () => active),
    ));
    active = true;
    final check = find.text('بررسی نسخه جدید');
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt == 2) {
        await tester.runAsync(() async {
          response = await sign({...manifest, 'build': 41, 'version': '0.2.1'});
        });
      }
      await tester.scrollUntilVisible(check, 100);
      await tester.runAsync(() async {
        await tester.tap(check);
        for (var i = 0; i < 500 && updates.of(nodeId).busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      if (attempt == 0) {
        expect(find.text('به‌روزرسانی'), findsOneWidget);
        await tester.tap(find.text('بعداً'));
        await tester.pumpAndSettle();
      }
      if (attempt == 2) {
        await tester.tap(find.text('به‌روزرسانی'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(find.text('به‌روزرسانی دستگاه شروع شود؟'), findsOneWidget);
        await tester.tap(find.text('انصراف'));
        await tester.pumpAndSettle();
      }
      expect(find.text('بعداً'), findsNothing);
      expect(matter.announcements, isEmpty);
    }
  });

  testWidgets(
    'firmware screen shows versions and requires install confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() async {
        manifest['notes'] = 'پایداری اتصال کلید بهبود یافته است.';
        response = await sign(manifest);
        await updates.enroll(nodeId, enrollment);
        await updates.check(nodeId);
      });
      var active = false;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ManisaTheme.light,
          builder: (_, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: FirmwareUpdateScreen(
            updates: updates,
            nodeId: nodeId,
            name: 'کلید پذیرایی',
            active: () => active,
          ),
        ),
      );
      await tester.pumpAndSettle();
      active = true;
      expect(find.text('0.1.0 (39)'), findsOneWidget);
      expect(find.text('0.2.0 (40)'), findsOneWidget);
      final notes = find.text('پایداری اتصال کلید بهبود یافته است.');
      await tester.scrollUntilVisible(notes, 120);
      expect(notes, findsOneWidget);

      final start = find.text('شروع به‌روزرسانی');
      await tester.scrollUntilVisible(start, 120);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.text('به‌روزرسانی دستگاه شروع شود؟'), findsOneWidget);
      expect(matter.announcements, isEmpty);
      await tester.tap(find.text('انصراف'));
      await tester.pumpAndSettle();
      expect(find.text('به‌روزرسانی دستگاه شروع شود؟'), findsNothing);
      expect(matter.announcements, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test('revalidates paused releases, replacement offers and hardware before announcing', () async {
    await updates.enroll(nodeId, enrollment);
    await updates.check(nodeId);
    final release = updates.of(nodeId).available!;
    published = false;
    await updates.install(nodeId, release, active: () => true);
    expect(updates.of(nodeId).available, isNull);

    published = true;
    networkDown = false;
    response = await sign({...manifest, 'notes': 'یادداشت جدید'});
    await updates.install(nodeId, release, active: () => true);
    expect(updates.of(nodeId).available!.notes, 'یادداشت جدید');

    matter.hardware++;
    await updates.install(nodeId, release, active: () => true);
    expect(updates.of(nodeId).available, isNull);
    expect(matter.announcements, isEmpty);
  });

  test('rejects wrong release types, downgrade, untrusted notes and cross-origin artifacts', () async {
    Future<SignedUpdate?> check() => client.checkFirmware(
      target: 'switch-9',
      variant: 'rev-a',
      installedBuild: 39,
      token: token,
    );
    for (final fields in [
      {'kind': 'android'},
      {'target': 'another'},
      {'variant': 'rev-b'},
      {'build': 39},
    ]) {
      response = await sign({...manifest, ...fields});
      await expectLater(check(), throwsA(isA<UpdateFailure>()));
    }
    response = await sign(manifest);
    response['manifest'] = {...manifest, 'notes': 'tampered'};
    await expectLater(check(), throwsA(isA<UpdateFailure>()));
    response = await sign(manifest);
    response['download'] = 'https://example.test/api/updates/artifacts/12345678-1234-1234-1234-123456789abc?build=39';
    await expectLater(check(), throwsA(isA<UpdateFailure>()));
  });
}
