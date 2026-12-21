import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/manisa_icon_tile.dart';
import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';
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
            content: AppText(
              'کد ثبت معتبر نیست. آن را بررسی کنید و دوباره وارد کنید.',
            ),
          ),
        );
      }
      return;
    }
    if (mounted &&
        widget.active() &&
        widget.updates.of(widget.nodeId).enrolled) {
      await _checkNow();
    }
  }

  Future<void> _checkNow() async {
    if (!widget.active()) return;
    final state = widget.updates.of(widget.nodeId);
    if (state.busy || state.pending) {
      if (!state.busy) await widget.updates.check(widget.nodeId, manual: true);
      return;
    }
    await widget.updates.check(widget.nodeId, manual: true);
    if (!mounted ||
        !widget.active() ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    final release = state.available;
    if (release == null || !state.claimNotice(release)) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const AppText('نسخهٔ جدید آماده است'),
        content: Text(
          '${widget.name} · ${state.model}\n${release.version} (${release.build})',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('بعداً'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const AppText('به‌روزرسانی'),
          ),
        ],
      ),
    );
    if (mounted &&
        proceed == true &&
        widget.active() &&
        state.available == release) {
      await _install(release);
    }
  }

  Future<void> _install(SignedUpdate release) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const AppText('به‌روزرسانی دستگاه شروع شود؟'),
        content: const AppText(
          'دستگاه را تا پایان نصب روشن نگه دارید. ممکن است هنگام راه‌اندازی دوباره، اتصال آن برای مدتی قطع شود.',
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

  Future<void> _enableNotifications() async {
    try {
      await _methods.invokeMethod<void>('enableFirmwareNotifications');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: AppText(
              'تنظیم اعلان‌ها باز نشد. اعلان‌های مانیسا را در تنظیمات گوشی بررسی کنید.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.updates,
    builder: (context, _) {
      final state = widget.updates.of(widget.nodeId);
      final release = state.available;
      final installed = state.installed;
      final theme = Theme.of(context).textTheme;
      return Scaffold(
        appBar: AppBar(title: const AppText('به‌روزرسانی دستگاه')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Card(
              color: release == null
                  ? ManisaColors.surface
                  : ManisaColors.softMint,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const ManisaIconTile(Icons.system_update_alt_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(widget.name, style: theme.titleLarge),
                        ),
                      ],
                    ),
                    if (state.model case final String model) Text(model),
                    if (installed != null || release != null) ...[
                      const SizedBox(height: 12),
                      const Divider(),
                      const SizedBox(height: 12),
                      if (installed != null)
                        _FirmwareVersion(
                          label: 'نسخه نصب‌شده',
                          version: installed.version,
                          buildNumber: installed.build,
                        ),
                      if (installed != null && release != null)
                        const SizedBox(height: 8),
                      if (release != null)
                        _FirmwareVersion(
                          label: 'نسخه جدید',
                          version: release.version,
                          buildNumber: release.build,
                          available: true,
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (state.busy || state.pending || state.status != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (state.status case final message?)
                            AppText(message),
                          if (state.busy || state.pending) ...[
                            if (state.status != null)
                              const SizedBox(height: 12),
                            LinearProgressIndicator(
                              semanticsLabel: context.tr('به‌روزرسانی دستگاه'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (!state.enrolled) ...[
              const SizedBox(height: 12),
              const AppText('کد ثبت این دستگاه را از پشتیبانی مانیسا بگیرید.'),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: state.busy ? null : _enroll,
                child: const AppText('ثبت دستگاه برای دریافت به‌روزرسانی'),
              ),
            ],
            if (release != null) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppText('تغییرات نسخه', style: theme.titleMedium),
                      const SizedBox(height: 8),
                      Text(release.notes),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: state.busy || state.pending
                    ? null
                    : () => _install(release),
                icon: const Icon(Icons.system_update_alt_rounded),
                label: const AppText('شروع به‌روزرسانی'),
              ),
            ],
            if (state.enrolled) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh_rounded),
                onPressed: state.busy ? null : _checkNow,
                label: AppText(
                  state.pending ? 'بررسی وضعیت نصب' : 'بررسی نسخه جدید',
                ),
              ),
              const SizedBox(height: 20),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.notifications_none_rounded),
                      title: const AppText('فعال‌کردن اعلان‌های به‌روزرسانی'),
                      onTap: _enableNotifications,
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(Icons.link_off_rounded),
                      title: const AppText('لغو ثبت برای دریافت به‌روزرسانی'),
                      onTap: state.busy || state.pending
                          ? null
                          : () => widget.updates.forget(widget.nodeId),
                    ),
                  ],
                ),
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
    this.available = false,
  });

  final String label;
  final String version;
  final int buildNumber;
  final bool available;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: AppText(
          label,
          style: TextStyle(
            color: available ? ManisaColors.tealPressed : ManisaColors.mutedInk,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Text(
            '$version ($buildNumber)',
            textDirection: TextDirection.ltr,
            style: Theme.of(context).textTheme.titleMedium,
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
    title: const AppText('ثبت دستگاه برای دریافت به‌روزرسانی'),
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
