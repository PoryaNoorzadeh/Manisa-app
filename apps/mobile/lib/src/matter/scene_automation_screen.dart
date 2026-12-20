import 'package:flutter/material.dart';

import '../core/persian_digits.dart';
import '../design/loading_feedback.dart';
import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';
import 'manual_scene.dart';
import 'scene_automation.dart';

final class SceneAutomationScreen extends StatefulWidget {
  const SceneAutomationScreen({
    required this.store,
    required this.sceneStore,
    super.key,
  });

  final AutomationStore store;
  final SceneStore sceneStore;

  @override
  State<SceneAutomationScreen> createState() => _SceneAutomationScreenState();
}

final class _SceneAutomationScreenState extends State<SceneAutomationScreen> {
  List<SceneAutomation> _automations = const <SceneAutomation>[];
  List<ManualScene> _scenes = const <ManualScene>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = await Future.wait<Object>(<Future<Object>>[
        widget.store.load(),
        widget.sceneStore.load(),
      ]);
      if (!mounted) return;
      setState(() {
        _automations = loaded[0] as List<SceneAutomation>;
        _scenes = loaded[1] as List<ManualScene>;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'زمان‌بندی‌ها بارگیری نشدند. دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _mutate(
    List<SceneAutomation> Function(List<SceneAutomation>) update,
  ) async {
    setState(() => _saving = true);
    try {
      final next = await widget.store.mutate(update);
      if (mounted) setState(() => _automations = next);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: AppText('زمان‌بندی ذخیره نشد. دوباره تلاش کنید.'),
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([SceneAutomation? automation]) async {
    final result = await showDialog<SceneAutomation>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _AutomationEditor(scenes: _scenes, automation: automation),
    );
    if (result == null || !mounted) return;
    await _mutate(
      (current) => <SceneAutomation>[
        for (final item in current)
          if (item.id != result.id) item,
        result,
      ],
    );
  }

  String _sceneName(SceneAutomation automation) =>
      _scenes
          .where((scene) => scene.id == automation.sceneId)
          .map((scene) => scene.name)
          .firstOrNull ??
      'سناریوی حذف‌شده';

  String _days(Set<int> weekdays) {
    const labels = <int, String>{
      DateTime.saturday: 'شنبه',
      DateTime.sunday: 'یکشنبه',
      DateTime.monday: 'دوشنبه',
      DateTime.tuesday: 'سه‌شنبه',
      DateTime.wednesday: 'چهارشنبه',
      DateTime.thursday: 'پنجشنبه',
      DateTime.friday: 'جمعه',
    };
    return <int>[
          DateTime.saturday,
          DateTime.sunday,
          DateTime.monday,
          DateTime.tuesday,
          DateTime.wednesday,
          DateTime.thursday,
          DateTime.friday,
        ]
        .where(weekdays.contains)
        .map((day) => context.tr(labels[day]!))
        .join(ManisaCopy.of(context).language == 'en' ? ', ' : '، ');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const AppText('زمان‌بندی‌ها')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _saving || _loading || _error != null || _scenes.isEmpty
          ? null
          : () => _edit(),
      icon: const Icon(Icons.add_alarm_outlined),
      label: const AppText('زمان‌بندی جدید'),
    ),
    body: _loading
        ? const LoadingNotice(label: 'در حال خواندن زمان‌بندی‌ها…')
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            children: <Widget>[
              AppText(
                'روال‌های قابل پیش‌بینی',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              const AppText(
                'روز و ساعت اجرای سناریو را انتخاب کنید.',
              ),
              const SizedBox(height: 20),
              const _ScheduleTrustNotice(),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                AppText(_error!),
                TextButton(
                  onPressed: _load,
                  child: const AppText('تلاش دوباره'),
                ),
              ],
              if (_scenes.isEmpty && _error == null)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: AppText(
                        'ابتدا یک سناریو بسازید و سپس زمان اجرای آن را مشخص کنید.',
                      ),
                    ),
                  ),
                ),
              if (_automations.isEmpty && _scenes.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: AppText('هنوز زمان‌بندی‌ای ندارید.'),
                    ),
                  ),
                ),
              for (final automation in _automations)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      title: Text(_sceneName(automation)),
                      subtitle: Text(
                        '${ManisaCopy.of(context).number(automation.hour.toString().padLeft(2, '0'))}:'
                        '${ManisaCopy.of(context).number(automation.minute.toString().padLeft(2, '0'))}'
                        ' · ${_days(automation.weekdays)}',
                      ),
                      leading: Switch(
                        value: automation.enabled,
                        onChanged: _saving
                            ? null
                            : (enabled) => _mutate(
                                (current) => current
                                    .map(
                                      (item) => item.id == automation.id
                                          ? item.copyWith(
                                              enabled: enabled,
                                              clearLastHandledSlot: enabled,
                                            )
                                          : item,
                                    )
                                    .toList(),
                              ),
                      ),
                      trailing: PopupMenuButton<String>(
                        enabled: !_saving,
                        onSelected: (value) {
                          if (value == 'edit') _edit(automation);
                          if (value == 'delete') {
                            _mutate(
                              (current) => current
                                  .where((item) => item.id != automation.id)
                                  .toList(),
                            );
                          }
                        },
                        itemBuilder: (_) => const <PopupMenuEntry<String>>[
                          PopupMenuItem(
                            value: 'edit',
                            child: AppText('ویرایش'),
                          ),
                          PopupMenuItem(value: 'delete', child: AppText('حذف')),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
  );
}

