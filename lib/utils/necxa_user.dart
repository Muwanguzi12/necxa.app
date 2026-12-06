/// Utility helpers for resolving Necxa user display names uniformly across the ecosystem:
/// Private Profile, Public Profile, Community Chats, Vendor Hub, and Content Creator feeds.
library necxa_user;

import '../data.dart';

class NecxaUser {
  NecxaUser._();

  static const _defaultFallback = 'Necxa User';

  /// Resolves the unified display name consistently across the entire Necxa ecosystem.
  /// Priority:
  ///   1. display_name / full_name / name
  ///   2. vendor_name / store_name / creator_name / author_name / lister_name
  ///   3. username (without '@')
  ///   4. email prefix (e.g. 'alex' from 'alex@gmail.com')
  ///   5. fallback ('Necxa User')
  ///
  /// Rejects disparate legacy placeholders like 'Creator', 'Member', 'agent',
  /// 'Viewer', 'NECXA NODE', 'User', ensuring a uniform name everywhere.
  static String name(
    dynamic data, {
    String? email,
    String? fallback,
  }) {
    if (data == null && (email == null || email.isEmpty)) {
      return fallback ?? _defaultFallback;
    }

    if (data is String) {
      final s = data.trim();
      if (s.isNotEmpty && !isGenericOrIdentifier(s)) return s;
    }

    if (data is Profile) {
      final fn = data.fullName?.trim();
      if (fn != null && fn.isNotEmpty && !isGenericOrIdentifier(fn)) {
        return fn;
      }
      final an = data.artistName?.trim();
      if (an != null && an.isNotEmpty && !isGenericOrIdentifier(an)) {
        return an;
      }
      final un = data.username.trim().replaceFirst('@', '');
      if (un.isNotEmpty && !isGenericOrIdentifier(un)) {
        return un;
      }
      if (email != null && email.isNotEmpty) {
        final prefix = email.split('@').first.trim();
        if (prefix.isNotEmpty && !isGenericOrIdentifier(prefix)) return prefix;
      }
      return fallback ?? _defaultFallback;
    }

    Map<String, dynamic>? map;
    if (data is Map<String, dynamic>) {
      map = data;
    } else if (data is Map) {
      map = Map<String, dynamic>.from(data);
    }

    final candidates = [
      map?['display_name'],
      map?['full_name'],
      map?['name'],
      map?['guestName'],
      map?['guest_name'],
      map?['hostName'],
      map?['host_name'],
      map?['vendor_name'],
      map?['creator_name'],
      map?['author_name'],
      map?['lister_name'],
      map?['user_name'],
      map?['userName'],
      map?['username'],
      if (map?['username'] != null)
        map!['username'].toString().replaceFirst('@', ''),
      if (map?['email'] != null)
        map!['email'].toString().split('@').first,
      if (email != null && email.isNotEmpty)
        email.split('@').first,
    ];

    for (final c in candidates) {
      final s = c?.toString().trim();
      if (s != null && s.isNotEmpty && !isGenericOrIdentifier(s)) {
        return s;
      }
    }

    return fallback ?? _defaultFallback;
  }

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _syntheticGuestPattern = RegExp(
    r'^guest_[0-9a-fA-F-]{16,}$',
    caseSensitive: false,
  );

  /// Returns true if [s] looks like a raw UUID or synthetic LiveKit guest ID.
  static bool looksLikeIdentifier(String s) {
    final trimmed = s.trim();
    return _uuidPattern.hasMatch(trimmed) ||
        _syntheticGuestPattern.hasMatch(trimmed);
  }

  static bool _isGenericPlaceholder(String s) {
    final lower = s.toLowerCase().trim();
    return lower == 'creator' ||
        lower == 'member' ||
        lower == 'necxa user' ||
        lower == 'necxa member' ||
        lower == 'necxa creator' ||
        lower == 'necxa node' ||
        lower == 'agent' ||
        lower == 'viewer' ||
        lower == 'user' ||
        lower == 'unknown user' ||
        lower == 'anonymous' ||
        lower == 'node';
  }

  /// Returns true when [s] is a generic placeholder or raw user/guest ID.
  static bool isGenericOrIdentifier(String s) =>
      _isGenericPlaceholder(s) || looksLikeIdentifier(s);

  /// Like [name] but returns null instead of the fallback when no name found.
  static String? nameOrNull(dynamic profile, {String? email}) {
    final resolved = name(profile, email: email);
    return isGenericOrIdentifier(resolved) ? null : resolved;
  }

  /// Returns just the first word (first name) of the resolved display name.
  static String firstName(dynamic profile, {String? email, String? fallback}) {
    return name(profile, email: email, fallback: fallback).split(' ').first;
  }

  /// Resolves the avatar URL from a profile map or Profile instance.
  static String? avatar(dynamic profile) {
    if (profile is Profile) {
      final a = profile.avatarUrl?.trim();
      return (a != null && a.isNotEmpty) ? a : null;
    }
    if (profile is Map) {
      final candidates = [
        profile['avatar_url'],
        profile['photo_url'],
        profile['avatar'],
        profile['author_avatar'],
        profile['profile_photo'],
      ];
      for (final c in candidates) {
        final s = c?.toString().trim();
        if (s != null && s.isNotEmpty) return s;
      }
    }
    return null;
  }

  /// Returns the initial letter to use in an avatar placeholder.
  static String initial(dynamic profile, {String? email}) {
    final n = name(profile, email: email);
    return n.isNotEmpty ? n[0].toUpperCase() : 'N';
  }
}
