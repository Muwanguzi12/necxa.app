import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/services/device_health_service.dart';
import 'package:necxa_flutter/services/necxa_assistant_index_service.dart';

void main() {
  group('DeviceHealthService & DeviceBatterySnapshot', () {
    test('activates Battery Saver automatically on low unplugged battery or warm device', () {
      const healthy = DeviceBatterySnapshot(
        level: 78,
        isCharging: false,
        temperatureC: 33.5,
        isPowerSaveMode: false,
        thermalStatus: 0,
      );
      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.auto,
          snapshot: healthy,
        ),
        isFalse,
      );

      const lowUnplugged = DeviceBatterySnapshot(
        level: 19,
        isCharging: false,
        temperatureC: 34.0,
      );
      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.auto,
          snapshot: lowUnplugged,
        ),
        isTrue,
      );

      const lowCharging = DeviceBatterySnapshot(
        level: 18,
        isCharging: true,
        temperatureC: 34.0,
      );
      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.auto,
          snapshot: lowCharging,
        ),
        isFalse,
      );

      const warmDevice = DeviceBatterySnapshot(
        level: 85,
        isCharging: true,
        temperatureC: 40.5,
      );
      expect(warmDevice.thermalLevel, equals(DeviceThermalLevel.warm));
      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.auto,
          snapshot: warmDevice,
        ),
        isTrue,
      );
    });

    test('respects explicit Always On and Off overrides', () {
      const healthy = DeviceBatterySnapshot(level: 95, temperatureC: 30.0);
      const hot = DeviceBatterySnapshot(level: 10, temperatureC: 44.0);

      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.alwaysOn,
          snapshot: healthy,
        ),
        isTrue,
      );
      expect(
        DeviceHealthService.evaluateBatterySaverActive(
          preference: BatterySaverPreference.off,
          snapshot: hot,
        ),
        isFalse,
      );
    });

    test('detects night comfort hours correctly', () {
      expect(
        DeviceHealthService.isNightComfortWindow(
          now: DateTime(2026, 12, 19, 22, 30),
        ),
        isTrue,
      );
      expect(
        DeviceHealthService.isNightComfortWindow(
          now: DateTime(2026, 12, 19, 5, 15),
        ),
        isTrue,
      );
      expect(
        DeviceHealthService.isNightComfortWindow(
          now: DateTime(2026, 12, 19, 14, 0),
        ),
        isFalse,
      );
    });

    test('updates snapshot via configureForTesting telemetry reader', () async {
      final service = DeviceHealthService.instance;
      service.configureForTesting(
        preference: BatterySaverPreference.auto,
        reader: () async => {
          'level': 14,
          'isCharging': false,
          'temperatureC': 43.4,
          'isPowerSaveMode': true,
          'thermalStatus': 3,
        },
      );
      await service.refreshTelemetry();

      expect(service.snapshot.level, equals(14));
      expect(service.snapshot.thermalLevel, equals(DeviceThermalLevel.hot));
      expect(service.isBatterySaverActive, isTrue);
      expect(service.shouldAutoPlayVideos, isFalse);
      expect(service.shouldPreloadVideos, isFalse);
      expect(service.allowAmbientFeedWakeLock, isFalse);
      expect(service.liveRefreshInterval, equals(const Duration(seconds: 45)));
      expect(service.syncPulseInterval, equals(const Duration(minutes: 10)));
    });

    test('Necxa AI Assistant answers battery and user health guidance queries', () {
      const snapshot = NecxaLiveIndexSnapshot(
        isAuthenticated: true,
        activeScreen: 'home',
        activeScreenLabel: 'Property',
        activePropertyFilter: 'all',
        searchQuery: '',
        totalProperties: 5,
        filteredProperties: 5,
        verifiedProperties: 3,
        propertyFilterCounts: {'all': 5},
        propertyLocations: ['Kampala'],
        indexedProperties: [],
        availableDriversCount: 1,
        myTransportOrdersCount: 0,
        isDriver: false,
        chatRoomsCount: 0,
        displayName: 'Tester',
        isArtist: false,
      );

      final reply = NecxaAssistantIndexService.tryAnswer(
        'How does Necxa protect battery and user health?',
        snapshot,
      );
      expect(reply, isNotNull);
      expect(reply!.text, contains('20-20-20'));
      expect(reply.text, contains('Battery Saver'));
      expect(
        reply.actions.any((a) => a.route == 'device-health'),
        isTrue,
      );
    });
  });
}