final class _ScheduleTrustNotice extends StatelessWidget {
  const _ScheduleTrustNotice();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: ManisaColors.mint,
      borderRadius: BorderRadius.circular(18),
    ),
    child: const Padding(
      padding: EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.verified_user_outlined, color: ManisaColors.tealPressed),
          SizedBox(width: 12),
          Expanded(
            child: AppText(
              'زمان‌بندی روی همین گوشی اجرا می‌شود. اجرای عقب‌افتاده فقط تا ۱۰ دقیقه جبران می‌شود و فرمان دوبار پخش نمی‌شود.',
            ),
          ),
        ],
      ),
    ),
  );
}

final class _AutomationEditor extends StatefulWidget {
  const _AutomationEditor({required this.scenes, this.automation});

  final List<ManualScene> scenes;
  final SceneAutomation? automation;

  @override
  State<_AutomationEditor> createState() => _AutomationEditorState();
}

final class _AutomationEditorState extends State<_AutomationEditor> {
  late String _sceneId;
  late TimeOfDay _time;
  late Set<int> _weekdays;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sceneId = widget.automation?.sceneId ?? widget.scenes.first.id;
    _time = TimeOfDay(
      hour: widget.automation?.hour ?? 8,
      minute: widget.automation?.minute ?? 0,
    );
    _weekdays = Set<int>.of(
      widget.automation?.weekdays ??
          const <int>{
            DateTime.saturday,
            DateTime.sunday,
            DateTime.monday,
            DateTime.tuesday,
            DateTime.wednesday,
            DateTime.thursday,
            DateTime.friday,
          },
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: AppText(
      widget.automation == null ? 'زمان‌بندی جدید' : 'ویرایش زمان‌بندی',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          DropdownButtonFormField<String>(
            initialValue: widget.scenes.any((scene) => scene.id == _sceneId)
                ? _sceneId
                : widget.scenes.first.id,
            decoration: InputDecoration(labelText: context.tr('سناریو')),
            items: <DropdownMenuItem<String>>[
              for (final scene in widget.scenes)
                DropdownMenuItem(value: scene.id, child: Text(scene.name)),
            ],
            onChanged: (value) => setState(() => _sceneId = value!),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.schedule),
            label: AppText(
              '${toPersianDigits(_time.hour.toString().padLeft(2, '0'))}:'
              '${toPersianDigits(_time.minute.toString().padLeft(2, '0'))}',
            ),
            onPressed: () async {
              final selected = await showTimePicker(
                context: context,
                initialTime: _time,
              );
              if (selected != null) setState(() => _time = selected);
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children:
                const <(int, String)>[
                      (DateTime.saturday, 'شنبه'),
                      (DateTime.sunday, 'یکشنبه'),
                      (DateTime.monday, 'دوشنبه'),
                      (DateTime.tuesday, 'سه‌شنبه'),
                      (DateTime.wednesday, 'چهارشنبه'),
                      (DateTime.thursday, 'پنجشنبه'),
                      (DateTime.friday, 'جمعه'),
                    ]
                    .map(
                      (item) => FilterChip(
                        label: AppText(item.$2),
                        selected: _weekdays.contains(item.$1),
                        onSelected: (selected) => setState(() {
                          if (selected)
                            _weekdays.add(item.$1);
                          else
                            _weekdays.remove(item.$1);
                        }),
                      ),
                    )
                    .toList(),
          ),
          if (_error != null) AppText(_error!),
        ],
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const AppText('انصراف'),
      ),
      FilledButton(
        onPressed: () {
          if (_weekdays.isEmpty) {
            setState(() => _error = 'دست‌کم یک روز را انتخاب کنید.');
            return;
          }
          Navigator.pop(
            context,
            SceneAutomation(
              id:
                  widget.automation?.id ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              sceneId: _sceneId,
              hour: _time.hour,
              minute: _time.minute,
              weekdays: _weekdays,
              enabled: widget.automation?.enabled ?? true,
              lastHandledSlot: widget.automation?.lastHandledSlot,
            ),
          );
        },
        child: const AppText('ذخیره'),
      ),
    ],
  );
}
