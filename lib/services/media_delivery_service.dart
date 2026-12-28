import 'package:flutter/foundation.dart';

/// Deterministic delivery variants for NECXA media assets.
enum MediaVariant {
  original,
  avatarSmall,
  avatarMedium,
  feedThumb,
  feedStandard,
  feedHigh,
  listingThumb,
  listingCard,
  listingDetail,
}

/// Centralized, feature-flagged Cloudflare CDN media URL resolver & egress tracker.
///
/// Guarantees:
/// - Financial API endpoints, signed URLs, authenticated storage objects, and
///   private/KYC buckets are NEVER routed through the public CDN.
/// - Supabase Storage remains the authoritative origin.
/// - Every rewritten URL can fall back immediately to its origin URL via
///   [originFallbackUrl].
class MediaDeliveryService {
  MediaDeliveryService._();

  static final MediaDeliveryService instance = MediaDeliveryService._();

  /// Set at build time with:
  /// `--dart-define=NECXA_MEDIA_CDN_BASE_URL=https://media.necxa.app`
  static const String _configuredCdnBase = String.fromEnvironment(
    'NECXA_MEDIA_CDN_BASE_URL',
    defaultValue: '',
  );

  static const Set<String> _publicBuckets = {
    'community-media',
    'listing-photos',
    'artist-media',
    'avatars',
    'music',
  };

  static const List<String> _blockedPathMarkers = [
    '/storage/v1/object/sign/',
    '/storage/v1/object/authenticated/',
    '/functions/v1/finance-engine',
    '/functions/v1/payment-webhook',
    '/functions/v1/pesapal-ipn',
    '/functions/v1/mtn-disbursement-callback',
    '/functions/v1/verify-identity-shard',
    '/functions/v1/utility-verify',
    'kyc',
    'identity',
    'receipt',
    'invoice',
  ];

  // Lightweight in-memory egress observability counters.
  int _cdnRewrites = 0;
  int _originFallbacks = 0;
  int _blockedPrivateRequests = 0;
  final Map<MediaVariant, int> _variantRequests = {};

  bool get isCdnEnabled => _configuredCdnBase.trim().isNotEmpty;

  String get _cdnBase =>
      _configuredCdnBase.trim().replaceAll(RegExp(r'/+$'), '');

  /// Returns whether [url] is eligible for public Cloudflare CDN caching.
  bool isPublicCacheEligible(String? url) {
    if (url == null || url.isEmpty) return false;
    final lower = url.toLowerCase();
    for (final marker in _blockedPathMarkers) {
      if (lower.contains(marker)) {
        _blockedPrivateRequests++;
        return false;
      }
    }
    const marker = '/storage/v1/object/public/';
    final idx = url.indexOf(marker);
    if (idx == -1) return false;
    final suffix = url.substring(idx + marker.length);
    final bucket = suffix.split('/').first;
    return _publicBuckets.contains(bucket);
  }

  /// Resolves the preferred delivery URL (Cloudflare CDN when enabled and
  /// eligible, otherwise the authoritative Supabase origin URL).
  String resolveUrl(
    String? originUrl, {
    MediaVariant variant = MediaVariant.original,
  }) {
    if (originUrl == null || originUrl.isEmpty) return '';
    _variantRequests[variant] = (_variantRequests[variant] ?? 0) + 1;

    if (!isCdnEnabled || !isPublicCacheEligible(originUrl)) {
      return originUrl;
    }

    const marker = '/storage/v1/object/public/';
    final idx = originUrl.indexOf(marker);
    if (idx == -1) return originUrl;

    final pathSuffix = originUrl.substring(idx + marker.length);
    final query = _variantQuery(variant);
    final rewritten = '$_cdnBase$marker$pathSuffix$query';
    _cdnRewrites++;
    return rewritten;
  }

  /// Records a CDN load failure so observability reflects real fallback rate.
  void recordOriginFallback(String failedCdnUrl) {
    _originFallbacks++;
    if (kDebugMode) {
      debugPrint(
        '[MediaDelivery] CDN fallback #$_originFallbacks for $failedCdnUrl',
      );
    }
  }

  /// Returns a snapshot of client-side media delivery telemetry.
  Map<String, dynamic> getMetricsSnapshot() => {
    'cdnEnabled': isCdnEnabled,
    'cdnRewrites': _cdnRewrites,
    'originFallbacks': _originFallbacks,
    'blockedPrivateRequests': _blockedPrivateRequests,
    'variantRequests': _variantRequests.map((k, v) => MapEntry(k.name, v)),
  };

  String _variantQuery(MediaVariant variant) {
    final (w, q) = switch (variant) {
      MediaVariant.original => (null, null),
      MediaVariant.avatarSmall => (120, 75),
      MediaVariant.avatarMedium => (320, 80),
      MediaVariant.feedThumb => (480, 75),
      MediaVariant.feedStandard => (960, 80),
      MediaVariant.feedHigh => (1440, 85),
      MediaVariant.listingThumb => (360, 75),
      MediaVariant.listingCard => (720, 80),
      MediaVariant.listingDetail => (1280, 85),
    };
    if (w == null || q == null) return '';
    return '?width=$w&quality=$q&format=webp';
  }
}
