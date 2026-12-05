import 'package:flutter/services.dart';

final class MatterFirmwareInfo {
  const MatterFirmwareInfo({
    required this.vendorId,
    required this.productId,
    required this.hardwareVersion,
    required this.build,
    required this.version,
    required this.requestorEndpoint,
    required this.updateState,
  });

  final int vendorId;
  final int productId;
  final int hardwareVersion;
  final int build;
  final String version;
  final int? requestorEndpoint;
  final int? updateState;

  // Unknown and Idle are the only states in which a fresh request is allowed.
  bool get canAnnounce => updateState == 0 || updateState == 1;
}

abstract interface class MatterFirmwareController {
  Future<MatterFirmwareInfo> readFirmware(int nodeId);

  Future<void> announceFirmware({
    required int nodeId,
    required int requestorEndpoint,
    required int providerNodeId,
    required int providerEndpoint,
    required int providerVendorId,
  });
}

mixin PlatformMatterFirmware on Object implements MatterFirmwareController {
  MethodChannel get firmwareChannel;

  @override
  Future<MatterFirmwareInfo> readFirmware(int nodeId) async {
    final raw = await firmwareChannel.invokeMapMethod<String, Object?>(
      'readFirmware',
      {'nodeId': nodeId},
    );
    if (raw case {
      'vendorId': final int vendorId,
      'productId': final int productId,
      'hardwareVersion': final int hardwareVersion,
      'build': final int build,
      'version': final String version,
      'requestorEndpoint': final int? endpoint,
      'updateState': final int? state,
    }) {
      return MatterFirmwareInfo(
        vendorId: vendorId,
        productId: productId,
        hardwareVersion: hardwareVersion,
        build: build,
        version: version,
        requestorEndpoint: endpoint,
        updateState: state,
      );
    }
    throw const FormatException('Invalid Matter firmware information');
  }

  @override
  Future<void> announceFirmware({
    required int nodeId,
    required int requestorEndpoint,
    required int providerNodeId,
    required int providerEndpoint,
    required int providerVendorId,
  }) => firmwareChannel.invokeMethod<void>('announceFirmware', {
    'nodeId': nodeId,
    'requestorEndpoint': requestorEndpoint,
    'providerNodeId': providerNodeId,
    'providerEndpoint': providerEndpoint,
    'providerVendorId': providerVendorId,
  });
}
