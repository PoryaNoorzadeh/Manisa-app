import 'package:flutter_test/flutter_test.dart';
import 'package:manisa_mobile/src/core/persian_digits.dart';
import 'package:manisa_mobile/src/matter/direct_device_store.dart';
import 'package:manisa_mobile/src/matter/direct_matter_controller.dart';
import 'package:manisa_mobile/src/matter/electrical_measurement.dart';
import 'package:manisa_mobile/src/matter/favorite_store.dart';
import 'package:manisa_mobile/src/matter/home_profile_store.dart';
import 'package:manisa_mobile/src/matter/room_store.dart';

void main() {
  group('DirectMatterCommissionResult', () {
    test('decodes node and endpoints', () {
      final result = DirectMatterCommissionResult.fromMap(<Object?, Object?>{
        'nodeId': 42,
        'onOffEndpoints': <Object?>[1, 2, 3],
      });

      expect(result.nodeId, 42);
      expect(result.onOffEndpoints, <int>[1, 2, 3]);
    });

    test('rejects malformed endpoint data', () {
      expect(
        () => DirectMatterCommissionResult.fromMap(<Object?, Object?>{
          'nodeId': 42,
          'onOffEndpoints': <Object?>[1, '2'],
        }),
        throwsFormatException,
      );
    });
  });

  group('DirectMatterOnOffEvent', () {
    test('decodes realtime state event', () {
      final event = DirectMatterOnOffEvent.fromMap(<Object?, Object?>{
        'nodeId': 9,
        'endpoint': 2,
        'value': true,
      });

      expect(event.nodeId, 9);
      expect(event.endpoint, 2);
      expect(event.value, isTrue);
    });
  });

  group('DirectMatterLevelEvent', () {
    test('decodes live and nullable level reports', () {
      final live = DirectMatterLevelEvent.fromMap(<Object?, Object?>{
        'nodeId': 9,
        'endpoint': 2,
        'level': 127,
      });
      final unknown = DirectMatterLevelEvent.fromMap(<Object?, Object?>{
        'nodeId': 9,
        'endpoint': 2,
        'level': null,
      });
      expect(live.level, 127);
      expect(unknown.level, isNull);
    });

    test('rejects out-of-range or malformed reports', () {
      for (final level in <Object?>[0, 255, '127']) {
        expect(
          () => DirectMatterLevelEvent.fromMap(<Object?, Object?>{
            'nodeId': 9,
            'endpoint': 2,
            'level': level,
          }),
          throwsFormatException,
        );
      }
    });
  });

  group('DirectMatterDevice', () {
    test('round trips JSON metadata', () {
      const device = DirectMatterDevice(
        nodeId: 7,
        name: 'Living Room Switch',
        onOffEndpoints: <int>[1, 2, 3],
        channelNames: <int, String>{1: 'لوستر', 2: 'دیوار'},
        levelEndpoints: <int>[1],
        measurementCapabilities: <int, Set<ElectricalMetric>>{
          1: <ElectricalMetric>{
            ElectricalMetric.activePower,
            ElectricalMetric.cumulativeEnergyImported,
          },
        },
      );

      final decoded = DirectMatterDevice.fromJson(device.toJson());

      expect(decoded.nodeId, device.nodeId);
      expect(decoded.name, device.name);
      expect(decoded.onOffEndpoints, device.onOffEndpoints);
      expect(decoded.channelNames, device.channelNames);
      expect(decoded.levelEndpoints, <int>[1]);
      expect(
        decoded.measurementCapabilities[1],
        <ElectricalMetric>{
          ElectricalMetric.activePower,
          ElectricalMetric.cumulativeEnergyImported,
        },
      );
      expect(decoded.channelName(1, 0), 'لوستر');
      expect(decoded.channelName(3, 2), 'خروجی ۳');
    });
    test('loads legacy JSON without output names', () {
      final decoded = DirectMatterDevice.fromJson(<String, Object?>{
        'nodeId': 8,
        'name': 'Legacy switch',
        'onOffEndpoints': <Object?>[11, 12],
      });
      expect(decoded.channelNames, isEmpty);
      expect(decoded.levelEndpoints, isEmpty);
      expect(decoded.measurementCapabilities, isEmpty);
      expect(decoded.channelName(12, 1), 'خروجی ۲');
    });

    test('keeps names bound to endpoint when discovery order changes', () {
      const device = DirectMatterDevice(
        nodeId: 9,
        name: 'Switch',
        onOffEndpoints: <int>[1, 2],
        channelNames: <int, String>{1: 'راست', 2: 'چپ'},
      );
      final reordered = device.copyWith(onOffEndpoints: <int>[2, 1]);
      expect(reordered.channelName(2, 0), 'چپ');
      expect(reordered.channelName(1, 1), 'راست');
    });
  });

  group('RoomCatalog', () {
    test('round trips rooms and device assignments', () {
      final catalog = const RoomCatalog()
          .addRoom(const ManisaRoom(id: 'living', name: 'پذیرایی'))
          .assignDevice(7, 'living');

      final decoded = RoomCatalog.fromJson(catalog.toJson());

      expect(decoded.rooms.single.name, 'پذیرایی');
      expect(decoded.roomIdForDevice(7), 'living');
    });

    test('migrates stale assignments to unassigned', () {
      final decoded = RoomCatalog.fromJson(<String, Object?>{
        'version': 1,
        'rooms': <Object?>[
          <String, Object?>{'id': 'living', 'name': 'پذیرایی'},
        ],
        'deviceRooms': <String, Object?>{'7': 'deleted-room', '8': 'living'},
      });

      expect(decoded.roomIdForDevice(7), isNull);
      expect(decoded.roomIdForDevice(8), 'living');
    });

    test('removing a room atomically clears its assignments', () {
      final catalog = const RoomCatalog()
          .addRoom(const ManisaRoom(id: 'living', name: 'پذیرایی'))
          .assignDevice(7, 'living')
          .removeRoom('living');

      expect(catalog.rooms, isEmpty);
      expect(catalog.roomIdForDevice(7), isNull);
      expect(() => catalog.assignDevice(7, 'missing'), throwsArgumentError);
    });

    test('moves rooms while preserving assignments', () {
      final catalog = const RoomCatalog(
        rooms: <ManisaRoom>[
          ManisaRoom(id: 'living', name: 'پذیرایی'),
          ManisaRoom(id: 'bedroom', name: 'اتاق خواب'),
          ManisaRoom(id: 'kitchen', name: 'آشپزخانه'),
        ],
        deviceRooms: <int, String>{7: 'living'},
      ).moveRoom('living', 1);

      expect(catalog.rooms.map((room) => room.id), <String>[
        'bedroom',
        'living',
        'kitchen',
      ]);
      expect(catalog.roomIdForDevice(7), 'living');
      expect(identical(catalog.moveRoom('bedroom', -1), catalog), isTrue);
      expect(() => catalog.moveRoom('missing', 1), throwsArgumentError);
    });
  });

  group('ManisaHomeProfile', () {
    test('defaults legacy installs and round trips a custom name', () {
      expect(const ManisaHomeProfile().name, 'خانه من');
      expect(ManisaHomeProfile.fromJson({'name': 'خانهٔ من'}).name, 'خانه من');

      final renamed = const ManisaHomeProfile().rename('  خانهٔ پوریا  ');
      final decoded = ManisaHomeProfile.fromJson(renamed.toJson());

      expect(decoded.name, 'خانهٔ پوریا');
      expect(() => renamed.rename('   '), throwsArgumentError);
      expect(
        () => ManisaHomeProfile.fromJson(<String, Object?>{'name': ''}),
        throwsFormatException,
      );
    });
  });

  group('FavoriteCatalog', () {
    test('toggles and round trips stable node and endpoint references', () {
      final catalog = const FavoriteCatalog().toggle(7, 1).toggle(7, 2);
      final decoded = FavoriteCatalog.fromJson(catalog.toJson());

      expect(decoded.contains(7, 1), isTrue);
      expect(decoded.contains(7, 2), isTrue);
      expect(decoded.toggle(7, 1).contains(7, 1), isFalse);
    });

    test('removes stale device and endpoint references safely', () {
      final catalog = const FavoriteCatalog(
        outputs: <FavoriteOutput>[
          FavoriteOutput(nodeId: 7, endpoint: 1),
          FavoriteOutput(nodeId: 7, endpoint: 2),
          FavoriteOutput(nodeId: 8, endpoint: 1),
        ],
      );

      final retained = catalog.retain(
        (output) => output.nodeId == 7 && output.endpoint == 1,
      );
      expect(retained.outputs, hasLength(1));
      expect(retained.contains(7, 1), isTrue);
      expect(catalog.removeDevice(7).outputs.single.nodeId, 8);
    });
  });

  test('converts generated western digits to Persian digits', () {
    expect(toPersianDigits('مرحله 1 از 3؛ 2026'), 'مرحله ۱ از ۳؛ ۲۰۲۶');
  });
}
