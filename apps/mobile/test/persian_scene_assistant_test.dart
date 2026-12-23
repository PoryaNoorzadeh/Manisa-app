import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manisa_mobile/src/matter/direct_device_store.dart';
import 'package:manisa_mobile/src/matter/level_control.dart';
import 'package:manisa_mobile/src/matter/manual_scene.dart';
import 'package:manisa_mobile/src/matter/manual_scene_screen.dart';
import 'package:manisa_mobile/src/matter/persian_scene_assistant.dart';
import 'package:manisa_mobile/src/matter/scene_assistant_screen.dart';

const devices = [
  DirectMatterDevice(
    nodeId: 1,
    name: 'کلید دیوار',
    onOffEndpoints: [1, 2],
    channelNames: {1: 'چراغ پذیرایی', 2: 'چراغ راهرو'},
    levelEndpoints: [1],
    colorCapabilities: {1: 1},
  ),
  DirectMatterDevice(nodeId: 2, name: 'چراغ خواب', onOffEndpoints: [3]),
];

ManualScene draft(
  String request, {
  List<DirectMatterDevice> catalog = devices,
}) => draftPersianScene(
  request,
  id: 'draft',
  devices: catalog,
  roomName: (node) => node == 1 ? 'پذیرایی' : 'اتاق خواب',
);

Matcher issue(SceneRequestIssue issue) => throwsA(
  isA<SceneRequestException>().having((e) => e.issue, 'issue', issue),
);

void main() {
  test(
    'Persian commands resolve named endpoints and merge compatible settings',
    () {
      final scene = draft(
        'سناریوی شب: چراغ پذيرايي رو روی پنجاه و پنج درصد بذار و '
        'چراغ پذیرایی را آبی کن، چراغ راهرو و چراغ خواب را خاموش کن.',
      );
      expect(scene.name, 'شب');
      expect(scene.actions.map((a) => a.key), ['1:1', '1:2', '2:3']);
      expect(scene.actions.first.level, percentToMatterLevel(55));
      expect(scene.actions.first.hue, 169);
      expect(scene.actions.skip(1).every((a) => !a.on), isTrue);
      expect(
        draft('چراغ پذیرایی روی ۵۰٪ تنظیم کن').actions.single.level,
        percentToMatterLevel(50),
      );
    },
  );

  test(
    'an unresolved, conflicting or unsupported clause prevents the draft',
    () {
      expect(
        () => draft('چراغ خواب را روشن کن و پنجره را باز کن'),
        issue(SceneRequestIssue.unclear),
      );
      expect(
        () => draft('چراغ خواب را روشن کن و چراغ ناشناس را خاموش کن'),
        issue(SceneRequestIssue.unknownTarget),
      );
      expect(
        () => draft('چراغ خواب را خاموش کن و چراغ خواب را روشن کن'),
        issue(SceneRequestIssue.conflict),
      );
      expect(
        () => draft('چراغ خواب را آبی کن'),
        issue(SceneRequestIssue.unsupported),
      );
      expect(
        () => draft('چراغ پذیرایی روی ۱۰۱ درصد بذار'),
        issue(SceneRequestIssue.invalidBrightness),
      );
      expect(
        () => draft('ساعت ۱۰ چراغ خواب خاموش بشه'),
        issue(SceneRequestIssue.unknownTarget),
      );
    },
  );

  test('duplicate names require a device or room qualifier', () {
    final catalog = [
      ...devices,
      const DirectMatterDevice(
        nodeId: 4,
        name: 'چراغ خواب',
        onOffEndpoints: [1],
      ),
    ];
    expect(
      () => draft('چراغ خواب رو روشن کن', catalog: catalog),
      issue(SceneRequestIssue.ambiguousTarget),
    );
    expect(
      draft('چراغ پذیرایی در پذیرایی روشن باشه').actions.single.key,
      '1:1',
    );
  });

  testWidgets(
    'voice transcript becomes an editable scene and saves without running',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sceneVoiceChannel, (call) async {
        expect(call.method, 'listenFa');
        return 'چراغ پذیرایی را خاموش کن';
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(sceneVoiceChannel, null),
      );

      final store = MemorySceneStore();
      final executed = <SceneAction>[];
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: ManualSceneScreen(
            store: store,
            devices: () => devices,
            runner: SceneRunner(),
            execute: (action) async {
              executed.add(action);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('دستیار سناریو'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('گفتن درخواست'));
      await tester.pumpAndSettle();
      final input = find.byType(TextField);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'چراغ پذیرایی را خاموش کن',
      );
      await tester.enterText(input, 'سناریوی مطالعه: چراغ پذیرایی رو روشن کن');
      await tester.ensureVisible(find.text('بررسی و آماده‌سازی'));
      await tester.tap(find.text('بررسی و آماده‌سازی'));
      await tester.pumpAndSettle();
      expect(find.text('بررسی سناریو'), findsOneWidget);
      expect(find.text('روشن شود'), findsOneWidget);
      expect(store.scenes, isEmpty);
      await tester.tap(find.text('ذخیره'));
      await tester.pumpAndSettle();
      expect(find.text('مطالعه'), findsOneWidget);
      expect(store.scenes.single.actions.single.on, isTrue);
      expect(store.scenes.single.actions.single.key, '1:1');
      expect(executed, isEmpty);
    },
  );
}
