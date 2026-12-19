import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'video_preload_manager.dart';

enum BatterySaverPreference { auto, alwaysOn, off }

enum DeviceThermalLevel { normal, warm, hot }

class DeviceBatterySnapshot {
  final int? level;
  final bool isCharging;
  final double? temperatureC;
  final bool isPowerSaveMode;
  final int thermalStatus;

  const DeviceBatterySnapshot({
    this.level,
    this.isCharging = false,
    this.temperatureC,
    this.isPowerSaveMode = false,
    this.thermalStatus = 0,
  });

  factory DeviceBatterySnapshot.fromMap(Map<dynamic, dynamic> map) {
    final rawLevel = map['level'];
    final rawTemp = map['temperatureC'];
    final rawThermal = map['thermalStatus'];
    return DeviceBatterySnapshot(
      level: rawLevel is num ? rawLevel.toInt().clamp(0, 100) : null,
      isCharging: map['isCharging'] == true,
      temperatureC: rawTemp is num ? rawTemp.toDouble() : null,
      isPowerSaveMode: map['isPowerSaveMode'] == true,
      thermalStatus: rawThermal is num ? rawThermal.toInt() : 0,
    );
  }

  DeviceThermalLevel get thermalLevel {
    if (thermalStatus >= 3 || (temperatureC != null && temperatureC! >= 43.0)) {
      return DeviceThermalLevel.hot;
    }
    if (thermalStatus >= 2 || (temperatureC != null && temperatureC! >= 39.5)) {
      return DeviceThermalLevel.warm;
    }
    return DeviceThermalLevel.normal;
  }

  bool get isLowBattery => level != null && !isCharging && level! <= 20;
  bool get isCriticalBattery => level != null && !isCharging && level! <= 15;
}

class GuidanceTip {
  final String title;
  final String summary;

  const GuidanceTip({required this.title, required this.summary});
}

typedef NativeBatteryReader = Future<Map<dynamic, dynamic>?> Function();

class DeviceHealthService extends ChangeNotifier with WidgetsBindingObserver {
  DeviceHealthService._();
  static final DeviceHealthService instance = DeviceHealthService._();

  static const MethodChannel _channel = MethodChannel('com.necxa/device_health');
  static const String _prefBatteryMode = 'necxa_battery_saver_mode';
  static const String _prefBreakMinutes = 'necxa_break_reminder_minutes';
  static const String _prefEyeComfortBanner = 'necxa_eye_comfort_tips_enabled';

  BatterySaverPreference _batteryPreference = BatterySaverPreference.auto;
  int _breakReminderMinutes = 45;
  bool _eyeComfortTipsEnabled = true;

  DeviceBatterySnapshot _snapshot = const DeviceBatterySnapshot();
  bool _isBackgrounded = false;
  bool _initialized = false;
  bool _observerAttached = false;
  Timer? _telemetryTimer;

  // Foreground active screen-time stopwatch (pauses in background)
  final Stopwatch _foregroundStopwatch = Stopwatch();
  Duration _snoozedUntilElapsed = Duration.zero;
  bool _breakDismissedForCycle = false;
  bool _thermalWarningDismissed = false;
  NativeBatteryReader? _overrideReader;

  BatterySaverPreference get batteryPreference => _batteryPreference;
  int get breakReminderMinutes => _breakReminderMinutes;
  bool get eyeComfortTipsEnabled => _eyeComfortTipsEnabled;
  DeviceBatterySnapshot get snapshot => _snapshot;
  bool get isBackgrounded => _isBackgrounded;

  Duration get activeSessionDuration => _foregroundStopwatch.elapsed;

  bool get isBatterySaverActive => evaluateBatterySaverActive(
        preference: _batteryPreference,
        snapshot: _snapshot,
      );

  bool get shouldAutoPlayVideos => !isBatterySaverActive && !_isBackgrounded;
  bool get shouldPreloadVideos => !isBatterySaverActive && !_isBackgrounded;
  bool get allowAmbientFeedWakeLock =>
      !isBatterySaverActive &&
      _snapshot.thermalLevel == DeviceThermalLevel.normal;

