import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/persian_digits.dart';
import '../design/loading_feedback.dart';
import '../design/manisa_brand.dart';
import '../design/manisa_icon_tile.dart';
import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';
import '../design/output_power_tile.dart';
import '../updates/firmware_notifications.dart';
import '../updates/firmware_update_screen.dart';
import '../updates/firmware_updates.dart';
import '../updates/update_client.dart';
import '../updates/update_screen.dart';
import 'backlight_policy.dart';
import 'backlight_screen.dart';
import 'color_control.dart';
import 'color_control_widget.dart';
import 'device_detail_screen.dart';
import 'device_share_screen.dart';
import 'device_summary_card.dart';
import 'direct_device_store.dart';
import 'direct_matter_controller.dart';
import 'electrical_measurement.dart';
import 'favorite_store.dart';
import 'firmware_update_controller.dart';
import 'home_environment.dart';
import 'home_profile_store.dart';
import 'home_welcome.dart';
import 'level_control.dart';
import 'manual_scene.dart';
import 'manual_scene_screen.dart';
import 'onboarding_services.dart';
import 'power_source_widget.dart';
import 'room_store.dart';
import 'scene_automation.dart';
import 'scene_automation_screen.dart';
import 'scene_lighting_executor.dart';
import 'sensor_measurement.dart';
import 'sensor_measurement_widget.dart';

final class ManisaDirectApp extends StatefulWidget {
  const ManisaDirectApp({
    required this.controller,
    required this.deviceStore,
    this.favoriteStore = const EmptyFavoriteStore(),
    this.homeStore = const EmptyHomeProfileStore(),
    this.roomStore = const EmptyRoomStore(),
    this.sceneStore,
    this.automationStore,
    this.clock = DateTime.now,
    this.localeStore = const EmptyLocaleStore(),
    this.backlightStore = const EmptyBacklightStore(),
    super.key,
  });

  final DirectMatterController controller;
  final DirectDeviceStore deviceStore;
  final FavoriteStore favoriteStore;
  final HomeProfileStore homeStore;
  final RoomStore roomStore;
  final SceneStore? sceneStore;
  final AutomationStore? automationStore;
  final DateTime Function() clock;

  final LocaleStore localeStore;
  final BacklightStore backlightStore;
  @override
  State<ManisaDirectApp> createState() => _ManisaDirectAppState();
}

class _ManisaDirectAppState extends State<ManisaDirectApp> {
  late final ManisaLocaleController _locale = ManisaLocaleController(
    widget.localeStore,
  );
  @override
  void initState() {
    super.initState();
    _locale.restore();
  }

  @override
  void dispose() {
    _locale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: _locale,
    builder: (context, language, _) => ManisaLocaleScope(
      controller: _locale,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'مانیسا',
        locale: Locale(language),
        supportedLocales: const <Locale>[
          Locale('fa'),
          Locale('en'),
          Locale('ar'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ManisaTheme.light,
        home: DirectMatterHomeScreen(
          controller: widget.controller,
          deviceStore: widget.deviceStore,
          favoriteStore: widget.favoriteStore,
          homeStore: widget.homeStore,
          roomStore: widget.roomStore,
          sceneStore: widget.sceneStore,
          automationStore: widget.automationStore,
          clock: widget.clock,
          backlightStore: widget.backlightStore,
        ),
      ),
    ),
  );
}

final class DirectMatterHomeScreen extends StatefulWidget {
  const DirectMatterHomeScreen({
    required this.controller,
    required this.deviceStore,
    required this.favoriteStore,
    required this.homeStore,
    required this.roomStore,
    this.sceneStore,
    this.automationStore,
    this.clock = DateTime.now,
    this.backlightStore = const EmptyBacklightStore(),
    super.key,
  });

  final DirectMatterController controller;
  final DirectDeviceStore deviceStore;
  final FavoriteStore favoriteStore;
  final HomeProfileStore homeStore;
  final RoomStore roomStore;
  final SceneStore? sceneStore;
  final AutomationStore? automationStore;
  final DateTime Function() clock;
  final BacklightStore backlightStore;

