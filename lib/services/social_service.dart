import 'dart:convert';
import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../app_state.dart';
import '../models/user_persona_model.dart';
import '../utils/necxa_user.dart';
import 'commerce_service.dart';
import 'local_db_service.dart';

// ── Necxa Social Service — Lazy Sync Architecture ────────────────────────────
// Rules:
//  1. LOCAL FIRST  — always serve from SQLite immediately.
//  2. DELTA ONLY   — network fetches only records newer than the sync cursor.
//  3. CONNECTIVITY — skip background sync when offline; queue writes instead.
//  4. DEBOUNCE     — don't hammer the backend; respect cooldown windows.
//  5. THIN PAYLOADS— select only required columns to minimise data usage.
// ─────────────────────────────────────────────────────────────────────────────

class SocialService {
  SupabaseClient get client => Supabase.instance.client;
  final AppState state;

  SocialService(this.state);

  // ── In-memory caches (hot path for fast-scroll) ────────────────────────
  final Map<String, Map<String, dynamic>> _profileCache = {};

  /// Loads the signed-in user's durable follow graph. A friendship is a
  /// reciprocal follow, calculated and stored by the database transaction.
  Future<List<Map<String, dynamic>>> loadMyFollowRelationships() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return const [];
    final result = await client.rpc('my_follow_relationships');
    return (result as List)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  // ── Sync debounce tracking (prevents hammering the backend) ───────────
  bool _feedSyncing = false;
  bool _shopSyncing = false;
  bool _pendingSyncRunning = false;
  static const Duration _feedCooldown = Duration(minutes: 5);
  static const Duration _shopCooldown = Duration(minutes: 10);
  static const int _fetchLimit = 20; // Keep payloads lean
  static const Duration _prefetchCooldown = Duration(seconds: 30);

  DateTime? _feedLastSync;
  DateTime? _shopLastSync;
  DateTime? _prefetchLastSync;
  final Map<String, DateTime> _engagementLastLoaded = {};

  // ── High-speed Memory Cache (Ultra-low latency startup) ────────────
  List<Map<String, dynamic>> _feedCache = [];
  List<Map<String, dynamic>> _shopCache = [];

  List<Map<String, dynamic>> get feedPosts => _feedCache;
  List<Map<String, dynamic>> get shopListings => _shopCache;

  void _incrementMemoryMetric(
    String localId, {
    required bool isShop,
    required String column,
    int amount = 1,
  }) {
    final cache = isShop ? _shopCache : _feedCache;
    final index = cache.indexWhere((item) => item['id']?.toString() == localId);
    if (index < 0) return;
    final current = cache[index][column];
    final value = (current is num ? current.toInt() : 0) + amount;
    cache[index][column] = value < 0 ? 0 : value;
  }

  void _setMemoryEngagement(
    String localId, {
    required bool isShop,
    required int likes,
    required int comments,
    required bool isLiked,
  }) {
    final cache = isShop ? _shopCache : _feedCache;
    final index = cache.indexWhere((item) => item['id']?.toString() == localId);
    if (index < 0) return;
    cache[index]['likes_count'] = likes;
    cache[index]['comments_count'] = comments;
    cache[index]['is_liked'] = isLiked;
    cache[index]['engagement_synced_at'] = DateTime.now().toIso8601String();
  }

  int _cachedMetric(
    String localId, {
    required bool isShop,
    required String column,
  }) {
    final cache = isShop ? _shopCache : _feedCache;
    final index = cache.indexWhere((item) => item['id']?.toString() == localId);
    if (index < 0) return 0;
    final value = cache[index][column];
    return value is num ? value.toInt() : 0;
  }

  bool _cachedLiked(String localId, {required bool isShop}) {
    final cache = isShop ? _shopCache : _feedCache;
    final index = cache.indexWhere((item) => item['id']?.toString() == localId);
    if (index < 0) return false;
    final value = cache[index]['is_liked'];
    return value == true || value == 1;
  }