  Duration get liveRefreshInterval =>
      isBatterySaverActive ? const Duration(seconds: 45) : const Duration(seconds: 15);

  Duration get syncPulseInterval =>
      isBatterySaverActive ? const Duration(minutes: 10) : const Duration(minutes: 5);

  bool get isBreakReminderDue {
    if (_breakReminderMinutes <= 0 || _isBackgrounded || _breakDismissedForCycle) {
      return false;
    }
    final threshold = Duration(minutes: _breakReminderMinutes);
    final elapsed = _foregroundStopwatch.elapsed;
    return elapsed >= threshold && elapsed >= _snoozedUntilElapsed;
  }

  bool get isThermalWarningActive =>
      !_thermalWarningDismissed &&
      _snapshot.thermalLevel != DeviceThermalLevel.normal;

  static bool evaluateBatterySaverActive({
    required BatterySaverPreference preference,
    required DeviceBatterySnapshot snapshot,
  }) {
    switch (preference) {
      case BatterySaverPreference.alwaysOn:
        return true;
      case BatterySaverPreference.off:
        return false;
      case BatterySaverPreference.auto:
        if (snapshot.isPowerSaveMode) return true;
        if (snapshot.isLowBattery) return true;
        if (snapshot.thermalLevel != DeviceThermalLevel.normal) return true;
        return false;
    }
  }

  static bool isNightComfortWindow({DateTime? now}) {
    final local = (now ?? DateTime.now()).toLocal();
    return local.hour >= 22 || local.hour < 6;
  }

  static const List<GuidanceTip> deviceBatteryTips = [
    GuidanceTip(
      title: 'Avoid heavy streaming while fast-charging',
      summary:
          'Recording live video, applying camera effects, or editing HD clips while charging traps heat and wears the battery faster.',
    ),
    GuidanceTip(
      title: 'Auto-suspend when you switch apps',
      summary:
          'Necxa automatically pauses feed videos, releases wake locks, and slows background polling whenever the app moves to the background.',
    ),
    GuidanceTip(
      title: 'Keep charge between 20% and 85%',
      summary:
          'Try not to drain your battery below 10% regularly. Battery Saver turns on automatically at 20% when unplugged.',
    ),
    GuidanceTip(
      title: 'Dark Mode saves OLED power',
      summary:
          'Necxa uses dark surfaces by default to reduce screen energy draw on OLED displays and lower device heat.',
    ),
  ];

  static const List<GuidanceTip> userSafetyHealthTips = [
    GuidanceTip(
      title: '20-20-20 Eye Protection Rule',
      summary:
          'Every 20 minutes, look at something at least 20 feet away for 20 seconds to relax eye muscles and prevent dry eyes.',
    ),
    GuidanceTip(
      title: 'Posture & Neck Care',
      summary:
          'Hold your phone near chest or eye level instead of bending your neck downward for long stretches, and stretch your wrists regularly.',
    ),
    GuidanceTip(
      title: 'Night Comfort & Sleep Hygiene',
      summary:
          'Lower screen brightness in dim rooms and enable blue-light filtering after 10 PM so scrolling does not disrupt sleep.',
    ),
    GuidanceTip(
      title: 'Road, Ear & Personal Safety',
      summary:
          'Never film, text, or browse feeds while driving, cycling, or crossing roads. Keep earphone volume below 60% to protect hearing.',
    ),
  ];