  @override
  State<DirectMatterHomeScreen> createState() => _DirectMatterHomeScreenState();
}

final class _DirectMatterHomeScreenState extends State<DirectMatterHomeScreen>
    with WidgetsBindingObserver {
  final ValueNotifier<int> _deviceViewChanges = ValueNotifier<int>(0);
  static const _firmwareMethods = MethodChannel('com.manisa/matter/methods');
  FirmwareUpdates? _firmwareUpdates;
  Timer? _firmwareTimer;
  DateTime? _lastFirmwareCheck;
  bool _checkingFirmware = false;

  void _updateState(VoidCallback update) {
    setState(update);
    _deviceViewChanges.value++;
  }

  List<DirectMatterDevice> _devices = const <DirectMatterDevice>[];
  RoomCatalog _roomCatalog = const RoomCatalog();
  ManisaHomeProfile _homeProfile = const ManisaHomeProfile();
  FavoriteCatalog _favorites = const FavoriteCatalog();
  final Map<String, SensorObservation> _sensorObservations =
      <String, SensorObservation>{};
  final Map<int, Object> _sensorLifetimes = <int, Object>{};
  final Set<int> _readingSensors = <int>{};
  StreamSubscription<DirectSensorEvent>? _sensorEvents;
  Timer? _sensorFreshnessTimer;
  final Map<String, bool> _states = <String, bool>{};
  final Map<String, int> _stateRevisions = <String, int>{};
  final Map<String, int> _levels = <String, int>{};
  final Map<String, int> _levelRevisions = <String, int>{};
  final Set<int> _reconcilingNodes = <int>{};
  final Map<int, Timer> _subscriptionRepairs = <int, Timer>{};
  final Set<int> _repairingSubscriptions = <int>{};
  Timer? _sharedStateTimer;
  final Map<String, DirectColorState> _colors = <String, DirectColorState>{};
  final Set<String> _staleColors = <String>{};
  final Set<int> _readingColors = <int>{};
  final Map<int, Object> _colorLifetimes = <int, Object>{};
  final Map<String, int> _colorRevisions = <String, int>{};
  StreamSubscription<DirectColorEvent>? _colorEvents;
  final Map<String, DirectElectricalMeasurement> _electricalMeasurements =
      <String, DirectElectricalMeasurement>{};
  final Map<String, Set<ElectricalMetric>> _staleElectricalMetrics =
      <String, Set<ElectricalMetric>>{};
  final Set<String> _busy = <String>{};
  StreamSubscription<DirectMatterOnOffEvent>? _events;
  StreamSubscription<DirectMatterLevelEvent>? _levelEvents;
  StreamSubscription<DirectElectricalEvent>? _electricalEvents;
  final Set<int> _refreshingNodes = <int>{};
  final Set<int> _visibleRefreshingNodes = <int>{};
  final Map<String, HSVColor> _queuedColors = <String, HSVColor>{};
  final Set<String> _colorWrites = <String>{};
  final Set<int> _readingCapabilities = <int>{};
  final Set<int> _removingNodes = <int>{};
  final Set<int> _fabricRemovedNodes = <int>{};
  final Set<int> _unavailableNodes = <int>{};
  final Map<int, String> _deviceErrors = <int, String>{};
  static const _readTimeout = Duration(seconds: 15);
  bool _loading = true;
  bool _catalogLoaded = false;
  bool _controllerReady = false;
  bool _initializing = false;
  Future<void>? _allRefreshTask;
  Future<void>? _initializationTask;
  final Map<int, Future<void>> _deviceRefreshTasks = {};
  DateTime? _lastCheck;
  bool _editingMetadata = false;
  bool _retrying = false;
  bool _foreground = true;
  int _selectedDestination = 0;
  String? _selectedRoom;
  bool _checkingAutomations = false;
  bool _automationScreenOpen = false;
  int _connectionRetryAttempt = 0;
  Timer? _connectionRetryTimer;
  Timer? _automationTimer;
  late final SceneStore _sceneStore;
  late final AutomationStore _automationStore;
  final SceneRunner _sceneRunner = SceneRunner();
  DateTime? _lastResumeRefresh;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sceneStore = widget.sceneStore ?? PreferencesSceneStore();
    _automationStore = widget.automationStore ?? PreferencesAutomationStore();
    WidgetsBinding.instance.addObserver(this);
    final config = UpdateConfiguration.fromEnvironment();
    final controller = widget.controller;
    if (config != null && controller is MatterFirmwareController) {
      _firmwareUpdates = FirmwareUpdates(
        controller as MatterFirmwareController,
        UpdateClient(config),
      );
      _firmwareTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        unawaited(_checkFirmware());
      });
    }
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_events?.cancel());
    unawaited(_levelEvents?.cancel());
    unawaited(_colorEvents?.cancel());
    unawaited(_electricalEvents?.cancel());
    unawaited(_sensorEvents?.cancel());
    _sensorFreshnessTimer?.cancel();
    _connectionRetryTimer?.cancel();
    _automationTimer?.cancel();
    _sharedStateTimer?.cancel();
    _firmwareTimer?.cancel();
    _firmwareUpdates?.dispose();
    for (final timer in _subscriptionRepairs.values) {
      timer.cancel();
    }
    _subscriptionRepairs.clear();
    _sceneRunner.cancel();
    _deviceViewChanges.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _sharedStateTimer?.cancel();
      _sharedStateTimer = null;
      for (final timer in _subscriptionRepairs.values) {
        timer.cancel();
      }
      _subscriptionRepairs.clear();
      _connectionRetryTimer?.cancel();
      _connectionRetryTimer = null;
      return;
    }
    if (_loading || !_controllerReady || _devices.isEmpty) {
      return;
    }
    _startSharedStateWatchdog();
    unawaited(_checkFirmware(refresh: true));
    unawaited(_checkAutomations());
    final now = DateTime.now();
    final previous = _lastResumeRefresh;
    if (previous != null &&
        now.difference(previous) < const Duration(seconds: 2)) {
      return;
    }
    _lastResumeRefresh = now;
    unawaited(
      _unavailableNodes.isEmpty ? _refreshAllStates() : _recoverConnections(),
    );
  }

  String _stateKey(int nodeId, int endpoint) => '$nodeId:$endpoint';

  Future<void> _initialize() {
    final existing = _initializationTask;
    if (existing != null) return existing;
    final task = _performInitialize();
    _initializationTask = task;
    return task.whenComplete(() {
      if (identical(_initializationTask, task)) _initializationTask = null;
    });
  }

  Future<void> _performInitialize() async {
    _updateState(() {
      _initializing = true;
      _loading = !_catalogLoaded;
      _error = null;
    });
    var initialized = false;
    try {
      if (!_catalogLoaded) {
        final loaded = await Future.wait<Object>(<Future<Object>>[
          widget.deviceStore.load(),
          widget.roomStore.load(),
          widget.homeStore.load(),
          widget.favoriteStore.load(),
        ]).timeout(_readTimeout);
        final devices = loaded[0] as List<DirectMatterDevice>;
        final roomCatalog = loaded[1] as RoomCatalog;
        final homeProfile = loaded[2] as ManisaHomeProfile;
        final favorites = loaded[3] as FavoriteCatalog;
        if (!mounted) return;
        _updateState(() {
          _devices = devices;
          _roomCatalog = roomCatalog;
          _homeProfile = homeProfile;
          _favorites = favorites.retain(
            (favorite) => devices.any(
              (device) =>
                  device.nodeId == favorite.nodeId &&
                  device.onOffEndpoints.contains(favorite.endpoint),
            ),
          );
        });
        _updateState(() {
          _catalogLoaded = true;
          _loading = false;
        });
      }
      final supported = await widget.controller.isSupported().timeout(
        _readTimeout,
      );
      if (!mounted) return;
      if (!supported)
        throw StateError('Controller initialization is not available.');
      // A retry after partial initialization must not duplicate subscriptions.
      await _cancelReports();
      if (!mounted) return;
      _events = widget.controller.watchOnOff().listen(
        (event) {
          if (!_canUpdate(event.nodeId)) return;
          _updateState(() {
            _states[_stateKey(event.nodeId, event.endpoint)] = event.value;
            final key = _stateKey(event.nodeId, event.endpoint);
            _stateRevisions[key] = (_stateRevisions[key] ?? 0) + 1;
            _unavailableNodes.remove(event.nodeId);
            _deviceErrors.remove(event.nodeId);
          });
        },
        onError: (Object error, StackTrace stackTrace) {
          _onRealtimeFailure(error);
        },
      );
      final controller = widget.controller;
      if (controller is LevelEventController) {
        _levelEvents = (controller as LevelEventController)
            .watchLevels()
            .listen(
              (event) {
                if (!_canUpdate(event.nodeId)) return;
                final device = _devices.firstWhere(
                  (item) => item.nodeId == event.nodeId,
                );
                if (!device.levelEndpoints.contains(event.endpoint)) return;
                _updateState(() {
                  final key = _stateKey(event.nodeId, event.endpoint);
                  _levelRevisions[key] = (_levelRevisions[key] ?? 0) + 1;
                  if (event.level == null) {
                    _levels.remove(key);
                  } else {
                    _levels[key] = event.level!;
                  }
                  _unavailableNodes.remove(event.nodeId);
                  _deviceErrors.remove(event.nodeId);
                });
              },
              onError: (Object error, StackTrace stackTrace) {
                _onRealtimeFailure(error);
              },
            );
      }
      if (controller is ColorControlController) {
        _colorEvents = (controller as ColorControlController)
            .watchColors()
            .listen(
              (event) {
                if (!_canUpdate(event.nodeId)) return;
                final device = _devices.firstWhere(
                  (item) => item.nodeId == event.nodeId,
                );
                if (!device.colorCapabilities.containsKey(event.endpoint))
                  return;
                final key = _stateKey(event.nodeId, event.endpoint);
                _updateState(() {
                  if (event.stale) {
                    _staleColors.add(key);
                    _scheduleSubscriptionRepair(event.nodeId);
                  } else {
                    final previous =
                        _colors[key] ??
                        DirectColorState.fromMap(<String, int>{
                          'capabilities':
                              device.colorCapabilities[event.endpoint]!,
                        });
                    _colors[key] = previous.merge(event.report);
                    _colorRevisions[key] = (_colorRevisions[key] ?? 0) + 1;
                    // A partial report cannot make a failed full read fresh.
                    if (DirectColorState.fromMap(<String, int?>{
                              'capabilities':
                                  device.colorCapabilities[event.endpoint],
                              ...event.report.values,
                            }).hsv !=
                            null &&
                        !_unavailableNodes.contains(event.nodeId)) {
                      _staleColors.remove(key);
                    }
                  }
                });
              },
              onError: (Object error, StackTrace stack) {
                if (!mounted) return;
                _updateState(() => _staleColors.addAll(_colors.keys));
              },
            );
      }
      if (controller is ElectricalMeasurementEventController) {
        _electricalEvents = (controller as ElectricalMeasurementEventController)
            .watchElectricalMeasurements()
            .listen(
              (event) {
                if (!_canUpdate(event.nodeId)) return;
                final device = _devices.firstWhere(
                  (item) => item.nodeId == event.nodeId,
                );
                final supported =
                    device.measurementCapabilities[event.endpoint];
                if (supported == null) return;
                final key = _stateKey(event.nodeId, event.endpoint);
                _updateState(() {
                  final stale = <ElectricalMetric>{
                    ...?_staleElectricalMetrics[key],
                    ...event.staleMetrics.where(supported.contains),
                  };
                  final report = event.report;
                  if (report != null) {
                    final accepted = report.supported.intersection(supported);
                    if (accepted.isNotEmpty) {
                      final filtered = DirectElectricalMeasurement(
                        supported: accepted,
                        activePowerMilliwatts: report.activePowerMilliwatts,
                        voltageMillivolts: report.voltageMillivolts,
                        activeCurrentMilliamps: report.activeCurrentMilliamps,
                        cumulativeEnergyImportedMilliwattHours:
                            report.cumulativeEnergyImportedMilliwattHours,
                      );
                      _electricalMeasurements[key] =
                          _electricalMeasurements[key]?.merge(filtered) ??
                          filtered;
                      stale.removeAll(accepted);
                    }
                  }
                  if (stale.isEmpty)
                    _staleElectricalMetrics.remove(key);
                  else
                    _staleElectricalMetrics[key] = stale;
                });
              },
              onError: (Object error, StackTrace stack) {
                if (!mounted) return;
                _updateState(() {
                  for (final device in _devices) {
                    for (final entry
                        in device.measurementCapabilities.entries) {
                      _staleElectricalMetrics[_stateKey(
                        device.nodeId,
                        entry.key,
                      )] = Set<ElectricalMetric>.of(
                        entry.value,
                      );
                    }
                  }
                });
              },
            );
      }
      if (controller is SensorMeasurementController) {
        _sensorEvents = (controller as SensorMeasurementController)
            .watchSensorMeasurements()
            .listen(
              (event) {
                if (!_canUpdate(event.nodeId)) return;
                final device = _devices.firstWhere(
                  (item) => item.nodeId == event.nodeId,
                );
                final supported = device.sensorCapabilities[event.endpoint];
                if (supported == null) return;
                final key = _stateKey(event.nodeId, event.endpoint);
                _updateState(() {
                  final observation = _sensorObservations.putIfAbsent(
                    key,
                    SensorObservation.new,
                  );
                  observation.markStale(
                    event.staleMetrics.intersection(supported),
                  );
                  final report = event.report;
                  if (report != null) {
                    final filtered = <SensorMetric, int?>{
                      for (final entry in report.values.entries)
                        if (supported.contains(entry.key))
                          entry.key: entry.value,
                    };
                    observation.report(
                      DirectSensorMeasurement(filtered),
                      DateTime.now(),
                    );
                    if (filtered.isNotEmpty && device.onOffEndpoints.isEmpty) {
                      _unavailableNodes.remove(event.nodeId);
                      if (_deviceErrors[event.nodeId]?.startsWith(
                            'Sensor read failed',
                          ) ==
                          true) {
                        _deviceErrors.remove(event.nodeId);
                      }
                    }
                  }
                });
              },
              onError: (Object error, StackTrace stack) {
                if (!mounted) return;
                _updateState(() {
                  for (final device in _devices) {
                    _markSensorsStale(device);
                  }
                });
              },
            );
      }
      _updateState(() => _controllerReady = true);
      if (_firmwareUpdates != null) {
        unawaited(_firmwareMethod('scheduleFirmwareChecks'));
        unawaited(_checkFirmware(refresh: true));
      }
      // Restore live state without blocking the home screen or onboarding.
      unawaited(_refreshAllStates());
      _automationTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(_checkAutomations()),
      );
      initialized = true;
      _startSharedStateWatchdog();
    } catch (error) {
      if (!_controllerReady) await _cancelReports();
      if (mounted) {
        _updateState(
          () => _error = _catalogLoaded
              ? 'Controller initialization failed: $error'
              : 'Could not load home: $error',
        );
      }
    } finally {
      if (mounted) {
        _updateState(() {
          _loading = false;
          _initializing = false;
        });
        if (initialized) unawaited(_checkAutomations());
      }
    }
  }

  Future<void> _cancelReports() async {
    final subscriptions = <StreamSubscription<dynamic>?>[
      _events,
      _levelEvents,
      _colorEvents,
      _electricalEvents,
      _sensorEvents,
    ];
    _events = null;
    _levelEvents = null;
    _colorEvents = null;
    _electricalEvents = null;
    _sensorEvents = null;
    _sensorFreshnessTimer?.cancel();
    _automationTimer?.cancel();
    await Future.wait(
      subscriptions.whereType<StreamSubscription<dynamic>>().map((
        subscription,
      ) async {
        try {
          await subscription.cancel().timeout(const Duration(seconds: 2));
        } catch (_) {
          /* Cancelled Flutter listeners must not block startup retry. */
        }
      }),
    );
  }

  bool _canUpdate(int nodeId) =>
      mounted &&
      !_removingNodes.contains(nodeId) &&
      _devices.any((device) => device.nodeId == nodeId);

  void _onRealtimeFailure(Object error) {
    if (!mounted || !_controllerReady) return;
    final details = error is PlatformException ? error.details : null;
    final nodeId = details is Map<Object?, Object?> ? details['nodeId'] : null;
    if (nodeId is int) {
      _scheduleSubscriptionRepair(nodeId);
    } else {
      for (final device in _devices) {
        _scheduleSubscriptionRepair(device.nodeId);
      }
    }
  }

  void _scheduleSubscriptionRepair(int nodeId) {
    if (!_controllerReady ||
        !_foreground ||
        !_canUpdate(nodeId) ||
        _subscriptionRepairs.containsKey(nodeId) ||
        _repairingSubscriptions.contains(nodeId))
      return;
    _subscriptionRepairs[nodeId] = Timer(const Duration(seconds: 2), () async {
      _subscriptionRepairs.remove(nodeId);
      if (!_controllerReady || !_foreground || !_canUpdate(nodeId)) return;
      if (_refreshingNodes.contains(nodeId) ||
          _reconcilingNodes.contains(nodeId)) {
        _scheduleSubscriptionRepair(nodeId);
        return;
      }
      _repairingSubscriptions.add(nodeId);
      try {
        final controller = widget.controller;
        try {
          if (controller is ConnectionRecoveryController) {
            await (controller as ConnectionRecoveryController)
                .resetConnection(nodeId)
                .timeout(const Duration(seconds: 5));
          }
        } catch (_) {
          /* The read remains the authoritative connectivity check. */
        }
        if (!_controllerReady || !_foreground || !_canUpdate(nodeId)) return;
        await _refreshDevice(
          _devices.firstWhere((device) => device.nodeId == nodeId),
          visible: false,
        );
        if (_unavailableNodes.contains(nodeId)) _scheduleConnectionRetry();
      } finally {
        _repairingSubscriptions.remove(nodeId);
      }
    });
  }

  void _startSharedStateWatchdog() {
    if (!_foreground || _sharedStateTimer != null) return;
    // Reports remain the primary path. Reconcile controls only while foreground
    // to cover a silent report gap; never replay writes or poll battery sensors.
    _sharedStateTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_foreground || _loading) return;
      for (final device in List<DirectMatterDevice>.of(_devices)) {
        if (device.onOffEndpoints.isNotEmpty &&
            !_unavailableNodes.contains(device.nodeId)) {
          unawaited(_reconcileControls(device));
        }
      }
    });
  }

  Future<void> _readSyncedOnOff(int nodeId, int endpoint) async {
    final key = _stateKey(nodeId, endpoint);
    final revision = _stateRevisions[key];
    final value = await widget.controller
        .readOnOff(nodeId: nodeId, endpoint: endpoint)
        .timeout(_readTimeout);
    if (!_canUpdate(nodeId) || _stateRevisions[key] != revision) return;
    if (_states[key] != value) _updateState(() => _states[key] = value);
  }

  Future<void> _reconcileControls(DirectMatterDevice device) async {
    final nodeId = device.nodeId;
    if (!_canUpdate(nodeId) ||
        _refreshingNodes.contains(nodeId) ||
        _repairingSubscriptions.contains(nodeId) ||
        !_reconcilingNodes.add(nodeId))
      return;
    try {
      for (final endpoint in device.onOffEndpoints) {
        if (!_foreground || !_canUpdate(nodeId)) return;
        if (!_busy.contains(_stateKey(nodeId, endpoint)))
          await _readSyncedOnOff(nodeId, endpoint);
      }
      final controller = widget.controller;
      if (_foreground &&
          _canUpdate(nodeId) &&
          device.levelEndpoints.isNotEmpty &&
          controller is LevelControlController &&
          !_readingCapabilities.contains(nodeId)) {
        final revisions = Map<String, int>.of(_levelRevisions);
        final levels = await (controller as LevelControlController)
            .readLevels(nodeId)
            .timeout(_readTimeout);
        if (!_canUpdate(nodeId)) return;
        _updateState(() {
          for (final endpoint in device.levelEndpoints) {
            final key = _stateKey(nodeId, endpoint);
            if (_levelRevisions[key] != revisions[key] || _busy.contains(key))
              continue;
            if (levels[endpoint] == null) {
              _levels.remove(key);
            } else {
              _levels[key] = levels[endpoint]!;
            }
          }
        });
      }
      if (_foreground &&
          _canUpdate(nodeId) &&
          device.colorCapabilities.isNotEmpty) {
        await _refreshColors(nodeId);
      }
    } catch (_) {
      // A failed watchdog read should repair reports and confirm reachability,
      // rather than display an invented Off value.
      _scheduleSubscriptionRepair(nodeId);
    } finally {
      _reconcilingNodes.remove(nodeId);
    }
  }

  Future<void> _refreshAllStates() {
    if (!_controllerReady || !mounted) return Future<void>.value();
    final existing = _allRefreshTask;
    if (existing != null) return existing;
    final task = _performRefreshAll();
    _allRefreshTask = task;
    return task.whenComplete(() {
      if (identical(_allRefreshTask, task)) _allRefreshTask = null;
    });
  }

  Future<void> _performRefreshAll() async {
    await Future.wait(
      List<DirectMatterDevice>.of(_devices)
          .map((device) => _refreshDevice(device)),
    );
    if (!mounted) return;
    _updateState(() => _lastCheck = DateTime.now());
    if (_unavailableNodes.isEmpty) {
      _connectionRetryTimer?.cancel();
      _connectionRetryTimer = null;
      _connectionRetryAttempt = 0;
    } else {
      _scheduleConnectionRetry();
    }
  }

  Future<void> _refreshDevice(
    DirectMatterDevice device, {
    bool visible = true,
  }) {
    if (!_controllerReady || !_canUpdate(device.nodeId))
      return Future<void>.value();
    final existing = _deviceRefreshTasks[device.nodeId];
    if (existing != null) {
      if (visible && !_visibleRefreshingNodes.contains(device.nodeId)) {
        _updateState(() => _visibleRefreshingNodes.add(device.nodeId));
      }
      return existing;
    }
    if (visible) _updateState(() => _visibleRefreshingNodes.add(device.nodeId));
    final task = _performRefreshDevice(device);
    _deviceRefreshTasks[device.nodeId] = task;
    return task.whenComplete(() {
      if (identical(_deviceRefreshTasks[device.nodeId], task)) {
        _deviceRefreshTasks.remove(device.nodeId);
        if (mounted)
          _updateState(() => _visibleRefreshingNodes.remove(device.nodeId));
      }
    });
  }

  Future<void> _performRefreshDevice(DirectMatterDevice device) async {
    _updateState(() => _refreshingNodes.add(device.nodeId));
    try {
      // Known endpoints are read before discovery so a discovery failure never
      // hides values that were already confirmed.
      for (final endpoint in device.onOffEndpoints) {
        await _readSyncedOnOff(device.nodeId, endpoint);
        if (!_canUpdate(device.nodeId)) return;
      }
      if (!_canUpdate(device.nodeId)) return;
      final discovered = await widget.controller
          .discoverOnOffEndpoints(device.nodeId)
          .timeout(_readTimeout);
      if (!_canUpdate(device.nodeId)) return;
      if (discovered.isNotEmpty &&
          !_sameEndpoints(discovered, device.onOffEndpoints)) {
        final index = _devices.indexWhere(
          (item) => item.nodeId == device.nodeId,
        );
        if (index < 0) return;
        _updateState(() {
          final updated = List<DirectMatterDevice>.of(_devices);
          updated[index] = updated[index].copyWith(onOffEndpoints: discovered);
          _devices = updated;
        });
        try {
          await widget.deviceStore.save(_devices[index]);
        } catch (error) {
          if (_canUpdate(device.nodeId)) {
            _updateState(() {
              _deviceErrors[device.nodeId] =
                  'Could not save discovered channels: $error';
            });
          }
        }
        for (final endpoint in discovered.where(
          (e) => !device.onOffEndpoints.contains(e),
        )) {
          await _readSyncedOnOff(device.nodeId, endpoint);
          if (!_canUpdate(device.nodeId)) return;
        }
      }
      if (_canUpdate(device.nodeId)) {
        _updateState(() {
          _unavailableNodes.remove(device.nodeId);
          if (!(_deviceErrors[device.nodeId]?.startsWith(
                'Could not save discovered channels',
              ) ??
              false)) {
            _deviceErrors.remove(device.nodeId);
          }
        });
        await _refreshOptionalControls(device.nodeId);
      }
    } catch (error) {
      if (_canUpdate(device.nodeId)) {
        _updateState(() {
          _unavailableNodes.add(device.nodeId);
          _deviceErrors[device.nodeId] =
              'Could not refresh ${device.name}: $error';
        });
        if (device.onOffEndpoints.isEmpty) await _refreshSensors(device.nodeId);
      }
    } finally {
      if (mounted)
        _updateState(() => _refreshingNodes.remove(device.nodeId));
      else {
        _refreshingNodes.remove(device.nodeId);
      }
    }
  }

  void _markSensorsStale(DirectMatterDevice device) {
    for (final entry in device.sensorCapabilities.entries) {
      _sensorObservations
          .putIfAbsent(
            _stateKey(device.nodeId, entry.key),
            SensorObservation.new,
          )
          .markStale(entry.value);
    }
  }

  Future<void> _refreshSensors(int nodeId) async {
    final controller = widget.controller;
    if (controller is! SensorMeasurementController ||
        !_canUpdate(nodeId) ||
        !_readingSensors.add(nodeId))
      return;
    final lifetime = _sensorLifetimes.putIfAbsent(nodeId, Object.new);
    bool active() =>
        _canUpdate(nodeId) && identical(_sensorLifetimes[nodeId], lifetime);
    final versions = <String, Map<SensorMetric, int>>{
      for (final entry in _sensorObservations.entries)
        if (entry.key.startsWith('$nodeId:'))
          entry.key: entry.value.readVersion(),
    };
    try {
      final readings = await (controller as SensorMeasurementController)
          .readSensorMeasurements(nodeId)
          .timeout(_readTimeout);
      if (!active()) return;
      final current = _devices.firstWhere((device) => device.nodeId == nodeId);
      final updated = current.copyWith(
        sensorCapabilities: readings.map(
          (endpoint, reading) => MapEntry(endpoint, reading.supported),
        ),
      );
      _updateState(() {
        _devices = _devices
            .map((device) => device.nodeId == nodeId ? updated : device)
            .toList();
        _sensorObservations.removeWhere(
          (key, _) =>
              key.startsWith('$nodeId:') &&
              !readings.containsKey(int.parse(key.split(':').last)),
        );
        for (final entry in readings.entries) {
          final key = _stateKey(nodeId, entry.key);
          _sensorObservations
              .putIfAbsent(key, SensorObservation.new)
              .read(
                entry.value,
                versions[key] ?? const <SensorMetric, int>{},
                DateTime.now(),
              );
        }
        if (current.onOffEndpoints.isEmpty && readings.isNotEmpty) {
          _unavailableNodes.remove(nodeId);
          _deviceErrors.remove(nodeId);
        }
      });
      if (readings.isNotEmpty) {
        _sensorFreshnessTimer ??= Timer.periodic(const Duration(seconds: 15), (
          _,
        ) {
          if (mounted && _sensorObservations.isNotEmpty) _updateState(() {});
        });
      }
      if (!_editingMetadata) {
        _updateState(() => _editingMetadata = true);
        try {
          await widget.deviceStore.save(updated);
        } catch (_) {
          /* A metadata save failure must not discard a live sensor read. */
        } finally {
          if (mounted) _updateState(() => _editingMetadata = false);
        }
      }
    } catch (_) {
      if (active())
        _updateState(() {
          final device = _devices.firstWhere((item) => item.nodeId == nodeId);
          _markSensorsStale(device);
          if (device.onOffEndpoints.isEmpty &&
              device.sensorCapabilities.isNotEmpty) {
            _unavailableNodes.add(nodeId);
            _deviceErrors[nodeId] = 'Sensor read failed';
          }
        });
    } finally {
      if (identical(_sensorLifetimes[nodeId], lifetime))
        _readingSensors.remove(nodeId);
    }
  }

  Future<void> _refreshOptionalControls(int nodeId) async {
    await _refreshSensors(nodeId);
    if (!_canUpdate(nodeId)) return;
    await _refreshColors(nodeId);
    if (_canUpdate(nodeId)) await _refreshDeviceCapabilities(nodeId);
  }

  Future<void> _refreshColors(int nodeId) async {
    final controller = widget.controller;
    if (controller is! ColorControlController ||
        !_canUpdate(nodeId) ||
        !_readingColors.add(nodeId))
      return;
    final lifetime = _colorLifetimes.putIfAbsent(nodeId, Object.new);
    final revisions = Map<String, int>.of(_colorRevisions);
    bool active() =>
        _canUpdate(nodeId) && identical(_colorLifetimes[nodeId], lifetime);
    try {
      final values = await (controller as ColorControlController)
          .readColors(nodeId)
          .timeout(_readTimeout);
      if (!active()) return;
      final current = _devices.firstWhere((item) => item.nodeId == nodeId);
      final capabilitiesChanged =
          current.colorCapabilities.length != values.length ||
          values.entries.any(
            (entry) =>
                current.colorCapabilities[entry.key] !=
                entry.value.capabilities,
          );
      final updated = current.copyWith(
        colorCapabilities: values.map(
          (endpoint, color) => MapEntry(endpoint, color.capabilities),
        ),
      );
      _updateState(() {
        _devices = _devices
            .map((item) => item.nodeId == nodeId ? updated : item)
            .toList();
        _colors.removeWhere(
          (key, _) =>
              key.startsWith('$nodeId:') &&
              !values.containsKey(int.parse(key.split(':').last)),
        );
        for (final entry in values.entries) {
          final key = _stateKey(nodeId, entry.key);
          if (_colorRevisions[key] == revisions[key])
            _colors[key] = entry.value;
          _staleColors.remove(key);
        }
      });
      if (capabilitiesChanged && !_editingMetadata) {
        _updateState(() => _editingMetadata = true);
        try {
          await widget.deviceStore.save(updated);
        } catch (_) {
          /* Keep a successfully read color usable; retry metadata later. */
        } finally {
          if (mounted) _updateState(() => _editingMetadata = false);
        }
      }
    } catch (_) {
      if (active())
        _updateState(() {
          final device = _devices.firstWhere((item) => item.nodeId == nodeId);
          _staleColors.addAll(
            device.colorCapabilities.keys.map((e) => _stateKey(nodeId, e)),
          );
        });
    } finally {
      if (identical(_colorLifetimes[nodeId], lifetime))
        _readingColors.remove(nodeId);
    }
  }

  Future<void> _setColor(
    DirectMatterDevice device,
    int endpoint,
    HSVColor color,
  ) async {
    final controller = widget.controller;
    final key = _stateKey(device.nodeId, endpoint);
    final state = _colors[key];
    if (!_controllerReady ||
        controller is! ColorControlController ||
        state == null ||
        !state.supportsColor ||
        !_canUpdate(device.nodeId) ||
        _unavailableNodes.contains(device.nodeId) ||
        _staleColors.contains(key))
      return;
    if (_colorWrites.contains(key)) {
      _queuedColors[key] = color;
      return;
    }
    if (!_busy.add(key)) return;
    _colorWrites.add(key);
    final lifetime = _colorLifetimes.putIfAbsent(device.nodeId, Object.new);
    bool active() =>
        _canUpdate(device.nodeId) &&
        identical(_colorLifetimes[device.nodeId], lifetime);
    _updateState(() => _colorRevisions[key] = (_colorRevisions[key] ?? 0) + 1);
    try {
      final xy = hsvToXy(color);
      final colorController = controller as ColorControlController;
      await colorController
          .setColor(
            nodeId: device.nodeId,
            endpoint: endpoint,
            mode: state.supportsHueSaturation ? 'hs' : 'xy',
            first: state.supportsHueSaturation
                ? (color.hue % 360 / 360 * 254).round()
                : xy.x,
            second: state.supportsHueSaturation
                ? (color.saturation * 254).round()
                : xy.y,
          )
          .timeout(_readTimeout);
      if (!active()) return;
      final revision = _colorRevisions[key];
      final confirmation = await colorController
          .readColors(device.nodeId)
          .timeout(_readTimeout);
      if (!active()) return;
      final confirmed = confirmation[endpoint];
      if (confirmed == null || confirmed.hsv == null)
        throw StateError('color not confirmed');
      _updateState(() {
        if (_colorRevisions[key] == revision) _colors[key] = confirmed;
        _colorRevisions[key] = (_colorRevisions[key] ?? 0) + 1;
        _staleColors.remove(key);
        _deviceErrors.remove(device.nodeId);
      });
    } catch (_) {
      if (active())
        _updateState(() {
          _staleColors.add(key);
          _deviceErrors[device.nodeId] = 'Color command failed';
        });
    } finally {
      _colorWrites.remove(key);
      final next = _queuedColors.remove(key);
      if (active()) {
        _updateState(() => _busy.remove(key));
        // No queued write is replayed after failure, removal or loss of color state.
        if (next != null && !_staleColors.contains(key))
          await _setColor(device, endpoint, next);
      }
    }
  }

  Future<void> _renameChannel(DirectMatterDevice device, int endpoint) async {
    if (_editingMetadata ||
        !_canUpdate(device.nodeId) ||
        _removingNodes.isNotEmpty)
      return;
    final index = device.onOffEndpoints.indexOf(endpoint);
    _updateState(() => _editingMetadata = true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RenameDeviceDialog(
          title: 'تغییر نام خروجی',
          emptyMessage: 'نام خروجی را وارد کنید.',
          initialName: device.channelName(endpoint, index < 0 ? 0 : index),
          onSave: (name) async {
            if (!_canUpdate(device.nodeId)) throw StateError('device removed');
            final current = _devices.firstWhere(
              (item) => item.nodeId == device.nodeId,
            );
            final updated = current.copyWith(
              channelNames: <int, String>{
                ...current.channelNames,
                endpoint: name,
              },
            );
            await widget.deviceStore.save(updated);
            if (!_canUpdate(device.nodeId)) return;
            _updateState(
              () => _devices = _devices
                  .map((item) => item.nodeId == device.nodeId ? updated : item)
                  .toList(),
            );
          },
        ),
      );
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _refreshDeviceCapabilities(int nodeId) async {
    final controller = widget.controller;
    if (!_readingCapabilities.add(nodeId)) return;
    try {
      final levelRevisions = Map<String, int>.of(_levelRevisions);
      Map<int, List<int>>? types;
      Map<int, int?>? levels;
      Map<int, DirectElectricalMeasurement>? measurements;
      if (controller is DeviceTypeReader) {
        try {
          types = await (controller as DeviceTypeReader)
              .readDeviceTypes(nodeId)
              .timeout(_readTimeout);
        } catch (_) {
          // Type labels are optional and do not gate controls.
        }
      }
      if (controller is LevelControlController) {
        try {
          levels = await (controller as LevelControlController)
              .readLevels(nodeId)
              .timeout(_readTimeout);
        } catch (_) {
          // Preserve cached capability and existing state on an optional read failure.
        }
      }
      if (controller is ElectricalMeasurementController) {
        try {
          measurements = await (controller as ElectricalMeasurementController)
              .readElectricalMeasurements(nodeId)
              .timeout(_readTimeout);
        } catch (_) {
          if (_canUpdate(nodeId)) {
            _updateState(() {
              final device = _devices.firstWhere(
                (item) => item.nodeId == nodeId,
              );
              for (final entry in device.measurementCapabilities.entries) {
                _staleElectricalMetrics[_stateKey(nodeId, entry.key)] =
                    Set<ElectricalMetric>.of(entry.value);
              }
            });
          }
        }
      }
      if ((types == null || types.isEmpty) &&
          levels == null &&
          measurements == null) {
        return;
      }
      if (!_canUpdate(nodeId) || _editingMetadata) return;
      // Product metadata failures must never disable a working OnOff control.
      _updateState(() => _editingMetadata = true);
      try {
        final current = _devices.firstWhere(
          (device) => device.nodeId == nodeId,
        );
        final updated = current.copyWith(
          deviceTypes: types == null || types.isEmpty ? null : types,
          levelEndpoints: levels?.keys.toList(growable: false),
          measurementCapabilities: measurements?.map(
            (endpoint, value) => MapEntry(endpoint, value.supported),
          ),
        );
        await widget.deviceStore.save(updated);
        if (!_canUpdate(nodeId)) return;
        _updateState(() {
          _devices = _devices
              .map((device) => device.nodeId == nodeId ? updated : device)
              .toList();
          if (levels != null) {
            for (final entry in levels.entries) {
              final key = _stateKey(nodeId, entry.key);
              if (_levelRevisions[key] != levelRevisions[key]) continue;
              if (entry.value == null) {
                _levels.remove(key);
              } else {
                _levels[key] = entry.value!;
              }
            }
          }
          if (measurements != null) {
            _electricalMeasurements.removeWhere(
              (key, _) => key.startsWith('$nodeId:'),
            );
            for (final entry in measurements.entries) {
              _electricalMeasurements[_stateKey(nodeId, entry.key)] =
                  entry.value;
            }
            _staleElectricalMetrics.removeWhere(
              (key, _) => key.startsWith('$nodeId:'),
            );
          }
        });
      } finally {
        if (mounted) _updateState(() => _editingMetadata = false);
      }
    } catch (_) {
      // Preserve previously read metadata; the next successful refresh retries.
    } finally {
      _readingCapabilities.remove(nodeId);
    }
  }

  Future<void> _retryConnections() async {
    if (!_controllerReady) {
      await _initialize();
      if (_controllerReady) await _refreshAllStates();
      return;
    }
    await _recoverConnections(visible: true);
  }

  void _scheduleConnectionRetry() {
    if (!mounted ||
        !_foreground ||
        _unavailableNodes.isEmpty ||
        _connectionRetryTimer?.isActive == true ||
        _retrying)
      return;
    const delays = <Duration>[
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 30),
    ];
    final index = _connectionRetryAttempt < delays.length
        ? _connectionRetryAttempt
        : delays.length - 1;
    final delay = delays[index];
    _connectionRetryAttempt++;
    _connectionRetryTimer = Timer(
      delay,
      () => unawaited(_recoverConnections()),
    );
  }

  Future<void> _recoverConnections({bool visible = false}) async {
    if (!mounted || !_foreground || !_controllerReady || _retrying) return;
    _connectionRetryTimer?.cancel();
    _connectionRetryTimer = null;
    _updateState(() => _retrying = true);
    try {
      final controller = widget.controller;
      if (controller is ConnectionRecoveryController) {
        for (final nodeId in List<int>.of(_unavailableNodes)) {
          try {
            await (controller as ConnectionRecoveryController)
                .resetConnection(nodeId)
                .timeout(const Duration(seconds: 5));
          } catch (_) {
            // A normal read below remains the authoritative recovery check.
          }
        }
      }
      if (mounted) _updateState(() => _error = null);
      final failed = Set<int>.of(_unavailableNodes);
      await Future.wait([
        for (final device in List<DirectMatterDevice>.of(_devices))
          if (failed.contains(device.nodeId))
            _refreshDevice(device, visible: visible),
      ]);
    } finally {
      if (mounted) {
        _updateState(() => _retrying = false);
        if (_unavailableNodes.isNotEmpty) _scheduleConnectionRetry();
      }
    }
  }

  bool _sameEndpoints(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  Future<void> _addDevice() async {
    if (_editingMetadata || !_controllerReady) return;
    final device = await Navigator.of(context).push<DirectMatterDevice>(
      MaterialPageRoute<DirectMatterDevice>(
        builder: (_) => DirectMatterAddDeviceScreen(
          controller: widget.controller,
          deviceStore: widget.deviceStore,
        ),
      ),
    );
    if (device == null || !mounted) return;
    _updateState(() {
      _devices = <DirectMatterDevice>[
        ..._devices.where((item) => item.nodeId != device.nodeId),
        device,
      ];
      _selectedRoom = null;
      _unavailableNodes.remove(device.nodeId);
      _deviceErrors.remove(device.nodeId);
    });
    await _refreshAllStates();
  }

  Future<bool> _executeSceneAction(SceneAction action) async {
    final key = _stateKey(action.nodeId, action.endpoint);
    if (!_controllerReady ||
        !_canUpdate(action.nodeId) ||
        _busy.contains(key) ||
        !_devices.any(
          (d) =>
              d.nodeId == action.nodeId &&
              d.onOffEndpoints.contains(action.endpoint),
        )) {
      throw StateError('output unavailable');
    }
    _updateState(() => _busy.add(key));
    try {
      final device = _devices.firstWhere((d) => d.nodeId == action.nodeId);
      final confirmed = await executeSceneLighting(
        action: action,
        device: device,
        controller: widget.controller,
        active: () => _canUpdate(action.nodeId),
      );
      return confirmed;
    } finally {
      if (mounted) {
        _updateState(() => _busy.remove(key));
      }
    }
  }

  void _openScenes() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ManualSceneScreen(
          store: _sceneStore,
          devices: () => _devices
              .where((d) => !_removingNodes.contains(d.nodeId))
              .toList(),
          execute: _executeSceneAction,
          runner: _sceneRunner,
          roomName: _roomNameForDevice,
        ),
      ),
    );
    if (mounted) unawaited(_refreshAllStates());
  }

  void _openAutomations() async {
    _automationScreenOpen = true;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SceneAutomationScreen(
          store: _automationStore,
          sceneStore: _sceneStore,
        ),
      ),
    );
    _automationScreenOpen = false;
    if (mounted) unawaited(_checkAutomations());
  }

  Future<void> _checkAutomations() async {
    if (!mounted ||
        !_foreground ||
        _loading ||
        !_controllerReady ||
        _checkingAutomations ||
        _automationScreenOpen ||
        _sceneRunner.running)
      return;
    _checkingAutomations = true;
    try {
      final now = widget.clock();
      var claims = <AutomationClaim>[];
      await _automationStore.mutate((current) {
        claims = claimDueAutomations(current, now);
        if (claims.isEmpty) return current;
        final claimed = <String, SceneAutomation>{
          for (final claim in claims) claim.automation.id: claim.automation,
        };
        return current.map((item) => claimed[item.id] ?? item).toList();
      });
      if (claims.isEmpty || !mounted) return;
      final scenes = await _sceneStore.load();
      for (final claim in claims.where((item) => item.shouldRun)) {
        if (!mounted || _sceneRunner.running) break;
        final matches = scenes.where(
          (scene) => scene.id == claim.automation.sceneId,
        );
        if (matches.isEmpty) continue;
        final scene = matches.first;
        final results = await _sceneRunner.run(
          scene,
          available: (action) =>
              _devices.any((device) => sceneActionSupported(action, device)),
          execute: _executeSceneAction,
        );
        if (!mounted) return;
        final confirmed = results.values.every(
          (status) => status == SceneActionStatus.confirmed,
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: AppText(
              confirmed
                  ? 'زمان‌بندی «${scene.name}» اجرا و تایید شد.'
                  : 'زمان‌بندی «${scene.name}» کامل تایید نشد. وضعیت خروجی‌ها را بررسی کنید.',
            ),
          ),
        );
      }
    } catch (_) {
      // A storage/read failure must never execute an unclaimed automation.
    } finally {
      _checkingAutomations = false;
    }
  }

  Future<void> _setOnOff(
    DirectMatterDevice device,
    int endpoint,
    bool value,
  ) async {
    final key = _stateKey(device.nodeId, endpoint);
    if (!_controllerReady || _busy.contains(key) || !_canUpdate(device.nodeId))
      return;
    _updateState(() {
      _busy.add(key);
      _stateRevisions[key] = (_stateRevisions[key] ?? 0) + 1;
      _deviceErrors.remove(device.nodeId);
    });
    try {
      await widget.controller
          .setOnOff(nodeId: device.nodeId, endpoint: endpoint, value: value)
          .timeout(_readTimeout);
      await _readSyncedOnOff(device.nodeId, endpoint);
      if (_canUpdate(device.nodeId)) {
        _updateState(() {
          _unavailableNodes.remove(device.nodeId);
          _deviceErrors.remove(device.nodeId);
        });
      }
    } catch (error) {
      if (mounted) {
        _updateState(() {
          _unavailableNodes.add(device.nodeId);
          _deviceErrors[device.nodeId] = 'Command failed: $error';
        });
        _scheduleConnectionRetry();
      }
    } finally {
      if (mounted) {
        _updateState(() => _busy.remove(key));
      }
    }
  }

  Future<void> _setLevel(
    DirectMatterDevice device,
    int endpoint,
    int level,
  ) async {
    final controller = widget.controller;
    final key = _stateKey(device.nodeId, endpoint);
    if (!_controllerReady ||
        controller is! LevelControlController ||
        _busy.contains(key) ||
        !_canUpdate(device.nodeId))
      return;
    final levelController = controller as LevelControlController;
    final requested = level.clamp(1, 254);
    _updateState(() {
      _busy.add(key);
      _levelRevisions[key] = (_levelRevisions[key] ?? 0) + 1;
      _stateRevisions[key] = (_stateRevisions[key] ?? 0) + 1;
      _deviceErrors.remove(device.nodeId);
    });
    try {
      await levelController
          .setLevel(nodeId: device.nodeId, endpoint: endpoint, level: requested)
          .timeout(_readTimeout);
      final levelRevision = _levelRevisions[key];
      final levels = await levelController
          .readLevels(device.nodeId)
          .timeout(_readTimeout);
      final confirmed = levels[endpoint];
      if (confirmed == null) {
        throw const FormatException('LevelControl state was not returned');
      }
      await _readSyncedOnOff(device.nodeId, endpoint);
      if (_canUpdate(device.nodeId)) {
        _updateState(() {
          if (_levelRevisions[key] == levelRevision) _levels[key] = confirmed;
          _unavailableNodes.remove(device.nodeId);
          _deviceErrors.remove(device.nodeId);
        });
      }
    } catch (error) {
      if (_canUpdate(device.nodeId)) {
        _updateState(() {
          _deviceErrors[device.nodeId] = 'Level command failed: $error';
        });
      }
    } finally {
      if (mounted) _updateState(() => _busy.remove(key));
    }
  }

  Future<void> _manageChannels(DirectMatterDevice device) async {
    if (_editingMetadata ||
        _removingNodes.isNotEmpty ||
        !_canUpdate(device.nodeId))
      return;
    _updateState(() => _editingMetadata = true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ChannelNamesDialog(
          device: device,
          onTest: (endpoint) async {
            final state = _states[_stateKey(device.nodeId, endpoint)];
            if (state == null) return;
            await _setOnOff(device, endpoint, !state);
          },
          canTest: (endpoint) =>
              !_unavailableNodes.contains(device.nodeId) &&
              _states[_stateKey(device.nodeId, endpoint)] != null &&
              !_busy.contains(_stateKey(device.nodeId, endpoint)),
          onSave: (names) async {
            final index = _devices.indexWhere(
              (item) => item.nodeId == device.nodeId,
            );
            if (index < 0) return;
            final updated = _devices[index].copyWith(channelNames: names);
            await widget.deviceStore.save(updated);
            if (!mounted) return;
            _updateState(() {
              final devices = List<DirectMatterDevice>.of(_devices);
              devices[index] = updated;
              _devices = devices;
            });
          },
        ),
      );
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _renameDevice(DirectMatterDevice device) async {
    if (_editingMetadata ||
        _removingNodes.isNotEmpty ||
        !_canUpdate(device.nodeId))
      return;
    _updateState(() => _editingMetadata = true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RenameDeviceDialog(
          initialName: device.name,
          onSave: (name) async {
            final current = _devices.firstWhere(
              (item) => item.nodeId == device.nodeId,
            );
            await widget.deviceStore.save(current.copyWith(name: name));
            if (!mounted) return;
            _updateState(() {
              _devices = _devices
                  .map(
                    (item) => item.nodeId == device.nodeId
                        ? item.copyWith(name: name)
                        : item,
                  )
                  .toList(growable: false);
            });
          },
        ),
      );
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  void _showMetadataError() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: AppText('تغییرات ذخیره نشد. دوباره تلاش کنید.')),
    );
  }

  Future<void> _renameHome() async {
    if (_editingMetadata) return;
    _updateState(() => _editingMetadata = true);
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (_) => _HomeNameDialog(initialName: _homeProfile.name),
      );
      if (name == null || !mounted) return;
      final next = _homeProfile.rename(name);
      await widget.homeStore.save(next);
      if (mounted) _updateState(() => _homeProfile = next);
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _moveRoom(ManisaRoom room, int offset) async {
    if (_editingMetadata) return;
    final next = _roomCatalog.moveRoom(room.id, offset);
    if (identical(next, _roomCatalog)) return;
    _updateState(() => _editingMetadata = true);
    try {
      await widget.roomStore.save(next);
      if (mounted)
        _updateState(() {
          _roomCatalog = next;
          if (_selectedRoom != null &&
              _selectedRoom != 'unassigned' &&
              !next.rooms.any((room) => room.id == _selectedRoom))
            _selectedRoom = null;
        });
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<ManisaRoom?> _createRoom() async {
    if (_editingMetadata) return null;
    _updateState(() => _editingMetadata = true);
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (_) => _RoomNameDialog(
          title: 'اتاق جدید',
          actionLabel: 'ساخت اتاق',
          reservedNames: _roomCatalog.rooms.map((room) => room.name).toSet(),
        ),
      );
      if (name == null || !mounted) return null;
      final room = ManisaRoom(
        id: 'room-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
        name: name,
      );
      final next = _roomCatalog.addRoom(room);
      await widget.roomStore.save(next);
      if (!mounted) return null;
      _updateState(() {
        _roomCatalog = next;
        _selectedRoom = null;
      });
      return room;
    } catch (_) {
      _showMetadataError();
      return null;
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _renameRoom(ManisaRoom room) async {
    if (_editingMetadata) return;
    _updateState(() => _editingMetadata = true);
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (_) => _RoomNameDialog(
          title: 'تغییر نام اتاق',
          actionLabel: 'ذخیره',
          initialName: room.name,
          reservedNames: _roomCatalog.rooms
              .where((item) => item.id != room.id)
              .map((item) => item.name)
              .toSet(),
        ),
      );
      if (name == null || !mounted) return;
      final next = _roomCatalog.renameRoom(room.id, name);
      await widget.roomStore.save(next);
      if (mounted)
        _updateState(() {
          _roomCatalog = next;
          if (_selectedRoom != null &&
              _selectedRoom != 'unassigned' &&
              !next.rooms.any((room) => room.id == _selectedRoom))
            _selectedRoom = null;
        });
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _deleteRoom(ManisaRoom room) async {
    if (_editingMetadata) return;
    final assignedCount = _devices
        .where(
          (device) => _roomCatalog.roomIdForDevice(device.nodeId) == room.id,
        )
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const AppText('حذف اتاق؟'),
        content: AppText(
          assignedCount == 0
              ? 'اتاق «${room.name}» حذف شود؟'
              : 'اتاق «${room.name}» حذف شود؟ ${toPersianDigits(assignedCount)} دستگاه به بخش «بدون اتاق» منتقل می‌شود.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const AppText('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const AppText('حذف اتاق'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _updateState(() => _editingMetadata = true);
    try {
      final next = _roomCatalog.removeRoom(room.id);
      await widget.roomStore.save(next);
      if (mounted)
        _updateState(() {
          _roomCatalog = next;
          if (!_hasRoomChoice || _selectedRoom == room.id) _selectedRoom = null;
        });
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _assignRoom(DirectMatterDevice device) async {
    if (_editingMetadata) return;
    String? roomId;
    if (_roomCatalog.rooms.isEmpty) {
      final created = await _createRoom();
      if (created == null) return;
      roomId = created.id;
    } else {
      const unassigned = '__unassigned__';
      final current = _roomCatalog.roomIdForDevice(device.nodeId);
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: AppText('اتاق «${device.name}»'),
          children: <Widget>[
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(unassigned),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.home_outlined),
                title: const AppText('بدون اتاق'),
                trailing: current == null ? const Icon(Icons.check) : null,
              ),
            ),
            for (final room in _roomCatalog.rooms)
              SimpleDialogOption(
                onPressed: () => Navigator.of(context).pop(room.id),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.meeting_room_outlined),
                  title: Text(room.name),
                  trailing: current == room.id ? const Icon(Icons.check) : null,
                ),
              ),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      roomId = selected == unassigned ? null : selected;
    }
    _updateState(() => _editingMetadata = true);
    try {
      final next = _roomCatalog.assignDevice(device.nodeId, roomId);
      await widget.roomStore.save(next);
      if (mounted)
        _updateState(() {
          _roomCatalog = next;
          if (_selectedRoom != null)
            _selectedRoom = _hasRoomChoice ? roomId : null;
        });
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _toggleFavorite(DirectMatterDevice device, int endpoint) async {
    if (_editingMetadata || !_canUpdate(device.nodeId)) return;
    _updateState(() => _editingMetadata = true);
    try {
      final next = _favorites.toggle(device.nodeId, endpoint);
      await widget.favoriteStore.save(next);
      if (mounted) _updateState(() => _favorites = next);
    } catch (_) {
      _showMetadataError();
    } finally {
      if (mounted) _updateState(() => _editingMetadata = false);
    }
  }

  Future<void> _removeDevice(
    DirectMatterDevice device, {
    bool localOnly = false,
  }) async {
    if (_editingMetadata) return;
    if (_removingNodes.contains(device.nodeId)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: AppText(
          localOnly ? 'حذف فقط از این گوشی؟' : 'این دستگاه از مانیسا حذف شود؟',
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(device.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            AppText(
              localOnly
                  ? 'دستگاه فقط از فهرست این گوشی حذف می‌شود. برای اتصال دوباره ممکن است بازنشانی کارخانه لازم باشد.'
                  : 'برای افزودن دوباره دستگاه، آن را در حالت اتصال قرار دهید.',
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const AppText('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: AppText(localOnly ? 'حذف از این گوشی' : 'حذف دستگاه'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _removingNodes.contains(device.nodeId))
      return;
    _updateState(() {
      _removingNodes.add(device.nodeId);
      _deviceErrors.remove(device.nodeId);
      for (final endpoint in device.onOffEndpoints) {
        _busy.add(_stateKey(device.nodeId, endpoint));
      }
    });
    try {
      // Remote removal is the default; local forgetting requires its own confirmation.
      if (!localOnly && !_fabricRemovedNodes.contains(device.nodeId)) {
        await widget.controller
            .removeDevice(device.nodeId)
            .timeout(
              const Duration(seconds: 35),
              onTimeout: () => throw TimeoutException(
                'Removal not confirmed; device kept in the list',
              ),
            );
        _fabricRemovedNodes.add(device.nodeId);
      }
      final nextRoomCatalog = _roomCatalog.assignDevice(device.nodeId, null);
      await widget.deviceStore.remove(device.nodeId).timeout(_readTimeout);
      final updates = _firmwareUpdates;
      if (updates != null) {
        unawaited(updates.remove(device.nodeId).catchError((Object _) {}));
        unawaited(_firmwareMethod('clearFirmwareNotification', device.nodeId));
      }
      if (localOnly && widget.controller is LocalDeviceForgetter) {
        try {
          await (widget.controller as LocalDeviceForgetter)
              .forgetDeviceLocally(device.nodeId)
              .timeout(_readTimeout);
        } catch (_) {
          /* Local list removal remains valid; no remote success claimed. */
        }
      }
      try {
        await widget.roomStore.save(nextRoomCatalog).timeout(_readTimeout);
      } catch (_) {
        /* Stale room membership is filtered on reload. */
      }
      final nextFavorites = _favorites.removeDevice(device.nodeId);
      try {
        await widget.favoriteStore.save(nextFavorites);
      } catch (_) {
        // A stale favorite is filtered on the next load and must not turn a
        // confirmed Matter removal into a false failure.
      }
      if (mounted) {
        _updateState(() {
          _roomCatalog = nextRoomCatalog;
          _favorites = nextFavorites;
          _devices = _devices
              .where((item) => item.nodeId != device.nodeId)
              .toList(growable: false);
          _unavailableNodes.remove(device.nodeId);
          _fabricRemovedNodes.remove(device.nodeId);
          _sensorLifetimes.remove(device.nodeId);
          _readingSensors.remove(device.nodeId);
          _sensorObservations.removeWhere(
            (key, _) => key.startsWith('${device.nodeId}:'),
          );
          if (!_hasRoomChoice ||
              (_selectedRoom == 'unassigned' && !_hasUnassignedDevices)) {
            _selectedRoom = null;
          }
          if (_sensorObservations.isEmpty) {
            _sensorFreshnessTimer?.cancel();
            _sensorFreshnessTimer = null;
          }
          _colorLifetimes.remove(device.nodeId);
          _readingColors.remove(device.nodeId);
          _colors.removeWhere((key, _) => key.startsWith('${device.nodeId}:'));
          _colorRevisions.removeWhere(
            (key, _) => key.startsWith('${device.nodeId}:'),
          );
          _staleColors.removeWhere(
            (key) => key.startsWith('${device.nodeId}:'),
          );
          _deviceErrors.remove(device.nodeId);
          for (final endpoint in device.onOffEndpoints) {
            _states.remove(_stateKey(device.nodeId, endpoint));
          }
          _electricalMeasurements.removeWhere(
            (key, _) => key.startsWith('${device.nodeId}:'),
          );
          _staleElectricalMetrics.removeWhere(
            (key, _) => key.startsWith('${device.nodeId}:'),
          );
        });
      }
    } catch (error) {
      if (mounted) {
        _updateState(() {
          _deviceErrors[device.nodeId] = 'Remove failed: $error';
        });
        if (!localOnly && !_fabricRemovedNodes.contains(device.nodeId)) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 20),
              content: const AppText('دستگاه حذف را تایید نکرد.'),
              action: SnackBarAction(
                label: 'حذف از این گوشی',
                onPressed: () => _removeDevice(device, localOnly: true),
              ),
            ),
          );
        }
      }
    } finally {
      if (mounted) {
        _updateState(() {
          _removingNodes.remove(device.nodeId);
          for (final endpoint in device.onOffEndpoints) {
            _busy.remove(_stateKey(device.nodeId, endpoint));
          }
        });
      }
    }
  }

  List<Widget> _roomSections(BuildContext context) {
    final sections = <Widget>[];
    for (final room in _roomCatalog.rooms) {
      if (_selectedRoom != null && _selectedRoom != room.id) continue;
      final devices = _devices
          .where(
            (device) => _roomCatalog.roomIdForDevice(device.nodeId) == room.id,
          )
          .toList(growable: false);
      sections.addAll(_roomSection(context, room: room, devices: devices));
    }
    final unassigned = _devices
        .where((device) => _roomCatalog.roomIdForDevice(device.nodeId) == null)
        .toList(growable: false);
    if (unassigned.isNotEmpty &&
        (_selectedRoom == null || _selectedRoom == 'unassigned')) {
      sections.addAll(
        _roomSection(context, title: 'بدون اتاق', devices: unassigned),
      );
    }
    return sections;
  }

  List<Widget> _favoriteSection(BuildContext context) {
    final resolved = <(FavoriteOutput, DirectMatterDevice, int)>[];
    for (final favorite in _favorites.outputs) {
      final deviceIndex = _devices.indexWhere(
        (device) => device.nodeId == favorite.nodeId,
      );
      if (deviceIndex < 0) continue;
      final device = _devices[deviceIndex];
      final outputIndex = device.onOffEndpoints.indexOf(favorite.endpoint);
      if (outputIndex < 0) continue;
      resolved.add((favorite, device, outputIndex));
    }
    if (resolved.isEmpty) return const <Widget>[];
    return <Widget>[
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 16, 4, 8),
        child: Row(
          children: <Widget>[
            const Icon(Icons.star_rounded, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: AppText(
                'علاقه‌مندی‌ها',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            AppText('${toPersianDigits(resolved.length)} خروجی'),
          ],
        ),
      ),
      Card(
        child: Column(
          children: <Widget>[
            for (final item in resolved)
              _FavoriteOutputTile(
                device: item.$2,
                endpoint: item.$1.endpoint,
                outputIndex: item.$3,
                roomName: _roomNameForDevice(item.$2.nodeId),
                state: _states[_stateKey(item.$2.nodeId, item.$1.endpoint)],
                busy:
                    !_controllerReady ||
                    _busy.contains(_stateKey(item.$2.nodeId, item.$1.endpoint)),
                unavailable: _unavailableNodes.contains(item.$2.nodeId),
                onChanged: (value) =>
                    _setOnOff(item.$2, item.$1.endpoint, value),
                onRemove: () => _toggleFavorite(item.$2, item.$1.endpoint),
                onRefresh: () => _refreshDevice(item.$2),
              ),
          ],
        ),
      ),
    ];
  }

  String? _roomNameForDevice(int nodeId) {
    final roomId = _roomCatalog.roomIdForDevice(nodeId);
    if (roomId == null) return null;
    for (final room in _roomCatalog.rooms) {
      if (room.id == roomId) return room.name;
    }
    return null;
  }

  List<Widget> _roomSection(
    BuildContext context, {
    ManisaRoom? room,
    String? title,
    required List<DirectMatterDevice> devices,
  }) {
    final roomIndex = room == null ? -1 : _roomCatalog.rooms.indexOf(room);
    return <Widget>[
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 16, 4, 8),
        child: Row(
          children: <Widget>[
            const Icon(Icons.meeting_room_outlined, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: room == null
                  ? AppText(
                      title!,
                      style: Theme.of(context).textTheme.titleMedium,
                    )
                  : Text(
                      room.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
            ),
            AppText('${toPersianDigits(devices.length)} دستگاه'),
            if (room != null)
              PopupMenuButton<String>(
                tooltip: context.tr('تنظیمات اتاق'),
                onSelected: (value) {
                  if (value == 'rename') _renameRoom(room);
                  if (value == 'up') _moveRoom(room, -1);
                  if (value == 'down') _moveRoom(room, 1);
                  if (value == 'delete') _deleteRoom(room);
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  const PopupMenuItem(
                    value: 'rename',
                    child: AppText('تغییر نام اتاق'),
                  ),
                  PopupMenuItem(
                    value: 'up',
                    enabled: roomIndex > 0,
                    child: const AppText('انتقال به بالا'),
                  ),
                  PopupMenuItem(
                    value: 'down',
                    enabled:
                        roomIndex >= 0 &&
                        roomIndex < _roomCatalog.rooms.length - 1,
                    child: const AppText('انتقال به پایین'),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'delete',
                    child: AppText('حذف اتاق'),
                  ),
                ],
              ),
          ],
        ),
      ),
      if (devices.isEmpty)
        const Card(
          child: ListTile(
            leading: Icon(Icons.devices_other_outlined),
            title: AppText('هنوز دستگاهی به این اتاق اضافه نکرده‌اید'),
          ),
        ),
      for (final device in devices)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _homeDeviceSummary(context, device),
        ),
    ];
  }

  Future<void> _firmwareMethod(String method, [int? nodeId]) async {
    try {
      await _firmwareMethods.invokeMethod<void>(method, {'nodeId': nodeId});
    } catch (_) {
      // The in-app release notices remain available if Android disables notifications.
    }
  }

  Future<void> _checkFirmware({bool refresh = false}) async {
    final updates = _firmwareUpdates;
    if (updates == null ||
        !_foreground ||
        !_controllerReady ||
        _checkingFirmware)
      return;
    final now = DateTime.now();
    final previous = _lastFirmwareCheck;
    final all =
        refresh ||
        previous == null ||
        now.difference(previous) >= const Duration(minutes: 2);
    if (all) _lastFirmwareCheck = now;
    _checkingFirmware = true;
    try {
      for (final device in _devices) {
        if (!_foreground || !mounted) break;
        if (!_canUpdate(device.nodeId)) continue;
        final state = updates.of(device.nodeId);
        if (!all && !state.pending) continue;
        await updates.check(device.nodeId);
        if (!_canUpdate(device.nodeId) || !_foreground || !state.enrolled)
          continue;
        final release = state.available;
        if (release == null) {
          await _firmwareMethod('clearFirmwareNotification', device.nodeId);
        } else {
          try {
            await showFirmwareNotification(
              _firmwareMethods,
              device,
              release,
              ManisaCopy.of(context),
            );
          } catch (_) {
            // The notification permission is independent of the update flow.
          }
        }
      }
    } finally {
      _checkingFirmware = false;
    }
  }

  void _openFirmwareDevices() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const AppText('به‌روزرسانی دستگاه‌ها')),
          body: ListenableBuilder(
            listenable: Listenable.merge([
              _deviceViewChanges,
              _firmwareUpdates,
            ]),
            builder: (context, _) {
              final updates = _firmwareUpdates;
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_devices.isEmpty)
                    Card(
                      child: ListTile(
                        leading: const ManisaIconTile(
                          Icons.devices_other_outlined,
                        ),
                        title: const AppText('هنوز دستگاهی اضافه نکرده‌اید.'),
                        subtitle: const AppText('افزودن دستگاه'),
                        onTap: _controllerReady ? _addDevice : null,
                      ),
                    )
                  else if (updates == null)
                    const Card(
                      child: ListTile(
                        leading: ManisaIconTile(Icons.info_outline),
                        title: AppText(
                          'به‌روزرسانی دستگاه در این نسخه از برنامه فعال نیست.',
                        ),
                      ),
                    )
                  else
                    for (final device in _devices) ...[
                      Builder(
                        builder: (context) {
                          final state = updates.of(device.nodeId);
                          final available = state.available != null;
                          return Card(
                            color: available
                                ? ManisaColors.softMint
                                : ManisaColors.surface,
                            child: ListTile(
                              leading: const ManisaIconTile(
                                Icons.system_update_alt_rounded,
                              ),
                              title: Text(device.name),
                              subtitle: state.pending
                                  ? const AppText('بررسی وضعیت نصب')
                                  : available
                                  ? const AppText(
                                      'به‌روزرسانی دستگاه در دسترس است',
                                    )
                                  : null,
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap:
                                  _controllerReady && _canUpdate(device.nodeId)
                                  ? () => _openFirmware(device, updates)
                                  : null,
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _openFirmware(DirectMatterDevice device, FirmwareUpdates updates) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => FirmwareUpdateScreen(
          updates: updates,
          nodeId: device.nodeId,
          name: device.name,
          active: () => _controllerReady && _canUpdate(device.nodeId),
        ),
      ),
    );
  }

  void _openDevice(int nodeId) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => DeviceDetailScreen(
          updates: _deviceViewChanges,
          refreshing: () =>
              _initializing || _visibleRefreshingNodes.contains(nodeId),
          resolve: () {
            if (!mounted) return null;
            for (final device in _devices) {
              if (device.nodeId == nodeId) return device;
            }
            return null;
          },
          controls: (context, device) {
            final updates = _firmwareUpdates;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _deviceControls(context, device),
                if (updates != null) ...[
                  const SizedBox(height: 12),
                  ListenableBuilder(
                    listenable: updates,
                    builder: (context, _) => Card(
                      child: ListTile(
                        leading: const ManisaIconTile(
                          Icons.system_update_alt_rounded,
                        ),
                        title: const AppText('به‌روزرسانی دستگاه'),
                        subtitle: updates.of(device.nodeId).available == null
                            ? null
                            : const AppText('به‌روزرسانی دستگاه در دسترس است'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _controllerReady && _canUpdate(device.nodeId)
                            ? () => _openFirmware(device, updates)
                            : null,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
          onRefresh: (device) =>
              _controllerReady ? _refreshDevice(device) : _retryConnections(),
        ),
      ),
    );
  }

  Widget _deviceControls(BuildContext context, DirectMatterDevice device) {
    return _DirectMatterDeviceCard(
      device: device,
      controllerReady: _controllerReady,
      checking:
          _visibleRefreshingNodes.contains(device.nodeId) || _initializing,
      roomName: _roomNameForDevice(device.nodeId),
      states: _states,
      levels: _levels,
      colors: _colors,
      staleColors: _staleColors,
      onColorChanged: (endpoint, color) => _setColor(device, endpoint, color),
      onRenameChannel: (endpoint) => _renameChannel(device, endpoint),
      electricalMeasurements: _electricalMeasurements,
      sensorObservations: _sensorObservations,
      powerController:
          _controllerReady && widget.controller is PowerSourceController
          ? widget.controller as PowerSourceController
          : null,
      staleElectricalMetrics: _staleElectricalMetrics,
      busy: _busy,
      colorWrites: _colorWrites,
      error: _deviceErrors[device.nodeId],
      unavailable: _unavailableNodes.contains(device.nodeId),
      favorites: _favorites,
      onChanged: (endpoint, value) => _setOnOff(device, endpoint, value),
      onLevelChanged: (endpoint, level) => _setLevel(device, endpoint, level),
      onRemove: () => _removeDevice(device),
      onRename: () => _renameDevice(device),
      onAssignRoom: () => _assignRoom(device),
      onManageChannels: () => _manageChannels(device),
      onShare: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              DeviceShareScreen(nodeId: device.nodeId, name: device.name),
        ),
      ),
      onRefresh: () => _refreshDevice(device),
      onToggleFavorite: (endpoint) => _toggleFavorite(device, endpoint),
    );
  }

  Widget _homeDeviceSummary(BuildContext context, DirectMatterDevice device) {
    final unavailable = _unavailableNodes.contains(device.nodeId);
    final error = _deviceErrors[device.nodeId];
    final endpoint = device.onOffEndpoints.length == 1
        ? device.onOffEndpoints.first
        : null;
    final key = endpoint == null ? null : _stateKey(device.nodeId, endpoint);
    return DeviceSummaryCard(
      device: device,
      states: _states,
      sensorObservations: _sensorObservations,
      now: widget.clock(),
      roomName: _roomNameForDevice(device.nodeId),
      unavailable: unavailable,
      availability: _DeviceAvailabilityBadge(
        unavailable: unavailable,
        ready: _controllerReady,
        initializing: _initializing,
        checking: _visibleRefreshingNodes.contains(device.nodeId),
        pending: _busy.any((key) => key.startsWith('${device.nodeId}:')),
      ),
      errorMessage:
          error == null ||
              error.startsWith('Could not refresh') ||
              error.startsWith('Realtime')
          ? null
          : _MatterErrorNotice(error: error).message,
      onOpen: () => _openDevice(device.nodeId),
      onRefresh: () => _refreshDevice(device),
      menu: PopupMenuButton<String>(
        icon: const Icon(Icons.more_horiz, color: ManisaColors.mutedInk),
        tooltip: context.tr('تنظیمات دستگاه'),
        onSelected: (value) {
          if (value == 'rename') _renameDevice(device);
          if (value == 'room') _assignRoom(device);
          if (value == 'remove') _removeDevice(device);
          if (value == 'channels') _manageChannels(device);
          if (value == 'share')
            Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) =>
                    DeviceShareScreen(nodeId: device.nodeId, name: device.name),
              ),
            );
        },
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: 'rename',
            child: AppText('تغییر نام دستگاه'),
          ),
          const PopupMenuItem(value: 'room', child: AppText('تغییر اتاق')),
          PopupMenuItem(
            value: 'share',
            enabled: _controllerReady && !unavailable,
            child: const AppText('اشتراک‌گذاری'),
          ),
          if (device.onOffEndpoints.isNotEmpty)
            const PopupMenuItem(
              value: 'channels',
              child: AppText('نام خروجی‌ها'),
            ),
          PopupMenuItem(
            value: 'remove',
            enabled: _controllerReady,
            child: const AppText('حذف دستگاه'),
          ),
        ],
      ),
      primaryControl: endpoint == null
          ? null
          : _DeviceOutputControl(
              key: ValueKey('quick-output-${device.nodeId}-$endpoint'),
              device: device,
              endpoint: endpoint,
              outputIndex: 0,
              state: _states[key],
              level: _levels[key],
              color: _colors[key],
              measurement: _electricalMeasurements[key],
              staleElectricalMetrics: _staleElectricalMetrics[key] ?? const {},
              colorIsStale: _staleColors.contains(key) || unavailable,
              busy: _busy.contains(key),
              colorPending: _colorWrites.contains(key),
              unavailable: unavailable,
              favorite: _favorites.contains(device.nodeId, endpoint),
              showDetailsButton: false,
              controlReady: _controllerReady,
              checking:
                  _initializing ||
                  _visibleRefreshingNodes.contains(device.nodeId),
              onChanged: (value) => _setOnOff(device, endpoint, value),
              onLevelChanged: (level) => _setLevel(device, endpoint, level),
              onColorChanged: (color) => _setColor(device, endpoint, color),
              onRename: () => _renameChannel(device, endpoint),
              onToggleFavorite: () => _toggleFavorite(device, endpoint),
              onRefresh: () => _refreshDevice(device),
            ),
    );
  }

  Future<void> _showAddMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: AppText(
                  'افزودن به خانه',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 16),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      minVerticalPadding: 16,
                      leading: const ManisaIconTile(
                        Icons.qr_code_scanner_rounded,
                      ),
                      title: AppText(
                        'افزودن دستگاه',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: AppText(
                        _controllerReady
                            ? 'کد روی دستگاه یا جعبه را اسکن کنید.'
                            : _initializing
                            ? 'در حال برقراری اتصال…'
                            : 'ارتباط خانه آماده نیست',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      enabled: _controllerReady && !_editingMetadata,
                      onTap: () => Navigator.pop(context, 'device'),
                    ),
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      minVerticalPadding: 16,
                      leading: const ManisaIconTile(
                        Icons.meeting_room_outlined,
                      ),
                      title: AppText(
                        'افزودن اتاق',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: const AppText(
                        'برای دسته‌بندی دستگاه‌ها اتاق بسازید.',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      enabled: !_editingMetadata,
                      onTap: () => Navigator.pop(context, 'room'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'device') await _addDevice();
    if (choice == 'room') await _createRoom();
  }

  bool get _hasUnassignedDevices => _devices.any(
    (device) => _roomCatalog.roomIdForDevice(device.nodeId) == null,
  );

  bool get _hasRoomChoice =>
      _roomCatalog.rooms.length > 1 ||
      (_roomCatalog.rooms.isNotEmpty && _hasUnassignedDevices);

  Widget _roomFilter() {
    final valid =
        _selectedRoom == null ||
        _selectedRoom == 'unassigned' ||
        _roomCatalog.rooms.any((r) => r.id == _selectedRoom);
    final selected = valid ? _selectedRoom : null;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final item in <(String?, String)>[
            (null, 'همه اتاق‌ها'),
            for (final room in _roomCatalog.rooms) (room.id, room.name),
            if (_hasUnassignedDevices) ('unassigned', 'بدون اتاق'),
          ])
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ChoiceChip(
                selected: selected == item.$1,
                showCheckmark: true,
                label: item.$1 == null || item.$1 == 'unassigned'
                    ? AppText(item.$2)
                    : Text(item.$2),
                onSelected: (_) => _updateState(() => _selectedRoom = item.$1),
              ),
            ),
        ],
      ),
    );
  }

  void _openBacklights() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BacklightScreen(
          store: widget.backlightStore,
          devices: () => _devices,
          rooms: () => _roomCatalog,
          apply: (target, desired) async {
            final key = _stateKey(target.device.nodeId, target.endpoint);
            if (_staleColors.contains(key) || _colors[key]?.hsv == null)
              await _refreshColors(target.device.nodeId);
            if (!_controllerReady ||
                !_canUpdate(target.device.nodeId) ||
                _unavailableNodes.contains(target.device.nodeId) ||
                _busy.contains(key) ||
                _staleColors.contains(key))
              return false;
            await _setColor(target.device, target.endpoint, desired);
            if (!mounted || _staleColors.contains(key)) return false;
            final actual = _colors[key]?.hsv;
            if (actual == null) return false;
            final difference = (actual.hue - desired.hue).abs();
            return (actual.saturation - desired.saturation).abs() <= .04 &&
                (desired.saturation == 0 ||
                    difference <= 4 ||
                    difference >= 356);
          },
        ),
      ),
    );
  }

  Widget _homeHeader(BuildContext context) {
    final refreshing = _initializing || _visibleRefreshingNodes.any(_canUpdate);
    final lastCheck = _lastCheck;
    final status = _initializing
        ? 'در حال برقراری اتصال…'
        : refreshing
        ? 'در حال بررسی وضعیت دستگاه‌ها…'
        : _devices.isNotEmpty && lastCheck != null
        ? 'آخرین بررسی: ${toPersianDigits('${lastCheck.hour.toString().padLeft(2, '0')}:${lastCheck.minute.toString().padLeft(2, '0')}')}'
        : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: [ManisaColors.ink, ManisaColors.tealPressed],
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 12, 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _homeProfile.name == ManisaHomeProfile.defaultName
                        ? context.tr(_homeProfile.name)
                        : _homeProfile.name,
                    style: Theme.of(context).textTheme.headlineLarge
                        ?.copyWith(color: Colors.white),
                  ),
                  if (status != null) ...[
                    const SizedBox(height: 4),
                    Semantics(
                      liveRegion: true,
                      child: AppText(
                        status,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: ManisaColors.mint),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (_devices.isNotEmpty || !_controllerReady) ...[
              IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: ManisaColors.mint,
                    minimumSize: const Size.square(48),
                  ),
                ),
                child: RefreshAction(
                  refreshing: refreshing,
                  onRefresh: _controllerReady
                      ? _refreshAllStates
                      : _retryConnections,
                  progressKey: const ValueKey('home-refresh-progress'),
                ),
              ),
              const SizedBox(width: 4),
            ],
            IconButton.filled(
              key: const ValueKey('home-add'),
              tooltip: context.tr('افزودن'),
              onPressed: _showAddMenu,
              style: IconButton.styleFrom(
                backgroundColor: ManisaColors.mint,
                foregroundColor: ManisaColors.tealPressed,
                minimumSize: const Size.square(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final welcome =
        _catalogLoaded &&
        _error == null &&
        _devices.isEmpty &&
        _roomCatalog.rooms.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const ManisaBrand(), toolbarHeight: 64),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedDestination,
        onDestinationSelected: (index) {
          if (index == _selectedDestination) return;
          _updateState(() => _selectedDestination = index);
        },
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: context.tr('خانه'),
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_motion_outlined),
            selectedIcon: Icon(Icons.auto_awesome_motion_rounded),
            label: context.tr('روال‌ها'),
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune_rounded),
            label: context.tr('تنظیمات'),
          ),
        ],
      ),
      body: _loading
          ? const LoadingNotice(label: 'در حال بارگیری اطلاعات خانه…')
          : switch (_selectedDestination) {
              0 => RefreshIndicator(
                onRefresh: _controllerReady
                    ? _refreshAllStates
                    : _retryConnections,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: <Widget>[
                    if (welcome)
                      HomeWelcome(
                        name: _homeProfile.name == ManisaHomeProfile.defaultName
                            ? context.tr(_homeProfile.name)
                            : _homeProfile.name,
                        onAdd: _showAddMenu,
                      )
                    else ...[
                      _homeHeader(context),
                      const SizedBox(height: 12),
                    ],
                    if (_hasRoomChoice) ...[
                      _roomFilter(),
                      const SizedBox(height: 8),
                    ],
                    if (_firmwareUpdates case final updates?)
                      ListenableBuilder(
                        listenable: updates,
                        builder: (context, _) => Column(
                          children: [
                            for (final device in _devices)
                              if (_canUpdate(device.nodeId) &&
                                  updates.of(device.nodeId).available != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Card(
                                    color: ManisaColors.softMint,
                                    child: ListTile(
                                      leading: const ManisaIconTile(
                                        Icons.system_update_alt_rounded,
                                      ),
                                      title: const AppText(
                                        'به‌روزرسانی دستگاه در دسترس است',
                                      ),
                                      subtitle: Text(device.name),
                                      trailing: const Icon(
                                        Icons.chevron_right_rounded,
                                      ),
                                      onTap: () =>
                                          _openFirmware(device, updates),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    HomeEnvironment(
                      devices: _devices,
                      observations: _sensorObservations,
                      now: widget.clock(),
                      roomName: _roomNameForDevice,
                      onOpen: _openDevice,
                      roomId: _selectedRoom,
                      rooms: _roomCatalog,
                    ),
                    if (_error == null &&
                        _controllerReady &&
                        _unavailableNodes.isNotEmpty)
                      _HomeHealthCard(
                        deviceCount: _devices.length,
                        unavailableCount: _unavailableNodes.length,
                        recovering:
                            _retrying && _visibleRefreshingNodes.isNotEmpty,
                        checking:
                            _initializing ||
                            _visibleRefreshingNodes.any(_canUpdate),
                        ready: _controllerReady,
                      ),
                    if (_error != null) ...<Widget>[
                      const SizedBox(height: 16),
                      MaterialBanner(
                        content: _MatterErrorNotice(error: _error!),
                        actions: <Widget>[
                          TextButton(
                            onPressed: _retrying || _initializing
                                ? null
                                : _retryConnections,
                            child: AppText(
                              _retrying ? 'در حال بررسی…' : 'تلاش دوباره',
                            ),
                          ),
                          TextButton(
                            onPressed: _retrying
                                ? null
                                : () => _updateState(() => _error = null),
                            child: const AppText('بستن'),
                          ),
                        ],
                      ),
                    ],
                    if (_selectedRoom == null && _favorites.outputs.isNotEmpty)
                      ..._favoriteSection(context),
                    if (_devices.isNotEmpty || _roomCatalog.rooms.isNotEmpty)
                      ..._roomSections(context),
                  ],
                ),
              ),
              1 => _RoutinesHub(
                onOpenScenes: _openScenes,
                onOpenSchedules: _openAutomations,
              ),
              _ => _SettingsHub(
                homeName: _homeProfile.name,
                onBacklights: _openBacklights,
                onDeviceUpdates: _openFirmwareDevices,
                roomCount: _roomCatalog.rooms.length,
                deviceCount: _devices.length,
                onRenameHome: _editingMetadata ? null : _renameHome,
              ),
            },
    );
  }
}

final class _HomeHealthCard extends StatelessWidget {
  const _HomeHealthCard({
    required this.deviceCount,
    required this.unavailableCount,
    required this.recovering,
    this.checking = false,
    this.ready = true,
  });

  final int deviceCount;
  final int unavailableCount;
  final bool recovering;
  final bool checking;
  final bool ready;

  @override
  Widget build(BuildContext context) {
    final healthy = ready && unavailableCount == 0;
    final icon = checking
        ? Icons.sync_rounded
        : healthy && ready
        ? Icons.check_circle_rounded
        : Icons.wifi_off_rounded;
    final title = checking
        ? 'در حال بررسی وضعیت دستگاه‌ها…'
        : !ready
        ? 'ارتباط خانه آماده نیست'
        : deviceCount == 0
        ? 'آماده افزودن اولین دستگاه'
        : healthy
        ? 'همه‌چیز آماده است'
        : recovering
        ? 'در حال بازیابی ارتباط'
        : '${toPersianDigits(unavailableCount)} دستگاه در دسترس نیست';
    final subtitle = checking
        ? 'کنترل‌های آماده همچنان قابل استفاده‌اند.'
        : !ready
        ? 'برای برقراری اتصال دوباره تلاش کنید.'
        : deviceCount == 0
        ? 'دستگاه را اضافه کنید تا از همین صفحه آن را کنترل کنید.'
        : healthy
        ? '${toPersianDigits(deviceCount)} دستگاه در شبکه خانه در دسترس است.'
        : 'آخرین وضعیت دستگاه‌ها نمایش داده می‌شود. مانیسا دوباره اتصال را بررسی می‌کند.';
    final background = checking || healthy
        ? ManisaColors.mint
        : ManisaColors.warningSurface;
    final foreground = checking || healthy
        ? ManisaColors.tealPressed
        : ManisaColors.warning;

    return Semantics(
      container: true,
      label: '${context.tr(title)} ${context.tr(subtitle)}',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(icon, color: foreground, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    AppText(
                      title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(color: foreground),
                    ),
                    const SizedBox(height: 4),
                    AppText(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: ManisaColors.ink),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _RoutinesHub extends StatelessWidget {
  const _RoutinesHub({
    required this.onOpenScenes,
    required this.onOpenSchedules,
  });

  final VoidCallback onOpenScenes;
  final VoidCallback onOpenSchedules;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
    children: <Widget>[
      AppText('روال‌ها', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 8),
      const AppText(
        'با سناریوها چند دستگاه را هم‌زمان کنترل کنید و برای اجرای آن‌ها زمان بگذارید.',
      ),
      const SizedBox(height: 20),
      _RoutineEntryCard(
        icon: Icons.play_circle_outline_rounded,
        title: 'سناریوها',
        description: 'تنظیمات چند دستگاه را ذخیره کنید و با یک لمس اجرا کنید.',
        onTap: onOpenScenes,
      ),
      const SizedBox(height: 12),
      _RoutineEntryCard(
        icon: Icons.schedule_rounded,
        title: 'زمان‌بندی‌ها',
        description: 'روزها و ساعت اجرای سناریو را مشخص کنید.',
        onTap: onOpenSchedules,
      ),
      const SizedBox(height: 16),
      const _LocalTrustNotice(),
    ],
  );
}

final class _RoutineEntryCard extends StatelessWidget {
  const _RoutineEntryCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: <Widget>[
            ManisaIconTile(icon),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  AppText(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  AppText(
                    description,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: ManisaColors.mutedInk),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: ManisaColors.teal),
          ],
        ),
      ),
    ),
  );
}

final class _LocalTrustNotice extends StatelessWidget {
  const _LocalTrustNotice();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: ManisaColors.surface,
      border: Border.all(color: ManisaColors.outline),
      borderRadius: BorderRadius.circular(18),
    ),
    child: const Padding(
      padding: EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.phone_android_rounded, color: ManisaColors.teal),
          SizedBox(width: 12),
          Expanded(
            child: AppText(
              'زمان‌بندی‌ها روی همین گوشی و هنگام فعال بودن مانیسا اجرا می‌شوند. فرمان ناموفق خودکار تکرار نمی‌شود.',
            ),
          ),
        ],
      ),
    ),
  );
}

