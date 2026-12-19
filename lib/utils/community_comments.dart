import 'dart:convert';

enum CommentSortMode { top, newest }

enum CommentTokenType { text, mention, hashtag }

class CommentTextToken {
  final String value;
  final CommentTokenType type;

  const CommentTextToken(this.value, this.type);
}

class CommentThreadNode {
  final Map<String, dynamic> root;
  final List<Map<String, dynamic>> replies;

  const CommentThreadNode({
    required this.root,
    this.replies = const [],
  });
}

class CommunityCommentsHelper {
  static final RegExp _tokenPattern = RegExp(
    r'(@[A-Za-z0-9_.-]+|#[A-Za-z0-9_]+)',
  );

  static bool readBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      return lower == 'true' || lower == '1';
    }
    return false;
  }

  static int readInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      return int.tryParse(value.trim()) ?? fallback;
    }
    return fallback;
  }

  static String? normalizedParentId(Map<String, dynamic> comment) {
    final raw =
        comment['parent_id'] ??
        comment['parentId'] ??
        (comment['metadata'] is Map ? comment['metadata']['parent_id'] : null);
    if (raw == null) return null;
    final clean = raw.toString().trim();
    return clean.isEmpty ? null : clean;
  }

  static Map<String, dynamic>? parseGiftBadge(Map<String, dynamic> comment) {
    final raw =
        comment['gift_badge'] ??
        comment['giftBadge'] ??
        (comment['metadata'] is Map
            ? comment['metadata']['gift_badge']
            : null);
    if (raw == null) return null;
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      return map.isEmpty ? null : map;
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded.isNotEmpty) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  static bool isGiftedComment(Map<String, dynamic> comment) =>
      parseGiftBadge(comment) != null;

  /// Enforces 1-level-deep nesting: replying to a reply attaches to the
  /// top-level parent comment while preserving `@mention` context.
  static String resolveRootParentId(
    String targetCommentId,
    List<Map<String, dynamic>> comments,
  ) {
    final byId = <String, Map<String, dynamic>>{};
    for (final c in comments) {
      final id = c['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        byId[id] = c;
      }
    }

    var currentId = targetCommentId.trim();
    final visited = <String>{};
    while (currentId.isNotEmpty && visited.add(currentId)) {
      final row = byId[currentId];
      if (row == null) break;
      final parentId = normalizedParentId(row);
      if (parentId == null || !byId.containsKey(parentId)) {
        return currentId;
      }
      currentId = parentId;
    }
    return targetCommentId.trim();
  }

  static DateTime? parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    return DateTime.tryParse(raw.toString().trim())?.toUtc();
  }

  static String formatRelativeTime(dynamic rawCreatedAt, {DateTime? now}) {
    final created = parseTimestamp(rawCreatedAt);
    if (created == null) return '';
    final reference = (now ?? DateTime.now().toUtc()).toUtc();
    final diff = reference.difference(created);
    if (diff.isNegative || diff.inSeconds < 45) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo';
    return '${(diff.inDays / 365).floor()}y';
  }

  static List<CommentThreadNode> organizeThreads(
    List<Map<String, dynamic>> rawComments, {
    CommentSortMode sortMode = CommentSortMode.top,
  }) {
    final active = rawComments
        .where((c) => !readBool(c['is_deleted']))
        .map((c) => Map<String, dynamic>.from(c))
        .toList();

    final byId = <String, Map<String, dynamic>>{};
    for (final c in active) {
      final id = c['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        byId[id] = c;
      }
    }

    final roots = <Map<String, dynamic>>[];
    final repliesByRoot = <String, List<Map<String, dynamic>>>{};

    for (final c in active) {
      final parentId = normalizedParentId(c);
      if (parentId == null || !byId.containsKey(parentId)) {
        roots.add(c);
        continue;
      }
      final rootId = resolveRootParentId(parentId, active);
      repliesByRoot.putIfAbsent(rootId, () => <Map<String, dynamic>>[]).add(c);
    }

    int compareCreatedAsc(Map<String, dynamic> a, Map<String, dynamic> b) {
      final da = parseTimestamp(a['created_at']);
      final db = parseTimestamp(b['created_at']);
      if (da == null && db == null) return 0;
      if (da == null) return -1;
      if (db == null) return 1;
      return da.compareTo(db);
    }

    int compareCreatedDesc(Map<String, dynamic> a, Map<String, dynamic> b) =>
        compareCreatedAsc(b, a);

    for (final entry in repliesByRoot.entries) {
      entry.value.sort(compareCreatedAsc);
    }

    int scoreOf(Map<String, dynamic> root, List<Map<String, dynamic>> replies) {
      final likes = readInt(root['likes_count']);
      final creatorLikedBonus = readBool(root['creator_liked']) ? 3 : 0;
      final giftBonus = isGiftedComment(root) ? 5 : 0;
      return (likes * 2) + replies.length + creatorLikedBonus + giftBonus;
    }

    final nodes = roots.map((root) {
      final rootId = root['id']?.toString().trim() ?? '';
      return CommentThreadNode(
        root: root,
        replies: repliesByRoot[rootId] ?? const <Map<String, dynamic>>[],
      );
    }).toList();

    nodes.sort((a, b) {
      final pinnedA = readBool(a.root['is_pinned']);
      final pinnedB = readBool(b.root['is_pinned']);
      if (pinnedA != pinnedB) return pinnedA ? -1 : 1;

      if (sortMode == CommentSortMode.top) {
        final scoreDiff =
            scoreOf(b.root, b.replies).compareTo(scoreOf(a.root, a.replies));
        if (scoreDiff != 0) return scoreDiff;
      }
      return compareCreatedDesc(a.root, b.root);
    });

    return nodes;
  }

  static List<CommentTextToken> tokenizeText(String text) {
    if (text.isEmpty) return const <CommentTextToken>[];
    final tokens = <CommentTextToken>[];
    var cursor = 0;

    for (final match in _tokenPattern.allMatches(text)) {
      if (match.start > cursor) {
        tokens.add(
          CommentTextToken(
            text.substring(cursor, match.start),
            CommentTokenType.text,
          ),
        );
      }
      final segment = match.group(0) ?? '';
      final type = segment.startsWith('@')
          ? CommentTokenType.mention
          : CommentTokenType.hashtag;
      tokens.add(CommentTextToken(segment, type));
      cursor = match.end;
    }

    if (cursor < text.length) {
      tokens.add(
        CommentTextToken(text.substring(cursor), CommentTokenType.text),
      );
    }
    return tokens;
  }
}
