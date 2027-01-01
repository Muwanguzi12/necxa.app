import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Synchronizes the user's on-device language & region with `profiles` so
/// weekly notifications and emails match the user's device locale (e.g. `sw`, `en`).
class LocaleSyncService {
  LocaleSyncService._();
  static final LocaleSyncService instance = LocaleSyncService._();

  static const Set<String> supportedLanguages = {'en', 'sw'};
  static const String _prefLangKey = 'necxa_synced_lang_code';
  static const String _prefRegionKey = 'necxa_synced_region_code';

  /// Returns the normalized device language code (`sw` or `en` fallback for UI).
  String resolveUiLanguageCode([ui.Locale? locale]) {
    final raw = (locale ?? ui.PlatformDispatcher.instance.locale).languageCode
        .toLowerCase()
        .trim();
    return supportedLanguages.contains(raw) ? raw : 'en';
  }

  /// Persists the device's raw language code (e.g. `sw`, `en`, `fr`) and region
  /// code (e.g. `KE`, `TZ`, `UG`, `US`) to `profiles` when changed.
  Future<void> syncDeviceLocale({String? userId, ui.Locale? locale}) async {
    final activeLocale = locale ?? ui.PlatformDispatcher.instance.locale;
    final lang = activeLocale.languageCode.toLowerCase().trim();
    final region = (activeLocale.countryCode ?? '').toUpperCase().trim();
    if (lang.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final prevLang = prefs.getString(_prefLangKey);
      final prevRegion = prefs.getString(_prefRegionKey);

      final client = Supabase.instance.client;
      final uid = userId?.trim().isNotEmpty == true
          ? userId!.trim()
          : client.auth.currentUser?.id;
      if (uid == null || uid.isEmpty) return;

      if (prevLang == lang && prevRegion == region) return;

      await client.from('profiles').update({
        'preferred_language': lang,
        if (region.isNotEmpty) 'device_region': region,
      }).eq('id', uid);

      await prefs.setString(_prefLangKey, lang);
      await prefs.setString(_prefRegionKey, region);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('LocaleSyncService.syncDeviceLocale skipped: $e');
      }
    }
  }
}