final class _SettingsHub extends StatelessWidget {
  static final _updateConfig = UpdateConfiguration.fromEnvironment();
  const _SettingsHub({
    required this.homeName,
    required this.roomCount,
    required this.deviceCount,
    required this.onRenameHome,
    required this.onBacklights,
    required this.onDeviceUpdates,
  });

  final String homeName;
  final int roomCount;
  final int deviceCount;
  final VoidCallback? onRenameHome;
  final VoidCallback onBacklights;
  final VoidCallback onDeviceUpdates;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
    children: <Widget>[
      AppText('تنظیمات', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 16),
      Card(
        color: ManisaColors.softMint,
        child: ListTile(
          leading: const ManisaIconTile(Icons.system_update_alt_rounded),
          title: AppText(
            'به‌روزرسانی دستگاه‌ها',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          subtitle: const AppText('نسخه‌های جدید و تغییرات آن‌ها'),
          trailing: const Icon(
            Icons.chevron_right_rounded,
            color: ManisaColors.teal,
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          minVerticalPadding: 12,
          onTap: onDeviceUpdates,
        ),
      ),
      const SizedBox(height: 24),
      AppText('زبان برنامه', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            for (final language in const [
              ('fa', 'فارسی'),
              ('en', 'English'),
              ('ar', 'العربية'),
            ]) ...[
              if (language.$1 != 'fa') const Divider(),
              ListTile(
                title: AppText(language.$2),
                selected:
                    Localizations.localeOf(context).languageCode == language.$1,
                trailing: Icon(
                  Localizations.localeOf(context).languageCode == language.$1
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                ),
                onTap: () async {
                  try {
                    await ManisaLocaleScope.of(context)?.select(language.$1);
                  } catch (_) {
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: AppText(
                            'تنظیمات ذخیره نشد. دوباره تلاش کنید.',
                          ),
                        ),
                      );
                  }
                },
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 24),
      AppText('خانه', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Card(
        child: Column(
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const AppText('نام خانه'),
              subtitle: Text(
                homeName == ManisaHomeProfile.defaultName
                    ? context.tr(homeName)
                    : homeName,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onRenameHome,
            ),
            const Divider(indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.devices_other_outlined),
              title: Text(
                [
                  context.tr('${toPersianDigits(deviceCount)} دستگاه'),
                  context.tr('${toPersianDigits(roomCount)} اتاق'),
                ].join('  ·  '),
              ),
            ),
            const Divider(indent: 16, endIndent: 16),
            ListTile(
              leading: const SwitchBacklightIcon(),
              title: const AppText('نور پس‌زمینه کلیدها'),
              subtitle: const AppText('رنگ خانه · قابل تغییر برای هر اتاق'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onBacklights,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const Card(
        child: ListTile(
          leading: Icon(Icons.router_outlined),
          title: AppText('اتصال به شبکه خانه'),
          subtitle: AppText(
            'برای کنترل دستگاه‌ها، گوشی را به شبکه خانه وصل کنید.',
          ),
        ),
      ),
      if (_updateConfig case final configuration?)
        Card(
          child: ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const AppText('به‌روزرسانی برنامه'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => UpdateScreen(config: configuration),
              ),
            ),
          ),
        ),
      const SizedBox(height: 12),
      const Card(
        child: ListTile(
          leading: Icon(Icons.support_agent_rounded),
          title: AppText('راهنمای پشتیبانی'),
          subtitle: AppText(
            'برای گزارش مشکل اتصال، اطلاعات فنی را از صفحه دستگاه بردارید.',
          ),
        ),
      ),
    ],
  );
}

final class _DirectMatterDeviceCard extends StatelessWidget {
  const _DirectMatterDeviceCard({
    this.controllerReady = true,
    this.checking = false,
    required this.device,
    required this.roomName,
    required this.states,
    required this.levels,
    required this.colors,
    required this.staleColors,
    required this.onColorChanged,
    required this.onRenameChannel,
    required this.electricalMeasurements,
    required this.sensorObservations,
    required this.powerController,
    required this.staleElectricalMetrics,
    required this.busy,
    required this.colorWrites,
    required this.error,
    required this.unavailable,
    required this.favorites,
    required this.onChanged,
    required this.onLevelChanged,
    required this.onRemove,
    required this.onRename,
    required this.onAssignRoom,
    required this.onManageChannels,
    required this.onShare,
    required this.onRefresh,
    required this.onToggleFavorite,
  });

  final bool controllerReady;
  final bool checking;
  final DirectMatterDevice device;
  final String? roomName;
  final Map<String, bool> states;
  final Map<String, int> levels;
  final Map<String, DirectColorState> colors;
  final Set<String> staleColors;
  final void Function(int endpoint, HSVColor color) onColorChanged;
  final ValueChanged<int> onRenameChannel;
  final Map<String, DirectElectricalMeasurement> electricalMeasurements;
  final Map<String, SensorObservation> sensorObservations;
  final PowerSourceController? powerController;
  final Map<String, Set<ElectricalMetric>> staleElectricalMetrics;
  final Set<String> busy;
  final Set<String> colorWrites;
  final String? error;
  final bool unavailable;
  final FavoriteCatalog favorites;
  final void Function(int endpoint, bool value) onChanged;
  final void Function(int endpoint, int level) onLevelChanged;
  final VoidCallback onRemove;
  final VoidCallback onRename;
  final VoidCallback onAssignRoom;
  final VoidCallback onManageChannels;
  final VoidCallback onShare;
  final VoidCallback onRefresh;
  final void Function(int endpoint) onToggleFavorite;

  String _key(int endpoint) => '${device.nodeId}:$endpoint';

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ManisaIconTile(
                  device.onOffEndpoints.isEmpty
                      ? Icons.sensors_rounded
                      : device.onOffEndpoints.any(device.isSocket)
                      ? Icons.power_outlined
                      : Icons.lightbulb_outline_rounded,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      AppText(
                        device.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 2),
                      AppText(
                        device.productLabel,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: ManisaColors.mutedInk),
                      ),
                      AppText(
                        device.onOffEndpoints.isEmpty &&
                                device.sensorCapabilities.isNotEmpty
                            ? (roomName ?? 'بدون اتاق')
                            : roomName == null
                            ? '${toPersianDigits(device.onOffEndpoints.length)} خروجی'
                            : '${toPersianDigits(device.onOffEndpoints.length)} خروجی · $roomName',
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: ManisaColors.mutedInk),
                      ),
                      if (!unavailable || error == null) ...<Widget>[
                        const SizedBox(height: 8),
                        _DeviceAvailabilityBadge(
                          unavailable: unavailable,
                          ready: controllerReady,
                          checking: checking,
                          initializing: !controllerReady && checking,
                          pending: busy.any(
                            (key) => key.startsWith('${device.nodeId}:'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: context.tr('تنظیمات دستگاه'),
                  onSelected: (value) {
                    if (value == 'remove') onRemove();
                    if (value == 'rename') onRename();
                    if (value == 'room') onAssignRoom();
                    if (value == 'channels') onManageChannels();
                    if (value == 'share') onShare();
                  },
                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                    const PopupMenuItem(
                      value: 'rename',
                      child: AppText('تغییر نام دستگاه'),
                    ),
                    PopupMenuItem(value: 'room', child: AppText('تغییر اتاق')),
                    PopupMenuItem(
                      value: 'share',
                      enabled: controllerReady && !unavailable,
                      child: AppText('اشتراک‌گذاری'),
                    ),
                    if (device.onOffEndpoints.isNotEmpty)
                      const PopupMenuItem(
                        value: 'channels',
                        child: AppText('نام خروجی‌ها'),
                      ),
                    PopupMenuItem(
                      value: 'remove',
                      enabled: controllerReady,
                      child: AppText('حذف دستگاه'),
                    ),
                  ],
                ),
              ],
            ),
            if (error != null) ...<Widget>[
              const SizedBox(height: 8),
              Material(
                color: unavailable
                    ? ManisaColors.warningSurface
                    : Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (unavailable)
                        AppText(
                          error!.startsWith('Could not refresh') ||
                                  error!.startsWith('Realtime')
                              ? 'اتصال دستگاه قطع شده است. برق و اتصال آن به شبکه خانه را بررسی کنید.'
                              : _MatterErrorNotice(error: error!).message,
                          style: const TextStyle(color: ManisaColors.warning),
                        )
                      else
                        _MatterErrorNotice(error: error!),
                      Wrap(
                        spacing: 8,
                        children: <Widget>[
                          TextButton(
                            onPressed: onRefresh,
                            child: const AppText('تلاش دوباره'),
                          ),
                          if (unavailable)
                            TextButton(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: const AppText('بررسی ارتباط'),
                                  content: SingleChildScrollView(
                                    child: _MatterErrorNotice(error: error!),
                                  ),
                                  actions: <Widget>[
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const AppText('بستن'),
                                    ),
                                  ],
                                ),
                              ),
                              child: const AppText('راهنمای اتصال'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (device.onOffEndpoints.isEmpty &&
                device.sensorCapabilities.isEmpty)
              TextButton(
                onPressed: onRefresh,
                child: const AppText('بررسی کنترل‌های دستگاه'),
              ),
            for (var index = 0; index < device.onOffEndpoints.length; index++)
              Builder(
                key: ValueKey(
                  'output-row-${device.nodeId}-${device.onOffEndpoints[index]}',
                ),
                builder: (context) {
                  final endpoint = device.onOffEndpoints[index];
                  final key = _key(endpoint);
                  final state = states[key];
                  final level = levels[key];
                  final measurement = electricalMeasurements[key];
                  final isBusy = busy.contains(key);
                  final favorite = favorites.contains(device.nodeId, endpoint);
                  return _DeviceOutputControl(
                    key: ValueKey('device-output-${device.nodeId}-$endpoint'),
                    device: device,
                    controlReady: controllerReady,
                    checking: checking,
                    endpoint: endpoint,
                    outputIndex: index,
                    state: state,
                    level: level,
                    color: colors[key],
                    measurement: measurement,
                    staleElectricalMetrics: unavailable
                        ? device.measurementCapabilities[endpoint] ?? const {}
                        : staleElectricalMetrics[key] ?? const {},
                    colorIsStale: staleColors.contains(key) || unavailable,
                    busy: isBusy,
                    colorPending: colorWrites.contains(key),
                    unavailable: unavailable,
                    favorite: favorite,
                    onChanged: (next) => onChanged(endpoint, next),
                    onRefresh: onRefresh,
                    onToggleFavorite: () => onToggleFavorite(endpoint),
                    onRename: () => onRenameChannel(endpoint),
                    onColorChanged: (color) => onColorChanged(endpoint, color),
                    onLevelChanged: (value) => onLevelChanged(endpoint, value),
                  );
                },
              ),
            for (final endpoint in device.colorCapabilities.keys)
              if (!device.onOffEndpoints.contains(endpoint)) ...<Widget>[
                ListTile(
                  title: Text(
                    device.channelName(
                      endpoint,
                      device.colorCapabilities.keys.toList().indexOf(endpoint),
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: context.tr('تغییر نام خروجی'),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => onRenameChannel(endpoint),
                  ),
                ),
                ColorControl(
                  key: ValueKey('color-${device.nodeId}-$endpoint'),
                  state: colors[_key(endpoint)],
                  enabled:
                      controllerReady &&
                      !unavailable &&
                      (!busy.contains(_key(endpoint)) ||
                          colorWrites.contains(_key(endpoint))),
                  busy: colorWrites.contains(_key(endpoint)),
                  stale: staleColors.contains(_key(endpoint)) || unavailable,
                  onRefresh: onRefresh,
                  onChanged: (color) => onColorChanged(endpoint, color),
                ),
                if (device.levelEndpoints.contains(endpoint))
                  _LevelControl(
                    level: levels[_key(endpoint)],
                    enabled:
                        controllerReady &&
                        !busy.contains(_key(endpoint)) &&
                        !unavailable,
                    onChanged: (value) => onLevelChanged(endpoint, value),
                  ),
              ],
            if (powerController != null)
              PowerSourcePanel(
                key: ValueKey('power-${device.nodeId}'),
                nodeId: device.nodeId,
                controller: powerController!,
              ),
            for (final entry in device.sensorCapabilities.entries)
              SensorMeasurementPanel(
                key: ValueKey('sensors-${device.nodeId}-${entry.key}'),
                supported: entry.value,
                observation: sensorObservations[_key(entry.key)],
                now: DateTime.now(),
                onRefresh: onRefresh,
                title:
                    device.channelNames[entry.key] ??
                    (device.sensorCapabilities.length > 1
                        ? 'سنسور ${toPersianDigits(device.sensorCapabilities.keys.toList().indexOf(entry.key) + 1)}'
                        : null),
              ),
            for (final entry in device.measurementCapabilities.entries)
              if (!device.onOffEndpoints.contains(entry.key))
                _ElectricalMeasurementPanel(
                  title: device.measurementCapabilities.length == 1
                      ? 'مقادیر دستگاه'
                      : 'اندازه‌گیری ${toPersianDigits(device.measurementCapabilities.keys.toList(growable: false).indexOf(entry.key) + 1)}',
                  supported: entry.value,
                  measurement: electricalMeasurements[_key(entry.key)],
                  staleMetrics: unavailable
                      ? entry.value
                      : staleElectricalMetrics[_key(entry.key)] ?? const {},
                ),
          ],
        ),
      ),
    );
  }
}

final class _DeviceAvailabilityBadge extends StatelessWidget {
  const _DeviceAvailabilityBadge({
    this.checking = false,
    this.initializing = false,
    this.ready = true,
    required this.unavailable,
    required this.pending,
  });