  /// Warms up the memory cache from SQLite - call at app start.
  /// No-op on web (sqflite unavailable; first fetchPosts warms from Supabase).
  Future<void> preWarmCache() async {
    if (kIsWeb) return;
    final localDb = LocalDbService();
    try {
      _feedCache = await localDb.getCachedFeed(limit: 15);
      _shopCache = await localDb.getCachedListings(limit: 15);
      debugPrint(
        '🛡️ Social: Memory cache pre-warmed (Feed: ${_feedCache.length}, Shop: ${_shopCache.length})',
      );
    } catch (e) {
      debugPrint('Social Pre-warm Error: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CONNECTIVITY GUARD
  // ─────────────────────────────────────────────────────────────────────────

  Future<bool> _isOnline() async {
    try {
      final connectivity = Connectivity();
      // Use both check and current status to be sure
      final result = await connectivity.checkConnectivity();
      if (result.contains(ConnectivityResult.none)) return false;
      if (result.isEmpty) return true; // Assume online if list is empty (rare)
      return true;
    } catch (_) {
      return true; // Optimistic fallback — let the network call fail naturally
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // COMMUNITY FEED
  // ─────────────────────────────────────────────────────────────────────────

  /// Returns local cache immediately, then schedules a background delta sync.
  /// On web, bypasses SQLite entirely and queries Supabase directly.
  Future<List<Map<String, dynamic>>> fetchPosts({
    bool forceRefresh = false,
    int limit = 30,
  }) async {
    // ── WEB PATH: sqflite is unavailable on web; query Supabase directly ──
    if (kIsWeb) {
      return _fetchPostsWeb(limit: limit, forceRefresh: forceRefresh);
    }

    final userId = client.auth.currentUser?.id;
    if (userId == null) return [];

    final localDb = LocalDbService();

    // Always ensure _feedCache has up to 'limit' items if available locally
    if (forceRefresh || _feedCache.length < limit) {
      final cached = await localDb.getCachedFeed(limit: limit);
      if (cached.isNotEmpty) _feedCache = cached;
    }

    // Schedule lazy delta sync if cooldown expired
    final now = DateTime.now();
    if (forceRefresh ||
        _feedLastSync == null ||
        now.difference(_feedLastSync!) >= _feedCooldown) {
      _lazyFeedSync(userId, limit);
    }

    return state.persona.rankFeedItems(_feedCache);
  }

  /// Web-safe feed fetch — queries Supabase PostgREST directly, no SQLite.
  Future<List<Map<String, dynamic>>> _fetchPostsWeb({
    int limit = 30,
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now();
    // Return memory cache if still fresh and not forced
    if (!forceRefresh &&
        _feedCache.isNotEmpty &&
        _feedLastSync != null &&
        now.difference(_feedLastSync!) < _feedCooldown) {
      return state.persona.rankFeedItems(_feedCache);
    }
    try {
      final rows = List<Map<String, dynamic>>.from(
        await client
            .from('community_posts')
            .select(
              'id, author_id, title, content, media_url, thumbnail_url, '
              'media_type, hls_url, created_at, likes_count, comments_count, '
              'gifts_count, gifts_fiat_value, '
              'profiles:author_id(full_name, avatar_url, trust_score_tier)',
            )
            .inFilter('status', ['verified', 'pending', 'active'])
            .or('visibility.eq.public,visibility.is.null')
            .order('created_at', ascending: false)
            .limit(limit),
      );
      _feedCache = rows;
      _feedLastSync = now;
      state.notify();
      return state.persona.rankFeedItems(_feedCache);
    } catch (e) {
      debugPrint('[SocialService] Web fetchPosts error: $e');
      return state.persona.rankFeedItems(_feedCache); // return whatever is in memory
    }
  }

  /// Pulls ONLY records newer than the local cursor — minimal data transfer.
  Future<List<Map<String, dynamic>>> syncFeed(
    String userId, {
    bool force = false,
    int limit = 30,
  }) async {
    if (kIsWeb) return _feedCache; // Web uses _fetchPostsWeb instead
    if (_feedSyncing) return _feedCache;
    if (!await _isOnline()) return _feedCache;

    _feedSyncing = true;
    state.notify(); // Show spinner in UI
    _feedLastSync = DateTime.now();
    final localDb = LocalDbService();

    try {
      final sinceCursor = force
          ? null
          : await localDb.getSyncCursor('feed:$userId');
      var syncedFromEdge = false;

      // Thin payload — only fetch what the feed card needs
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-feed',
          'payload': {'since_time': sinceCursor},
        },
      );

      if (res.data?['success'] == true) {
        final newPosts = List<Map<String, dynamic>>.from(
          res.data['data'] ?? [],
        );
        if (newPosts.isNotEmpty) {
          await localDb.saveCommunityPosts(newPosts); // Upsert-merge
          // Store the NEWEST post's timestamp as the high-watermark cursor.
          // Next delta sync will request posts created AFTER this time.
          await localDb.setSyncCursor(
            'feed:$userId',
            newPosts.first['created_at'],
          );
          debugPrint(
            '[Feed] Synced ${newPosts.length} posts. Cursor → ${newPosts.first['created_at']}',
          );
        } else {
          debugPrint('[Feed] No new posts since cursor.');
        }
        syncedFromEdge = true;
      } else if (res.data != null) {
        debugPrint('[Feed] Edge function error: ${res.data['error']}');
      }
      if (!syncedFromEdge) {
        await _syncFeedDirect(localDb, sinceCursor, limit);
      }
    } catch (e) {
      debugPrint('[LazySync] Feed sync error: $e');
      try {
        final sinceCursor = force
            ? null
            : await localDb.getSyncCursor('feed:$userId');
        await _syncFeedDirect(localDb, sinceCursor, limit);
      } catch (fallbackError) {
        debugPrint('[LazySync] Feed direct fallback error: $fallbackError');
      }
    } finally {
      // 🚀 CRITICAL FIX: Ensure the cache reflects the latest DB state after sync
      _feedCache = await localDb.getCachedFeed(limit: limit);
      _feedSyncing = false;
      state.notify(); // Hide spinner and update UI
    }
    return _feedCache;
  }

  /// Background sync — fire-and-forget, never blocks the UI.
  Future<void> _syncFeedDirect(
    LocalDbService localDb,
    String? sinceCursor,
    int limit,
  ) async {
    var query = client
        .from('community_posts')
        .select(
          'id, author_id, title, content, media_url, thumbnail_url, media_type, hls_url, created_at, likes_count, comments_count, gifts_count, gifts_fiat_value, profiles:author_id(full_name, avatar_url, trust_score_tier)',
        )
        .inFilter('status', ['verified', 'pending', 'active'])
        .or('visibility.eq.public,visibility.is.null');

    if (sinceCursor != null) query = query.gt('created_at', sinceCursor);

    final rows = List<Map<String, dynamic>>.from(
      await query.order('created_at', ascending: false).limit(limit),
    );
    if (rows.isEmpty) return;

    await localDb.saveCommunityPosts(rows);
    final userId = client.auth.currentUser?.id;
    if (userId != null) {
      await localDb.setSyncCursor('feed:$userId', rows.first['created_at']);
    }
    debugPrint('[Feed] Direct fallback synced ${rows.length} posts.');
  }

  void _lazyFeedSync(String userId, int limit) async {
    await syncFeed(userId, limit: limit);
    await syncPendingActions(); // Also drain the offline write queue
  }

  /// 🚀 NEURAL PREFETCH: Triggered by fast scrolling or intent
  void triggerPrefetch() async {
    if (state.user == null) return;
    final now = DateTime.now();
    if (_prefetchLastSync != null &&
        now.difference(_prefetchLastSync!) < _prefetchCooldown) {
      return;
    }

    _prefetchLastSync = now;
    debugPrint('🧠 Neural Prefetch: Fast scroll detected, syncing feed...');
    await syncFeed(state.user!.id);
  }

  Future<void> smartLoadEngagement(
    List<Map<String, dynamic>> items,
    int visibleIndex, {
    required bool isShop,
  }) async {
    if (client.auth.currentUser == null || items.isEmpty) return;
    if (!await _isOnline()) return;

    final now = DateTime.now();
    final entities = <Map<String, dynamic>>[];
    final refreshKeys = <String>[];
    final start = visibleIndex > 0 ? visibleIndex - 1 : 0;
    final end = visibleIndex + 2 < items.length
        ? visibleIndex + 2
        : items.length - 1;
    for (var index = start; index <= end; index++) {
      final item = items[index];
      final localId = item['id']?.toString();
      if (localId == null || localId.isEmpty) continue;
      final nestedListing = item['listings'];
      final listingId =
          item['listing_id'] ??
          (nestedListing is Map ? nestedListing['id'] : null);
      final targetType = isShop || listingId != null ? 'listing' : 'post';
      final targetId = (isShop ? item['id'] : listingId ?? item['id'])
          ?.toString();
      if (targetId == null || targetId.isEmpty) continue;

      final refreshKey = '$targetType:$targetId';
      final lastLoaded = _engagementLastLoaded[refreshKey];
      if (lastLoaded != null &&
          now.difference(lastLoaded) < const Duration(minutes: 2)) {
        continue;
      }
      _engagementLastLoaded[refreshKey] = now;
      refreshKeys.add(refreshKey);
      entities.add({
        'id': targetId,
        'local_id': localId,
        'target_type': targetType,
      });
    }
    if (entities.isEmpty) return;

    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-engagement',
          'payload': {'entities': entities},
        },
      );
      final responseData = response.data;
      if (response.status < 200 ||
          response.status >= 300 ||
          responseData is! Map ||
          responseData['success'] != true) {
        throw StateError('Engagement smart load was not accepted');
      }

      final rows = responseData['data'];
      if (rows is! List) return;
      final localDb = LocalDbService();
      for (final raw in rows.whereType<Map>()) {
        final localId = raw['local_id']?.toString();
        if (localId == null || localId.isEmpty) continue;
        final likes = raw['likes_count'] is num
            ? (raw['likes_count'] as num).toInt()
            : 0;
        final comments = raw['comments_count'] is num
            ? (raw['comments_count'] as num).toInt()
            : 0;
        final isLiked = raw['is_liked'] == true;
        _setMemoryEngagement(
          localId,
          isShop: isShop,
          likes: likes,
          comments: comments,
          isLiked: isLiked,
        );
        await localDb.setCachedEngagement(
          localId: localId,
          isShop: isShop,
          likes: likes,
          comments: comments,
          isLiked: isLiked,
        );
      }
      state.notify();
    } catch (error) {
      for (final key in refreshKeys) {
        _engagementLastLoaded.remove(key);
      }
      debugPrint('Engagement smart load deferred: $error');
    }
  }

  /// Pagination: fetch posts strictly older than [beforeTime]
  Future<void> fetchOlderFeed(String beforeTime) async {
    if (_feedSyncing) return;
    if (!await _isOnline()) return;

    _feedSyncing = true;
    state.notify();
    try {
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-feed',
          'payload': {'before_time': beforeTime},
        },
      );

      if (res.data?['success'] == true) {
        final olderPosts = List<Map<String, dynamic>>.from(
          res.data['data'] ?? [],
        );
        if (olderPosts.isNotEmpty) {
          await LocalDbService().saveCommunityPosts(olderPosts);
        }
      }
    } catch (e) {
      debugPrint('[LazySync] Fetch older feed error: $e');
    } finally {
      // Refresh cache so the UI sees the newly paginated data
      final localDb = LocalDbService();
      _feedCache = await localDb.getCachedFeed(limit: _feedCache.length + 10);
      _feedSyncing = false;
      state.notify();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // USER POSTS (Profile Screen)
  // ─────────────────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchUserPosts(
    String userId, {
    bool forceRefresh = false,
  }) async {
    final localDb = LocalDbService();
    final cached = await localDb.getUserCachedPosts(userId);

    if (!forceRefresh && cached.isNotEmpty) {
      // Background refresh — doesn't block UI
      _lazyUserSync(userId);
      return cached;
    }
    return await syncUserPosts(userId);
  }

