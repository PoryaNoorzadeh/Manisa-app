import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

const _maxArtifactSize = 150 * 1024 * 1024;
const _maxManifestSize = 64 * 1024;
const _networkTimeout = Duration(seconds: 30);
final _hexDigest = RegExp(r'^[a-f0-9]{64}$');
final _identifier = RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)*$');
final _version = RegExp(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$');
final _artifactPath = RegExp(
  r'^/api/updates/artifacts/[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$',
);
const _ed25519SpkiPrefix = [
  0x30,
  0x2a,
  0x30,
  0x05,
  0x06,
  0x03,
  0x2b,
  0x65,
  0x70,
  0x03,
  0x21,
  0x00,
];

class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;
}

class UpdateConfiguration {
  UpdateConfiguration({
    required this.origin,
    required this.variant,
    required Map<String, SimplePublicKey> keys,
  }) : keys = Map.unmodifiable(keys) {
    if (origin.scheme != 'https' ||
        !origin.hasAuthority ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        origin.path.isNotEmpty ||
        !_identifier.hasMatch(variant) ||
        variant.length > 100 ||
        keys.isEmpty) {
      throw const FormatException('Invalid Manisa update configuration');
    }
  }

  final Uri origin;
  final String variant;
  final Map<String, SimplePublicKey> keys;

  static UpdateConfiguration? fromEnvironment() {
    const origin = String.fromEnvironment('MANISA_UPDATES_ORIGIN');
    const variant = String.fromEnvironment(
      'MANISA_UPDATE_VARIANT',
      defaultValue: 'arm64-v8a',
    );
    const keys = String.fromEnvironment('MANISA_UPDATE_PUBLIC_KEYS');
    if (origin.isEmpty || keys.isEmpty) return null;
    try {
      return UpdateConfiguration(
        origin: Uri.parse(origin),
        variant: variant,
        keys: Map.fromEntries(keys.split(',').map(_parseKey)),
      );
    } on FormatException {
      return null;
    }
  }

  static MapEntry<String, SimplePublicKey> _parseKey(String value) {
    final spki = base64.decode(value.trim());
    if (spki.length != _ed25519SpkiPrefix.length + 32 ||
        List.generate(
          _ed25519SpkiPrefix.length,
          (index) => index,
        ).any((index) => _ed25519SpkiPrefix[index] != spki[index])) {
      throw const FormatException('Expected an Ed25519 SPKI key');
    }
    return MapEntry(
      sha256.convert(spki).toString(),
      SimplePublicKey(
        spki.sublist(_ed25519SpkiPrefix.length),
        type: KeyPairType.ed25519,
      ),
    );
  }
}

class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.version,
    required this.build,
    required this.cacheDirectory,
  });
  final String packageName;
  final String version;
  final int build;
  final Directory cacheDirectory;
}

class SignedUpdate {
  SignedUpdate._(this._manifest, this.download);
  final Map<String, Object> _manifest;
  final Uri download;

  int get build => _manifest['build'] as int;
  int get size => _manifest['size'] as int;
  String get version => _manifest['version'] as String;
  String get notes => _manifest['notes'] as String;
  String get digest => _manifest['sha256'] as String;
  String get _keyId => _manifest['keyId'] as String;

  static SignedUpdate _parse(
    Object? payload, {
    required Uri origin,
    required String expectedKind,
    required String expectedTarget,
    required String expectedVariant,
    required int installedBuild,
  }) {
    if (payload
        case {
          'manifest': {
            'kind': final String kind,
            'target': final String target,
            'variant': final String variant,
            'version': final String version,
            'build': final int build,
            'notes': final String notes,
            'sha256': final String hash,
            'size': final int size,
            'keyId': final String keyId,
          },
          'download': final String url,
        }
        when kind == expectedKind &&
            target == expectedTarget &&
            variant == expectedVariant &&
            _version.hasMatch(version) &&
            version.length <= 32 &&
            build > installedBuild &&
            build <= 2100000000 &&
            notes.isNotEmpty &&
            notes.length <= 4000 &&
            _hexDigest.hasMatch(hash) &&
            size > 0 &&
            size <= _maxArtifactSize &&
            _hexDigest.hasMatch(keyId)) {
      final download = Uri.tryParse(url);
      if (download != null &&
          download.scheme == origin.scheme &&
          download.authority == origin.authority &&
          download.userInfo.isEmpty &&
          !download.hasFragment &&
          _artifactPath.hasMatch(download.path) &&
          download.query == 'build=$installedBuild') {
        return SignedUpdate._({
          'schema': 1,
          'kind': kind,
          'target': target,
          'variant': variant,
          'version': version,
          'build': build,
          'notes': notes,
          'sha256': hash,
          'size': size,
          'keyId': keyId,
        }, download);
      }
    }
    throw const UpdateFailure('مشخصات نسخه با مقصد به‌روزرسانی سازگار نیست.');
  }

