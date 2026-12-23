import 'direct_device_store.dart';
import 'level_control.dart';
import 'manual_scene.dart';
import 'scene_lighting_executor.dart';

enum SceneRequestIssue {
  unclear,
  unknownTarget,
  ambiguousTarget,
  unsupported,
  conflict,
  invalidBrightness,
  invalidName,
  tooManyActions,
}

final class SceneRequestException implements Exception {
  const SceneRequestException(this.issue, [this.detail]);
  final SceneRequestIssue issue;
  final String? detail;
}

/// Converts a supported Persian request into a draft. All clauses must resolve
/// before returning any actions. This class has no access to device commands.
ManualScene draftPersianScene(
  String request, {
  required String id,
  required List<DirectMatterDevice> devices,
  required String Function(int) roomName,
}) {
  if (request.trim().isEmpty || request.length > 500) {
    throw const SceneRequestException(SceneRequestIssue.unclear);
  }
  var body = request.trim().replaceFirst(RegExp(r'^لطف[اًا]+\s+'), '');
  var name = 'سناریوی خانه';
  final named = RegExp(r'^سناریو(?:ی)?\s+([^:：\n]+)[:：]').firstMatch(body);
  if (named != null) {
    name = named[1]!.trim().replaceAll(RegExp(r'^[«"]|[»"]$'), '').trim();
    if (name.isEmpty || name.length > 60) {
      throw const SceneRequestException(SceneRequestIssue.invalidName);
    }
    body = body.substring(named.end);
  }

  final aliases = <String, Set<(DirectMatterDevice, int)>>{};
  for (final device in devices) {
    final room = _normalize(roomName(device.nodeId));
    final deviceName = _normalize(device.name);
    for (final (index, endpoint) in device.onOffEndpoints.indexed) {
      final output = _normalize(device.channelName(endpoint, index));
      for (final alias in {
        if (device.onOffEndpoints.length == 1) deviceName,
        if (device.channelNames.containsKey(endpoint)) output,
        '$deviceName $output',
        '$output $deviceName',
      }.where((alias) => alias.isNotEmpty)) {
        (aliases[alias] ??= {}).add((device, endpoint));
        if (room.isNotEmpty) {
          (aliases['$alias در $room'] ??= {}).add((device, endpoint));
        }
      }
    }
  }

  final commands = _normalize(body, keepLines: true)
      .replaceAllMapped(_joinedCommands, (match) => '${match[1]}\n')
      .split(RegExp(r'[،,؛;\n]+|[.!] +'));
  final actions = <String, SceneAction>{};
  for (final raw in commands) {
    final clause = raw
        .trim()
        .replaceFirst(RegExp(r'^و +'), '')
        .replaceFirst(RegExp(r'[.!]+$'), '')
        .trim();
    if (clause.isEmpty) continue;
    final match = _command.firstMatch(clause);
    if (match == null) {
      throw SceneRequestException(SceneRequestIssue.unclear, clause);
    }

    var subject = match.namedGroup('target')!.trim();
    subject = subject
        .replaceFirst(RegExp(r' (?:را|رو)(?: هم)?$'), '')
        .replaceAll('«', '')
        .replaceAll('»', '');
    final percent = match.namedGroup('percent');
    if (percent != null && !aliases.containsKey(subject)) {
      subject = subject.replaceFirst(RegExp(r'^(?:نور|روشنایی) '), '');
    }
    final targets = aliases.containsKey(subject)
        ? [subject]
        : subject.split(' و ');
    int? level;
    if (percent != null) {
      final value = _readPercent(percent);
      if (value == null || value < 1 || value > 100) {
        throw SceneRequestException(
          SceneRequestIssue.invalidBrightness,
          percent,
        );
      }
      level = percentToMatterLevel(value);
    }
    final color = match.namedGroup('color');
    final hue = color == null ? null : (_colors[color]! * 254 / 360).round();
    final saturation = color == null
        ? null
        : color == 'سفید'
        ? 0
        : 254;
    final on = match.namedGroup('power') != 'خاموش';

    for (final target in targets) {
      final candidates = aliases[target];
      if (candidates == null) {
        throw SceneRequestException(SceneRequestIssue.unknownTarget, target);
      }
      if (candidates.length != 1) {
        throw SceneRequestException(SceneRequestIssue.ambiguousTarget, target);
      }
      final (device, endpoint) = candidates.single;
      final previous = actions['${device.nodeId}:$endpoint'];
      if (previous != null &&
          (previous.on != on ||
              (previous.level != null &&
                  level != null &&
                  previous.level != level) ||
              (previous.hue != null &&
                  hue != null &&
                  (previous.hue != hue ||
                      previous.saturation != saturation)))) {
        throw SceneRequestException(SceneRequestIssue.conflict, target);
      }
      final action = SceneAction(
        nodeId: device.nodeId,
        endpoint: endpoint,
        on: on,
        level: level ?? previous?.level,
        hue: hue ?? previous?.hue,
        saturation: saturation ?? previous?.saturation,
      );
      if (!sceneActionSupported(action, device)) {
        throw SceneRequestException(SceneRequestIssue.unsupported, target);
      }
      actions[action.key] = action;
    }
  }
  if (actions.isEmpty) {
    throw const SceneRequestException(SceneRequestIssue.unclear);
  }
  if (actions.length > 32) {
    throw const SceneRequestException(SceneRequestIssue.tooManyActions);
  }
  return ManualScene(id: id, name: name, actions: actions.values.toList());
}

