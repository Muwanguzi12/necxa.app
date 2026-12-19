import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/models/property_container.dart';
import 'package:necxa_flutter/services/necxa_assistant_index_service.dart';
import 'package:necxa_flutter/utils/property_exclusivity.dart';

void main() {
  group('PropertyExclusivityHelper 10-day transparency lock', () {
    test('locks off-platform handover for full 10 days from listing start', () {
      final started = DateTime.utc(2026, 12, 10, 12, 0);
      final dayThree = started.add(const Duration(days: 3, hours: 6));

      final status = PropertyExclusivityHelper.evaluate(
        startedAt: started,
        now: dayThree,
      );

      expect(status.isLocked, isTrue);
      expect(status.remainingDaysCeil, 7);
      expect(status.countdownLabel, '6d 18h left');
      expect(status.shortBadgeLabel, contains('10D EXCLUSIVE'));
      expect(
        status.ownerExplanation,
        contains('not allowed to give out this house outside Necxa'),
      );
      expect(status.ownerExplanation, contains('After 10 days'));
    });

    test('unlocks immediately once 10 days have elapsed', () {
      final started = DateTime.utc(2026, 12, 1, 9, 0);
      final afterTenDays = started.add(const Duration(days: 10, minutes: 1));

      final status = PropertyExclusivityHelper.evaluate(
        startedAt: started,
        now: afterTenDays,
      );

      expect(status.isLocked, isFalse);
      expect(status.remaining, Duration.zero);
      expect(status.remainingDaysCeil, 0);
      expect(status.countdownLabel, '10d passed');
      expect(status.shortBadgeLabel, contains('OPEN OFF-PLATFORM'));
      expect(
        status.ownerExplanation,
        contains('free to give it out to any other person'),
      );
    });

    test('parses exclusivity metadata and created_at fallback from JSON', () {
      final recentIso = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 2))
          .toIso8601String();
      final statusRecent = PropertyExclusivityHelper.fromJson({
        'created_at': recentIso,
      });
      expect(statusRecent.isLocked, isTrue);
      expect(statusRecent.endsAt, isNotNull);

      final escrowRecent = PropertyEscrowState.fromJson({
        'created_at': recentIso,
        'exclusivity_policy_accepted': true,
      });
      expect(escrowRecent.exclusivityPolicyAccepted, isTrue);
      expect(escrowRecent.exclusivityStatus.isLocked, isTrue);

      final expiredIso = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 11))
          .toIso8601String();
      final escrowExpired = PropertyEscrowState.fromJson({
        'created_at': expiredIso,
      });
      expect(escrowExpired.exclusivityStatus.isLocked, isFalse);
    });

    test('extends availability by 10 days only when active and not sold', () {
      final now = DateTime.utc(2026, 12, 19, 9, 0);

      // Expired window extends 10 days from now
      final expiredEnd = DateTime.utc(2026, 12, 15, 9, 0);
      expect(
        PropertyExclusivityHelper.computeExtendedEndsAt(
          currentEndsAt: expiredEnd,
          now: now,
        ),
        DateTime.utc(2026, 12, 29, 9, 0),
      );

      // Active window extends 10 days on top of current end date
      final activeEnd = DateTime.utc(2026, 12, 22, 9, 0);
      expect(
        PropertyExclusivityHelper.computeExtendedEndsAt(
          currentEndsAt: activeEnd,
          now: now,
        ),
        DateTime.utc(2027, 1, 1, 9, 0),
      );

      final extendable = PropertyExclusivityHelper.fromJson({
        'created_at': now.toIso8601String(),
        'exclusivity_extensions_count': 1,
        'escrow_status': 'available',
        'is_sold': false,
        'is_active': true,
      }, now: now);
      expect(extendable.canExtend, isTrue);
      expect(extendable.shortBadgeLabel, contains('EXT ×1'));

      final soldProp = PropertyExclusivityHelper.fromJson({
        'created_at': now.toIso8601String(),
        'escrow_status': 'sold',
        'is_sold': true,
      }, now: now);
      expect(soldProp.canExtend, isFalse);
    });
  });

  group('Necxa AI explains the 10-day property exclusivity rule', () {
    test('answers 10-day transparency and off-platform handover queries', () {
      const snapshot = NecxaLiveIndexSnapshot(
        isAuthenticated: true,
        activeScreen: 'home',
        activeScreenLabel: 'Property',
        activePropertyFilter: 'all',
        searchQuery: '',
        totalProperties: 1,
        filteredProperties: 1,
        verifiedProperties: 1,
        propertyFilterCounts: {'all': 1},
        propertyLocations: ['Kampala'],
        indexedProperties: [],
        availableDriversCount: 2,
        myTransportOrdersCount: 0,
        isDriver: false,
        chatRoomsCount: 0,
        displayName: 'Agent',
        isArtist: false,
      );

      final reply = NecxaAssistantIndexService.tryAnswer(
        'Can an agent give out the house before 10 days?',
        snapshot,
      );
      expect(reply, isNotNull);
      expect(reply!.source, 'property-exclusivity-policy');
      expect(reply.text, contains('NOT allowed'));
      expect(reply.text, contains('Extend Availability (+10 Days)'));
      expect(reply.text, contains('After 10 Days'));
    });
  });
}
