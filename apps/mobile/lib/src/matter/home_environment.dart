import 'package:flutter/material.dart';

import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';
import 'direct_device_store.dart';
import 'room_store.dart';
import 'sensor_measurement.dart';

/// Shows actual labeled source readings. Never invents an average or a value.
class HomeEnvironment extends StatelessWidget {
  const HomeEnvironment({
    required this.devices,
    required this.observations,
    required this.now,
    required this.roomName,
    required this.onOpen,
    required this.rooms,
    this.roomId,
    super.key,
  });
  final List<DirectMatterDevice> devices;
  final Map<String, SensorObservation> observations;
  final DateTime now;
  final String? Function(int) roomName;
  final ValueChanged<int> onOpen;
  final RoomCatalog rooms;
  final String? roomId;
  @override
  Widget build(BuildContext context) {
    final sources =
        <DirectMatterDevice, List<(SensorMetric, SensorObservation?)>>{};
    for (final metric in [SensorMetric.temperature, SensorMetric.humidity]) {
      for (final device in devices) {
        if (roomId != null &&
            rooms.roomIdForDevice(device.nodeId) !=
                (roomId == 'unassigned' ? null : roomId))
          continue;
        final entries = device.sensorCapabilities.entries.where(
          (e) => e.value.contains(metric),
        );
        if (entries.isEmpty) continue;
        (sources[device] ??= []).add((
          metric,
          observations['${device.nodeId}:${entries.first.key}'],
        ));
        break;
      }
    }
    if (sources.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            MediaQuery.textScalerOf(context).scale(14) > 20 ||
            constraints.maxWidth < 320;
        final width = stack || sources.length == 1
            ? constraints.maxWidth
            : (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final source in sources.entries)
              SizedBox(
                width: width,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('climate-${source.key.nodeId}'),
                    onTap: () => onOpen(source.key.nodeId),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!stack && source.value.length == 2)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final (metric, observation)
                                    in source.value)
                                  Expanded(
                                    child: _reading(
                                      context,
                                      metric,
                                      observation,
                                    ),
                                  ),
                              ],
                            )
                          else
                            for (final (metric, observation) in source.value)
                              _reading(context, metric, observation),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  roomName(source.key.nodeId) ??
                                      source.key.name,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: ManisaColors.teal,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _reading(
    BuildContext context,
    SensorMetric metric,
    SensorObservation? observation,
  ) {
    final theme = Theme.of(context).textTheme;
    final value = observation?.values[metric];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              metric == SensorMetric.temperature
                  ? Icons.thermostat_outlined
                  : Icons.water_drop_outlined,
              color: ManisaColors.teal,
              size: 20,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: AppText(
                sensorMetricLabel(metric),
                style: theme.bodyMedium?.copyWith(color: ManisaColors.mutedInk),
              ),
            ),
          ],
        ),
        if (value == null)
          const AppText(
            'دریافت نشده',
            style: TextStyle(color: ManisaColors.mutedInk),
          )
        else
          Text(
            ManisaCopy.of(context).number(formatSensorValue(metric, value)),
            textDirection: TextDirection.ltr,
            style: theme.headlineMedium,
          ),
        if (observation?.isStale(metric, now) == true)
          const Wrap(
            spacing: 4,
            children: [
              Icon(Icons.update, size: 16, color: ManisaColors.warning),
              AppText(
                'آخرین مقدار ثبت‌شده',
                style: TextStyle(color: ManisaColors.warning),
              ),
            ],
          ),
      ],
    );
  }
}
