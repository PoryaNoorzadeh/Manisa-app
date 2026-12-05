import 'package:flutter/material.dart';

import 'src/app.dart';
import 'src/core/config/app_config.dart';
import 'src/data/manisa_api.dart';
import 'src/design/manisa_localization.dart';
import 'src/discovery/hub_discovery.dart';
import 'src/matter/backlight_policy.dart';
import 'src/matter/direct_device_store.dart';
import 'src/matter/direct_matter_app.dart';
import 'src/matter/direct_matter_controller.dart';
import 'src/matter/favorite_store.dart';
import 'src/matter/home_profile_store.dart';
import 'src/matter/manual_scene.dart';
import 'src/matter/room_store.dart';
import 'src/realtime/manisa_realtime.dart';
import 'src/security/token_store.dart';
import 'src/state/app_controller.dart';
import 'src/updates/firmware_notifications.dart';

@pragma('vm:entry-point')
Future<void> manisaFirmwareBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  await checkFirmwareInBackground();
}

void main() {
  final config = AppConfig.fromEnvironment();

  if (config.mode == ManisaOperatingMode.directMatter) {
    runApp(
      ManisaDirectApp(
        controller: const PlatformDirectMatterController(),
        deviceStore: PreferencesDirectDeviceStore(),
        favoriteStore: PreferencesFavoriteStore(),
        homeStore: PreferencesHomeProfileStore(),
        roomStore: PreferencesRoomStore(),
        localeStore: PreferencesLocaleStore(),
        backlightStore: PreferencesBacklightStore(),
        sceneStore: PreferencesSceneStore(),
      ),
    );
    return;
  }

  final discovery = MdnsHubDiscovery(fallback: config.hubUri);
  final tokenStore = SecureTokenStore();
  final api = HttpManisaApi(discovery, tokenStore: tokenStore);
  final realtime = ManisaRealtime(discovery, tokenStore: tokenStore);
  final controller = AppController(
    api: api,
    realtime: realtime,
    tokenStore: tokenStore,
  );

  runApp(ManisaApp(controller: controller));
}
