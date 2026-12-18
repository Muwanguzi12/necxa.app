import 'dart:convert';

const Set<String> _videoExtensions = {
  '.mp4',
  '.mov',
  '.m4v',
  '.webm',
  '.m3u8',
  '.avi',
  '.mkv',
};

/// Returns true when [url] explicitly points to a video stream/file rather than
/// a still image frame.
bool isVideoMediaUrl(String? url) {
  if (url == null) return false;
  final trimmed = url.trim().toLowerCase();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  final path = (uri?.path ?? trimmed.split('?').first).toLowerCase();
  for (final ext in _videoExtensions) {
    if (path.endsWith(ext)) return true;
  }
  return path.contains('/hls/') && path.endsWith('.m3u8');
}

/// Extracts a single non-empty URL string from a string or map payload.
String? extractListingImageUrl(dynamic value) {
  if (value == null) return null;
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (value is Map) {
    for (final key in const [
      'url',
      'image_url',
      'thumbnail_url',
      'media_url',
      'path',
    ]) {
      final url = extractListingImageUrl(value[key]);
      if (url != null) return url;
    }
  }
  return null;
}

/// Normalizes JSON-encoded or list-based photo collections on a listing record.
List<String> listingPhotoUrls(dynamic rawPhotos) {
  dynamic value = rawPhotos;
  if (value is String && value.isNotEmpty) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      final url = extractListingImageUrl(value);
      return url == null ? const [] : [url];
    }
  }
  if (value is List) {
    return value
        .map(extractListingImageUrl)
        .whereType<String>()
        .where((url) => url.isNotEmpty)
        .toList();
  }
  final url = extractListingImageUrl(value);
  return url == null ? const [] : [url];
}

/// Resolves a product's still image thumbnail using the same priority as Shop
/// (`miniature_photos` / `photos` / `listing_photos` -> `thumbnail_url` ->
/// `image_url` -> non-video `media_url` / `film_hub_content`), skipping raw
/// video URLs that cannot be decoded as images.
String? resolveProductThumbnailUrl(
  Map<String, dynamic> listing, {
  String? fallbackMediaUrl,
}) {
  final photos = listingPhotoUrls(
    listing['miniature_photos'] ??
        listing['photos'] ??
        listing['listing_photos'],
  );
  for (final url in photos) {
    if (!isVideoMediaUrl(url)) return url;
  }

  final candidates = <String?>[
    extractListingImageUrl(listing['product_thumbnail']),
    extractListingImageUrl(listing['thumbnail_url']),
    extractListingImageUrl(listing['image_url']),
    extractListingImageUrl(listing['product_media_url']),
    extractListingImageUrl(listing['media_url']),
    extractListingImageUrl(listing['film_hub_content']),
    extractListingImageUrl(fallbackMediaUrl),
  ];

  for (final candidate in candidates) {
    if (candidate != null && !isVideoMediaUrl(candidate)) {
      return candidate;
    }
  }

  return null;
}
