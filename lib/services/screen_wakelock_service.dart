import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

typedef NativeWakeLockSetter = Future<void> Function(bool enabled);

/// Reference-counted screen wake-lock controller.
/// Keeps the device display awake while active surfaces (e.g. Live Studio,
/// Live Hub, Community feed/shop activity) hold at least one lock, and
/// suspends automatically when the app enters the background.
class ScreenWakeLockService with WidgetsBindingObserver {
  ScreenWakeLockService._();
  static final ScreenWakeLockService instance = ScreenWakeLockService._();

  static const MethodChannel _channel = MethodChannel(
    'com.necxa/keep_screen_on',
  );

  final Set<String> _activeLocks = <String>{};
  bool _observerAttached = false;
  bool _isBackgrounded = false;
  bool _lastAppliedState = false;
  NativeWakeLockSetter? _overrideSetter;

  bool get isHeld => _activeLocks.isNotEmpty;
  bool get isWakeLockApplied => _lastAppliedState;
  Set<String> get activeLocks => Set<String>.unmodifiable(_activeLocks);

  @visibleForTesting
  void configureForTesting({NativeWakeLockSetter? setter}) {
    _overrideSetter = setter;
  }

  @visibleForTesting
  void resetForTesting() {
    _activeLocks.clear();
    _isBackgrounded = false;
    _lastAppliedState = false;
    _overrideSetter = null;
  }

  void _ensureObserver() {
    if (_observerAttached) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    } catch (_) {
      // Safe no-op when called outside a full WidgetsFlutterBinding context.
    }
  }

  void acquire(String lockId) {
    final normalized = lockId.trim();
    if (normalized.isEmpty) return;
    _ensureObserver();
    final added = _activeLocks.add(normalized);
    if (added || (!_isBackgrounded && !_lastAppliedState)) {
      unawaited(_syncPlatformWakeLock());
    }
  }

  void release(String lockId) {
    final normalized = lockId.trim();
    if (normalized.isEmpty) return;
    if (_activeLocks.remove(normalized)) {
      unawaited(_syncPlatformWakeLock());
    }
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
        unawaited(_syncPlatformWakeLock());
      }
    } else if (state == AppLifecycleState.resumed) {
      _isBackgrounded = false;
      unawaited(_syncPlatformWakeLock());
    }
  }

  Future<void> _syncPlatformWakeLock() async {
    final shouldKeepOn = _activeLocks.isNotEmpty && !_isBackgrounded;
    if (shouldKeepOn == _lastAppliedState) return;
    _lastAppliedState = shouldKeepOn;

    final setter = _overrideSetter;
    if (setter != null) {
      try {
        await setter(shouldKeepOn);
      } catch (e) {
        debugPrint('ScreenWakeLockService test setter failed: $e');
      }
      return;
    }

    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {
        'enabled': shouldKeepOn,
      });
    } on MissingPluginException {
      // Platform without native channel registration (e.g. desktop/tests).
    } catch (e) {
      debugPrint('ScreenWakeLockService failed ($shouldKeepOn): $e');
    }
  }
}