  final bool checking;
  final bool initializing;
  final bool ready;
  final bool unavailable;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final (icon, label, foreground, background) = initializing
        ? (
            Icons.sync_rounded,
            'در حال اتصال',
            ManisaColors.tealPressed,
            ManisaColors.mint,
          )
        : !ready
        ? (
            Icons.wifi_off_rounded,
            'ارتباط آماده نیست',
            ManisaColors.warning,
            ManisaColors.warningSurface,
          )
        : unavailable
        ? (
            Icons.wifi_off_rounded,
            'در دسترس نیست',
            ManisaColors.warning,
            ManisaColors.warningSurface,
          )
        : checking
        ? (
            Icons.sync_rounded,
            'در حال بررسی وضعیت…',
            ManisaColors.tealPressed,
            ManisaColors.mint,
          )
        : pending
        ? (
            Icons.sync_rounded,
            'در حال انجام',
            ManisaColors.tealPressed,
            ManisaColors.mint,
          )
        : (
            Icons.check_circle_outline_rounded,
            'در دسترس',
            ManisaColors.tealPressed,
            ManisaColors.mint,
          );
    return Semantics(
      label: context.tr(label),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(9, 5, 9, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: foreground),
              const SizedBox(width: 5),
              Flexible(
                child: AppText(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A daily control stays compact. Lighting and energy tools are available on
/// demand so Home remains a glanceable surface instead of an installer panel.
final class _DeviceOutputControl extends StatefulWidget {
  const _DeviceOutputControl({
    super.key,
    this.controlReady = true,
    this.colorPending = false,
    this.checking = false,
    this.showDetailsButton = true,
    required this.device,
    required this.endpoint,
    required this.outputIndex,
    required this.state,
    required this.level,
    required this.color,
    required this.measurement,
    required this.staleElectricalMetrics,
    required this.colorIsStale,
    required this.busy,
    required this.unavailable,
    required this.favorite,
    required this.onChanged,
    required this.onRefresh,
    required this.onToggleFavorite,
    required this.onRename,
    required this.onColorChanged,
    required this.onLevelChanged,
  });

  final bool controlReady;
  final bool colorPending;
  final bool checking;
  final bool showDetailsButton;
  final DirectMatterDevice device;
  final int endpoint;
  final int outputIndex;
  final bool? state;
  final int? level;
  final DirectColorState? color;
  final DirectElectricalMeasurement? measurement;
  final Set<ElectricalMetric> staleElectricalMetrics;
  final bool colorIsStale;
  final bool busy;
  final bool unavailable;
  final bool favorite;
  final ValueChanged<bool> onChanged;
  final VoidCallback onRefresh;
  final VoidCallback onToggleFavorite;
  final VoidCallback onRename;
  final ValueChanged<HSVColor> onColorChanged;
  final ValueChanged<int> onLevelChanged;

  @override
  State<_DeviceOutputControl> createState() => _DeviceOutputControlState();
}

final class _DeviceOutputControlState extends State<_DeviceOutputControl> {
  bool _detailsOpen = false;

  bool get _hasAdvancedDetails =>
      widget.device.colorCapabilities.containsKey(widget.endpoint) ||
      widget.device.levelEndpoints.contains(widget.endpoint) ||
      widget.device.measurementCapabilities.containsKey(widget.endpoint);

  String get _stateLabel {
    final value = widget.state;
    if (value == null)
      return widget.checking ? 'در حال بررسی وضعیت…' : 'وضعیت دریافت نشده';
    if (widget.unavailable) {
      return 'آخرین وضعیت: ${value ? 'روشن' : 'خاموش'}';
    }
    if (widget.busy) return 'در حال انجام…';
    if (widget.device.isSocket(widget.endpoint)) {
      return value ? 'برق وصل است' : 'برق قطع است';
    }
    return value ? 'روشن' : 'خاموش';
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.state;
    final enabled = widget.controlReady && !widget.busy && !widget.unavailable;
    final statusColor = widget.unavailable
        ? ManisaColors.warning
        : value == true
        ? ManisaColors.tealPressed
        : ManisaColors.mutedInk;

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: value == true && !widget.unavailable
            ? ManisaColors.softMint
            : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: widget.unavailable
                ? ManisaColors.warning.withValues(alpha: .4)
                : ManisaColors.outline,
          ),
        ),
        child: Column(
          children: <Widget>[
            if (value == null)
              ListTile(
                contentPadding: const EdgeInsetsDirectional.fromSTEB(
                  8,
                  4,
                  12,
                  4,
                ),
                title: Text(
                  widget.device.channelName(
                    widget.endpoint,
                    widget.outputIndex,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: widget.showDetailsButton
                    ? _statusAndDetails(statusColor)
                    : AppText(
                        _stateLabel,
                        style: TextStyle(color: statusColor),
                      ),
                leading: _favoriteButton(),
                trailing: TextButton(
                  onPressed:
                      !widget.controlReady ||
                          widget.checking ||
                          widget.busy ||
                          widget.unavailable
                      ? null
                      : widget.onRefresh,
                  child: const AppText('بررسی'),
                ),
              )
            else
              OutputPowerTile(
                powerKey: ValueKey(
                  'power-${widget.device.nodeId}-${widget.endpoint}',
                ),
                label: widget.device.channelName(
                  widget.endpoint,
                  widget.outputIndex,
                ),
                contentPadding: const EdgeInsetsDirectional.fromSTEB(
                  8,
                  4,
                  12,
                  4,
                ),
                title: Text(
                  widget.device.channelName(
                    widget.endpoint,
                    widget.outputIndex,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: widget.showDetailsButton
                    ? _statusAndDetails(statusColor)
                    : AppText(
                        _stateLabel,
                        style: TextStyle(color: statusColor),
                      ),
                value: value,
                onChanged: enabled ? widget.onChanged : null,
                secondary: _favoriteButton(),
              ),
            ...<Widget>[
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                child: !_detailsOpen
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          12,
                          0,
                          12,
                          12,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            TextButton.icon(
                              key: ValueKey(
                                'rename-output-${widget.device.nodeId}-${widget.endpoint}',
                              ),
                              onPressed: widget.onRename,
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const AppText('تغییر نام خروجی'),
                            ),
                            if (widget.device.colorCapabilities.containsKey(
                              widget.endpoint,
                            ))
                              ColorControl(
                                key: ValueKey(
                                  'color-${widget.device.nodeId}-${widget.endpoint}',
                                ),
                                state: widget.color,
                                enabled:
                                    widget.controlReady &&
                                    !widget.unavailable &&
                                    (!widget.busy || widget.colorPending),
                                busy: widget.colorPending,
                                stale: widget.colorIsStale,
                                onRefresh: widget.onRefresh,
                                onChanged: widget.onColorChanged,
                              ),
                            if (widget.device.levelEndpoints.contains(
                              widget.endpoint,
                            ))
                              _LevelControl(
                                level: widget.level,
                                enabled: enabled && widget.level != null,
                                onChanged: widget.onLevelChanged,
                              ),
                            if (widget.device.measurementCapabilities
                                .containsKey(widget.endpoint))
                              _ElectricalMeasurementPanel(
                                supported: widget
                                    .device
                                    .measurementCapabilities[widget.endpoint]!,
                                measurement: widget.measurement,
                                staleMetrics: widget.staleElectricalMetrics,
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusAndDetails(Color statusColor) => Row(
    children: <Widget>[
      Expanded(
        child: AppText(_stateLabel, style: TextStyle(color: statusColor)),
      ),
      Semantics(
        expanded: _detailsOpen,
        child: IconButton(
          tooltip: _hasAdvancedDetails ? 'نور و مصرف' : 'تنظیمات خروجی',
          onPressed: () => setState(() => _detailsOpen = !_detailsOpen),
          icon: Icon(
            _detailsOpen ? Icons.expand_less_rounded : Icons.tune_rounded,
            color: ManisaColors.tealPressed,
          ),
        ),
      ),
    ],
  );

  Widget _favoriteButton() => IconButton(
    tooltip: widget.favorite
        ? 'حذف از علاقه‌مندی‌ها'
        : 'افزودن به علاقه‌مندی‌ها',
    onPressed: widget.onToggleFavorite,
    icon: widget.busy
        ? const SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            widget.favorite ? Icons.star_rounded : Icons.star_border_rounded,
          ),
  );
}

final class _ElectricalMeasurementPanel extends StatelessWidget {
  const _ElectricalMeasurementPanel({
    required this.supported,
    required this.measurement,
    required this.staleMetrics,
    this.title = 'مصرف برق',
  });

  final Set<ElectricalMetric> supported;
  final DirectElectricalMeasurement? measurement;
  final Set<ElectricalMetric> staleMetrics;
  final String title;

  String _value(ElectricalMetric metric) {
    final current = measurement;
    if (current == null) return 'دریافت نشده';
    switch (metric) {
      case ElectricalMetric.activePower:
        final value = current.activePowerMilliwatts;
        return value == null ? 'دریافت نشده' : formatActivePower(value);
      case ElectricalMetric.voltage:
        final value = current.voltageMillivolts;
        return value == null ? 'دریافت نشده' : formatVoltage(value);
      case ElectricalMetric.activeCurrent:
        final value = current.activeCurrentMilliamps;
        return value == null ? 'دریافت نشده' : formatActiveCurrent(value);
      case ElectricalMetric.cumulativeEnergyImported:
        final value = current.cumulativeEnergyImportedMilliwattHours;
        return value == null ? 'دریافت نشده' : formatImportedEnergy(value);
    }
  }

  String _label(ElectricalMetric metric) {
    switch (metric) {
      case ElectricalMetric.activePower:
        return 'توان فعلی';
      case ElectricalMetric.voltage:
        return 'ولتاژ';
      case ElectricalMetric.activeCurrent:
        return 'جریان';
      case ElectricalMetric.cumulativeEnergyImported:
        return 'انرژی مصرف‌شده';
    }
  }

  @override
  Widget build(BuildContext context) {
    const order = <ElectricalMetric>[
      ElectricalMetric.activePower,
      ElectricalMetric.cumulativeEnergyImported,
      ElectricalMetric.voltage,
      ElectricalMetric.activeCurrent,
    ];
    final visible = order.where(supported.contains).toList(growable: false);
    return Container(
      width: double.infinity,
      margin: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.bolt_outlined, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: AppText(
                  title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (staleMetrics.isNotEmpty)
                AppText(
                  'آخرین مقدار ثبت‌شده',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final metric in visible)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: <Widget>[
                  Expanded(child: AppText(_label(metric))),
                  if (staleMetrics.contains(metric)) ...<Widget>[
                    Icon(
                      Icons.sync_problem_outlined,
                      size: 16,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 4),
                  ],
                  AppText(_value(metric), textDirection: TextDirection.rtl),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

final class _LevelControl extends StatefulWidget {
  const _LevelControl({
    required this.level,
    required this.enabled,
    required this.onChanged,
  });

  final int? level;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  State<_LevelControl> createState() => _LevelControlState();
}

final class _LevelControlState extends State<_LevelControl> {
  double? _preview;

  @override
  void didUpdateWidget(_LevelControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level != widget.level || !widget.enabled) _preview = null;
  }

  @override
  Widget build(BuildContext context) {
    final level = widget.level;
    if (level == null) {
      return const Padding(
        padding: EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppText('شدت نور دریافت نشده'),
        ),
      );
    }
    final confirmed = matterLevelToPercent(level).toDouble();
    final value = (_preview ?? confirmed).clamp(1, 100).toDouble();
    final label = '${toPersianDigits(value.round())}٪';
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
            child: Row(
              children: <Widget>[
                const Expanded(child: AppText('شدت نور')),
                AppText(label),
              ],
            ),
          ),
          Slider(
            value: value,
            min: 1,
            max: 100,
            divisions: 99,
            label: label,
            semanticFormatterCallback: (sliderValue) =>
                context.tr('${toPersianDigits(sliderValue.round())} درصد'),
            onChanged: widget.enabled
                ? (next) => setState(() => _preview = next)
                : null,
            // One Matter command is sent when the gesture ends, rather than
            // flooding a constrained device for every rendered slider frame.
            onChangeEnd: widget.enabled
                ? (next) {
                    setState(() => _preview = null);
                    widget.onChanged(percentToMatterLevel(next.round()));
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

final class _FavoriteOutputTile extends StatelessWidget {
  const _FavoriteOutputTile({
    required this.device,
    required this.endpoint,
    required this.outputIndex,
    required this.roomName,
    required this.state,
    required this.busy,
    required this.unavailable,
    required this.onChanged,
    required this.onRemove,
    required this.onRefresh,
  });

  final DirectMatterDevice device;
  final int endpoint;
  final int outputIndex;
  final String? roomName;
  final bool? state;
  final bool busy;
  final bool unavailable;
  final ValueChanged<bool> onChanged;
  final VoidCallback onRemove;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final subtitlePrefix = roomName == null
        ? device.name
        : '${device.name} · $roomName';
    final value = state;
    if (value == null) {
      return ListTile(
        title: Text(device.channelName(endpoint, outputIndex)),
        subtitle: Text('$subtitlePrefix · ${context.tr('وضعیت دریافت نشده')}'),
        leading: IconButton(
          tooltip: context.tr('حذف از علاقه‌مندی‌ها'),
          onPressed: onRemove,
          icon: const Icon(Icons.star_rounded),
        ),
        trailing: TextButton(
          onPressed: busy ? null : onRefresh,
          child: const AppText('بررسی'),
        ),
      );
    }
    final stateLabel = unavailable
        ? context.tr(value ? 'آخرین وضعیت: روشن' : 'آخرین وضعیت: خاموش')
        : context.tr(value ? 'روشن' : 'خاموش');
    return OutputPowerTile(
      powerKey: ValueKey('favorite-power-${device.nodeId}-$endpoint'),
      label: device.channelName(endpoint, outputIndex),
      title: Text(device.channelName(endpoint, outputIndex)),
      subtitle: Text(
        unavailable
            ? '$subtitlePrefix · ${context.tr('در دسترس نیست')} · $stateLabel'
            : '$subtitlePrefix · $stateLabel',
      ),
      value: value,
      onChanged: busy || unavailable ? null : onChanged,
      secondary: IconButton(
        tooltip: context.tr('حذف از علاقه‌مندی‌ها'),
        onPressed: onRemove,
        icon: const Icon(Icons.star_rounded),
      ),
    );
  }
}

final class DirectMatterAddDeviceScreen extends StatefulWidget {
  const DirectMatterAddDeviceScreen({
    required this.controller,
    required this.deviceStore,
    super.key,
  });

  final DirectMatterController controller;
  final DirectDeviceStore deviceStore;

  @override
  State<DirectMatterAddDeviceScreen> createState() =>
      _DirectMatterAddDeviceScreenState();
}

final class _DirectMatterAddDeviceScreenState
    extends State<DirectMatterAddDeviceScreen> {
  final TextEditingController _name = TextEditingController(
    text: 'دستگاه خانه',
  );
  final TextEditingController _payload = TextEditingController();
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _adding = false;
  bool _cancelling = false;
  int _commissionGeneration = 0;
  String? _error;
  String _stage = 'کد روی دستگاه را اسکن کنید';
  int _step = 0;
  bool _showPassword = false;
  final _credentials = const WifiCredentialStore();
  bool _rememberWifi = true;
  bool _discovering = false;
  bool _sharedDevice = false;
  String? _discoveryNotice;
  DirectMatterDevice? _pendingDevice;

  @override
  void initState() {
    super.initState();
    _restoreWifi();
  }

  Future<void> _restoreWifi() async {
    try {
      final ssid = await _credentials.lastSsid();
      if (ssid == null || !mounted || _ssid.text.isNotEmpty) return;
      await _selectWifi(ssid);
    } catch (_) {
      /* Secure storage failure must not block manual commissioning. */
    }
  }

  Future<void> _selectWifi(String ssid) async {
    _ssid.text = ssid;
    _password.clear();
    try {
      final password = await _credentials.password(ssid);
      if (mounted && _ssid.text == ssid)
        setState(() => _password.text = password ?? '');
    } catch (_) {
      if (mounted)
        setState(
          () => _discoveryNotice =
              'رمز ذخیره‌شده در دسترس نیست. رمز وای‌فای را وارد کنید.',
        );
    }
  }

  Future<void> _useCurrentWifi() async {
    if (_discovering || _adding) return;
    setState(() {
      _discovering = true;
      _error = null;
      _discoveryNotice = 'در حال دریافت وای‌فای متصل گوشی…';
    });
    try {
      final network = await onboardingChannel.invokeMapMethod<String, Object?>(
        'currentWifi',
      );
      if (!mounted) return;
      final ssid = network?['ssid'];
      if (ssid is! String || ssid.isEmpty)
        throw const FormatException('Missing connected SSID');
      await _selectWifi(ssid);
      if (!mounted) return;
      final saved = await _credentials.password(ssid);
      if (!mounted || _ssid.text != ssid) return;
      setState(
        () => _discoveryNotice = saved == null
            ? 'شبکه فعلی گوشی انتخاب شد. رمز وای‌فای را وارد کنید.'
            : 'شبکه فعلی گوشی و رمز ذخیره‌شده انتخاب شدند.',
      );
    } catch (_) {
      if (mounted)
        setState(
          () => _discoveryNotice = 'شبکه فعلی گوشی شناسایی نشد. شبکه را انتخاب کنید یا نام آن را وارد کنید.',
        );
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _discover(String method) async {
    if (_discovering) return;
    setState(() {
      _discovering = true;
      _error = null;
      _discoveryNotice = method == 'readMatterNfc'
          ? 'گوشی را نزدیک برچسب NFC دستگاه نگه دارید…'
          : 'در حال جست‌وجو…';
    });
    try {
      final response = await onboardingChannel.invokeMethod<Object?>(method);
      if (!mounted) return;
      if (method == 'readMatterNfc') {
        setState(() {
          _payload.text = response as String;
          _discoveryNotice = 'کد NFC دریافت شد.';
        });
        return;
      }
      final wifiResponse = response as Map<Object?, Object?>;
      final rawItems = wifiResponse['networks'] as List<Object?>;
      final items = rawItems.cast<Map<Object?, Object?>>();
      setState(
        () => _discoveryNotice = items.isEmpty
            ? 'شبکه‌ای پیدا نشد. دوباره جست‌وجو کنید یا نام شبکه را وارد کنید.'
            : wifiResponse['fresh'] != true
            ? 'آخرین شبکه‌های دیده‌شده؛ اسکن تازه فعلاً در دسترس نیست.'
            : null,
      );
      if (items.isEmpty) return;
      // Radio discovery is finished; choosing a result must not leave a spinner
      // animating behind the modal or block the next stage indefinitely.
      setState(() => _discovering = false);
      final selected = await showModalBottomSheet<Map<Object?, Object?>>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .6,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: AppText('انتخاب وای‌فای'),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final item in items)
                        ListTile(
                          leading: const Icon(Icons.wifi),
                          title: AppText(item['ssid'] as String),
                          subtitle: AppText(
                            (item['frequency'] as int) < 3000 ? '۲٫۴ گیگاهرتز' : '۵ یا ۶ گیگاهرتز. سازگاری دستگاه را بررسی کنید.',
                          ),
                          onTap: () => Navigator.pop(context, item),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;
      await _selectWifi(selected['ssid'] as String);
    } catch (error) {
      if (mounted) setState(() => _error = onboardingError(error));
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  @override
  void dispose() {
    _commissionGeneration++;
    if (_adding && _pendingDevice == null) {
      unawaited(
        _releaseCommissioning().then<void>((_) {}, onError: (Object _) {}),
      );
    }
    if (_discovering)
      unawaited(
        onboardingChannel
            .invokeMethod<void>('cancelDiscovery')
            .catchError((Object _) {}),
      );
    _name.dispose();
    _payload.dispose();
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final payload = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _DirectMatterQrScanner()),
    );
    if (payload != null && mounted) {
      setState(() {
        _payload.text = payload;
        _stage = 'کد دریافت شد';
      });
    }
  }

  Future<bool> _releaseCommissioning() async {
    final controller = widget.controller;
    if (controller is CommissioningRecoveryController) {
      return await (controller as CommissioningRecoveryController)
          .cancelCommissioning()
          .timeout(const Duration(seconds: 5));
    } else if (_sharedDevice) {
      return await onboardingChannel
              .invokeMethod<bool>('cancelCommissioning')
              .timeout(const Duration(seconds: 5)) ??
          false;
    }
    return false;
  }

  Future<void> _cancelCommissioning() async {
    if (_cancelling || _pendingDevice != null) return;
    var released = false;
    setState(() => _cancelling = true);
    try {
      final alreadyCommissioned = await _releaseCommissioning();
      if (alreadyCommissioned || _pendingDevice != null) return;
      _commissionGeneration++;
      released = true;
      if (mounted)
        setState(() {
          _stage = 'اتصال متوقف شد. می‌توانید دوباره تلاش کنید.';
          _error = null;
        });
    } catch (_) {
      if (mounted)
        setState(() => _error = 'توقف اتصال کامل نشد. دوباره تلاش کنید.');
    } finally {
      if (mounted)
        setState(() {
          if (released) _adding = false;
          _cancelling = false;
        });
    }
  }

  Future<DirectMatterCommissionResult> _awaitCommission(
    Future<DirectMatterCommissionResult> task,
    int generation,
  ) async {
    try {
      return await task.timeout(const Duration(seconds: 140));
    } on TimeoutException {
      if (!mounted || generation != _commissionGeneration) rethrow;
      // Cancellation can race successful commissioning. Keep its original
      // result so a paired node is persisted even if discovery ran late.
      final alreadyCommissioned = await _releaseCommissioning();
      if (alreadyCommissioned) return task.timeout(const Duration(seconds: 5));
      rethrow;
    }
  }

  Future<void> _commission() async {
    if (_adding || _cancelling) return;
    final name = _name.text.trim();
    final payload = _payload.text.trim();
    final ssid = _ssid.text;
    if (name.isEmpty ||
        !payload.startsWith('MT:') ||
        (!_sharedDevice && ssid.isEmpty)) {
      setState(() {
        _error = 'نام دستگاه، کد اتصال و نام شبکه وای‌فای را بررسی کنید.';
      });
      return;
    }

    final generation = ++_commissionGeneration;
    setState(() {
      _adding = true;
      _error = null;
      _stage = _pendingDevice == null
          ? 'در حال اتصال دستگاه… گوشی را نزدیک آن نگه دارید.'
          : 'در حال ذخیره دستگاه…';
    });
    try {
      if (_pendingDevice == null) {
        final DirectMatterCommissionResult result;
        if (_sharedDevice) {
          final task = onboardingChannel
              .invokeMapMethod<Object?, Object?>('commissionWifi', {
                'setupPayload': payload,
                'ssid': '',
                'password': '',
                'onNetwork': true,
              })
              .then((response) {
                if (response == null)
                  throw const FormatException('Missing commissioning result');
                return DirectMatterCommissionResult.fromMap(response);
              });
          result = await _awaitCommission(task, generation);
        } else {
          result = await _awaitCommission(
            widget.controller.commissionWifi(
              setupPayload: payload,
              ssid: ssid,
              password: _password.text,
            ),
            generation,
          );
        }
        if (!mounted || generation != _commissionGeneration) return;
        _pendingDevice = DirectMatterDevice(
          nodeId: result.nodeId,
          name: name,
          onOffEndpoints: result.onOffEndpoints,
        );
      }
      final device = _pendingDevice!;
      await widget.deviceStore.save(device);
      if (!_sharedDevice) {
        try {
          if (_rememberWifi) {
            await _credentials.remember(ssid, _password.text);
          } else {
            await _credentials.forget(ssid);
          }
        } catch (_) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: AppText('دستگاه اضافه شد، اما رمز وای‌فای ذخیره نشد.'),
              ),
            );
        }
      }
      if (mounted) {
        setState(() {
          _stage = 'دستگاه اضافه شد';
          _adding = false;
          _pendingDevice = null;
        });
        Navigator.of(context).pop(device);
      }
    } catch (error) {
      if (!mounted || generation != _commissionGeneration) return;
      if (error is TimeoutException && _pendingDevice == null) {
        if (mounted)
          setState(
            () => _error = 'مهلت اتصال تمام شد. حالت اتصال دستگاه را بررسی کنید و دوباره تلاش کنید.',
          );
        return;
      }
      if (mounted) {
        setState(() {
          _error = error.toString();
          _stage = _pendingDevice == null
              ? 'اتصال دستگاه کامل نشد'
              : 'دستگاه متصل شد. اطلاعات آن ذخیره نشد.';
        });
      }
    } finally {
      if (mounted && generation == _commissionGeneration) {
        setState(() => _adding = false);
      }
    }
  }

  void _next() {
    if (_step == 0 && !_payload.text.trim().startsWith('MT:')) {
      setState(
        () =>
            _error = 'کد QR معتبر Matter را اسکن کنید یا متن آن را وارد کنید.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _step++;
      _error = null;
    });
    if (_step == 2 && !_sharedDevice) unawaited(_useCurrentWifi());
  }

  @override
  Widget build(BuildContext context) {
    const titles = <String>['کد اتصال', 'آماده‌سازی دستگاه', 'وای‌فای خانه'];
    return PopScope(
      canPop: !_adding && _pendingDevice == null,
      child: Scaffold(
        appBar: AppBar(
          title: const AppText('افزودن دستگاه'),
          leading: BackButton(
            onPressed: () {
              if (_adding) {
                if (!_cancelling && _pendingDevice == null)
                  unawaited(_cancelCommissioning());
                return;
              }
              if (_pendingDevice != null) return;
              if (_step > 0) {
                setState(() {
                  _step--;
                  _error = null;
                });
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: <Widget>[
            _CommissioningProgress(currentStep: _step, shared: _sharedDevice),
            const SizedBox(height: 20),
            AppText(
              _sharedDevice && _step == 2 ? 'نام دستگاه' : titles[_step],
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 24),
            if (_step == 0) ...<Widget>[
              Card(
                color: ManisaColors.softMint,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 52,
                        color: ManisaColors.teal,
                      ),
                      const SizedBox(height: 12),
                      AppText(
                        _sharedDevice
                            ? 'کد QR موقت را از گوشی صاحب دستگاه اسکن کنید. وارد کردن رمز وای‌فای لازم نیست.'
                            : 'کد QR روی دستگاه یا جعبه را اسکن کنید. هنگام درخواست، به دوربین اجازه دهید.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _discovering ? null : _scan,
                        child: const AppText('اسکن کد QR'),
                      ),
                    ],
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const AppText('دستگاه اشتراکی'),
                value: _sharedDevice,
                onChanged: _discovering
                    ? null
                    : (value) => setState(() {
                        _sharedDevice = value;
                      }),
              ),
              const Divider(),
              const SizedBox(height: 12),
              AppText(
                'روش‌های دیگر',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              if (!_sharedDevice) ...[
                OutlinedButton.icon(
                  onPressed: _discovering
                      ? null
                      : () => _discover('readMatterNfc'),
                  icon: const Icon(Icons.nfc),
                  label: const AppText('خواندن تگ NFC'),
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _payload,
                textDirection: TextDirection.ltr,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.tr('متن کد QR'),
                  hintText: 'MT:…',
                ),
              ),
            ],
            if (_step == 1) ...<Widget>[
              const Icon(Icons.bluetooth_searching, size: 64),
              const SizedBox(height: 16),
              AppText(
                _sharedDevice
                    ? 'گوشی را به شبکه دستگاه وصل کنید و از کد معتبر استفاده کنید. بازنشانی دستگاه لازم نیست.'
                    : 'دستگاه را روشن و گوشی را نزدیک آن نگه دارید.',
              ),
              const SizedBox(height: 16),
              if (!_sharedDevice)
                const AppText(
                  'طبق راهنمای دستگاه، حالت اتصال را فعال کنید. بازنشانی کارخانه تنظیمات دستگاه را پاک می‌کند.',
                ),
              const SizedBox(height: 16),
              if (!_sharedDevice)
                const AppText(
                  'بلوتوث و وای‌فای را روشن کنید. در صورت درخواست، دسترسی به دستگاه‌های نزدیک را بدهید. در نسخه‌های قدیمی اندروید ممکن است مجوز موقعیت مکانی هم لازم باشد.',
                ),
            ],
            if (_step == 2) ...<Widget>[
              if (!_sharedDevice) ...[
                const AppText(
                  'شبکه خانه را انتخاب کنید. بیشتر دستگاه‌ها با وای‌فای ۲٫۴ گیگاهرتز کار می‌کنند.',
                ),
                OutlinedButton.icon(
                  onPressed: _discovering || _adding ? null : _useCurrentWifi,
                  icon: const Icon(Icons.wifi),
                  label: const AppText('استفاده از وای‌فای متصل گوشی'),
                ),
                OutlinedButton.icon(
                  onPressed: _discovering || _adding
                      ? null
                      : () => _discover('scanWifi'),
                  icon: const Icon(Icons.wifi_find),
                  label: const AppText('نمایش شبکه‌های وای‌فای'),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _ssid,
                  onChanged: (_) {
                    _password.clear();
                  },
                  enabled: !_adding && _pendingDevice == null,
                  textDirection: TextDirection.ltr,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: context.tr('نام شبکه وای‌فای'),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  enabled: !_adding && _pendingDevice == null,
                  textDirection: TextDirection.ltr,
                  obscureText: !_showPassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: context.tr('رمز وای‌فای'),
                    suffixIcon: IconButton(
                      tooltip: context.tr(
                        _showPassword ? 'پنهان‌کردن رمز' : 'نمایش رمز',
                      ),
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                      icon: Icon(
                        _showPassword ? Icons.visibility_off : Icons.visibility,
                      ),
                    ),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _rememberWifi,
                  title: const AppText('ذخیره رمز روی این گوشی'),
                  onChanged: _adding
                      ? null
                      : (value) =>
                            setState(() => _rememberWifi = value ?? false),
                ),
                TextButton(
                  onPressed: _adding
                      ? null
                      : () async {
                          try {
                            await _credentials.forget(_ssid.text);
                            if (mounted)
                              setState(() {
                                _password.clear();
                                _rememberWifi = false;
                                _discoveryNotice = 'رمز ذخیره‌شده پاک شد.';
                              });
                          } catch (_) {
                            if (mounted)
                              setState(
                                () => _error =
                                    'رمز ذخیره‌شده حذف نشد. دوباره تلاش کنید.',
                              );
                          }
                        },
                  child: const AppText('پاک‌کردن رمز ذخیره‌شده این شبکه'),
                ),
              ],
              const SizedBox(height: 20),
              TextField(
                controller: _name,
                enabled: !_adding && _pendingDevice == null,
                decoration: InputDecoration(
                  labelText: context.tr('نام دستگاه'),
                  helperText: context.tr('مثلاً کلید پذیرایی'),
                ),
              ),
              const SizedBox(height: 20),
              if (_adding) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: AppText(_stage)),
            ],
            if (_discovering) ...[
              const LinearProgressIndicator(),
              TextButton(
                onPressed: () =>
                    onboardingChannel.invokeMethod<void>('cancelDiscovery'),
                child: const AppText('لغو جست‌وجو'),
              ),
            ],
            if (_discoveryNotice != null) AppText(_discoveryNotice!),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 16),
              _MatterErrorNotice(error: _error!),
            ],
            const SizedBox(height: 24),
            if (_step < 2)
              OutlinedButton(
                onPressed: _discovering ? null : _next,
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: AppText('ادامه'),
                ),
              )
            else
              FilledButton.icon(
                onPressed: _adding || _cancelling || _discovering
                    ? null
                    : _commission,
                icon: const Icon(Icons.add_link),
                label: AppText(
                  _adding
                      ? 'در حال اتصال…'
                      : _pendingDevice != null
                      ? 'ذخیره دوباره'
                      : 'اتصال دستگاه',
                ),
              ),
            if (_adding && _pendingDevice == null)
              TextButton(
                onPressed: _cancelling ? null : _cancelCommissioning,
                child: AppText(
                  _cancelling ? 'در حال پایان‌دادن اتصال…' : 'توقف اتصال',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

final class _CommissioningProgress extends StatelessWidget {
  const _CommissioningProgress({
    required this.currentStep,
    required this.shared,
  });
  final bool shared;

  final int currentStep;

  @override
  Widget build(BuildContext context) {
    const labels = <String>['کد', 'آماده‌سازی', 'وای‌فای'];
    final progress = context.tr(
      'مرحله ${toPersianDigits(currentStep + 1)} از ۳',
    );
    final step = context.tr(
      shared && currentStep == 2 ? 'نام دستگاه' : labels[currentStep],
    );
    return Semantics(
      label: '$progress. $step',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: <Widget>[
              Text(
                progress,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: ManisaColors.tealPressed),
              ),
              Text(
                step,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: ManisaColors.mutedInk),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: List<Widget>.generate(3, (index) {
              final complete = index <= currentStep;
              return Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(end: index == 2 ? 0 : 6),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 5,
                    decoration: BoxDecoration(
                      color: complete
                          ? ManisaColors.teal
                          : ManisaColors.outline,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

final class _MatterErrorNotice extends StatelessWidget {
  const _MatterErrorNotice({required this.error});
  final String error;

  String get message {
    if (error.startsWith('Could not load home'))
      return 'اطلاعات خانه بارگیری نشد. دوباره تلاش کنید.';
    if (error.contains('matter_ble_failed'))
      return 'دستگاه پیدا نشد. گوشی را نزدیک دستگاه ببرید و بلوتوث و حالت اتصال دستگاه را بررسی کنید.';
    if (error.startsWith('Remove failed'))
      return 'حذف تایید نشد و دستگاه هنوز در فهرست است. اتصال را بررسی کنید و دوباره تلاش کنید.';
    if (error.startsWith('Command failed'))
      return 'تغییر وضعیت تایید نشد. وضعیت دستگاه را دوباره بررسی کنید.';
    if (error.startsWith('Sensor read failed'))
      return 'مقدار تازه‌ای از سنسور دریافت نشد. اتصال دستگاه را بررسی کنید و دوباره تلاش کنید.';
    if (error.startsWith('Color command failed'))
      return 'رنگ جدید تایید نشد. برای دیدن رنگ دستگاه، وضعیت را دوباره بررسی کنید.';
    if (error.startsWith('Level command failed'))
      return 'شدت نور جدید تایید نشد. وضعیت دستگاه را دوباره بررسی کنید.';
    if (error.startsWith('Could not save discovered channels'))
      return 'کنترل‌های جدید دستگاه ذخیره نشدند. وضعیت را دوباره بررسی کنید.';
    if (error.startsWith('Could not refresh') || error.startsWith('Realtime'))
      return 'وضعیت تازه‌ای دریافت نشد. برق دستگاه و اتصال به شبکه خانه را بررسی کنید.';
    if (error.contains('initialization') || error.contains('not available'))
      return 'مانیسا نتوانست اتصال را برقرار کند. مجوزهای برنامه را بررسی کنید و دوباره تلاش کنید.';
    if (error.contains('PlatformException') ||
        error.contains('Exception') ||
        error.contains('Error'))
      return 'این مرحله کامل نشد. اتصال و مجوزهای برنامه را بررسی کنید و دوباره تلاش کنید.';
    return ManisaCopy.translations.containsKey(error)
        ? error
        : 'مشکلی پیش آمد. دوباره تلاش کنید.';
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      AppText(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      if (message != error)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const AppText('اطلاعات فنی برای پشتیبانی'),
          children: <Widget>[
            SelectableText(
              // Native exception messages can contain setup data; expose only
              // the error code, never Wi-Fi credentials or onboarding payloads.
              RegExp(r'matter_[a-z_]+').firstMatch(error)?.group(0) ??
                  'connection_failed',
              textDirection: TextDirection.ltr,
            ),
          ],
        ),
    ],
  );
}

final class _DirectMatterQrScanner extends StatefulWidget {
  const _DirectMatterQrScanner();

  @override
  State<_DirectMatterQrScanner> createState() => _DirectMatterQrScannerState();
}

final class _DirectMatterQrScannerState extends State<_DirectMatterQrScanner> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const AppText('اسکن کد QR')),
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          MobileScanner(onDetect: _onDetect),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 3,
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 24,
            right: 24,
            bottom: 36,
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: AppText(
                  'کد QR دستگاه را داخل کادر قرار دهید.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue;
    if (raw == null || !raw.startsWith('MT:')) return;
    _handled = true;
    Navigator.of(context).pop(raw);
  }
}

final class _RoomNameDialog extends StatefulWidget {
  const _RoomNameDialog({
    required this.title,
    required this.actionLabel,
    required this.reservedNames,
    this.initialName = '',
  });

  final String title;
  final String actionLabel;
  final String initialName;
  final Set<String> reservedNames;

  @override
  State<_RoomNameDialog> createState() => _RoomNameDialogState();
}

final class _RoomNameDialogState extends State<_RoomNameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'نام اتاق را وارد کنید.');
      return;
    }
    final normalized = name.toLowerCase();
    if (widget.reservedNames
        .map((item) => item.trim().toLowerCase())
        .contains(normalized)) {
      setState(() => _error = 'اتاقی با این نام وجود دارد.');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: AppText(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 40,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        labelText: context.tr('نام اتاق'),
        helperText: context.tr('مثلاً پذیرایی یا اتاق خواب'),
        errorText: _error == null ? null : context.tr(_error!),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const AppText('انصراف'),
      ),
      FilledButton(onPressed: _submit, child: AppText(widget.actionLabel)),
    ],
  );
}

final class _HomeNameDialog extends StatefulWidget {
  const _HomeNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_HomeNameDialog> createState() => _HomeNameDialogState();
}

final class _HomeNameDialogState extends State<_HomeNameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'نام خانه را وارد کنید.');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const AppText('نام خانه'),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 40,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        labelText: context.tr('نام خانه'),
        helperText: context.tr('مثلاً خانه ما'),
        errorText: _error == null ? null : context.tr(_error!),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const AppText('انصراف'),
      ),
      FilledButton(onPressed: _submit, child: const AppText('ذخیره')),
    ],
  );
}

final class _RenameDeviceDialog extends StatefulWidget {
  const _RenameDeviceDialog({
    required this.initialName,
    required this.onSave,
    this.title = 'تغییر نام دستگاه',
    this.emptyMessage = 'نام دستگاه را وارد کنید.',
  });
  final String title;
  final String emptyMessage;
  final String initialName;
  final Future<void> Function(String name) onSave;

  @override
  State<_RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

final class _RenameDeviceDialogState extends State<_RenameDeviceDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = widget.emptyMessage);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(name);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = 'نام ذخیره نشد. دوباره تلاش کنید.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: AppText(widget.title),
      content: SingleChildScrollView(
        child: TextField(
          controller: _name,
          autofocus: true,
          enabled: !_saving,
          maxLength: 60,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: widget.title == 'تغییر نام خروجی'
                ? 'نام خروجی'
                : 'نام دستگاه',
            helperText: widget.title == 'تغییر نام خروجی'
                ? 'مثلاً خروجی ۱ اتاق کودک'
                : 'مثلاً کلید پذیرایی',
            errorText: _error == null ? null : context.tr(_error!),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const AppText('انصراف'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: AppText(_saving ? 'در حال ذخیره…' : 'ذخیره'),
        ),
      ],
    ),
  );
}

final class _ChannelNamesDialog extends StatefulWidget {
  const _ChannelNamesDialog({
    required this.device,
    required this.onSave,
    required this.onTest,
    required this.canTest,
  });
  final DirectMatterDevice device;
  final Future<void> Function(Map<int, String> names) onSave;
  final Future<void> Function(int endpoint) onTest;
  final bool Function(int endpoint) canTest;

  @override
  State<_ChannelNamesDialog> createState() => _ChannelNamesDialogState();
}

final class _ChannelNamesDialogState extends State<_ChannelNamesDialog> {
  late final Map<int, TextEditingController> _names =
      <int, TextEditingController>{
        for (
          var index = 0;
          index < widget.device.onOffEndpoints.length;
          index++
        )
          widget.device.onOffEndpoints[index]: TextEditingController(
            text: widget.device.channelName(
              widget.device.onOffEndpoints[index],
              index,
            ),
          ),
      };
  bool _saving = false;
  int? _testing;
  String? _error;

  @override
  void dispose() {
    for (final controller in _names.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _testing != null) return;
    final names = <int, String>{};
    for (final entry in _names.entries) {
      final name = entry.value.text.trim();
      if (name.isEmpty) {
        setState(() => _error = 'برای هر خروجی یک نام وارد کنید.');
        return;
      }
      names[entry.key] = name;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(names);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = 'نام خروجی‌ها ذخیره نشد. دوباره تلاش کنید.';
        });
    }
  }

  Future<void> _test(int endpoint) async {
    if (_saving || _testing != null || !widget.canTest(endpoint)) return;
    setState(() {
      _testing = endpoint;
      _error = null;
    });
    await widget.onTest(endpoint);
    if (mounted) setState(() => _testing = null);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && _testing == null,
    child: AlertDialog(
      title: const AppText('نام خروجی‌ها'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const AppText(
              'برای تشخیص هر خروجی، آن را با دکمه «امتحان این خروجی» آزمایش کنید.',
            ),
            const SizedBox(height: 16),
            for (
              var index = 0;
              index < widget.device.onOffEndpoints.length;
              index++
            ) ...<Widget>[
              TextField(
                controller: _names[widget.device.onOffEndpoints[index]],
                enabled: !_saving && _testing == null,
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: context.tr('خروجی ${toPersianDigits(index + 1)}'),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed:
                      widget.canTest(widget.device.onOffEndpoints[index]) &&
                          !_saving &&
                          _testing == null
                      ? () => _test(widget.device.onOffEndpoints[index])
                      : null,
                  icon: _testing == widget.device.onOffEndpoints[index]
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.power_settings_new),
                  label: AppText(
                    _testing == widget.device.onOffEndpoints[index]
                        ? 'در حال امتحان…'
                        : 'امتحان این خروجی',
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (_error != null)
              AppText(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving || _testing != null
              ? null
              : () => Navigator.of(context).pop(),
          child: const AppText('انصراف'),
        ),
        FilledButton(
          onPressed: _saving || _testing != null ? null : _save,
          child: AppText(_saving ? 'در حال ذخیره…' : 'ذخیره'),
        ),
      ],
    ),
  );
}
