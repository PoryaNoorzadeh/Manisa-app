import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';
import 'direct_device_store.dart';
import 'manual_scene.dart';
import 'persian_scene_assistant.dart';

const sceneVoiceChannel = MethodChannel('manisa/scene_voice');

final class SceneAssistantScreen extends StatefulWidget {
  const SceneAssistantScreen({
    required this.devices,
    required this.roomName,
    required this.review,
    super.key,
  });

  final List<DirectMatterDevice> Function() devices;
  final String Function(int) roomName;
  final Future<bool> Function(ManualScene) review;

  @override
  State<SceneAssistantScreen> createState() => _SceneAssistantScreenState();
}

final class _SceneAssistantScreenState extends State<SceneAssistantScreen> {
  final _request = TextEditingController();
  bool _listening = false;
  bool _reviewing = false;
  String? _error;
  String? _detail;

  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  Future<void> _dictate() async {
    if (_listening || _reviewing) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _listening = true;
      _error = _detail = null;
    });
    try {
      final transcript = await sceneVoiceChannel.invokeMethod<String>(
        'listenFa',
      );
      if (!mounted || transcript == null) return;
      final text = transcript.trim();
      if (text.isEmpty) {
        setState(
          () => _error = 'صدا تشخیص داده نشد. دوباره بگویید یا متن را بنویسید.',
        );
      } else {
        _request.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    } on PlatformException {
      _voiceUnavailable();
    } on MissingPluginException {
      _voiceUnavailable();
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  void _voiceUnavailable() {
    if (mounted) {
      setState(() => _error = 'گفتاربه‌متن در دسترس نیست. درخواست را بنویسید.');
    }
  }

  Future<void> _prepare() async {
    if (_listening || _reviewing) return;
    FocusScope.of(context).unfocus();
    final ManualScene draft;
    try {
      draft = draftPersianScene(
        _request.text,
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        devices: widget.devices(),
        roomName: widget.roomName,
      );
    } on SceneRequestException catch (error) {
      setState(() {
        _detail = error.detail;
        _error = switch (error.issue) {
          SceneRequestIssue.unclear => 'نام دستگاه و کاری را که باید انجام دهد بنویسید. برای زمان اجرا از بخش زمان‌بندی‌ها استفاده کنید.',
          SceneRequestIssue.unknownTarget => 'این نام را پیدا نکردیم. نام دستگاه یا خروجی را مثل صفحه خانه بنویسید.',
          SceneRequestIssue.ambiguousTarget =>
            'چند خروجی با این نام پیدا شد. نام دستگاه یا اتاق را هم بنویسید.',
          SceneRequestIssue.unsupported =>
            'این خروجی از رنگ یا شدت نور درخواستی پشتیبانی نمی‌کند.',
          SceneRequestIssue.conflict =>
            'برای یک خروجی دو تنظیم متفاوت نوشته‌اید. یکی را انتخاب کنید.',
          SceneRequestIssue.invalidBrightness => 'شدت نور را از ۱ تا ۱۰۰ درصد وارد کنید. برای صفر درصد، از «خاموش» استفاده کنید.',
          SceneRequestIssue.invalidName =>
            'نام سناریو باید ۱ تا ۶۰ نویسه باشد.',
          SceneRequestIssue.tooManyActions => 'هر سناریو تا ۳۲ خروجی دارد.',
        };
      });
      return;
    }
    setState(() {
      _reviewing = true;
      _error = _detail = null;
    });
    final saved = await widget.review(draft);
    if (!mounted) return;
    setState(() => _reviewing = false);
    if (saved) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final speechAvailable =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final hasOutputs = widget.devices().any(
      (device) => device.onOffEndpoints.isNotEmpty,
    );
    return Scaffold(
      appBar: AppBar(title: const AppText('دستیار سناریو')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!hasOutputs)
            const AppText(
              'برای ساخت سناریو، ابتدا یک دستگاه قابل‌کنترل اضافه کنید.',
            )
          else ...[
            AppText(
              'سناریو را به فارسی بگویید یا بنویسید.',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            const Card(
              color: ManisaColors.softMint,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    'مثلا چراغ پذیرایی را روشن کن و چراغ اتاق را خاموش کن.',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _request,
              enabled: !_listening && !_reviewing,
              textDirection: TextDirection.rtl,
              minLines: 3,
              maxLines: 7,
              maxLength: 500,
              onChanged: (_) => setState(() => _error = _detail = null),
              decoration: InputDecoration(
                labelText: context.tr('درخواست سناریو'),
              ),
            ),
            if (speechAvailable) ...[
              OutlinedButton.icon(
                onPressed: _listening || _reviewing ? null : _dictate,
                icon: const Icon(Icons.mic_none_rounded),
                label: AppText(
                  _listening ? 'در حال دریافت صدا…' : 'گفتن درخواست',
                ),
              ),
              const SizedBox(height: 8),
              AppText(
                'اندروید صدا را به متن تبدیل می‌کند و ممکن است به اینترنت نیاز داشته باشد.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_error case final message?) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    if (_detail case final detail?)
                      Text('«$detail»', textDirection: TextDirection.rtl),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed:
                  _request.text.trim().isEmpty || _listening || _reviewing
                  ? null
                  : _prepare,
              child: const AppText('بررسی و آماده‌سازی'),
            ),
            const SizedBox(height: 8),
            AppText(
              'پیش از ذخیره، عملکرد دستگاه‌ها را بررسی کنید.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
