import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/services/app_security_service.dart';

void main() {
  group('AppSecurityService', () {
    setUp(() {
      AppSecurityService.instance.resetForTesting();
    });

    test('determines FLAG_SECURE protection accurately for sensitive screens and vault lock', () {
      expect(
        AppSecurityService.shouldProtectScreen(
          shieldEnabled: true,
          isAppLocked: true,
          currentScreen: 'home',
        ),
        isTrue,
      );
      expect(
        AppSecurityService.shouldProtectScreen(
          shieldEnabled: true,
          isAppLocked: false,
          currentScreen: 'payment',
        ),
        isTrue,
      );
      expect(
        AppSecurityService.shouldProtectScreen(
          shieldEnabled: true,
          isAppLocked: false,
          currentScreen: 'privacy-security',
        ),
        isTrue,
      );
      expect(
        AppSecurityService.shouldProtectScreen(
          shieldEnabled: true,
          isAppLocked: false,
          currentScreen: 'community',
        ),
        isFalse,
      );
      expect(
        AppSecurityService.shouldProtectScreen(
          shieldEnabled: false,
          isAppLocked: true,
          currentScreen: 'payment',
        ),
        isFalse,
      );
    });

    test('dispatches native privacy screen state changes cleanly without redundant calls', () async {
      final calls = <bool>[];
      final service = AppSecurityService.instance;
      service.configureForTesting(setter: (enabled) async => calls.add(enabled));

      await service.syncScreenProtection(
        isAppLocked: false,
        currentScreen: 'payment',
      );
      await service.syncScreenProtection(
        isAppLocked: false,
        currentScreen: 'privacy-security',
      );
      await service.syncScreenProtection(
        isAppLocked: false,
        currentScreen: 'home',
      );

      expect(calls, equals([true, false]));
      expect(service.isPrivacyScreenApplied, isFalse);
    });

    test('redacts Bearer JWTs, emails, and phone numbers from diagnostic text', () {
      const raw =
          'Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxIn0.sig '
          'user: alice@necxa.uk phone: +256 772 123 456';
      final redacted = AppSecurityService.redactSensitiveText(raw);

      expect(redacted, isNot(contains('alice@necxa.uk')));
      expect(redacted, isNot(contains('+256 772 123 456')));
      expect(redacted, isNot(contains('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9')));
      expect(redacted, contains('Bearer [REDACTED]'));
      expect(redacted, contains('[REDACTED_EMAIL]'));
      expect(redacted, contains('[REDACTED_PHONE]'));
    });

    test('detects risk posture when debugger or test-keys build is present', () {
      final safe = SecurityPostureSnapshot.fromMap({
        'isDebuggable': false,
        'isDebuggerConnected': false,
        'isTestKeysBuild': false,
      });
      final risky = SecurityPostureSnapshot.fromMap({
        'isDebuggable': false,
        'isDebuggerConnected': true,
        'isTestKeysBuild': false,
      });
      expect(safe.hasRiskIndicator, isFalse);
      expect(risky.hasRiskIndicator, isTrue);
    });
  });
}
