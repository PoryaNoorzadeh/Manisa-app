import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../matter/firmware_update_controller.dart';
import 'update_client.dart';

final class FirmwareEnrollment {
  FirmwareEnrollment._(this.data);

  factory FirmwareEnrollment.parse(String text) {
    final data = jsonDecode(text);
    final identifier = RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)*$');
    if (data
        case {
          'target': final String target,
          'variant': final String variant,
          'token': final String token,
          'vendorId': final int vendor,
          'productId': final int product,
          'hardwareVersion': final int hardware,
          'providerNodeId': final int provider,
          'providerEndpoint': final int endpoint,
          'providerVendorId': final int providerVendor,
        }
        when target.length <= 100 &&
            identifier.hasMatch(target) &&
            variant.length <= 100 &&
            identifier.hasMatch(variant) &&
            UpdateClient.validToken(token) &&
            vendor > 0 &&
            vendor <= 0xffff &&
            product > 0 &&
            product <= 0xffff &&
            hardware >= 0 &&
            hardware <= 0xffff &&
            provider > 0 &&
            endpoint >= 0 &&
            endpoint < 0xffff &&
            providerVendor > 0 &&
            providerVendor <= 0xffff) {
      return FirmwareEnrollment._(Map<String, Object?>.from(data));
    }
    throw const FormatException('Invalid firmware enrollment');
  }

  final Map<String, Object?> data;

  String get target => data['target']! as String;
  String get variant => data['variant']! as String;
  String get token => data['token']! as String;
  int get providerNodeId => data['providerNodeId']! as int;
  int get providerEndpoint => data['providerEndpoint']! as int;
  int get providerVendorId => data['providerVendorId']! as int;

  bool matches(MatterFirmwareInfo info) =>
      info.vendorId == data['vendorId'] &&
      info.productId == data['productId'] &&
      info.hardwareVersion == data['hardwareVersion'] &&
      info.build >= 0 &&
      info.build <= 2100000000 &&
      info.requestorEndpoint != null;
}

const _waitingForInstallation = 'در انتظار تکمیل دریافت و نصب روی دستگاه…';

typedef _PendingFirmware = ({int build, String version, int deadline});

final class FirmwareDeviceUpdate {
  FirmwareEnrollment? _enrollment;
  bool _loaded = false;
  bool busy = false;
  MatterFirmwareInfo? installed;
  SignedUpdate? available;
  _PendingFirmware? _pending;
  String? status;

  String? _lastNotice;

  String? get model => _enrollment?.target;

  bool claimNotice(SignedUpdate release) {
    final enrollment = _enrollment;
    if (busy ||
        pending ||
        enrollment == null ||
        available != release ||
        installed?.canAnnounce != true)
      return false;
    final id = jsonEncode([
      enrollment.target,
      enrollment.variant,
      release.build,
    ]);
    if (_lastNotice == id) return false;
    _lastNotice = id;
    return true;
  }

  bool get enrolled => _enrollment != null;
  bool get pending => _pending != null;
}