const _verb =
    r'(?:کنید|کن|بکن|بشه|بشن|شود|شوند|باشه|باشن|باشد|باشند|بذار|بزار|بگذار|بگذارید|تنظیم (?:کن(?:ید)?|بشه|شود))';
final _joinedCommands = RegExp('($_verb)[ ]+و[ ]+');
final _command = RegExp(
  r'^(?<target>.+?) +(?:(?<power>روشن|خاموش)'
  r'|(?:(?:روی|به) +)?(?<percent>[0-9]+|[آ-ی]+(?: و [آ-ی]+)?) *(?:درصد|%)'
  '|(?:به رنگ +)?(?<color>${_colors.keys.join('|')})) +$_verb\$',
);

const _colors = {
  'سفید': 0,
  'قرمز': 0,
  'نارنجی': 30,
  'زرد': 60,
  'سبز': 120,
  'فیروزه ای': 180,
  'آبی': 240,
  'بنفش': 275,
  'صورتی': 330,
};
const _numberWords = {
  'یک': 1,
  'دو': 2,
  'سه': 3,
  'چهار': 4,
  'پنج': 5,
  'شش': 6,
  'هفت': 7,
  'هشت': 8,
  'نه': 9,
  'ده': 10,
  'یازده': 11,
  'دوازده': 12,
  'سیزده': 13,
  'چهارده': 14,
  'پانزده': 15,
  'شانزده': 16,
  'هفده': 17,
  'هجده': 18,
  'نوزده': 19,
  'بیست': 20,
  'سی': 30,
  'چهل': 40,
  'پنجاه': 50,
  'شصت': 60,
  'هفتاد': 70,
  'هشتاد': 80,
  'نود': 90,
  'صد': 100,
  'یکصد': 100,
};

int? _readPercent(String text) {
  final integer = int.tryParse(text);
  if (integer != null) return integer;
  final parts = text.split(' و ');
  final first = _numberWords[parts.first];
  if (parts.length == 1) return first;
  final second = _numberWords[parts.last];
  if (first == null ||
      first < 20 ||
      first >= 100 ||
      second == null ||
      second >= 10) {
    return null;
  }
  return first + second;
}

String _normalize(String text, {bool keepLines = false}) {
  var result = text
      .toLowerCase()
      .replaceAll('ي', 'ی')
      .replaceAll('ك', 'ک')
      .replaceAll('‌', ' ')
      .replaceAll('٪', '%')
      .replaceAll(RegExp(r'[\u064B-\u065F]'), '');
  for (var digit = 0; digit < 10; digit++) {
    result = result
        .replaceAll('۰۱۲۳۴۵۶۷۸۹'[digit], '$digit')
        .replaceAll('٠١٢٣٤٥٦٧٨٩'[digit], '$digit');
  }
  return result
      .replaceAll(RegExp(keepLines ? r'[^\S\n]+' : r'\s+'), ' ')
      .trim();
}