  Future<List<Map<String, dynamic>>> syncUserPosts(String userId) async {
    if (!await _isOnline()) return LocalDbService().getUserCachedPosts(userId);
    final localDb = LocalDbService();
    try {
      // Delta: only fetch posts newer than what we have locally
      final cursor = await localDb.getSyncCursor('userposts:$userId');

      // Build filter chain: all filters BEFORE order/limit
      var baseQuery = client
          .from('community_posts')
          .select(
            'id, author_id, content, media_url, thumbnail_url, media_type, likes_count, created_at, profiles:author_id(full_name, avatar_url, trust_score_tier)',
          )
          .eq('author_id', userId);

      // Apply delta cursor while still on FilterBuilder
      if (cursor != null) baseQuery = baseQuery.gt('created_at', cursor);

      final res = List<Map<String, dynamic>>.from(
        await baseQuery
            .order('created_at', ascending: false)
            .limit(_fetchLimit),
      );
      if (res.isNotEmpty) {
        await localDb.saveCommunityPosts(res);
        await localDb.setSyncCursor(
          'userposts:$userId',
          res.first['created_at'],
        );
        state.notify(); // Ensure UI knows we got fresh data
      }
      return await localDb.getUserCachedPosts(userId);
    } catch (e) {
      debugPrint('[LazySync] User posts error: $e');
      return await localDb.getUserCachedPosts(userId);
    }
  }

  void _lazyUserSync(String userId) async => await syncUserPosts(userId);