final class FirmwareUpdates extends ChangeNotifier {
  FirmwareUpdates(
    this.controller,
    this.client, {
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const _matterTimeout = Duration(seconds: 20);
  static const _installationTimeout = Duration(minutes: 15);

  final MatterFirmwareController controller;
  final UpdateClient client;
  final FlutterSecureStorage _storage;
  final _devices = <int, FirmwareDeviceUpdate>{};
  bool _disposed = false;

  FirmwareDeviceUpdate of(int nodeId) =>
      _devices.putIfAbsent(nodeId, FirmwareDeviceUpdate.new);

  static String enrollmentKey(UpdateConfiguration config, int nodeId) =>
      'manisa-firmware:${config.origin}:$nodeId';
  static String buildKey(UpdateConfiguration config, int nodeId) =>
      'manisa-firmware-build:${config.origin}:$nodeId';
  static String pendingKey(UpdateConfiguration config, int nodeId) =>
      'manisa-firmware-pending:${config.origin}:$nodeId';

  String _key(int nodeId) => enrollmentKey(client.config, nodeId);

  Future<void> _recordBuild(int nodeId, MatterFirmwareInfo? installed) async {
    final key = buildKey(client.config, nodeId);
    final value = installed?.build.toString();
    if (await _storage.read(key: key) == value) return;
    if (value == null) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: value);
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(
    int nodeId,
    Future<void> Function(FirmwareDeviceUpdate) action, {
    bool alert = true,
  }) async {
    final state = of(nodeId);
    if (_disposed || state.busy) return;
    state.busy = true;
    _changed();
    try {
      if (!state._loaded) {
        final saved = await _storage.read(key: _key(nodeId));
        state._enrollment = saved == null
            ? null
            : FirmwareEnrollment.parse(saved);
        if (state.enrolled) {
          final pending = await _storage.read(
            key: pendingKey(client.config, nodeId),
          );
          final decoded = pending == null ? null : jsonDecode(pending);
          if (decoded case {
            'build': final int build,
            'version': final String version,
            'deadline': final int deadline,
          }) {
            state._pending = (
              build: build,
              version: version,
              deadline: deadline,
            );
            state.status = _waitingForInstallation;
          }
        }
        state._loaded = true;
      }
      if (!_disposed) await action(state);
    } on UpdateFailure catch (error) {
      if (alert) state.status = error.message;
    } catch (_) {
      if (alert) {
        state.status = 'ارتباط با دستگاه یا سرویس به‌روزرسانی برقرار نشد.';
      }
    } finally {
      state.busy = false;
      _changed();
    }
  }

  Future<void> enroll(int nodeId, String text) async {
    final enrollment = FirmwareEnrollment.parse(text);
    if (enrollment.providerNodeId == nodeId) {
      throw const FormatException(
        'The provider must be a separate Matter node',
      );
    }
    await _run(nodeId, (state) async {
      final installed = await _read(nodeId);
      if (!enrollment.matches(installed)) {
        throw const UpdateFailure(
          'کد ثبت با این مدل دستگاه سازگار نیست. کد مخصوص این دستگاه را بررسی کنید.',
        );
      }
      await _recordBuild(nodeId, null);
      await _storage.write(
        key: _key(nodeId),
        value: jsonEncode(enrollment.data),
      );
      state._enrollment = enrollment;
      state.installed = installed;
      state.available = null;
      state.status = 'دستگاه برای دریافت به‌روزرسانی ثبت شد.';
    });
  }

  Future<void> forget(int nodeId) async {
    await _run(nodeId, (state) async {
      if (state.pending) return;
      await _storage.delete(key: _key(nodeId));
      await _recordBuild(nodeId, null);
      state._enrollment = null;
      state.available = null;
      state.installed = null;
      state.status = null;
    });
  }

  Future<MatterFirmwareInfo> _read(int nodeId) =>
      controller.readFirmware(nodeId).timeout(_matterTimeout);

  Future<SignedUpdate?> _check(
    FirmwareEnrollment enrollment,
    MatterFirmwareInfo installed,
  ) {
    if (!enrollment.matches(installed)) {
      throw const UpdateFailure('سازگاری این دستگاه با به‌روزرسانی تایید نشد.');
    }
    return client.checkFirmware(
      target: enrollment.target,
      variant: enrollment.variant,
      installedBuild: installed.build,
      token: enrollment.token,
    );
  }

  Future<void> check(int nodeId, {bool manual = false}) =>
      _run(nodeId, (state) async {
        final enrollment = state._enrollment;
        if (enrollment == null) return;
        if (state.pending) {
          await _confirm(nodeId, state);
          return;
        }
        // Clear stale offers if a refresh fails, the release pauses, or the token is revoked.
        try {
          final installed = await _read(nodeId);
          state.installed = installed;
          await _recordBuild(
            nodeId,
            enrollment.matches(installed) ? installed : null,
          );
          state.available = await _check(enrollment, installed);
          if (manual) {
            state.status = state.available == null
                ? 'نسخه جدیدی در دسترس نیست.'
                : null;
          }
        } catch (_) {
          state.available = null;
          rethrow;
        }
      }, alert: manual);

  Future<void> install(
    int nodeId,
    SignedUpdate expected, {
    required bool Function() active,
  }) => _run(nodeId, (state) async {
    final enrollment = state._enrollment;
    if (enrollment == null || state.pending || !active()) return;
    state.available = null;
    final installed = await _read(nodeId);
    state.installed = installed;
    await _recordBuild(
      nodeId,
      enrollment.matches(installed) ? installed : null,
    );
    final current = await _check(enrollment, installed);
    state.available = current;
    if (current == null || !expected.matches(current)) {
      throw const UpdateFailure(
        'نسخه جدید تغییر کرده است. پیش از نصب، تغییرات نسخه را دوباره بخوانید.',
      );
    }
    if (!installed.canAnnounce) {
      throw const UpdateFailure(
        'دستگاه در حال نصب یا آماده‌سازی به‌روزرسانی دیگری است.',
      );
    }
    if (_disposed || !active()) return;
    // Keep an ambiguous command timeout pending. The device may have received it.
    final deadline = DateTime.now()
        .add(_installationTimeout)
        .millisecondsSinceEpoch;
    final key = pendingKey(client.config, nodeId);
    await _storage.write(
      key: key,
      value: jsonEncode({
        'build': current.build,
        'version': current.version,
        'deadline': deadline,
      }),
    );
    if (_disposed || !active()) {
      await _storage.delete(key: key);
      return;
    }
    state._pending = (
      build: current.build,
      version: current.version,
      deadline: deadline,
    );
    state.available = null;
    state.status = _waitingForInstallation;
    try {
      await controller
          .announceFirmware(
            nodeId: nodeId,
            requestorEndpoint: installed.requestorEndpoint!,
            providerNodeId: enrollment.providerNodeId,
            providerEndpoint: enrollment.providerEndpoint,
            providerVendorId: enrollment.providerVendorId,
          )
          .timeout(_matterTimeout, onTimeout: () {});
    } catch (_) {
      await _storage.delete(key: key);
      state._pending = null;
      state.available = current;
      throw const UpdateFailure(
        'دستگاه درخواست به‌روزرسانی را نپذیرفت. اتصال دستگاه را بررسی کنید.',
      );
    }
  });

  Future<void> _confirm(int nodeId, FirmwareDeviceUpdate state) async {
    final expected = state._pending!;
    try {
      final installed = await _read(nodeId);
      state.installed = installed;
      await _recordBuild(
        nodeId,
        state._enrollment!.matches(installed) ? installed : null,
      );
      if (state._enrollment!.matches(installed) &&
          installed.build == expected.build &&
          installed.version == expected.version) {
        await _storage.delete(key: pendingKey(client.config, nodeId));
        state._pending = null;
        state.status = 'نصب نسخه جدید روی دستگاه تایید شد.';
        return;
      }
      if (installed.build >= expected.build ||
          !state._enrollment!.matches(installed)) {
        await _storage.delete(key: pendingKey(client.config, nodeId));
        state._pending = null;
        state.status = 'نسخه نصب‌شده با نسخه انتخاب‌شده مطابقت ندارد.';
        return;
      }
    } catch (_) {
      // The requestor can go offline while it restarts.
    }
    if (DateTime.now().millisecondsSinceEpoch >= expected.deadline) {
      await _storage.delete(key: pendingKey(client.config, nodeId));
      state._pending = null;
      state.status = 'نصب تایید نشد. وقتی دستگاه دوباره متصل شد، «بررسی نسخه جدید» را بزنید.';
    }
  }

  Future<void> remove(int nodeId) async {
    final state = _devices.remove(nodeId);
    // Let any already-started storage write settle before deleting the enrollment.
    while (state?.busy ?? false) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _storage.delete(key: _key(nodeId));
    await _storage.delete(key: pendingKey(client.config, nodeId));
    await _recordBuild(nodeId, null);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    client.close();
    super.dispose();
  }
}
