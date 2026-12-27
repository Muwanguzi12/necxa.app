import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/music_models.dart';
import '../services/filter_catalogue_service.dart';
import '../services/music_library_service.dart';

/// Shared helper to resolve the best public display name for any profile map.
String resolveProfileDisplayName(Map<String, dynamic> profile) {
  final full = (profile['full_name'] ?? '').toString().trim();
  if (full.isNotEmpty) return full;
  final display = (profile['display_name'] ?? '').toString().trim();
  if (display.isNotEmpty) return display;
  final vendor = (profile['vendor_name'] ??
          profile['business_name'] ??
          profile['shop_name'] ??
          '')
      .toString()
      .trim();
  if (vendor.isNotEmpty) return vendor;
  final username = (profile['username'] ?? '').toString().trim();
  if (username.isNotEmpty) return username;
  final email = (profile['email'] ?? '').toString().trim();
  if (email.contains('@')) return email.split('@').first;
  return 'Necxa User';
}

/// Filters and ranks profiles for email, public profile name, username, or
/// vendor name discovery.
List<Map<String, dynamic>> rankMatchedProfiles(
  List<Map<String, dynamic>> rows,
  String query, {
  String? excludeUserId,
}) {
  final q = query.trim().toLowerCase().replaceFirst(RegExp(r'^@+'), '');
  final seen = <String>{};
  final filtered = <Map<String, dynamic>>[];

  for (final row in rows) {
    final id = (row['id'] ?? '').toString().trim();
    if (id.isEmpty || (excludeUserId != null && id == excludeUserId)) continue;
    if (!seen.add(id)) continue;
    filtered.add(row);
  }

  if (q.isEmpty) return filtered;

  int scoreFor(Map<String, dynamic> p) {
    final email = (p['email'] ?? '').toString().toLowerCase();
    final full = (p['full_name'] ?? '').toString().toLowerCase();
    final display = (p['display_name'] ?? '').toString().toLowerCase();
    final username = (p['username'] ?? '').toString().toLowerCase();
    final vendor = (p['vendor_name'] ?? p['business_name'] ?? p['shop_name'] ?? '')
        .toString()
        .toLowerCase();

    if (email == q || username == q || full == q || display == q || vendor == q) {
      return 0;
    }
    if (full.startsWith(q) ||
        display.startsWith(q) ||
        username.startsWith(q) ||
        vendor.startsWith(q) ||
        email.startsWith(q)) {
      return 1;
    }
    return 2;
  }

  filtered.sort((a, b) => scoreFor(a).compareTo(scoreFor(b)));
  return filtered;
}

