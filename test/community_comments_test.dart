import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/utils/community_comments.dart';

void main() {
  group('CommunityCommentsHelper', () {
    test('enforces 1-level-deep reply nesting when replying to a reply', () {
      final comments = [
        {
          'id': 'c1',
          'content': 'Root comment',
          'created_at': '2026-12-19T08:00:00Z',
        },
        {
          'id': 'c2',
          'parent_id': 'c1',
          'content': 'First reply',
          'created_at': '2026-12-19T08:05:00Z',
        },
        {
          'id': 'c3',
          'parent_id': 'c2',
          'content': '@Alice Sub-reply flattened to root',
          'created_at': '2026-12-19T08:10:00Z',
        },
      ];

      expect(
        CommunityCommentsHelper.resolveRootParentId('c2', comments),
        equals('c1'),
      );
      expect(
        CommunityCommentsHelper.resolveRootParentId('c3', comments),
        equals('c1'),
      );

      final threads = CommunityCommentsHelper.organizeThreads(comments);
      expect(threads.length, equals(1));
      expect(threads.first.root['id'], equals('c1'));
      expect(
        threads.first.replies.map((r) => r['id']).toList(),
        equals(['c2', 'c3']),
      );
    });

    test('orders Top comments with pinned first, then likes/gift/creator weight, and Newest chronologically', () {
      final comments = [
        {
          'id': 'old_popular',
          'content': 'Lots of likes',
          'likes_count': 12,
          'is_pinned': 0,
          'creator_liked': 0,
          'created_at': '2026-12-19T07:00:00Z',
        },
        {
          'id': 'pinned_low',
          'content': 'Creator pinned note',
          'likes_count': 1,
          'is_pinned': 1,
          'creator_liked': 0,
          'created_at': '2026-12-19T06:00:00Z',
        },
        {
          'id': 'newest_zero',
          'content': 'Just posted',
          'likes_count': 0,
          'is_pinned': 0,
          'creator_liked': 0,
          'created_at': '2026-12-19T09:00:00Z',
        },
        {
          'id': 'gifted_mid',
          'content': 'Sent a Rose',
          'likes_count': 2,
          'is_pinned': 0,
          'gift_badge': jsonEncode({'key': 'rose', 'emoji': '🌹', 'name': 'Rose'}),
          'created_at': '2026-12-19T08:00:00Z',
        },
      ];

      final topThreads = CommunityCommentsHelper.organizeThreads(
        comments,
        sortMode: CommentSortMode.top,
      );
      expect(
        topThreads.map((n) => n.root['id']).toList(),
        equals(['pinned_low', 'old_popular', 'gifted_mid', 'newest_zero']),
      );

      final newestThreads = CommunityCommentsHelper.organizeThreads(
        comments,
        sortMode: CommentSortMode.newest,
      );
      expect(
        newestThreads.map((n) => n.root['id']).toList(),
        equals(['pinned_low', 'newest_zero', 'gifted_mid', 'old_popular']),
      );
    });

    test('parses gift badges from Map and JSON strings', () {
      final fromJson = CommunityCommentsHelper.parseGiftBadge({
        'gift_badge': jsonEncode({'emoji': '👑', 'name': 'Crown'}),
      });
      expect(fromJson?['emoji'], equals('👑'));
      expect(fromJson?['name'], equals('Crown'));

      final fromMap = CommunityCommentsHelper.parseGiftBadge({
        'giftBadge': {'emoji': '🌹', 'name': 'Rose'},
      });
      expect(fromMap?['name'], equals('Rose'));
      expect(CommunityCommentsHelper.parseGiftBadge({'gift_badge': null}), isNull);
    });

    test('formats compact relative timestamps accurately', () {
      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);
      expect(
        CommunityCommentsHelper.formatRelativeTime(
          now.subtract(const Duration(seconds: 20)).toIso8601String(),
          now: now,
        ),
        equals('now'),
      );
      expect(
        CommunityCommentsHelper.formatRelativeTime(
          now.subtract(const Duration(minutes: 14)).toIso8601String(),
          now: now,
        ),
        equals('14m'),
      );
      expect(
        CommunityCommentsHelper.formatRelativeTime(
          now.subtract(const Duration(hours: 3)).toIso8601String(),
          now: now,
        ),
        equals('3h'),
      );
      expect(
        CommunityCommentsHelper.formatRelativeTime(
          now.subtract(const Duration(days: 2)).toIso8601String(),
          now: now,
        ),
        equals('2d'),
      );
    });

    test('tokenizes @mentions and #hashtags cleanly', () {
      final tokens = CommunityCommentsHelper.tokenizeText(
        'Shoutout @Sheeba_UG for #Afrobeats256!',
      );
      expect(tokens.length, equals(5));
      expect(tokens[1].value, equals('@Sheeba_UG'));
      expect(tokens[1].type, equals(CommentTokenType.mention));
      expect(tokens[3].value, equals('#Afrobeats256'));
      expect(tokens[3].type, equals(CommentTokenType.hashtag));
    });
  });
}
