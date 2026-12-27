import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/services/discovery_search_service.dart';

void main() {
  group('DiscoverySearchService helpers', () {
    test('resolveProfileDisplayName prefers full_name, display_name, vendor_name, username, then email prefix', () {
      expect(
        resolveProfileDisplayName({'full_name': 'Samson Muwanguzi', 'email': 's@example.com'}),
        'Samson Muwanguzi',
      );
      expect(
        resolveProfileDisplayName({'full_name': ' ', 'vendor_name': 'Kampala Mart', 'username': 'kmart'}),
        'Kampala Mart',
      );
      expect(
        resolveProfileDisplayName({'username': 'dj_nexus', 'email': 'dj@example.com'}),
        'dj_nexus',
      );
      expect(
        resolveProfileDisplayName({'email': 'alice@necxa.uk'}),
        'alice',
      );
    });

    test('rankMatchedProfiles deduplicates, excludes self, and prioritizes exact then prefix matches', () {
      final rows = [
        {'id': 'self', 'full_name': 'Alex Self', 'email': 'alex@necxa.uk'},
        {'id': 'u3', 'full_name': 'Real Alexander', 'email': 'r@necxa.uk'},
        {'id': 'u2', 'full_name': 'Alexandria Shop', 'email': 's@necxa.uk'},
        {'id': 'u1', 'full_name': 'Alex', 'email': 'a@necxa.uk'},
        {'id': 'u1', 'full_name': 'Alex', 'email': 'a@necxa.uk'},
      ];
      final ranked = rankMatchedProfiles(rows, 'Alex', excludeUserId: 'self');
      expect(ranked.map((r) => r['id']).toList(), ['u1', 'u2', 'u3']);
    });

    test('detectLink detects http, https, necxa deep links, and domains but ignores emails', () {
      expect(DiscoverySearchService.detectLink('https://necxa.uk/shop'), 'https://necxa.uk/shop');
      expect(DiscoverySearchService.detectLink('necxa://profile?id=123'), 'necxa://profile?id=123');
      expect(DiscoverySearchService.detectLink('example.com/item'), 'https://example.com/item');
      expect(DiscoverySearchService.detectLink('user@example.com'), isNull);
      expect(DiscoverySearchService.detectLink('Kampala apartments'), isNull);
    });

    test('extractHashtagMatches aggregates matching hashtags by frequency', () {
      final posts = [
        {'title': 'Night vibe #kampala #afrobeats', 'content': 'Live now'},
        {'title': 'Club #Kampala', 'content': 'Good music #kampalanights'},
        {'title': 'Unrelated #tech', 'content': ''},
      ];
      final tags = extractHashtagMatches(posts, '#kampala');
      expect(tags.first['tag'], 'kampala');
      expect(tags.first['count'], 2);
      expect(tags.any((t) => t['tag'] == 'kampalanights'), isTrue);
      expect(tags.any((t) => t['tag'] == 'tech'), isFalse);
    });
  });
}
