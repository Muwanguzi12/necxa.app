import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef NativePrivacyScreenSetter = Future<void> Function(bool enabled);

class SecurityPostureSnapshot {
  final bool isDebuggable;
  final bool isDebuggerConnected;
  final bool isTestKeysBuild;

  const SecurityPostureSnapshot({
    this.isDebuggable = false,
    this.isDebuggerConnected = false,
    this.isTestKeysBuild = false,
  });

  factory SecurityPostureSnapshot.fromMap(Map<dynamic, dynamic> map) {
    return SecurityPostureSnapshot(
      isDebuggable: map['isDebuggable'] == true,
      isDebuggerConnected: map['isDebuggerConnected'] == true,
      isTestKeysBuild: map['isTestKeysBuild'] == true,
    );
  }

  bool get hasRiskIndicator => isDebuggerConnected || isTestKeysBuild;
}

class AppSecurityService extends ChangeNotifier {
  AppSecurityService._();
  static final AppSecurityService instance = AppSecurityService._();

  static const MethodChannel _channel = MethodChannel('com.necxa/security');
  static const String _prefScreenShield = 'necxa_screen_capture_shield_enabled';

  static const Set<String> sensitiveScreens = {
    'payment',
    'privacy-security',
    'vendor-dashboard',
    'driver-registration',
  };

  bool _screenCaptureShieldEnabled = true;
  bool _isPrivacyScreenApplied = false;
  SecurityPostureSnapshot _posture = const SecurityPostureSnapshot();
  NativePrivacyScreenSetter? _overrideSetter;

  bool get screenCaptureShieldEnabled => _screenCaptureShieldEnabled;
  bool get isPrivacyScreenApplied => _isPrivacyScreenApplied;
  SecurityPostureSnapshot get posture => _posture;

  @visibleForTesting
  void configureForTesting({
    NativePrivacyScreenSetter? setter,
    bool? screenCaptureShieldEnabled,
  }) {
    _overrideSetter = setter;
    if (screenCaptureShieldEnabled != null) {
      _screenCaptureShieldEnabled = screenCaptureShieldEnabled;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _screenCaptureShieldEnabled = true;
    _isPrivacyScreenApplied = false;
    _posture = const SecurityPostureSnapshot();
    _overrideSetter = null;
  }

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _screenCaptureShieldEnabled = prefs.getBool(_prefScreenShield) ?? true;
    } catch (_) {}
    await refreshPosture();
    notifyListeners();
  }

  Future<void> refreshPosture() async {
    if (kIsWeb) return;
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getSecurityPosture',
      );
      if (raw != null) {
        _posture = SecurityPostureSnapshot.fromMap(raw);
        notifyListeners();
      }
    } on MissingPluginException {
      // Desktop / test environment without native Android host
    } catch (e) {
      debugPrint('AppSecurityService posture check error: $e');
    }
  }

  static bool shouldProtectScreen({
    required bool shieldEnabled,
    required bool isAppLocked,
    required String currentScreen,
  }) {
    if (!shieldEnabled) return false;
    if (isAppLocked) return true;
    return sensitiveScreens.contains(currentScreen);
  }

  Future<void> syncScreenProtection({
    required bool isAppLocked,
    required String currentScreen,
  }) async {
    final shouldSecure = shouldProtectScreen(
      shieldEnabled: _screenCaptureShieldEnabled,
      isAppLocked: isAppLocked,
      currentScreen: currentScreen,
    );
    if (shouldSecure == _isPrivacyScreenApplied) return;
    _isPrivacyScreenApplied = shouldSecure;

    final override = _overrideSetter;
    if (override != null) {
      await override(shouldSecure);
      notifyListeners();
      return;
    }

    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setPrivacyScreen', {
        'enabled': shouldSecure,
      });
    } on MissingPluginException {
      // Safe no-op outside Android runtime
    } catch (e) {
      debugPrint('AppSecurityService FLAG_SECURE error: $e');
    }
    notifyListeners();
  }

  Future<void> setScreenCaptureShieldEnabled(bool enabled) async {
    if (_screenCaptureShieldEnabled == enabled) return;
    _screenCaptureShieldEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefScreenShield, enabled);
    } catch (_) {}
  }

  /// Redacts emails, bearer JWTs, phones, and query tokens before logging.
  static String redactSensitiveText(String input) {
    return input
        .replaceAll(
          RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
          'Bearer [REDACTED]',
        )
        .replaceAll(
          RegExp(r'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'),
          '[REDACTED_JWT]',
        )
        .replaceAll(
          RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'),
          '[REDACTED_EMAIL]',
        )
        .replaceAll(RegExp(r'(?:\+?\d[\d\s-]{7,}\d)'), '[REDACTED_PHONE]');
  }
}
