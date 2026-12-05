import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manisa_mobile/src/updates/update_client.dart';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/signed_update.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final descriptor = fixture['response'] as Map<String, Object?>;
  final manifest = descriptor['manifest'] as Map<String, Object?>;
  final publicKey = base64.decode(fixture['publicKey'] as String);
  final artifact = fixture['artifact'] as String;
  final token = 'a' * 64;
  final config = UpdateConfiguration(
    origin: Uri.parse('https://updates.manisa.test'),
    variant: 'arm64-v8a',
    keys: {
      manifest['keyId'] as String: SimplePublicKey(
        publicKey.sublist(12),
        type: KeyPairType.ed25519,
      ),
    },
  );

  late Directory cache;
  late InstalledApp installed;
  setUp(() async {
    cache = await Directory.systemTemp.createTemp('manisa-update-test');
    installed = InstalledApp(
      packageName: 'com.manisa.manisa_mobile',
      version: '0.31.2',
      build: 39,
      cacheDirectory: cache,
    );
  });
  tearDown(() async => cache.delete(recursive: true));

  UpdateClient clientWith(Map<String, Object?> response, {String? body}) {
    final client = UpdateClient(
      config,
      client: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer $token');
        expect(request.followRedirects, isFalse);
        expect(request.url.origin, config.origin.origin);
        if (request.url.path == '/api/updates/check') {
          expect(request.url.queryParameters['build'], '39');
          return http.Response.bytes(utf8.encode(jsonEncode(response)), 200);
        }
        expect(request.url.toString(), descriptor['download']);
        return http.Response(body ?? artifact, 200);
      }),
    );
    addTearDown(client.close);
    return client;
  }

  test(
    'verifies the Node-signed descriptor and streams the matching file',
    () async {
      final client = clientWith(descriptor);
      final update = (await client.check(installed, token))!;
      expect(update.build, 40);
      expect(update.version, '0.31.3');
      final file = await client.download(installed, update, token);
      expect(await file.readAsString(), artifact);
    },
  );

  test('rejects altered release metadata and signatures', () async {
    final modified = clientWith({
      ...descriptor,
      'manifest': {...manifest, 'notes': 'different notes'},
    });
    final invalid = clientWith({...descriptor, 'signature': 'A' * 86 + '=='});
    await expectLater(
      modified.check(installed, token),
      throwsA(isA<UpdateFailure>()),
    );
    await expectLater(
      invalid.check(installed, token),
      throwsA(isA<UpdateFailure>()),
    );
  });

  test(
    'checks app identity, variant, build and the authenticated origin',
    () async {
      for (final fields in [
        {'target': 'com.manisa.other'},
        {'variant': 'another'},
        {'build': 39},
        {'build': 38},
      ]) {
        final client = clientWith({
          ...descriptor,
          'manifest': {...manifest, ...fields},
        });
        await expectLater(
          client.check(installed, token),
          throwsA(isA<UpdateFailure>()),
        );
      }
      final redirected = clientWith({
        ...descriptor,
        'download': 'https://other.example/file.apk',
      });
      await expectLater(
        redirected.check(installed, token),
        throwsA(isA<UpdateFailure>()),
      );
    },
  );

  test(
    'cleans up a mismatched download without exposing it to the installer',
    () async {
      final client = clientWith(descriptor, body: 'x' * artifact.length);
      final update = (await client.check(installed, token))!;
      await expectLater(
        client.download(installed, update, token),
        throwsA(isA<UpdateFailure>()),
      );
      expect(await cache.list().toList(), isEmpty);
    },
  );

  test('interprets 204 as no available update', () async {
    final client = UpdateClient(
      config,
      client: MockClient((request) async => http.Response('', 204)),
    );
    addTearDown(client.close);
    expect(await client.check(installed, token), isNull);
  });
}