  @visibleForTesting
  void configureForTesting({
    NativeBatteryReader? reader,
    DeviceBatterySnapshot? snapshot,
    BatterySaverPreference? preference,
    int? breakReminderMinutes,
  }) {
    _overrideReader = reader;
    if (snapshot != null) _snapshot = snapshot;
    if (preference != null) _batteryPreference = preference;
    if (breakReminderMinutes != null) {
      _breakReminderMinutes = breakReminderMinutes;
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    _ensureObserver();
    if (!_isBackgrounded) {
      _foregroundStopwatch.start();
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawMode = prefs.getString(_prefBatteryMode);
      _batteryPreference = BatterySaverPreference.values.firstWhere(
        (m) => m.name == rawMode,
        orElse: () => BatterySaverPreference.auto,
      );
      _breakReminderMinutes = prefs.getInt(_prefBreakMinutes) ?? 45;
      _eyeComfortTipsEnabled = prefs.getBool(_prefEyeComfortBanner) ?? true;
    } catch (_) {}

    await refreshTelemetry();
    _restartTelemetryTimer();
    notifyListeners();
  }

  void _ensureObserver() {
    if (_observerAttached) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    } catch (_) {}
  }

  void _restartTelemetryTimer() {
    _telemetryTimer?.cancel();
    if (_isBackgrounded) return;
    _telemetryTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(refreshTelemetry());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;

    if (shouldPause) {
      if (!_isBackgrounded) {
        _isBackgrounded = true;
        _foregroundStopwatch.stop();
        _telemetryTimer?.cancel();
        _trimCachesForBackground();
        notifyListeners();
      }
    } else if (state == AppLifecycleState.resumed) {
      _isBackgrounded = false;
      _foregroundStopwatch.start();
      unawaited(refreshTelemetry());
      _restartTelemetryTimer();
      notifyListeners();
    }
  }

  void _trimCachesForBackground() {
    try {
      VideoPreloadManager.releaseIdleControllers();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
  }

  Future<void> refreshTelemetry() async {
    Map<dynamic, dynamic>? raw;
    final override = _overrideReader;
    if (override != null) {
      try {
        raw = await override();
      } catch (_) {}
    } else if (!kIsWeb) {
      try {
        raw = await _channel.invokeMapMethod<dynamic, dynamic>(
          'getBatteryStatus',
        );
      } on MissingPluginException {
        raw = null;
      } catch (e) {
        debugPrint('DeviceHealthService telemetry error: $e');
      }
    }

    if (raw != null) {
      final prevThermal = _snapshot.thermalLevel;
      final prevLow = _snapshot.isLowBattery;
      final next = DeviceBatterySnapshot.fromMap(raw);
      _snapshot = next;
      if (next.thermalLevel == DeviceThermalLevel.normal) {
        _thermalWarningDismissed = false;
      }
      if ((next.thermalLevel != prevThermal || next.isLowBattery != prevLow) &&
          isBatterySaverActive) {
        _trimCachesForBackground();
      }
    }
    notifyListeners();
  }

  Future<void> setBatteryPreference(BatterySaverPreference mode) async {
    if (_batteryPreference == mode) return;
    _batteryPreference = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefBatteryMode, mode.name);
    } catch (_) {}
  }

  Future<void> setBreakReminderMinutes(int minutes) async {
    _breakReminderMinutes = minutes < 0 ? 0 : minutes;
    _breakDismissedForCycle = false;
    _snoozedUntilElapsed = Duration.zero;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefBreakMinutes, _breakReminderMinutes);
    } catch (_) {}
  }

  Future<void> setEyeComfortTipsEnabled(bool enabled) async {
    _eyeComfortTipsEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEyeComfortBanner, enabled);
    } catch (_) {}
  }

  void snoozeBreakReminder({int minutes = 15}) {
    _snoozedUntilElapsed =
        _foregroundStopwatch.elapsed + Duration(minutes: minutes);
    notifyListeners();
  }

  void dismissBreakReminder() {
    _breakDismissedForCycle = true;
    notifyListeners();
  }

  void resetSessionTimer() {
    _foregroundStopwatch.reset();
    if (!_isBackgrounded) _foregroundStopwatch.start();
    _snoozedUntilElapsed = Duration.zero;
    _breakDismissedForCycle = false;
    notifyListeners();
  }

  void dismissThermalWarning() {
    _thermalWarningDismissed = true;
    notifyListeners();
  }
}
