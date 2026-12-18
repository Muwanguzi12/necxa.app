import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/data.dart';
import 'package:necxa_flutter/models/user_persona_model.dart';
import 'package:necxa_flutter/services/user_persona_engine.dart';
import 'package:necxa_flutter/services/user_persona_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UserPersonaEngine signal inference', () {
    test('identifies interests, passions, religion, location, and languages from user activity', () {
      var profile = const UserPersonaProfile(userId: 'user-1');
      final baseTime = DateTime.utc(2026, 12, 18, 22, 30);

      // 1. Bio + district signals
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.profileBio,
        text: 'Afrobeats producer & guitarist. Webale nnyo Kampala! Habari rafiki.',
        explicitDistrict: 'Kampala',
        explicitCountry: 'Uganda',
        timestamp: baseTime,
      );

      // 2. Repeated engagement promotes music from casual interest to passion
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.like,
        text: 'New Afrobeats studio instrumental remix & concert live in Kampala',
        creatorId: 'creator-1',
        timestamp: baseTime.add(const Duration(minutes: 10)),
      );
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.watchComplete,
        text: 'Acoustic guitar vocals & beat production tutorial',
        creatorId: 'creator-1',
        timestamp: baseTime.add(const Duration(minutes: 20)),
      );
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.postCreated,
        text: 'Sunday worship gospel praise choir live at church hallelujah',
        timestamp: baseTime.add(const Duration(minutes: 30)),
      );
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.giftSent,
        text: 'Support this gospel music creator',
        creatorId: 'creator-1',
        timestamp: baseTime.add(const Duration(minutes: 40)),
      );

      // Interests & passions
      expect(profile.interests.map((e) => e.key), contains('music'));
      expect(profile.passions.map((e) => e.key), contains('music'));

      // Religion
      expect(profile.primaryReligion, 'Christianity');

      // Location
      expect(profile.primaryLocation, 'Kampala, Uganda');

      // Languages
      final langKeys = profile.languages.map((e) => e.key).toSet();
      expect(langKeys, containsAll(['luganda', 'swahili']));

      // Character traits (Gifted, Created post, Multilingual, Faith-guided, Night owl)
      final traitKeys = profile.characters.map((e) => e.key).toSet();
      expect(
        traitKeys,
        containsAll([
          'generous_supporter',
          'creator_storyteller',
          'multilingual',
          'faith_guided',
          'night_owl',
        ]),
      );
    });

    test('detects Arabic script, Swahili, and Islamic faith markers accurately', () {
      var profile = const UserPersonaProfile(userId: 'user-2');
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.profileBio,
        text: 'Alhamdulillah, Ramadan Mubarak and Jumuah prayers in Nairobi. Asante sana! العربية',
        explicitDistrict: 'Nairobi',
        explicitCountry: 'Kenya',
      );

      expect(profile.primaryReligion, 'Islam');
      expect(profile.primaryLocation, 'Nairobi, Kenya');
      expect(profile.languages.map((e) => e.key), containsAll(['arabic', 'swahili']));
    });

    test('suppresses religion inference when allowSensitiveInference is disabled', () {
      var profile = const UserPersonaProfile(
        userId: 'user-3',
        allowSensitiveInference: false,
      );
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.like,
        text: 'Sunday church gospel worship praise pastor bible',
      );

      expect(profile.religions, isEmpty);
      expect(profile.interests.map((e) => e.key), contains('faith_gospel'));
    });

    test('applies exponential time decay over inactive weeks', () {
      final t0 = DateTime.utc(2026, 11, 1);
      var profile = const UserPersonaProfile(userId: 'user-4');
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.like,
        text: 'Flutter software coding tech AI',
        timestamp: t0,
      );
      final initialScore = profile.rawAffinityScores['interest:tech']!;

      // Advance 21 days (one half-life) with an unrelated event.
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.impression,
        text: 'Kampala weather today',
        timestamp: t0.add(const Duration(days: 21)),
      );
      final decayedScore = profile.rawAffinityScores['interest:tech']!;

      expect(decayedScore, closeTo(initialScore * 0.5, 0.05));
    });

    test('ranks Feed and Shop items higher when matching persona affinities', () {
      var profile = const UserPersonaProfile(userId: 'user-5');
      profile = UserPersonaEngine.ingestEvent(
        current: profile,
        event: PersonaEventType.giftSent,
        text: 'Afrobeats music studio beats',
        explicitDistrict: 'Kampala',
        creatorId: 'fav-creator',
      );

      final now = DateTime.now().toUtc().toIso8601String();
      final unrelated = {
        'id': 'post-other',
        'author_id': 'other',
        'title': 'Heavy machinery warehouse audit',
        'created_at': now,
      };
      final matching = {
        'id': 'post-match',
        'author_id': 'fav-creator',
        'title': 'New Afrobeats studio beat drop',
        'district': 'Kampala',
        'created_at': now,
      };

      final ranked = UserPersonaEngine.rankItems([unrelated, matching], profile);
      expect(ranked.first['id'], 'post-match');
    });
  });

  group('UserPersonaService persistence & privacy', () {
    test('persists learned traits and resets / toggles sensitive inference cleanly', () async {
      final service = UserPersonaService();
      await service.initializeForUser('user-service-1');

      await service.syncFromProfile(
        Profile(
          id: 'user-service-1',
          username: 'creator_ug',
          bio: 'Music producer & Flutter tech developer in Kampala. Webale nnyo!',
          verified: true,
          aiVerified: true,
          createdAt: DateTime.utc(2026, 1, 1),
          district: 'Kampala',
        ),
      );

      await service.recordInteraction(
        event: PersonaEventType.like,
        text: 'Gospel church praise song',
      );

      expect(service.profile.primaryLocation, 'Kampala, Uganda');
      expect(service.profile.interests.map((e) => e.key), contains('music'));
      expect(service.profile.religions, isNotEmpty);

      await service.setAllowSensitiveInference(false);
      expect(service.profile.religions, isEmpty);

      // Re-hydrating from SharedPreferences restores persisted state.
      final reloaded = UserPersonaService();
      await reloaded.initializeForUser('user-service-1');
      expect(reloaded.profile.primaryLocation, 'Kampala, Uganda');
      expect(reloaded.profile.religions, isEmpty);

      await reloaded.resetPersona();
      expect(reloaded.profile.hasAnyInsights, isFalse);
    });
  });
}
