import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/services/screen_wakelock_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <bool>[];
  late ScreenWakeLockService wakeLock;

  setUp(() {
    calls.clear();
    wakeLock = ScreenWakeLockService.instance;
    wakeLock.resetForTesting();
    wakeLock.configureForTesting(
      setter: (enabled) async {
        calls.add(enabled);
      },
    );
  });

  tearDown(() {
    wakeLock.resetForTesting();
  });

  test('reference counts overlapping live and community wake locks', () async {
    wakeLock.acquire('community_1');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isHeld, isTrue);
    expect(wakeLock.isWakeLockApplied, isTrue);
    expect(calls, [true]);

    wakeLock.acquire('live_studio_1');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.activeLocks, containsAll(['community_1', 'live_studio_1']));
    expect(calls, [true]); // No redundant platform call while already active.

    wakeLock.release('live_studio_1');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isHeld, isTrue);
    expect(wakeLock.isWakeLockApplied, isTrue);
    expect(calls, [true]); // Community lock still keeps screen awake.

    wakeLock.release('community_1');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isHeld, isFalse);
    expect(wakeLock.isWakeLockApplied, isFalse);
    expect(calls, [true, false]);
  });

  test('suspends wake lock when app backgrounds and restores on resume', () async {
    wakeLock.acquire('live_studio_1');
    await Future<void>.delayed(Duration.zero);
    expect(calls, [true]);

    wakeLock.didChangeAppLifecycleState(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isWakeLockApplied, isFalse);
    expect(calls, [true, false]);

    wakeLock.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isWakeLockApplied, isTrue);
    expect(calls, [true, false, true]);

    wakeLock.didChangeAppLifecycleState(AppLifecycleState.inactive);
    wakeLock.release('live_studio_1');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isWakeLockApplied, isFalse);

    wakeLock.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isWakeLockApplied, isFalse);
    expect(calls, [true, false, true, false]);
  });

  test('ignores empty and unknown lock releases safely', () async {
    wakeLock.acquire('   ');
    wakeLock.release('non_existent');
    await Future<void>.delayed(Duration.zero);
    expect(wakeLock.isHeld, isFalse);
    expect(calls, isEmpty);
  });
}
