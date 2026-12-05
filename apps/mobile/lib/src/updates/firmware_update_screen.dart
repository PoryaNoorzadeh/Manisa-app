import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/manisa_localization.dart';
import 'firmware_updates.dart';
import 'update_client.dart';

class FirmwareUpdateScreen extends StatefulWidget {
  const FirmwareUpdateScreen({
    required this.updates,
    required this.nodeId,
    required this.name,
    required this.active,
    super.key,
  });

  final FirmwareUpdates updates;
  final int nodeId;
  final String name;
  final bool Function() active;

  @override
  State<FirmwareUpdateScreen> createState() => _FirmwareUpdateScreenState();
}

class _FirmwareUpdateScreenState extends State<FirmwareUpdateScreen> {
  static const _methods = MethodChannel('com.manisa/matter/methods');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active()) widget.updates.check(widget.nodeId);
    });
  }

  Future<void> _enroll() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _FirmwareEnrollmentDialog(),
    );
    if (!mounted || text == null || !widget.active()) return;
    try {
      FirmwareEnrollment.parse(text);
      await widget.updates.enroll(widget.nodeId, text);
    } on FormatException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: AppText('اطلاعات ثبت به‌روزرسانی معتبر نیست.'),
          ),
        );
      }
      return;
    }
    if (mounted &&
        widget.active() &&
        widget.updates.of(widget.nodeId).enrolled) {
      await widget.updates.check(widget.nodeId, manual: true);
    }
  }

  Future<void> _install(SignedUpdate release) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const AppText('نصب فریم‌ور دستگاه'),
        content: const AppText(
          'در طول نصب دستگاه را روشن نگه دارید. ممکن است دستگاه موقتاً از دسترس خارج شود و دوباره راه‌اندازی شود.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const AppText('شروع به‌روزرسانی'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await widget.updates.install(
      widget.nodeId,
      release,
      active: () => mounted && widget.active(),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.updates,
    builder: (context, _) {
      final state = widget.updates.of(widget.nodeId);
      final release = state.available;
      final installed = state.installed;
      return Scaffold(
        appBar: AppBar(title: const AppText('به‌روزرسانی دستگاه')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.name, style: Theme.of(context).textTheme.headlineSmall),
            if (installed != null || release != null) ...[
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    children: [
                      if (installed != null)
                        _FirmwareVersion(
                          label: 'نسخهٔ فعلی',
                          version: installed.version,
                          buildNumber: installed.build,
                        ),
                      if (installed != null && release != null)
                        const Divider(height: 20),
                      if (release != null)
                        _FirmwareVersion(
                          label: 'نسخهٔ جدید',
                          version: release.version,
                          buildNumber: release.build,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (state.busy || state.pending) const LinearProgressIndicator(),
            if (state.status case final message?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: AppText(message),
              ),
            if (!state.enrolled) ...[
              const SizedBox(height: 12),
              const AppText(
                'برای دریافت نسخه‌های این دستگاه، اطلاعات ثبت را از پشتیبانی مانیسا بگیرید.',
              ),
              TextButton(
                onPressed: state.busy ? null : _enroll,
                child: const AppText('ثبت دستگاه برای به‌روزرسانی'),
              ),
            ],
            if (release != null) ...[
              const SizedBox(height: 8),
              AppText(
                'تغییرات نسخه',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(release.notes),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: state.busy ? null : () => _install(release),
                child: const AppText('به‌روزرسانی دستگاه'),
              ),
            ],
            if (state.enrolled) ...[
              TextButton(
                onPressed: state.busy
                    ? null
                    : () => widget.updates.check(widget.nodeId, manual: true),
                child: AppText(
                  state.pending ? 'بررسی وضعیت نصب' : 'بررسی نسخهٔ جدید',
                ),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    await _methods.invokeMethod<void>(
                      'enableFirmwareNotifications',
                    );
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: AppText('تنظیم اعلان در دسترس نیست.'),
                        ),
                      );
                    }
                  }
                },
                child: const AppText('فعال کردن اعلان‌های دستگاه'),
              ),
              TextButton(
                onPressed: state.busy || state.pending
                    ? null
                    : () => widget.updates.forget(widget.nodeId),
                child: const AppText('حذف ثبت به‌روزرسانی'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _FirmwareVersion extends StatelessWidget {
  const _FirmwareVersion({
    required this.label,
    required this.version,
    required this.buildNumber,
  });

  final String label;
  final String version;
  final int buildNumber;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: AppText(label)),
      const SizedBox(width: 8),
      Flexible(
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Text(
            '$version ($buildNumber)',
            textDirection: TextDirection.ltr,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
    ],
  );
}

class _FirmwareEnrollmentDialog extends StatefulWidget {
  const _FirmwareEnrollmentDialog();

  @override
  State<_FirmwareEnrollmentDialog> createState() =>
      _FirmwareEnrollmentDialogState();
}

class _FirmwareEnrollmentDialogState extends State<_FirmwareEnrollmentDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const AppText('اطلاعات ثبت به‌روزرسانی'),
    content: TextField(
      controller: _text,
      obscureText: true,
      enableSuggestions: false,
      autocorrect: false,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: context.tr('کد ثبت دستگاه')),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const AppText('انصراف'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _text.text),
        child: const AppText('ثبت دستگاه'),
      ),
    ],
  );
}