/// Extracts hashtags (#tag) from a list of posts matching [query].
List<Map<String, dynamic>> extractHashtagMatches(
  List<Map<String, dynamic>> posts,
  String query,
) {
  final q = query.trim().toLowerCase().replaceFirst(RegExp(r'^#+'), '');
  if (q.isEmpty) return const [];

  final counts = <String, int>{};
  final tagRegex = RegExp(r'#([A-Za-z0-9_]{2,40})');

  for (final post in posts) {
    final raw =
        '${post['title'] ?? ''} ${post['content'] ?? ''} ${post['caption'] ?? ''} ${post['tags'] ?? ''}';
    for (final m in tagRegex.allMatches(raw)) {
      final tag = (m.group(1) ?? '').toLowerCase();
      if (tag.isNotEmpty && tag.contains(q)) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
  }

  final items = counts.entries
      .map((e) => <String, dynamic>{'tag': e.key, 'count': e.value})
      .toList()
    ..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
  return items.take(20).toList();
}

/// Categorized result bundle returned by [DiscoverySearchService.searchAll].
class DiscoverySearchBundle {
  final List<Map<String, dynamic>> profiles;
  final List<Map<String, dynamic>> vendors;
  final List<Map<String, dynamic>> posts;
  final List<Map<String, dynamic>> shopListings;
  final List<Map<String, dynamic>> hashtags;
  final List<MusicTrack> sounds;
  final List<NecxaFilterMeta> effects;
  final List<Map<String, dynamic>> lives;
  final String? detectedLink;

  const DiscoverySearchBundle({
    this.profiles = const [],
    this.vendors = const [],
    this.posts = const [],
    this.shopListings = const [],
    this.hashtags = const [],
    this.sounds = const [],
    this.effects = const [],
    this.lives = const [],
    this.detectedLink,
  });

  bool get isEmpty =>
      profiles.isEmpty &&
      vendors.isEmpty &&
      posts.isEmpty &&
      shopListings.isEmpty &&
      hashtags.isEmpty &&
      sounds.isEmpty &&
      effects.isEmpty &&
      lives.isEmpty &&
      detectedLink == null;
}

/// Unified discovery search helper for profiles (email, public name, username,
/// vendor name), feed posts, hashtags, sounds, effects/filters, shop listings,
/// live streams, and direct links.
class DiscoverySearchService {
  DiscoverySearchService._();

  static String? detectLink(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    if (RegExp(r'^(https?://|necxa://)', caseSensitive: false)
        .hasMatch(trimmed)) {
      return trimmed;
    }
    if (RegExp(r'^(www\.)?[a-z0-9-]+\.[a-z]{2,}(/\S*)?$', caseSensitive: false)
            .hasMatch(trimmed) &&
        !trimmed.contains('@')) {
      return 'https://$trimmed';
    }
    return null;
  }

  /// Searches profiles by email, public `full_name`, `username`, and optionally
  /// `display_name` / vendor name columns when present in the schema.
  static Future<List<Map<String, dynamic>>> searchProfiles(
    String rawQuery, {
    String? excludeUserId,
    int limit = 20,
  }) async {
    final client = Supabase.instance.client;
    final clean = rawQuery
        .trim()
        .replaceFirst(RegExp(r'^@+'), '')
        .replaceAll(RegExp(r'[%,()]+'), ' ')
        .trim();
    if (clean.isEmpty) return const [];

    final pattern = '%$clean%';
    final queries = <String>[
      'id, full_name, avatar_url, email, username, display_name, is_agent, trust_score',
      'id, full_name, avatar_url, email, username, is_agent, trust_score',
      'id, full_name, avatar_url, email, is_agent, trust_score',
    ];

    for (var i = 0; i < queries.length; i++) {
      final selectCols = queries[i];
      final filter = i == 0
          ? 'email.ilike.$pattern,full_name.ilike.$pattern,username.ilike.$pattern,display_name.ilike.$pattern'
          : i == 1
              ? 'email.ilike.$pattern,full_name.ilike.$pattern,username.ilike.$pattern'
              : 'email.ilike.$pattern,full_name.ilike.$pattern';
      try {
        final rows = await client
            .from('profiles')
            .select(selectCols)
            .or(filter)
            .limit(limit);
        return rankMatchedProfiles(
          List<Map<String, dynamic>>.from(rows),
          clean,
          excludeUserId: excludeUserId,
        );
      } catch (_) {
        // Fall through to narrower column selection if optional columns differ.
      }
    }

    return const [];
  }

  /// Searches active community posts matching text, hashtag, or author name.
  static Future<List<Map<String, dynamic>>> searchPosts(
    String rawQuery, {
    List<String> matchedAuthorIds = const [],
    int limit = 20,
  }) async {
    final client = Supabase.instance.client;
    final clean = rawQuery
        .trim()
        .replaceFirst(RegExp(r'^#+'), '')
        .replaceAll(RegExp(r'[%,()]+'), ' ')
        .trim();
    if (clean.isEmpty && matchedAuthorIds.isEmpty) return const [];

    try {
      final clauses = <String>[];
      if (clean.isNotEmpty) {
        clauses.add('title.ilike.%$clean%');
        clauses.add('content.ilike.%$clean%');
      }
      if (matchedAuthorIds.isNotEmpty) {
        final ids = matchedAuthorIds.take(10).join(',');
        clauses.add('author_id.in.($ids)');
      }

      final res = await client
          .from('community_posts')
          .select(
            'id, title, content, media_url, media_type, author_id, profiles!author_id(id, full_name, avatar_url, username)',
          )
          .or(clauses.join(','))
          .order('created_at', ascending: false)
          .limit(limit);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return const [];
    }
  }

  /// Searches shop listings directly (including vendor name match fallback).
  static Future<List<Map<String, dynamic>>> searchShopWithVendors({
    required String rawQuery,
    required Future<List<Map<String, dynamic>>> Function(String query)
        primarySearch,
    List<String> matchedVendorIds = const [],
    int limit = 25,
  }) async {
    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};

    void addAll(List<Map<String, dynamic>> rows) {
      for (final row in rows) {
        final id = (row['id'] ?? row['listing_id'] ?? '').toString();
        if (id.isNotEmpty && !seen.add(id)) continue;
        merged.add(row);
      }
    }

    try {
      addAll(await primarySearch(rawQuery));
    } catch (_) {}

    final clean = rawQuery.trim().replaceAll(RegExp(r'[%,()]+'), ' ').trim();
    if (clean.isNotEmpty || matchedVendorIds.isNotEmpty) {
      try {
        final client = Supabase.instance.client;
        final clauses = <String>[];
        if (clean.isNotEmpty) {
          clauses.add('title.ilike.%$clean%');
          clauses.add('description.ilike.%$clean%');
          clauses.add('category.ilike.%$clean%');
        }
        if (matchedVendorIds.isNotEmpty) {
          final ids = matchedVendorIds.take(10).join(',');
          clauses.add('user_id.in.($ids)');
        }
        final rows = await client
            .from('listings')
            .select('*')
            .or(clauses.join(','))
            .limit(limit);
        addAll(List<Map<String, dynamic>>.from(rows));
      } catch (_) {}
    }

    return merged;
  }

  /// Searches sounds in the Necxa Music Library.
  static Future<List<MusicTrack>> searchSounds(String rawQuery) async {
    final clean = rawQuery.trim();
    if (clean.isEmpty) return const [];
    try {
      return await MusicLibraryService().searchMusic(query: clean);
    } catch (_) {
      return const [];
    }
  }

  /// Searches visual effects and color filters from the Filter Catalogue.
  static Future<List<NecxaFilterMeta>> searchEffects(String rawQuery) async {
    final clean = rawQuery.trim().toLowerCase();
    if (clean.isEmpty) return const [];
    bool matches(NecxaFilterMeta meta) =>
        meta.displayName.toLowerCase().contains(clean) ||
        meta.id.toLowerCase().contains(clean) ||
        meta.category.toLowerCase().contains(clean) ||
        (meta.description ?? '').toLowerCase().contains(clean);
    try {
      final catalogue = await FilterCatalogueService.loadCatalogue();
      return catalogue.where(matches).toList();
    } catch (_) {
      return FilterCatalogueService.fallbackFilters.where(matches).toList();
    }
  }

  /// Searches active live streams by host name, stream title, or category.
  static Future<List<Map<String, dynamic>>> searchLives(
    String rawQuery, {
    required Future<List<Map<String, dynamic>>> Function() fetchStreams,
  }) async {
    final clean = rawQuery.trim().toLowerCase();
    try {
      final streams = await fetchStreams();
      if (clean.isEmpty) return streams;
      return streams.where((s) {
        final hay =
            '${s['title'] ?? ''} ${s['host_name'] ?? ''} ${s['username'] ?? ''} ${s['category'] ?? ''} ${s['description'] ?? ''}'
                .toLowerCase();
        return hay.contains(clean);
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Runs unified discovery search across all Necxa categories.
  static Future<DiscoverySearchBundle> searchAll({
    required String query,
    required Future<List<Map<String, dynamic>>> Function(String query)
        shopSearch,
    required Future<List<Map<String, dynamic>>> Function() fetchLives,
    String? excludeUserId,
  }) async {
    final trimmed = query.trim();
    final detectedLink = detectLink(trimmed);
    if (trimmed.isEmpty) {
      return const DiscoverySearchBundle();
    }

    final profiles = await searchProfiles(
      trimmed,
      excludeUserId: excludeUserId,
    );
    final profileIds = profiles
        .map((p) => (p['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toList();

    final results = await Future.wait<dynamic>([
      searchPosts(trimmed, matchedAuthorIds: profileIds),
      searchShopWithVendors(
        rawQuery: trimmed,
        primarySearch: shopSearch,
        matchedVendorIds: profileIds,
      ),
      searchSounds(trimmed),
      searchEffects(trimmed),
      searchLives(trimmed, fetchStreams: fetchLives),
    ]);

    final posts = results[0] as List<Map<String, dynamic>>;
    final shopListings = results[1] as List<Map<String, dynamic>>;
    final sounds = results[2] as List<MusicTrack>;
    final effects = results[3] as List<NecxaFilterMeta>;
    final lives = results[4] as List<Map<String, dynamic>>;

    final vendorIdsFromShop = shopListings
        .map((item) => (item['user_id'] ?? item['vendor_id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();
    final vendors = profiles
        .where(
          (p) =>
              p['is_agent'] == true ||
              vendorIdsFromShop.contains((p['id'] ?? '').toString()),
        )
        .toList();

    final hashtags = extractHashtagMatches(posts, trimmed);

    return DiscoverySearchBundle(
      profiles: profiles,
      vendors: vendors,
      posts: posts,
      shopListings: shopListings,
      hashtags: hashtags,
      sounds: sounds,
      effects: effects,
      lives: lives,
      detectedLink: detectedLink,
    );
  }
}
