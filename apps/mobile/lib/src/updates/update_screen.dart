import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../design/manisa_localization.dart';
import 'update_client.dart';

class UpdateScreen extends StatefulWidget {
  const UpdateScreen({required this.config, super.key});
  final UpdateConfiguration config;

  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  static const _channel = MethodChannel('com.manisa/updates');
  static const _storage = FlutterSecureStorage();
  final _tokenField = TextEditingController();
  late final _client = UpdateClient(widget.config);
  InstalledApp? _installed;
  SignedUpdate? _update;
  File? _download;
  String? _token;
  String? _message;
  var _busy = false;

  String get _storageKey =>
      'manisa-update-token:${widget.config.origin}:${widget.config.variant}';

  @override
  void initState() {
    super.initState();
    unawaited(
      _perform(() async {
        final app = await _channel.invokeMapMethod<String, Object?>('info');
        if (app case {
          'package': final String package,
          'version': final String version,
          'build': final int build,
          'cache': final String cache,
        }) {
          final token = await _storage.read(key: _storageKey);
          if (!mounted) return;
          setState(() {
            _installed = InstalledApp(
              packageName: package,
              version: version,
              build: build,
              cacheDirectory: Directory(cache),
            );
            _token = token;
          });
        }
      }),
    );
  }

  @override
  void dispose() {
    _client.close();
    _tokenField.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on UpdateFailure catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'به‌روزرسانی کامل نشد. دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveToken() async {
    final token = _tokenField.text.trim();
    if (!UpdateClient.validToken(token)) {
      throw const UpdateFailure('کد دسترسی معتبر نیست.');
    }
    await _storage.write(key: _storageKey, value: token);
    if (!mounted) return;
    _tokenField.clear();
    setState(() => _token = token);
  }

  Future<void> _forgetToken() async {
    await _storage.delete(key: _storageKey);
    if (!mounted) return;
    setState(() {
      _token = null;
      _update = null;
      _download = null;
    });
  }

  Future<void> _check(InstalledApp installed, String token) async {
    setState(() {
      _update = null;
      _download = null;
    });
    final result = await _client.check(installed, token);
    if (!mounted) return;
    setState(() {
      _update = result;
      if (result == null) _message = 'نسخهٔ جدیدی در دسترس نیست.';
    });
  }

  Future<void> _fetch(
    InstalledApp installed,
    SignedUpdate update,
    String token,
  ) async {
    final file = await _client.download(installed, update, token);
    if (mounted) setState(() => _download = file);
  }

  Future<void> _install(
    InstalledApp installed,
    SignedUpdate update,
    String token,
  ) async {
    if (_download == null) return;
    final current = await _client.check(installed, token);
    if (!mounted) return;
    if (current == null || !update.matches(current)) {
      setState(() {
        _update = null;
        _download = null;
      });
      throw const UpdateFailure('این نسخه دیگر در دسترس نیست. نسخه‌های جدید را دوباره بررسی کنید.');
    }
    final result = await _channel.invokeMethod<String>('install', {
      'build': update.build,
      'version': update.version,
      'sha256': update.digest,
      'size': update.size,
    });
    if (result == 'permission' && mounted) {
      setState(
        () => _message =
            'مجوز نصب را در تنظیمات اندروید تأیید کنید و دوباره «نصب به‌روزرسانی» را بزنید.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final installed = _installed;
    final token = _token;
    final update = _update;
    return Scaffold(
      appBar: AppBar(title: const AppText('به‌روزرسانی برنامه')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (installed != null)
            Text(
              '${installed.version}+${installed.build}',
              textDirection: TextDirection.ltr,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          if (_busy) const LinearProgressIndicator(),
          if (installed != null && token == null) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _tokenField,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enabled: !_busy,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: context.tr('کد دسترسی آزمایشی'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : () => unawaited(_perform(_saveToken)),
              child: const AppText('ذخیرهٔ کد دسترسی'),
            ),
          ],
          if (installed != null && token != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => unawaited(_perform(() => _check(installed, token))),
              child: const AppText('بررسی نسخهٔ جدید'),
            ),
            if (update != null) ...[
              ListTile(
                title: Text(update.version, textDirection: TextDirection.ltr),
                subtitle: Text(update.notes),
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _perform(
                          () => _download == null
                              ? _fetch(installed, update, token)
                              : _install(installed, update, token),
                        ),
                      ),
                child: AppText(
                  _download == null
                      ? 'دانلود به‌روزرسانی'
                      : 'نصب به‌روزرسانی',
                ),
              ),
            ],
            TextButton(
              onPressed: _busy ? null : () => unawaited(_perform(_forgetToken)),
              child: const AppText('حذف کد دسترسی'),
            ),
          ],
          if (_message case final message?)
            Semantics(liveRegion: true, child: AppText(message)),
        ],
      ),
    );
  }
}