  // ─────────────────────────────────────────────────────────────────────────
  // SHOP / LISTINGS
  // ─────────────────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchListings({
    String? category,
    bool forceRefresh = false,
    int limit = 30,
  }) async {
    // ── WEB PATH ─────────────────────────────────────────────────────────────
    if (kIsWeb) {
      return _fetchListingsWeb(
        category: category,
        limit: limit,
        forceRefresh: forceRefresh,
      );
    }

    final localDb = LocalDbService();

    if (forceRefresh || _shopCache.length < limit || category != null) {
      final cached = await localDb.getCachedListings(
        limit: limit,
        category: category,
      );
      if (category == null && cached.isNotEmpty) _shopCache = cached;
    }

    final now = DateTime.now();
    if (forceRefresh ||
        _shopLastSync == null ||
        now.difference(_shopLastSync!) >= _shopCooldown) {
      _lazyShopSync(category: category, limit: limit, force: forceRefresh);
    }

    final listings = category == null
        ? _shopCache
        : await localDb.getCachedListings(limit: limit, category: category);
    return state.persona.rankFeedItems(listings);
  }

  /// Web-safe shop listings fetch — queries Supabase PostgREST directly.
  Future<List<Map<String, dynamic>>> _fetchListingsWeb({
    String? category,
    int limit = 30,
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _shopCache.isNotEmpty &&
        _shopLastSync != null &&
        category == null &&
        now.difference(_shopLastSync!) < _shopCooldown) {
      return state.persona.rankFeedItems(_shopCache);
    }
    try {
      var query = client
          .from('listings')
          .select(
            'id, user_id, lister_id, title, description, price, price_ugx, '
            'category, status, image_url, media_url, media_type, thumbnail_url, '
            'photos, created_at, is_property_listing',
          )
          .inFilter('status', ['active', 'verified', 'pending'])
          .eq('is_property_listing', false);
      if (category != null) {
        query = query.eq('category', category.toUpperCase());
      }
      final rows = List<Map<String, dynamic>>.from(
        await query.order('created_at', ascending: false).limit(limit),
      );
      if (category == null) {
        _shopCache = rows;
        _shopLastSync = now;
      }
      state.notify();
      return state.persona.rankFeedItems(rows);
    } catch (e) {
      debugPrint('[SocialService] Web fetchListings error: $e');
      return state.persona.rankFeedItems(_shopCache);
    }
  }

  Future<List<Map<String, dynamic>>> _fetchListingsFromNetwork({
    String? category,
    bool force = false,
    int limit = 30,
  }) async {
    if (_shopSyncing) return _shopCache;
    if (!await _isOnline()) return _shopCache;

    _shopSyncing = true;
    _shopLastSync = DateTime.now();
    final localDb = LocalDbService();

    try {
      final cursor = force ? null : await localDb.getSyncCursor('shop');
      var syncedFromEdge = false;

      // Try Redis-backed edge function first (fastest)
      try {
        final res = await client.functions.invoke(
          'clever-processor',
          body: {
            'action': 'fetch-shop-feed',
            'payload': {'category': category, 'since_time': cursor},
          },
        );
        if (res.data?['success'] == true) {
          final listings = List<Map<String, dynamic>>.from(
            res.data['data'] ?? [],
          );
          if (listings.isNotEmpty) {
            await localDb.saveListings(listings);
            await localDb.setSyncCursor('shop', listings.first['created_at']);
          }
          syncedFromEdge = true;
        }
      } catch (edgeErr) {
        debugPrint('[LazySync] Shop edge fetch fallback triggered: $edgeErr');
      }

      if (!syncedFromEdge) {
        await _syncShopDirect(
          localDb,
          category: category,
          sinceCursor: cursor,
          limit: limit,
        );
      }
    } catch (e) {
      debugPrint('[LazySync] Shop sync error: $e');
    } finally {
      final updated = await localDb.getCachedListings(
        limit: limit,
        category: category,
      );
      if (category == null) _shopCache = updated;
      _shopSyncing = false;
      state.notify();
    }
    return category == null
        ? _shopCache
        : await localDb.getCachedListings(limit: limit, category: category);
  }

  Future<void> _syncShopDirect(
    LocalDbService localDb, {
    String? category,
    String? sinceCursor,
    int limit = 30,
  }) async {
    var query = client
        .from('listings')
        .select(
          'id, user_id, lister_id, title, description, price, price_ugx, '
          'category, status, image_url, media_url, media_type, thumbnail_url, '
          'photos, created_at, is_property_listing, '
          'profiles:user_id(display_name:full_name, photo_url:avatar_url, trust_score, trust_score_tier)',
        )
        .inFilter('status', ['active', 'verified', 'pending'])
        .or('is_property_listing.is.null,is_property_listing.eq.false');

    if (category != null && category.isNotEmpty) {
      query = query.eq('category', category.toUpperCase());
    }
    if (sinceCursor != null && sinceCursor.isNotEmpty) {
      query = query.gt('created_at', sinceCursor);
    }

    final rows = List<Map<String, dynamic>>.from(
      await query.order('created_at', ascending: false).limit(limit),
    ).where(CommerceDashboardData.isProductListing).toList();

    if (rows.isNotEmpty) {
      await localDb.saveListings(rows);
      if (category == null) {
        await localDb.setSyncCursor('shop', rows.first['created_at']);
      }
      debugPrint('[Shop] Direct fallback synced ${rows.length} products.');
    }
  }

  /// Pagination: fetch listings strictly older than [beforeTime]
  Future<void> fetchOlderListings(String beforeTime, {String? category}) async {
    if (_shopSyncing) return;
    if (!await _isOnline()) return;

    _shopSyncing = true;
    state.notify();
    try {
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-shop-feed',
          'payload': {'category': category, 'before_time': beforeTime},
        },
      );

      if (res.data?['success'] == true) {
        final olderListings = List<Map<String, dynamic>>.from(
          res.data['data'] ?? [],
        );
        if (olderListings.isNotEmpty) {
          await LocalDbService().saveListings(olderListings);
        }
      }
    } catch (e) {
      debugPrint('[LazySync] Fetch older shop error: $e');
    } finally {
      final localDb = LocalDbService();
      _shopCache = await localDb.getCachedListings(
        limit: _shopCache.length + 10,
      );
      _shopSyncing = false;
      state.notify();
    }
  }

  void _lazyShopSync({
    String? category,
    int limit = 30,
    bool force = false,
  }) async => await _fetchListingsFromNetwork(
    category: category,
    limit: limit,
    force: force,
  );

  Future<List<Map<String, dynamic>>> searchShopListings(
    String query, {
    List<String>? tags,
    double? minPrice,
    double? maxPrice,
    String? category,
  }) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isNotEmpty || (category ?? '').trim().isNotEmpty) {
      unawaited(
        state.persona.recordInteraction(
          event: PersonaEventType.search,
          text: '$trimmedQuery ${(tags ?? const []).join(' ')}',
          explicitCategory: category,
        ),
      );
    }
    if (!await _isOnline()) return [];

    try {
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'search-listings',
          'payload': {
            'query': query,
            'tags': tags,
            'min_price': minPrice,
            'max_price': maxPrice,
            'category': category,
          },
        },
      );

      if (res.data?['success'] == true) {
        final results = List<Map<String, dynamic>>.from(res.data['data'] ?? []);
        return results.where((listing) {
          final flag = listing['is_property_listing'];
          final isProperty =
              flag == true ||
              flag == 1 ||
              flag == '1' ||
              (flag is String && flag.toLowerCase() == 'true');
          final category = (listing['category'] ?? '')
              .toString()
              .trim()
              .toUpperCase();
          const propertyCategories = {
            'APARTMENT',
            'HOUSE',
            'VILLA',
            'COMMERCIAL',
            'LAND',
            'RESIDENTIAL',
            'REAL_ESTATE',
            'PROPERTY',
          };
          return !isProperty && !propertyCategories.contains(category);
        }).toList();
      }
      return [];
    } catch (e) {
      debugPrint('[ShopSearch] Error: $e');
      return [];
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // USER SHOWCASE (Vendor Storefront)
  // ─────────────────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchUserListings(
    String userId, {
    bool forceRefresh = false,
  }) async {
    // 1. Memory cache (hot path for fast profile loads)
    if (!forceRefresh && state.cachedUserShowcases.containsKey(userId)) {
      _syncUserListingsInBackground(userId);
      return state.cachedUserShowcases[userId]!;
    }

    if (!await _isOnline()) return state.cachedUserShowcases[userId] ?? [];

    try {
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-showcase',
          'payload': {'user_id': userId},
        },
      );
      if (res.data?['success'] == true) {
        final data = List<Map<String, dynamic>>.from(res.data['data'] ?? []);
        state.cachedUserShowcases[userId] = data;
        return data;
      }
    } catch (_) {}

    // Thin fallback
    try {
      final res = await client
          .from('listings')
          .select(
            'id, title, description, price, price_ugx, media_url, thumbnail_url, media_type, is_verified, status, created_at, sku, photos, stock_count, film_hub_content, category, lister_id, user_id, latitude, longitude, profiles:user_id(full_name, avatar_url, trust_score_tier)',
          )
          .or('user_id.eq.$userId,lister_id.eq.$userId')
          // 🔒 Never expose property listings on the public showcase
          .or('is_property_listing.is.null,is_property_listing.eq.false')
          .order('created_at', ascending: false)
          .limit(_fetchLimit);
      final data = List<Map<String, dynamic>>.from(res);
      state.cachedUserShowcases[userId] = data;
      return data;
    } catch (e) {
      return [];
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // REALTIME STREAMS (used for Realtime channel subscriptions only)
  // ─────────────────────────────────────────────────────────────────────────

  Stream<List<Map<String, dynamic>>> streamPosts() {
    return client
        .from('community_posts')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .map(
          (data) => data
              .where(
                (m) => m['visibility'] == 'public' || m['visibility'] == null,
              )
              .toList(),
        );
  }

  Stream<List<Map<String, dynamic>>> streamUserPosts(String userId) {
    return client
        .from('community_posts')
        .stream(primaryKey: ['id'])
        .eq('author_id', userId)
        .order('created_at', ascending: false)
        .map((data) => List<Map<String, dynamic>>.from(data));
  }

  Stream<List<Map<String, dynamic>>> streamPostsByMusic(String trackId) {
    return client
        .from('community_posts')
        .stream(primaryKey: ['id'])
        .eq('media_asset_id', trackId)
        .order('created_at', ascending: false)
        .map((data) => List<Map<String, dynamic>>.from(data));
  }

  // ── Smart Load Helpers ──────────────────────────────────────────

  bool isSyncing(String key) => key == 'feed' ? _feedSyncing : _shopSyncing;

  Future<Map<String, dynamic>> createListing(
    String userId,
    Map<String, dynamic> data, {
    Map<String, dynamic>? aiResult,
  }) async {
    if (userId.isEmpty) throw Exception('Please sign in before publishing');
    final verification = aiResult ?? data['ai_verification'];
    final verificationResult = verification is Map
        ? verification['result']
        : null;
    final isVerified =
        (verification is Map && verification['verified'] == true) ||
        (verificationResult is Map && verificationResult['verified'] == true);
    if (!isVerified || verification == null) {
      throw Exception(
        'AI verification is required before publishing a listing',
      );
    }
    final double parsedPrice =
        double.tryParse(data['price']?.toString() ?? '0') ?? 0;
    num? parseScore(dynamic value) {
      if (value is num) return value;
      if (value == null) return null;
      return num.tryParse(value.toString());
    }

    final num? aiScore = parseScore(aiResult?['score'] ?? data['ai_score']);
    final String? aiDescription =
        aiResult?['description']?.toString() ??
        data['ai_description']?.toString();
    // 1. Sanitize payload for 'listings' table
    final sanitizedData = {
      'user_id': userId,
      'lister_id': userId,
      'title': data['title'],
      'description': data['description'],
      'price': parsedPrice,
      'price_ugx': parsedPrice,
      'image_url':
          data['thumbnail_url'] ?? data['media_url'] ?? data['image_url'],
      'media_url': data['media_url'],
      'thumbnail_url': data['thumbnail_url'] ?? data['media_url'],
      'media_type': data['media_type'] ?? 'image',
      'is_verified': aiResult?['verified'] ?? data['is_verified'] ?? false,
      'ai_verification': aiResult ?? data['ai_verification'],
      'ai_score': aiScore,
      'ai_description': aiDescription,
      'status': 'active', // Force active so it shows in the feed immediately
      'photos': data['photos'] ?? [],
      'sku': data['sku'],
      'stock_count': data['stock_count'] ?? 999,
      'tags': data['tags'] ?? [],
      'weight_kg': data['weight_kg'],
      'length_cm': data['length_cm'],
      'width_cm': data['width_cm'],
      'height_cm': data['height_cm'],
      'latitude': data['latitude'],
      'longitude': data['longitude'],
      'category': data['category'] ?? 'General',
      'film_hub_content': data['media_url'],
    };

    try {
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'create-listing',
          'payload': {
            ...sanitizedData,
            'media_url': data['media_url'],
            'media_type': data['media_type'] ?? 'image',
            'photos': data['photos'] ?? [],
            'music_track_id': data['music_track_id'],
            'audio_url': data['audio_url'],
          },
        },
      );

      if (res.data?['success'] == true) {
        final listing = res.data['data'];
        if (listing is! Map) {
          throw Exception('Listing creation returned no destination record');
        }
        final savedListing = Map<String, dynamic>.from(listing);
        // 🚀 IMMEDIATE PERSISTENCE: Save with identity
        await LocalDbService().saveListings([savedListing]);
        state.notify();
        return savedListing;
      }
      throw Exception(
        res.data?['error']?.toString() ?? 'Listing creation failed',
      );
    } catch (e) {
      debugPrint('Redis Listing Creation Error: $e');
      // Fallback: Use direct insert + select with profile JOIN
      final res = await client
          .from('listings')
          .insert(sanitizedData)
          .select()
          .single();

      await LocalDbService().saveListings([res]);
      state.notify();
      return Map<String, dynamic>.from(res);
    }
  }

  void _syncUserListingsInBackground(String userId) async {
    try {
      final res = await client
          .from('listings')
          .select(
            'id, title, description, price, price_ugx, media_url, thumbnail_url, media_type, is_verified, status, created_at, sku, photos, stock_count, film_hub_content, category, lister_id, user_id, latitude, longitude, profiles:user_id(full_name, avatar_url, trust_score_tier)',
          )
          .eq('user_id', userId)
          // 🔒 Never expose property listings on the public showcase
          .or('is_property_listing.is.null,is_property_listing.eq.false')
          .order('created_at', ascending: false)
          .limit(20);
      final data = List<Map<String, dynamic>>.from(res);
      if (state.cachedUserShowcases[userId].toString() != data.toString()) {
        state.cachedUserShowcases[userId] = data;
        state.notify();
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> createPost(
    String userId,
    Map<String, dynamic> data,
  ) async {
    if (userId.isEmpty) throw Exception('Please sign in before publishing');
    final verification = data['ai_verification'];
    final verificationResult = verification is Map
        ? verification['result']
        : null;
    final verificationApproved =
        (verification is Map && verification['verified'] == true) ||
        (verificationResult is Map && verificationResult['verified'] == true);
    if (data['is_verified'] != true || !verificationApproved) {
      throw Exception('AI verification is required before publishing a post');
    }
    try {
      // 🚀 COMMUNITY V2: NEURAL SYNC
      // Call Edge Function to handle both Supabase persistence and Redis feed caching
      final res = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'create-post',
          'payload': {
            'title': data['title'],
            'content': data['content'],
            'media_url': data['media_url'],
            'thumbnail_url': data['thumbnail_url'],
            'media_type': data['media_type'] ?? 'image',
            'media_asset_id': data['media_asset_id'],
            'audio_url': data['audio_url'],
            'music_track_id': data['music_track_id'],
            'tags': data['tags'] ?? [],
            'creator_mode': data['creator_mode'] ?? 'unified',
            'is_fast_sync': data['is_fast_sync'] ?? false,
            'gallery_urls': data['gallery_urls'] ?? [],
            'editing_metadata': data['editing_metadata'] ?? {},
            'artist_metadata': data['artist_metadata'] ?? {},
            'is_verified': data['is_verified'] == true,
            'ai_verification': data['ai_verification'],
          },
        },
      );

      if (res.data != null && res.data['success'] == true) {
        final post = res.data['data'];
        if (post is! Map) {
          throw Exception('Post creation returned no destination record');
        }
        final savedPost = Map<String, dynamic>.from(post);
        // 🛡️ IMMEDIATE LOCAL PERSISTENCE
        final localDb = LocalDbService();
        await localDb.saveCommunityPosts([savedPost]);
        unawaited(
          state.persona.recordPostOrListingInteraction(
            savedPost,
            PersonaEventType.postCreated,
          ),
        );

        debugPrint('🎬 SocialService: New post persisted locally.');
        state.notify(); // 🚀 Trigger UI update
        return savedPost;
      }
      throw Exception(res.data?['error']?.toString() ?? 'Post creation failed');
    } catch (e) {
      debugPrint('Edge Function Post Creation Error: $e');

      // Fallback: Direct insert + select with profile JOIN
      try {
        final res = await client
            .from('community_posts')
            .insert({
              'author_id': userId,
              'title': data['title'],
              'content': data['content'],
              'media_url': data['media_url'],
              'thumbnail_url': data['thumbnail_url'],
              'media_type': data['media_type'] ?? 'image',
              'media_asset_id': data['media_asset_id'],
              'audio_url': data['audio_url'],
              'music_track_id': data['music_track_id'],
              'tags': data['tags'] ?? [],
              'status': data['is_verified'] == true ? 'verified' : 'pending',
              'metadata': {
                'creator_mode': data['creator_mode'] ?? 'unified',
                'gallery_urls': data['gallery_urls'] ?? [],
                'editing': data['editing_metadata'] ?? {},
                'artist': data['artist_metadata'] ?? {},
                'ai_verification': data['ai_verification'],
              },
            })
            .select()
            .single();

        await LocalDbService().saveCommunityPosts([res]);
        state.notify();
        return Map<String, dynamic>.from(res);
      } catch (e2) {
        debugPrint('Emergency Post Fallback Error: $e2');
        throw Exception('Post creation failed: $e2');
      }
    }
  }

  Future<void> deletePost(String postId) async {
    try {
      // 🚀 COMMUNITY V2: NEURAL SYNC
      // Call Edge Function to handle both Supabase deletion and Redis cache removal
      await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'delete-post',
          'payload': {'post_id': postId},
        },
      );

      // 🛡️ IMMEDIATE LOCAL CLEANUP
      final localDb = LocalDbService();
      final db = await localDb.database;
      await db.delete('community_posts', where: 'id = ?', whereArgs: [postId]);
      _feedCache.removeWhere((post) => post['id']?.toString() == postId);
      state.notify();
      debugPrint('🎬 SocialService: Post $postId deleted from all nodes.');
    } catch (e) {
      debugPrint('Post Deletion Error: $e');
      rethrow;
    }
  }

  Map<String, dynamic>? _findCachedEntity(String id, {String? fallbackId}) {
    for (final post in _feedCache) {
      final pid = (post['id'] ?? post['post_id'])?.toString();
      if (pid == id || (fallbackId != null && pid == fallbackId)) return post;
    }
    for (final listing in _shopCache) {
      final lid = (listing['id'] ?? listing['listing_id'])?.toString();
      if (lid == id || (fallbackId != null && lid == fallbackId)) {
        return listing;
      }
    }
    return null;
  }

  Future<void> toggleReaction(
    String postId, {
    String targetType = 'post',
    String? localPostId,
  }) async {
    final localDb = LocalDbService();
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;

    // 1. Optimistic Update locally

    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'toggle-like',
          'payload': {'post_id': postId, 'target_type': targetType},
        },
      );
      final responseData = response.data;
      final succeeded =
          response.status >= 200 &&
          response.status < 300 &&
          responseData is Map &&
          responseData['success'] == true;
      if (!succeeded) {
        final message = responseData is Map
            ? responseData['error']?.toString()
            : null;
        throw StateError(message ?? 'Reaction was not accepted');
      }
      final likesCount = responseData['likes_count'];
      if (likesCount is num) {
        final cacheId = localPostId ?? postId;
        final isShopCache = targetType == 'listing' && localPostId == null;
        final comments = _cachedMetric(
          cacheId,
          isShop: isShopCache,
          column: 'comments_count',
        );
        final isLiked = responseData['liked'] == true;
        if (isLiked) {
          final entity = _findCachedEntity(cacheId, fallbackId: postId);
          if (entity != null) {
            unawaited(
              state.persona.recordPostOrListingInteraction(
                entity,
                PersonaEventType.like,
              ),
            );
          }
        }
        await localDb.setCachedEngagement(
          localId: cacheId,
          isShop: isShopCache,
          likes: likesCount.toInt(),
          comments: comments,
          isLiked: isLiked,
        );
        _setMemoryEngagement(
          cacheId,
          isShop: isShopCache,
          likes: likesCount.toInt(),
          comments: comments,
          isLiked: isLiked,
        );
        state.notify();
      }

      // 🚀 NOTIFIER SYNC (Local & Remote)
    } catch (e) {
      debugPrint('Offline Like Queued: $e');
      await localDb.queueSocialAction(
        'like',
        postId,
        payload: {
          'target_type': targetType,
          if (localPostId != null) 'local_post_id': localPostId,
          'is_shop_cache': targetType == 'listing' && localPostId == null,
        },
      );
      // Even if offline, we show local feedback if we want "connected" feel
    }
  }

  Future<void> postComment(
    String postId,
    String content, {
    String targetType = 'post',
    String? localPostId,
    String? parentId,
    String? replyToUserId,
    String? replyToUserName,
    Map<String, dynamic>? giftBadge,
  }) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    final cleanContent = content.trim();
    if (cleanContent.isEmpty) return;

    final localDb = LocalDbService();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final idempotencyKey = 'comment_${userId}_$stamp';
    final localCommentId = 'local_$idempotencyKey';
    final profile = state.currentProfile;
    await localDb.savePendingComment(
      id: localCommentId,
      postId: postId,
      userId: userId,
      content: cleanContent,
      idempotencyKey: idempotencyKey,
      targetType: targetType,
      userName: profile?['display_name']?.toString(),
      userAvatar: profile?['photo_url']?.toString(),
      parentId: parentId,
      replyToUserId: replyToUserId,
      replyToUserName: replyToUserName,
      giftBadge: giftBadge,
    );

    final cacheId = localPostId ?? postId;
    final isShopCache = targetType == 'listing' && localPostId == null;
    await localDb.incrementCachedEngagementMetric(
      localId: cacheId,
      isShop: isShopCache,
      column: 'comments_count',
    );
    _incrementMemoryMetric(
      cacheId,
      isShop: isShopCache,
      column: 'comments_count',
    );

    await localDb.queueSocialAction(
      'comment',
      postId,
      dedupeKey: idempotencyKey,
      payload: {
        'content': cleanContent,
        'target_type': targetType,
        'local_post_id': cacheId,
        'is_shop_cache': isShopCache,
        'local_comment_id': localCommentId,
        'idempotency_key': idempotencyKey,
        if (parentId != null && parentId.isNotEmpty) 'parent_id': parentId,
        if (replyToUserId != null && replyToUserId.isNotEmpty)
          'reply_to_user_id': replyToUserId,
        if (replyToUserName != null && replyToUserName.isNotEmpty)
          'reply_to_user_name': replyToUserName,
        if (giftBadge != null && giftBadge.isNotEmpty) 'gift_badge': giftBadge,
      },
    );
    final entity = _findCachedEntity(cacheId, fallbackId: postId);
    unawaited(
      state.persona.recordInteraction(
        event: PersonaEventType.comment,
        text:
            '$cleanContent ${entity?['title'] ?? ''} ${entity?['content'] ?? ''} ${entity?['description'] ?? ''}',
        explicitCategory: entity?['category']?.toString(),
        explicitDistrict: entity?['district']?.toString(),
        creatorId:
            entity?['author_id']?.toString() ??
            entity?['user_id']?.toString(),
      ),
    );
    state.notify();
    unawaited(syncPendingActions());
  }

  /// Returns persistent comments immediately and refreshes only when requested.
  Future<List<Map<String, dynamic>>> fetchComments(
    String postId, {
    String targetType = 'post',
    bool forceRefresh = false,
  }) async {
    final localDb = LocalDbService();
    final cached = await localDb.getCachedComments(postId);
    if (!forceRefresh) return cached;
    if (!await _isOnline()) return cached;

    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-comments',
          'payload': {'post_id': postId, 'target_type': targetType},
        },
      );

      if (response.status == 200 && response.data != null) {
        final List<dynamic> raw = response.data['data'] ?? [];
        final comments = raw
            .whereType<Map>()
            .map((comment) => Map<String, dynamic>.from(comment))
            .toList();

        await localDb.saveComments(postId, comments, replaceSynced: true);
        return localDb.getCachedComments(postId);
      }
    } catch (e) {
      debugPrint('Fetch Comments Error: $e');
    }
    return cached;
  }

  Future<Map<String, dynamic>?> toggleCommentLike({
    required String postId,
    required String commentId,
    String targetType = 'post',
    required bool nextLiked,
    required int nextLikesCount,
    bool? nextCreatorLiked,
  }) async {
    final localDb = LocalDbService();
    await localDb.updateCachedCommentLike(
      commentId: commentId,
      isLiked: nextLiked,
      likesCount: nextLikesCount,
      creatorLiked: nextCreatorLiked,
    );
    if (commentId.startsWith('local_') || !await _isOnline()) {
      return null;
    }
    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'toggle-comment-like',
          'payload': {
            'post_id': postId,
            'comment_id': commentId,
            'target_type': targetType,
          },
        },
      );
      if (response.status >= 200 &&
          response.status < 300 &&
          response.data is Map &&
          response.data['success'] == true &&
          response.data['data'] is Map) {
        final data = Map<String, dynamic>.from(response.data['data'] as Map);
        await localDb.updateCachedCommentLike(
          commentId: commentId,
          isLiked: data['is_liked'] == true,
          likesCount: (data['likes_count'] as num?)?.toInt() ?? nextLikesCount,
          creatorLiked: data['creator_liked'] as bool?,
        );
        return data;
      }
    } catch (e) {
      debugPrint('Toggle Comment Like Error: $e');
    }
    return null;
  }

  Future<bool> pinComment({
    required String postId,
    required String commentId,
    String targetType = 'post',
    required bool pinned,
  }) async {
    final localDb = LocalDbService();
    await localDb.updateCachedCommentPin(
      postId: postId,
      commentId: commentId,
      isPinned: pinned,
    );
    if (commentId.startsWith('local_') || !await _isOnline()) {
      return false;
    }
    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'pin-comment',
          'payload': {
            'post_id': postId,
            'comment_id': commentId,
            'target_type': targetType,
            'pinned': pinned,
          },
        },
      );
      return response.status >= 200 &&
          response.status < 300 &&
          response.data is Map &&
          response.data['success'] == true;
    } catch (e) {
      debugPrint('Pin Comment Error: $e');
      return false;
    }
  }

  Future<int?> deleteComment({
    required String postId,
    required String commentId,
    String targetType = 'post',
    String? localPostId,
  }) async {
    final localDb = LocalDbService();
    await localDb.deleteCachedComment(postId: postId, commentId: commentId);
    final cacheId = localPostId ?? postId;
    final isShopCache = targetType == 'listing' && localPostId == null;
    if (commentId.startsWith('local_') || !await _isOnline()) {
      return null;
    }
    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'delete-comment',
          'payload': {
            'post_id': postId,
            'comment_id': commentId,
            'target_type': targetType,
          },
        },
      );
      if (response.status >= 200 &&
          response.status < 300 &&
          response.data is Map &&
          response.data['success'] == true) {
        final count = (response.data['comments_count'] as num?)?.toInt();
        if (count != null) {
          final likes = _cachedMetric(
            cacheId,
            isShop: isShopCache,
            column: 'likes_count',
          );
          final liked = _cachedLiked(cacheId, isShop: isShopCache);
          await localDb.setCachedEngagement(
            localId: cacheId,
            isShop: isShopCache,
            likes: likes,
            comments: count,
            isLiked: liked,
          );
          _setMemoryEngagement(
            cacheId,
            isShop: isShopCache,
            likes: likes,
            comments: count,
            isLiked: liked,
          );
          state.notify();
        }
        return count;
      }
    } catch (e) {
      debugPrint('Delete Comment Error: $e');
    }
    return null;
  }

  Future<void> notifySocialEvent(
    String type,
    String targetId, {
    String targetType = 'post',
    Map<String, dynamic>? metadata,
  }) async {
    try {
      // 🚀 COMMUNITY V2: NEURAL SYNC (REDIS)
      // Invoke the processor with a notification trigger
      await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'trigger-notification',
          'payload': {
            'type': type,
            'target_id': targetId,
            'target_type': targetType,
            'timestamp': DateTime.now().toIso8601String(),
            'metadata': metadata ?? {},
          },
        },
      );
      debugPrint('🔔 SocialService: Redis Notification Triggered [$type]');
    } catch (e) {
      debugPrint('Notification Trigger Error: $e');
    }
  }

  /// 🚀 NEURAL PULSE: Fetch real-time alerts from Redis (with RLS-protected Postgres fallback)
  Future<List<Map<String, dynamic>>> fetchNotifications({
    String? before,
    int limit = 30,
  }) async {
    try {
      final response = await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'fetch-notifications',
          'payload': {'limit': limit, if (before != null) 'before': before},
        },
      );

      if (response.status == 200 &&
          response.data != null &&
          response.data['success'] == true) {
        final List<dynamic> raw = response.data['data'] ?? [];
        return raw.cast<Map<String, dynamic>>();
      }
    } catch (e) {
      debugPrint('Notification Edge Fetch Error (falling back to DB): $e');
    }

    final currentUserId = client.auth.currentUser?.id;
    if (currentUserId == null) return [];
    try {
      var query = client
          .from('notifications')
          .select('*')
          .eq('user_id', currentUserId);
      if (before != null && before.isNotEmpty) {
        query = query.lt('created_at', before);
      }
      final rows = await query
          .order('created_at', ascending: false)
          .limit(limit);
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      debugPrint('Notification Direct Fallback Error: $e');
      return [];
    }
  }

  Future<void> markNotificationRead(String notificationId) async {
    try {
      await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'mark-notification-read',
          'payload': {'notification_id': notificationId},
        },
      );
      return;
    } catch (_) {}

    final currentUserId = client.auth.currentUser?.id;
    if (currentUserId == null) return;
    await client
        .from('notifications')
        .update({'is_read': true, 'read_at': DateTime.now().toIso8601String()})
        .eq('id', notificationId)
        .eq('user_id', currentUserId);
  }

  Future<void> markAllNotificationsRead() async {
    try {
      await client.functions.invoke(
        'clever-processor',
        body: {'action': 'mark-all-notifications-read'},
      );
      return;
    } catch (_) {}

    final currentUserId = client.auth.currentUser?.id;
    if (currentUserId == null) return;
    await client
        .from('notifications')
        .update({'is_read': true, 'read_at': DateTime.now().toIso8601String()})
        .eq('user_id', currentUserId)
        .eq('is_read', false);
  }

  Future<void> syncPendingActions() async {
    if (kIsWeb) return; // No offline queue on web
    if (_pendingSyncRunning || !await _isOnline()) return;
    _pendingSyncRunning = true;
    final localDb = LocalDbService();
    try {
      final actions = (await localDb.getPendingActions()).take(25);
      for (final action in actions) {
        try {
          final actionId = action['id'] as int;
          await localDb.markActionAttempt(actionId);
          if (action['action_type'] == 'like') {
            var targetType = 'post';
            String? localPostId;
            var isShopCache = false;
            final rawPayload = action['payload'];
            if (rawPayload is! String || rawPayload.isEmpty) {
              await localDb.removeAction(actionId);
              continue;
            }
            try {
              final decoded = jsonDecode(rawPayload);
              if (decoded is Map && decoded['target_type'] is String) {
                targetType = decoded['target_type'];
                localPostId = decoded['local_post_id']?.toString();
                isShopCache = decoded['is_shop_cache'] == true;
              }
            } catch (_) {
              await localDb.removeAction(actionId);
              continue;
            }
            final response = await client.functions.invoke(
              'clever-processor',
              body: {
                'action': 'toggle-like',
                'payload': {
                  'post_id': action['post_id'],
                  'target_type': targetType,
                },
              },
            );
            if (response.status < 200 ||
                response.status >= 300 ||
                response.data is! Map ||
                response.data['success'] != true) {
              throw StateError('Queued reaction was not accepted');
            }
            final likesCount = response.data['likes_count'];
            if (likesCount is num) {
              final localId = localPostId ?? action['post_id'];
              final comments = _cachedMetric(
                localId,
                isShop: isShopCache,
                column: 'comments_count',
              );
              final isLiked = response.data['liked'] == true;
              await localDb.setCachedEngagement(
                localId: localId,
                isShop: isShopCache,
                likes: likesCount.toInt(),
                comments: comments,
                isLiked: isLiked,
              );
              _setMemoryEngagement(
                localId,
                isShop: isShopCache,
                likes: likesCount.toInt(),
                comments: comments,
                isLiked: isLiked,
              );
            }
          } else if (action['action_type'] == 'comment') {
            final rawPayload = action['payload'];
            if (rawPayload is! String || rawPayload.isEmpty) {
              await localDb.removeAction(actionId);
              continue;
            }
            final payload = jsonDecode(rawPayload);
            if (payload is! Map ||
                payload['content'] is! String ||
                payload['local_comment_id'] is! String ||
                payload['idempotency_key'] is! String) {
              await localDb.removeAction(actionId);
              continue;
            }
            final response = await client.functions.invoke(
              'clever-processor',
              body: {
                'action': 'create-comment',
                'payload': {
                  'post_id': action['post_id'],
                  'content': payload['content'],
                  'target_type': payload['target_type'] ?? 'post',
                  'idempotency_key': payload['idempotency_key'],
                  if (payload['parent_id'] != null)
                    'parent_id': payload['parent_id'],
                  if (payload['reply_to_user_id'] != null)
                    'reply_to_user_id': payload['reply_to_user_id'],
                  if (payload['reply_to_user_name'] != null)
                    'reply_to_user_name': payload['reply_to_user_name'],
                  if (payload['gift_badge'] != null)
                    'gift_badge': payload['gift_badge'],
                },
              },
            );
            if (response.status < 200 ||
                response.status >= 300 ||
                response.data is! Map ||
                response.data['success'] != true ||
                response.data['data'] is! Map) {
              throw StateError('Queued comment was not accepted');
            }
            final localCommentId = payload['local_comment_id'] as String;
            final serverComment = Map<String, dynamic>.from(
              response.data['data'] as Map,
            );
            await localDb.reconcilePendingComment(
              localCommentId,
              action['post_id'],
              serverComment,
            );
            final commentsCount = response.data['comments_count'];
            final localId =
                payload['local_post_id']?.toString() ?? action['post_id'];
            final isShop = payload['is_shop_cache'] == true;
            if (commentsCount is num) {
              final likes = _cachedMetric(
                localId,
                isShop: isShop,
                column: 'likes_count',
              );
              final liked = _cachedLiked(localId, isShop: isShop);
              await localDb.setCachedEngagement(
                localId: localId,
                isShop: isShop,
                likes: likes,
                comments: commentsCount.toInt(),
                isLiked: liked,
              );
              _setMemoryEngagement(
                localId,
                isShop: isShop,
                likes: likes,
                comments: commentsCount.toInt(),
                isLiked: liked,
              );
            }
          } else if (action['action_type'] == 'follow') {
            await _applyFollow(action['post_id']);
          }
          await localDb.removeAction(actionId);
          state.notify();
        } catch (error) {
          debugPrint('Queued engagement deferred: $error');
        }
      }
    } finally {
      _pendingSyncRunning = false;
    }
  }

  void invalidateProfileCache(String userId) {
    _profileCache.remove(userId);
  }

  /// Queries MongoDB-backed engagement totals via clever-processor in chunks of 12
  /// and returns the real total likes across all provided entities, or null on failure.
  Future<int?> fetchTotalLikesForEntities(
    List<Map<String, String>> entities,
  ) async {
    if (entities.isEmpty) return 0;
    if (!await _isOnline()) return null;

    int totalLikes = 0;
    try {
      for (var i = 0; i < entities.length; i += 12) {
        final chunk = entities.sublist(
          i,
          i + 12 > entities.length ? entities.length : i + 12,
        );
        final response = await client.functions.invoke(
          'clever-processor',
          body: {
            'action': 'fetch-engagement',
            'payload': {'entities': chunk},
          },
        );
        final responseData = response.data;
        if (response.status < 200 ||
            response.status >= 300 ||
            responseData is! Map ||
            responseData['success'] != true) {
          return null;
        }
        final rows = responseData['data'];
        if (rows is List) {
          for (final raw in rows.whereType<Map>()) {
            final likes = raw['likes_count'];
            if (likes is num) {
              totalLikes += likes.toInt().clamp(0, 999999999);
            }
          }
        }
      }
      return totalLikes;
    } catch (e) {
      debugPrint('Total likes sync deferred: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getProfile(String userId) async {
    if (_profileCache.containsKey(userId)) return _profileCache[userId];

    // 1. Check Local DB first (Offline Resilience)
    final localDb = LocalDbService();
    final cached = await localDb.getProfile(userId);
    if (cached != null) {
      final normalized = {
        'id': cached['id'] ?? userId,
        'username': cached['username'],
        'display_name': cached['display_name'],
        'full_name': cached['display_name'],
        'photo_url': cached['photo_url'],
        'avatar_url': cached['photo_url'],
        'bio': cached['bio'],
        'is_verified': cached['is_verified'] == 1,
        'ai_verified': cached['ai_verified'] == 1,
        'trust_score': cached['trust_score'],
        'trust_score_tier': cached['trust_score_tier'],
        'district': cached['district'],
        'followers_count': cached['followers_count'] ?? 0,
        'following_count': cached['following_count'] ?? 0,
        'likes_count': cached['likes_count'] ?? 0,
        'posts_count': cached['posts_count'] ?? 0,
        'reputation': cached['reputation'],
        'created_at': cached['created_at'],
      };
      _profileCache[userId] = normalized;
      return normalized;
    }

    // 2. Fallback to Supabase if online
    try {
      final res = await client
          .from('profiles')
          .select('*')
          .eq('id', userId)
          .maybeSingle();

      if (res != null) {
        final normalized = Map<String, dynamic>.from(res);
        normalized['display_name'] = NecxaUser.name(res);
        normalized['photo_url'] = res['avatar_url'] ?? res['photo_url'];
        normalized['is_verified'] =
            res['trust_score_tier'] == 'titan_trust' ||
            res['trust_score_tier'] == 'verified';

        _profileCache[userId] = normalized;
        return normalized;
      }
    } catch (e) {
      debugPrint('Error fetching profile $userId: $e');
    }
    return null;
  }

  Future<void> updateProfile(String userId, Map<String, dynamic> data) async {
    await client.from('profiles').update(data).eq('id', userId);
    _profileCache.remove(userId); // Invalidate cache
  }

  Future<String> registerMediaAsset(
    String userId,
    Map<String, dynamic> data,
  ) async {
    try {
      final res = await client
          .from('media_assets')
          .insert({
            'creator_id': userId,
            'asset_type': data['asset_type'] ?? 'original_sound',
            'url': data['url'],
            'title': data['title'] ?? 'Original Sound',
            'description': data['description'],
            'metadata': data['metadata'] ?? {},
          })
          .select('id')
          .single();

      final id = res['id']?.toString();
      if (id == null || id.isEmpty) {
        throw Exception('Media registration returned no asset ID');
      }
      return id;
    } catch (e) {
      debugPrint('Media Registration Error: $e');
      throw Exception('Media registration failed: $e');
    }
  }

  Future<List<Map<String, dynamic>>> fetchTrendingMedia() async {
    try {
      final res = await client.from('trending_media').select();
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Trending Media Error: $e');
      return [];
    }
  }

  Future<void> logVerification(
    String userId,
    String type,
    Map<String, dynamic> report, {
    String? contentId,
  }) async {
    try {
      await client.from('verifications').insert({
        'user_id': userId,
        'status': report['verified'] == true ? 'verified' : 'rejected',
        'details': {
          ...report,
          'content_type': type,
          if (contentId != null && contentId.isNotEmpty)
            'content_id': contentId,
        },
      });
    } catch (e) {
      debugPrint('Verification Logging Error: $e');
    }
  }

  // ── NEW BACKEND INTERACTIONS ──────────────────────────────────

  Future<Map<String, dynamic>?> toggleFollow(String targetUserId) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null || userId == targetUserId) return null;

    try {
      return await _applyFollow(targetUserId);
    } catch (e) {
      if (await _isOnline()) rethrow;
      debugPrint('Offline Follow Queued: $e');
      await LocalDbService().queueSocialAction(
        'follow',
        targetUserId,
        dedupeKey: 'follow:$userId:$targetUserId',
      );
      return null;
    }
  }

  Future<Map<String, dynamic>> _applyFollow(String targetUserId) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null || userId == targetUserId) {
      throw StateError('Choose another user to follow.');
    }
    final result = await client.rpc(
      'toggle_follow_relationship',
      params: {'p_target_user_id': targetUserId},
    );
    final raw = result is List && result.isNotEmpty ? result.first : result;
    if (raw is! Map) throw StateError('Invalid follow response.');
    final relationship = Map<String, dynamic>.from(raw);
    if (relationship['following'] == true) {
      await notifySocialEvent('follow', targetUserId, targetType: 'profile');
      unawaited(
        state.persona.recordInteraction(
          event: PersonaEventType.follow,
          creatorId: targetUserId,
        ),
      );
    }
    return relationship;
  }

  Future<void> reportContent(
    String targetId,
    String type,
    String reason, {
    String? details,
  }) async {
    final userId = client.auth.currentUser?.id;

    // 1. Dispatch report to clever-processor (creates report, triggers AI scan, flags for Goobox review)
    try {
      await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'report-content',
          'payload': {
            'target_id': targetId,
            'target_type': type,
            'reason': reason,
            'details': details ?? '',
          },
        },
      );
    } catch (e) {
      debugPrint('[SocialService] clever-processor report-content error: $e');
      // Direct database fallback if edge function unavailable
      if (userId != null) {
        try {
          await client.from('reports').insert({
            'user_id': userId,
            'target_id': targetId,
            'target_type': type,
            'reason': reason,
            'status': 'pending',
            'created_at': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      }
    }

    // 2. Hide reported content locally and from state immediately
    await hideContent(targetId, type);
  }

  Future<void> toggleSavePost(String postId) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;

    final existing = await client.from('saved_posts').select().match({
      'user_id': userId,
      'post_id': postId,
    }).maybeSingle();

    if (existing != null) {
      await client.from('saved_posts').delete().match({
        'user_id': userId,
        'post_id': postId,
      });
    } else {
      await client.from('saved_posts').insert({
        'user_id': userId,
        'post_id': postId,
      });
      // 🚀 NOTIFIER SYNC
      await notifySocialEvent('save', postId);
    }
  }

  Future<void> hideContent(String targetId, String type) async {
    final userId = client.auth.currentUser?.id;
    final hiddenEntity = _findCachedEntity(targetId);
    if (hiddenEntity != null) {
      unawaited(
        state.persona.recordPostOrListingInteraction(
          hiddenEntity,
          PersonaEventType.notInterested,
        ),
      );
    }

    // 1. Optimistic removal from in-memory feed and shop caches
    _feedCache.removeWhere(
      (p) => (p['id'] ?? p['post_id'])?.toString() == targetId,
    );
    _shopCache.removeWhere(
      (l) => (l['id'] ?? l['listing_id'])?.toString() == targetId,
    );
    state.notify();

    // 2. Purge immediately from SQLite local database so it never reappears on reload
    try {
      final localDb = LocalDbService();
      final db = await localDb.database;
      await db.delete(
        'community_posts',
        where: 'id = ?',
        whereArgs: [targetId],
      );
      await db.delete('shop_listings', where: 'id = ?', whereArgs: [targetId]);
    } catch (e) {
      debugPrint('[SocialService] LocalDb hideContent error: $e');
    }

    // 3. Dispatch to clever-processor edge function
    try {
      await client.functions.invoke(
        'clever-processor',
        body: {
          'action': 'not-interested',
          'payload': {'target_id': targetId, 'content_type': type},
        },
      );
    } catch (_) {
      // Fallback: direct Supabase insert into user_preferences
      if (userId != null) {
        try {
          await client.from('user_preferences').upsert({
            'user_id': userId,
            'target_id': targetId,
            'preference_type': 'not_interested',
            'content_type': type,
            'created_at': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      }
    }
  }

  // ── BATCH MANAGEMENT (PROFILE) ────────────────────────────────

  Future<void> bulkDeletePosts(List<String> ids) async {
    try {
      await client.rpc('bulk_delete_posts', params: {'p_post_ids': ids});
    } catch (e) {
      debugPrint('Bulk Delete Error: $e');
      // Fallback: Individual deletes if RPC fails
      for (final id in ids) {
        await client
            .from('community_posts')
            .update({'status': 'archived'})
            .eq('id', id);
      }
    }
  }

  Future<void> bulkUpdatePostPrivacy(
    List<String> ids,
    String visibility,
  ) async {
    try {
      await client.rpc(
        'bulk_update_post_privacy',
        params: {'p_post_ids': ids, 'p_visibility': visibility},
      );
    } catch (e) {
      debugPrint('Bulk Privacy Error: $e');
      for (final id in ids) {
        await client
            .from('community_posts')
            .update({'visibility': visibility})
            .eq('id', id);
      }
    }
  }

  Future<void> triggerDataExport(String userId, String email) async {
    try {
      await client.functions.invoke(
        'data-exporter',
        body: {'user_id': userId, 'email': email},
      );
    } catch (e) {
      debugPrint('Data Export Trigger Error: $e');
      rethrow;
    }
  }

  Future<void> requestAccountDeletion(String userId) async {
    try {
      // Mark for deletion in 14 days
      final deletionDate = DateTime.now().add(const Duration(days: 14));
      await client
          .from('profiles')
          .update({
            'scheduled_deletion_at': deletionDate.toIso8601String(),
            'status': 'deleting',
          })
          .eq('id', userId);
    } catch (e) {
      debugPrint('Account Deletion Request Error: $e');
      rethrow;
    }
  }
}
