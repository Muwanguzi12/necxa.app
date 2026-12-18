import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data.dart';
import '../models/user_persona_model.dart';
import 'user_persona_engine.dart';

/// Persists, updates, and synchronizes the inferred [UserPersonaProfile] for
/// the active account (local SharedPreferences + Supabase sync).
class UserPersonaService extends ChangeNotifier {
  UserPersonaService({String userId = 'guest'})
    : _profile = UserPersonaProfile(userId: userId);

  UserPersonaProfile _profile;
  UserPersonaProfile get profile => _profile;

  bool _hydrated = false;
  DateTime? _lastRemoteSync;
  static const Duration _remoteSyncInterval = Duration(seconds: 30);

  String _storageKey(String userId) => 'user_persona_v1_$userId';

  /// Hydrates cached persona insights for [userId] and triggers device locale seeding.
  Future<void> initializeForUser(String? userId) async {
    final effectiveId = (userId == null || userId.trim().isEmpty)
        ? 'guest'
        : userId.trim();
    if (_hydrated && _profile.userId == effectiveId) return;

    _hydrated = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(effectiveId));
      if (raw != null && raw.isNotEmpty) {
        _profile = UserPersonaProfile.fromEncodedString(raw);
      } else {
        _profile = UserPersonaProfile(userId: effectiveId);
      }
    } catch (_) {
      _profile = UserPersonaProfile(userId: effectiveId);
    }

    // Seed device locale language cleanly if no language has been inferred yet.
    if (_profile.languages.isEmpty) {
      final locale = ui.PlatformDispatcher.instance.locale;
      if (locale.languageCode.isNotEmpty) {
        _profile = UserPersonaEngine.ingestEvent(
          current: _profile,
          event: PersonaEventType.profileBio,
          explicitLanguageCode: locale.languageCode,
          explicitCountry: locale.countryCode,
        );
        unawaited(_persistLocal());
      }
    }

    notifyListeners();
  }

  /// Records signals from the user's explicit [Profile] (bio, district, artistGenre).
  Future<void> syncFromProfile(Profile? userProfile) async {
    if (userProfile == null) return;
    if (_profile.userId != userProfile.id) {
      await initializeForUser(userProfile.id);
    }

    final text = [
      userProfile.fullName ?? '',
      userProfile.bio ?? '',
      userProfile.artistGenre ?? '',
      userProfile.artistName ?? '',
    ].where((s) => s.trim().isNotEmpty).join(' ');

    if (text.isEmpty && (userProfile.district ?? '').trim().isEmpty) return;

    _profile = UserPersonaEngine.ingestEvent(
      current: _profile,
      event: PersonaEventType.profileBio,
      text: text,
      explicitDistrict: userProfile.district,
      explicitCategory: userProfile.artistGenre,
    );
    await _persistLocal();
    unawaited(_syncRemoteIfReady());
    notifyListeners();
  }

  /// Ingests an in-app behavioral event (view, watch completion, like, comment,
  /// share, search, gift, purchase, follow, chat, or negative feedback).
  Future<void> recordInteraction({
    required PersonaEventType event,
    String text = '',
    String? explicitCategory,
    String? explicitDistrict,
    String? explicitCountry,
    String? explicitLanguageCode,
    String? creatorId,
    DateTime? timestamp,
  }) async {
    if (!_profile.allowPersonalization &&
        event != PersonaEventType.profileBio) {
      return;
    }

    _profile = UserPersonaEngine.ingestEvent(
      current: _profile,
      event: event,
      text: text,
      explicitCategory: explicitCategory,
      explicitDistrict: explicitDistrict,
      explicitCountry: explicitCountry,
      explicitLanguageCode: explicitLanguageCode,
      creatorId: creatorId,
      timestamp: timestamp,
    );
    await _persistLocal();
    unawaited(_syncRemoteIfReady());
    notifyListeners();
  }

  Future<void> recordPostOrListingInteraction(
    Map<String, dynamic> item,
    PersonaEventType event,
  ) {
    final text = [
      item['title'] ?? '',
      item['content'] ?? '',
      item['description'] ?? '',
      item['tags'] ?? '',
      item['category'] ?? '',
    ].where((e) => e.toString().trim().isNotEmpty).join(' ');

    return recordInteraction(
      event: event,
      text: text,
      explicitCategory: item['category']?.toString(),
      explicitDistrict: item['district']?.toString(),
      creatorId:
          item['author_id']?.toString() ??
          item['user_id']?.toString() ??
          item['lister_id']?.toString(),
    );
  }

  List<Map<String, dynamic>> rankFeedItems(List<Map<String, dynamic>> items) =>
      UserPersonaEngine.rankItems(items, _profile);

  Future<void> setAllowPersonalization(bool enabled) async {
    _profile = UserPersonaProfile(
      userId: _profile.userId,
      interests: _profile.interests,
      passions: _profile.passions,
      religions: _profile.religions,
      locations: _profile.locations,
      languages: _profile.languages,
      characters: _profile.characters,
      rawAffinityScores: _profile.rawAffinityScores,
      evidenceCounts: _profile.evidenceCounts,
      behaviorStats: _profile.behaviorStats,
      allowPersonalization: enabled,
      allowSensitiveInference: _profile.allowSensitiveInference,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistLocal();
    unawaited(_syncRemoteIfReady(force: true));
    notifyListeners();
  }

  Future<void> setAllowSensitiveInference(bool enabled) async {
    final updatedScores = Map<String, double>.from(_profile.rawAffinityScores);
    final updatedCounts = Map<String, int>.from(_profile.evidenceCounts);
    if (!enabled) {
      updatedScores.removeWhere((k, _) => k.startsWith('religion:'));
      updatedCounts.removeWhere((k, _) => k.startsWith('religion:'));
    }
    _profile = UserPersonaProfile(
      userId: _profile.userId,
      interests: _profile.interests,
      passions: _profile.passions,
      religions: enabled ? _profile.religions : const [],
      locations: _profile.locations,
      languages: _profile.languages,
      characters: _profile.characters,
      rawAffinityScores: updatedScores,
      evidenceCounts: updatedCounts,
      behaviorStats: _profile.behaviorStats,
      allowPersonalization: _profile.allowPersonalization,
      allowSensitiveInference: enabled,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistLocal();
    unawaited(_syncRemoteIfReady(force: true));
    notifyListeners();
  }

  Future<void> resetPersona() async {
    _profile = UserPersonaProfile(
      userId: _profile.userId,
      allowPersonalization: _profile.allowPersonalization,
      allowSensitiveInference: _profile.allowSensitiveInference,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistLocal();
    unawaited(_syncRemoteIfReady(force: true));
    notifyListeners();
  }

  Future<void> _persistLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey(_profile.userId),
        _profile.toEncodedString(),
      );
    } catch (_) {}
  }

  Future<void> _syncRemoteIfReady({bool force = false}) async {
    if (_profile.userId == 'guest') return;
    final now = DateTime.now();
    if (!force &&
        _lastRemoteSync != null &&
        now.difference(_lastRemoteSync!) < _remoteSyncInterval) {
      return;
    }
    _lastRemoteSync = now;
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser == null) return;
      await client
          .from('user_persona_profiles')
          .upsert(_profile.toSupabaseRow(), onConflict: 'user_id');
    } catch (_) {
      // Never block user interactions if offline or migration is not yet applied.
    }
  }
}
