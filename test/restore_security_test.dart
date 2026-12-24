import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trefoil/core/profile/config_builder.dart';
import 'package:trefoil/core/profile/profile_store.dart';
import 'package:trefoil/core/profile/routing.dart';
import 'package:trefoil/core/tunnel_channel.dart';
import 'package:trefoil/core/tunnel_controller.dart';
import 'package:trefoil/core/tunnel_status.dart';

class _Channel extends TunnelChannel {
  final _status = StreamController<TunnelStatus>.broadcast();
  final _logs = StreamController<List<CoreLogEntry>>.broadcast();
  final _groups = StreamController<List<OutboundGroup>>.broadcast();
  final _traffic = StreamController<TrafficSplit>.broadcast();

  @override
  Stream<TunnelStatus> get status => _status.stream;
  @override
  Stream<List<CoreLogEntry>> get logs => _logs.stream;
  @override
  Stream<List<OutboundGroup>> get groups => _groups.stream;
  @override
  Stream<TrafficSplit> get trafficSplit => _traffic.stream;
  @override
  Future<TunnelStatus> currentStatus() async => TunnelStatus.disconnected;

  @override
  Future<String> decryptBackup({required String data, required String password}) async => data;

  Future<void> close() async {
    await _status.close();
    await _logs.close();
    await _groups.close();
    await _traffic.close();
  }
}

/// Fails the next [failures] saves, as a full disk would.
class _FlakyStore extends ProfileStore {
  _FlakyStore({super.directory});

  int failures = 0;

  @override
  Future<void> save(ProfileData data) {
    if (failures > 0) {
      failures--;
      return Future.error(const FileSystemException('No space left on device'));
    }
    return super.save(data);
  }
}

void main() {
  late Directory dir;
  late _Channel channel;
  late _FlakyStore store;
  late TunnelController controller;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('trefoil-restore');
    channel = _Channel();
    store = _FlakyStore(directory: dir);
    controller = TunnelController(channel: channel, store: store);
    await controller.init();
  });

  tearDown(() async {
    controller.dispose();
    await channel.close();
    dir.deleteSync(recursive: true);
  });

  // A backup is a file that can come from anywhere. Restoring one used to switch off
  // certificate checks, put the local proxies on the network without a login and
  // open the control API with the backup's secret, all without a word.
  test('a backup cannot switch on what opens the device up', () async {
    final backup = store.encode(
      ProfileData(
        insecureDownloads: true,
        settings: ConfigBuilder(
          routing: const RoutingSettings(),
          mixedPort: 2080,
          shareInLocalNetwork: true,
          localProxyAuth: false,
          allowInsecure: true,
          clashApiPort: 9090,
          clashApiSecret: 'from-the-backup',
        ),
      ),
    );
    await controller.importBackup(jsonEncode(backup), '');

    expect(controller.insecureDownloads, isFalse);
    final saved = await ProfileStore(directory: dir).load();
    expect(saved.insecureDownloads, isFalse);
    for (final settings in [controller.settings, saved.settings!]) {
      expect(settings.allowInsecure, isFalse);
      expect(settings.shareInLocalNetwork, isFalse);
      expect(settings.localProxyAuth, isTrue);
      expect(settings.localProxyLocked, isTrue, reason: 'a login is minted for the proxy');
      expect(settings.clashApiPort, 0);
      expect(settings.clashApiSecret, isEmpty);
      // Everything else comes across.
      expect(settings.mixedPort, 2080);
    }
  });

  test('what this device already has open stays open through a restore', () async {
    await controller.updateSettings(
      controller.settings.copyWith(allowInsecure: true, clashApiPort: 9090, clashApiSecret: 'mine'),
    );
    final backup = store.encode(
      ProfileData(settings: ConfigBuilder(routing: const RoutingSettings())),
    );
    await controller.importBackup(jsonEncode(backup), '');
    expect(controller.settings.allowInsecure, isTrue);
    expect(controller.settings.clashApiPort, 9090);
    expect(controller.settings.clashApiSecret, 'mine');
  });

  test('a withdrawn IP lookup permission reaches the disk even after a failed save', () async {
    await controller.setIpRoute(true);
    expect((await ProfileStore(directory: dir).load()).ipRoute, isTrue);

    store.failures = 1;
    await controller.setIpRoute(false);
    expect(controller.ipRoute, isFalse);
    // Saved again on its own, without waiting for some other change.
    await Future<void>.delayed(const Duration(seconds: 3));
    expect((await ProfileStore(directory: dir).load()).ipRoute, isFalse);
  });
}