  bool matches(SignedUpdate other) =>
      download == other.download &&
      jsonEncode(_manifest) == jsonEncode(other._manifest);
}

class UpdateClient {
  UpdateClient(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  final UpdateConfiguration config;
  final http.Client _client;
  final _algorithm = Ed25519();

  static bool validToken(String token) => _hexDigest.hasMatch(token);

  Future<http.StreamedResponse> _request(String token, Uri uri) async {
    if (!validToken(token)) {
      throw const UpdateFailure('کد دسترسی معتبر نیست.');
    }
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token';
    return _client.send(request).timeout(_networkTimeout);
  }

  Future<SignedUpdate?> check(InstalledApp installed, String token) => _check(
    kind: 'android',
    target: installed.packageName,
    variant: config.variant,
    installedBuild: installed.build,
    token: token,
  );

  Future<SignedUpdate?> checkFirmware({
    required String target,
    required String variant,
    required int installedBuild,
    required String token,
  }) => _check(
    kind: 'firmware',
    target: target,
    variant: variant,
    installedBuild: installedBuild,
    token: token,
  );

  Future<SignedUpdate?> _check({
    required String kind,
    required String target,
    required String variant,
    required int installedBuild,
    required String token,
  }) async {
    final endpoint = config.origin.replace(
      path: '/api/updates/check',
      queryParameters: {'build': '$installedBuild'},
    );
    final response = await _request(token, endpoint);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      if (response.statusCode == 204) return null;
      throw const UpdateFailure('بررسی به‌روزرسانی انجام نشد.');
    }

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_networkTimeout)) {
      if (bytes.length + chunk.length > _maxManifestSize) {
        throw const UpdateFailure('پاسخ به‌روزرسانی معتبر نیست.');
      }
      bytes.add(chunk);
    }
    final Object? payload = jsonDecode(utf8.decode(bytes.takeBytes()));
    final update = SignedUpdate._parse(
      payload,
      origin: config.origin,
      expectedKind: kind,
      expectedTarget: target,
      expectedVariant: variant,
      installedBuild: installedBuild,
    );
    final key = config.keys[update._keyId];
    final encoded = payload is Map<String, Object?>
        ? payload['signature']
        : null;
    if (key == null || encoded is! String || encoded.length != 88) {
      throw const UpdateFailure('امضای نسخه مورد اعتماد نیست.');
    }
    final signature = base64.decode(encoded);
    final canonical = utf8.encode(jsonEncode(update._manifest));
    if (signature.length != 64 ||
        encoded != base64.encode(signature) ||
        !await _algorithm.verify(
          canonical,
          signature: Signature(signature, publicKey: key),
        )) {
      throw const UpdateFailure('امضای نسخه مورد اعتماد نیست.');
    }
    return update;
  }

  Future<File> download(
    InstalledApp installed,
    SignedUpdate update,
    String token,
  ) async {
    await installed.cacheDirectory.create(recursive: true);
    final temp = File('${installed.cacheDirectory.path}/pending.apk.part');
    final target = File('${installed.cacheDirectory.path}/update.apk');
    final response = await _request(token, update.download);
    if (response.statusCode != 200 ||
        (response.contentLength != null &&
            response.contentLength != update.size)) {
      await response.stream.listen(null).cancel();
      throw const UpdateFailure(
        'فایل نسخه در دسترس نیست یا اندازهٔ آن تغییر کرده.',
      );
    }

    final out = await temp.open(mode: FileMode.write);
    var complete = false;
    try {
      var size = 0;
      try {
        await for (final chunk in response.stream.timeout(_networkTimeout)) {
          size += chunk.length;
          if (size > update.size) {
            throw const UpdateFailure('اندازهٔ فایل نامعتبر است.');
          }
          await out.writeFrom(chunk);
        }
      } finally {
        await out.close();
      }
      if (size != update.size ||
          (await sha256.bind(temp.openRead()).single).toString() !=
              update.digest) {
        throw const UpdateFailure(
          'فایل دریافتی با نسخهٔ امضاشده مطابقت ندارد.',
        );
      }
      final file = await temp.rename(target.path);
      complete = true;
      return file;
    } finally {
      if (!complete) await temp.delete();
    }
  }

  void close() => _client.close();
}
