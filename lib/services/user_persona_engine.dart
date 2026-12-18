import 'dart:math' as math;
import '../models/user_persona_model.dart';

class _TopicRule {
  const _TopicRule({
    required this.key,
    required this.label,
    required this.keywords,
  });

  final String key;
  final String label;
  final List<String> keywords;
}

class _LanguageRule {
  const _LanguageRule({
    required this.key,
    required this.label,
    required this.markers,
    this.scriptPattern,
  });

  final String key;
  final String label;
  final List<String> markers;
  final RegExp? scriptPattern;
}

class _LocationRule {
  const _LocationRule({
    required this.key,
    required this.label,
    required this.aliases,
  });

  final String key;
  final String label;
  final List<String> aliases;
}

/// Extracted signals from text or item metadata before accumulation.
class ExtractedPersonaSignals {
  const ExtractedPersonaSignals({
    this.interests = const {},
    this.religions = const {},
    this.locations = const {},
    this.languages = const {},
    this.creatorId,
  });

  final Map<String, double> interests;
  final Map<String, double> religions;
  final Map<String, double> locations;
  final Map<String, double> languages;
  final String? creatorId;
}

/// Deterministic, time-decaying multi-signal inference engine that identifies:
/// - **Interests**: Topic affinities across Music, Faith, Tech, Fashion, Business, etc.
/// - **Passions**: High-conviction topics backed by deep engagement or creation.
/// - **Religion**: Faith/denominational affinities gated by clear lexical confidence.
/// - **Location**: Cities, districts, and countries from profiles, posts, and orders.
/// - **Languages**: Multilingual & East African lexical + Unicode script detection.
/// - **Characters**: Behavioral personality traits (Creator, Generous Supporter, Night Owl, etc.).
class UserPersonaEngine {
  const UserPersonaEngine._();

  /// Base weight applied per behavioral action type.
  static double weightForEvent(PersonaEventType event) => switch (event) {
    PersonaEventType.impression => 0.35,
    PersonaEventType.watchShort => 0.8,
    PersonaEventType.watchComplete => 2.4,
    PersonaEventType.like => 2.6,
    PersonaEventType.comment => 3.5,
    PersonaEventType.share => 4.2,
    PersonaEventType.search => 3.2,
    PersonaEventType.follow => 3.8,
    PersonaEventType.chatMessage => 1.5,
    PersonaEventType.profileBio => 4.5,
    PersonaEventType.giftSent => 5.2,
    PersonaEventType.purchase => 5.8,
    PersonaEventType.postCreated => 5.5,
    PersonaEventType.notInterested => -4.5,
  };

  static const double _halfLifeDays = 21.0;

  static const List<_TopicRule> _interestRules = [
    _TopicRule(
      key: 'music',
      label: 'Music & Audio',
      keywords: [
        'music',
        'song',
        'afrobeats',
        'afropop',
        'amapiano',
        'dancehall',
        'hiphop',
        'hip hop',
        'rap',
        'rnb',
        'beats',
        'album',
        'single',
        'concert',
        'dj',
        'remix',
        'singer',
        'vocals',
        'kadongo',
        'luga flow',
        'acoustic',
        'guitar',
        'piano',
        'studio',
        'track',
      ],
    ),
    _TopicRule(
      key: 'faith_gospel',
      label: 'Gospel & Inspirational',
      keywords: [
        'gospel',
        'worship',
        'praise',
        'sermon',
        'choir',
        'nasheed',
        'devotion',
        'hymn',
        'testimony',
        'miracle',
        'prayer',
        'ministry',
      ],
    ),
    _TopicRule(
      key: 'fashion',
      label: 'Fashion & Style',
      keywords: [
        'fashion',
        'style',
        'outfit',
        'sneakers',
        'dress',
        'suit',
        'jewelry',
        'handbag',
        'perfume',
        'makeup',
        'hair',
        'salon',
        'boutique',
        'wear',
        'kitenge',
        'kente',
        'grooming',
      ],
    ),
    _TopicRule(
      key: 'tech',
      label: 'Tech & Innovation',
      keywords: [
        'tech',
        'technology',
        'software',
        'coding',
        'flutter',
        'ai',
        'laptop',
        'iphone',
        'samsung',
        'android',
        'smartphone',
        'gadget',
        'crypto',
        'fintech',
        'camera',
        'drone',
        'app',
        'developer',
        'startup',
      ],
    ),
    _TopicRule(
      key: 'business',
      label: 'Business & Entrepreneurship',
      keywords: [
        'business',
        'entrepreneur',
        'hustle',
        'shop',
        'store',
        'vendor',
        'wholesale',
        'retail',
        'investment',
        'marketing',
        'brand',
        'commerce',
        'sales',
        'money',
        'finance',
        'ugx',
        'career',
      ],
    ),
    _TopicRule(
      key: 'sports',
      label: 'Sports & Football',
      keywords: [
        'football',
        'soccer',
        'premier league',
        'arsenal',
        'chelsea',
        'liverpool',
        'man utd',
        'barcelona',
        'uganda cranes',
        'athletics',
        'marathon',
        'basketball',
        'boxing',
        'rugby',
        'match',
        'goal',
        'sports',
      ],
    ),
    _TopicRule(
      key: 'fitness',
      label: 'Fitness & Wellness',
      keywords: [
        'fitness',
        'gym',
        'workout',
        'yoga',
        'health',
        'nutrition',
        'protein',
        'running',
        'training',
        'weight',
        'wellness',
      ],
    ),
    _TopicRule(
      key: 'food',
      label: 'Food & Culinary',
      keywords: [
        'food',
        'recipe',
        'cooking',
        'chef',
        'rolex',
        'luwombo',
        'nyama',
        'restaurant',
        'cafe',
        'coffee',
        'cake',
        'bakery',
        'pilau',
        'chapati',
        'breakfast',
        'dinner',
      ],
    ),
    _TopicRule(
      key: 'comedy',
      label: 'Comedy & Skits',
      keywords: [
        'comedy',
        'funny',
        'skit',
        'meme',
        'laugh',
        'standup',
        'prank',
        'parody',
        'joke',
        'humour',
        'humor',
      ],
    ),
    _TopicRule(
      key: 'art',
      label: 'Art & Photography',
      keywords: [
        'art',
        'painting',
        'drawing',
        'sculpture',
        'photography',
        'portrait',
        'design',
        'illustration',
        'canvas',
        'gallery',
        'creative',
      ],
    ),
    _TopicRule(
      key: 'gaming',
      label: 'Gaming & Esports',
      keywords: [
        'gaming',
        'gamer',
        'ps5',
        'xbox',
        'fifa',
        'pubg',
        'codm',
        'esports',
        'stream',
        'playstation',
        'minecraft',
      ],
    ),
    _TopicRule(
      key: 'education',
      label: 'Education & Knowledge',
      keywords: [
        'education',
        'study',
        'university',
        'makerere',
        'kyambogo',
        'scholarship',
        'tutorial',
        'course',
        'learn',
        'science',
        'books',
        'reading',
        'tips',
      ],
    ),
    _TopicRule(
      key: 'real_estate',
      label: 'Real Estate & Living',
      keywords: [
        'apartment',
        'house',
        'villa',
        'rent',
        'land',
        'plot',
        'interior',
        'furniture',
        'decor',
        'home',
        'property',
      ],
    ),
    _TopicRule(
      key: 'travel',
      label: 'Travel & Nature',
      keywords: [
        'travel',
        'safari',
        'trip',
        'tour',
        'hotel',
        'beach',
        'lake victoria',
        'nile',
        'national park',
        'explore',
        'vacation',
      ],
    ),
  ];

  static const List<_TopicRule> _religionRules = [
    _TopicRule(
      key: 'christianity',
      label: 'Christianity',
      keywords: [
        'christian',
        'christianity',
        'jesus',
        'christ',
        'bible',
        'church',
        'pastor',
        'hallelujah',
        'halleluiah',
        'amen',
        'gospel',
        'catholic',
        'anglican',
        'pentecostal',
        'born again',
        'katonda',
        'yesu',
        'sunday service',
        'psalm',
      ],
    ),
    _TopicRule(
      key: 'islam',
      label: 'Islam',
      keywords: [
        'islam',
        'muslim',
        'allah',
        'quran',
        "qur'an",
        'koran',
        'masjid',
        'mosque',
        'jumuah',
        'jummah',
        'ramadan',
        'eid',
        'inshallah',
        'alhamdulillah',
        'mashallah',
        'subhanallah',
        'bismillah',
        'nasheed',
        'halal',
        'sunnah',
      ],
    ),
    _TopicRule(
      key: 'spiritual_interfaith',
      label: 'Spiritual & Mindful',
      keywords: [
        'spiritual',
        'meditation',
        'mindfulness',
        'faith',
        'blessed',
        'prayerful',
        'gratitude',
        'soul',
      ],
    ),
    _TopicRule(
      key: 'traditional_cultural',
      label: 'Traditional & Cultural',
      keywords: [
        'ancestral',
        'heritage',
        'buganda',
        'kabaka',
        'cultural',
        'tradition',
        'clan',
        'obwakabaka',
      ],
    ),
  ];

  static final List<_LanguageRule> _languageRules = [
    const _LanguageRule(
      key: 'luganda',
      label: 'Luganda',
      markers: [
        'oli otya',
        'webale',
        'webale nnyo',
        'ssebo',
        'nnyabo',
        'gyebale',
        'kale',
        'bulungi',
        'bannange',
        'ebintu',
        'omukwano',
        'luganda',
        'kampala',
        'naye',
        'obulungi',
        'ekyo',
        'kati',
        'nyo',
      ],
    ),
    const _LanguageRule(
      key: 'swahili',
      label: 'Swahili',
      markers: [
        'habari',
        'asante',
        'asante sana',
        'karibu',
        'sawa',
        'mzuri',
        'rafiki',
        'upendo',
        'jambo',
        'mambo',
        'poa',
        'nyumbani',
        'kiswahili',
        'swahili',
        'shukrani',
        'hakuna',
        'ndiyo',
      ],
    ),
    const _LanguageRule(
      key: 'runyankole',
      label: 'Runyankole / Rukiga',
      markers: [
        'agandi',
        'oresirwe',
        'webare',
        'webare munonga',
        'runyankole',
        'rukiga',
        'kankore',
        'ninkukunda',
        'omukama',
        'abantu',
      ],
    ),
    const _LanguageRule(
      key: 'acholi_luo',
      label: 'Acholi / Luo',
      markers: [
        'itye maber',
        'apwoyo',
        'apwoyo matek',
        'kop ango',
        'ber',
        'acholi',
        'luo',
        'gulu',
        'lango',
      ],
    ),
    const _LanguageRule(
      key: 'lusoga',
      label: 'Lusoga',
      markers: ['kodheyo', 'webale inho', 'lusoga', 'musoga', 'kyabazinga'],
    ),
    const _LanguageRule(
      key: 'french',
      label: 'French',
      markers: [
        'bonjour',
        'bonsoir',
        'merci',
        'salut',
        'comment',
        'beaucoup',
        'maison',
        'amour',
        'musique',
        'francais',
        'français',
      ],
    ),
    _LanguageRule(
      key: 'arabic',
      label: 'Arabic',
      markers: ['salam', 'shukran', 'habibi', 'marhaba', 'arabic', 'العربية'],
      scriptPattern: RegExp(r'[\u0600-\u06FF]'),
    ),
    _LanguageRule(
      key: 'amharic',
      label: 'Amharic',
      markers: ['selam', 'ameseginalehu', 'amharic'],
      scriptPattern: RegExp(r'[\u1200-\u137F]'),
    ),
    const _LanguageRule(
      key: 'english',
      label: 'English',
      markers: [
        'the',
        'and',
        'with',
        'love',
        'new',
        'today',
        'best',
        'welcome',
        'creator',
        'video',
        'music',
        'shop',
        'price',
        'order',
        'check',
        'hello',
        'good',
        'my',
        'your',
      ],
    ),
  ];

  static const List<_LocationRule> _locationRules = [
    _LocationRule(
      key: 'kampala_ug',
      label: 'Kampala, Uganda',
      aliases: [
        'kampala',
        'kla',
        'kololo',
        'nakasero',
        'ntinda',
        'bukoto',
        'kabusu',
        'makindye',
        'kawempe',
        'rubaga',
        'nakawa',
        'muyenga',
        'bugolobi',
      ],
    ),
    _LocationRule(
      key: 'wakiso_ug',
      label: 'Wakiso, Uganda',
      aliases: ['wakiso', 'kira', 'nansana', 'kajjansi', 'kyengera', 'bwebajja'],
    ),
    _LocationRule(
      key: 'entebbe_ug',
      label: 'Entebbe, Uganda',
      aliases: ['entebbe', 'ebbs'],
    ),
    _LocationRule(
      key: 'jinja_ug',
      label: 'Jinja, Uganda',
      aliases: ['jinja', 'busoga'],
    ),
    _LocationRule(
      key: 'mbarara_ug',
      label: 'Mbarara, Uganda',
      aliases: ['mbarara', 'ankole'],
    ),
    _LocationRule(
      key: 'gulu_ug',
      label: 'Gulu, Uganda',
      aliases: ['gulu'],
    ),
    _LocationRule(
      key: 'mbale_ug',
      label: 'Mbale, Uganda',
      aliases: ['mbale', 'elgon'],
    ),
    _LocationRule(
      key: 'mukono_ug',
      label: 'Mukono, Uganda',
      aliases: ['mukono'],
    ),
    _LocationRule(
      key: 'fort_portal_ug',
      label: 'Fort Portal, Uganda',
      aliases: ['fort portal', 'kabarole', 'tooro'],
    ),
    _LocationRule(
      key: 'lira_ug',
      label: 'Lira, Uganda',
      aliases: ['lira'],
    ),
    _LocationRule(
      key: 'arua_ug',
      label: 'Arua, Uganda',
      aliases: ['arua', 'west nile'],
    ),
    _LocationRule(
      key: 'masaka_ug',
      label: 'Masaka, Uganda',
      aliases: ['masaka'],
    ),
    _LocationRule(
      key: 'nairobi_ke',
      label: 'Nairobi, Kenya',
      aliases: ['nairobi', 'westlands', 'kilimani', 'karen'],
    ),
    _LocationRule(
      key: 'mombasa_ke',
      label: 'Mombasa, Kenya',
      aliases: ['mombasa'],
    ),
    _LocationRule(
      key: 'kigali_rw',
      label: 'Kigali, Rwanda',
      aliases: ['kigali'],
    ),
    _LocationRule(
      key: 'dar_es_salaam_tz',
      label: 'Dar es Salaam, Tanzania',
      aliases: ['dar es salaam', 'zanzibar', 'arusha'],
    ),
    _LocationRule(
      key: 'uganda',
      label: 'Uganda',
      aliases: ['uganda', 'ugandan', '256', 'ugx'],
    ),
    _LocationRule(
      key: 'kenya',
      label: 'Kenya',
      aliases: ['kenya', 'kenyan', '254', 'kes'],
    ),
    _LocationRule(
      key: 'rwanda',
      label: 'Rwanda',
      aliases: ['rwanda', 'rwandan', 'rwf'],
    ),
    _LocationRule(
      key: 'tanzania',
      label: 'Tanzania',
      aliases: ['tanzania', 'tanzanian', 'tzs'],
    ),
  ];

  static Map<String, String> get _labelLookup => {
    for (final r in _interestRules) 'interest:${r.key}': r.label,
    for (final r in _religionRules) 'religion:${r.key}': r.label,
    for (final r in _languageRules) 'language:${r.key}': r.label,
    for (final r in _locationRules) 'location:${r.key}': r.label,
  };

  /// Extracts weighted signals from arbitrary text (bio, caption, search query,
  /// product description, chat message, etc.).
  static ExtractedPersonaSignals extractTextSignals(
    String text, {
    String? explicitCategory,
    String? explicitDistrict,
    String? explicitCountry,
    String? explicitLanguageCode,
    String? creatorId,
  }) {
    final normalized = text.trim().toLowerCase();
    final categoryText = (explicitCategory ?? '').trim().toLowerCase();
    final combined = '$normalized $categoryText'.trim();

    final interests = <String, double>{};
    final religions = <String, double>{};
    final locations = <String, double>{};
    final languages = <String, double>{};

    if (combined.isNotEmpty) {
      for (final rule in _interestRules) {
        final hits = _countKeywordHits(combined, rule.keywords);
        if (hits > 0) {
          interests[rule.key] = math.min(2.5, hits * 0.85);
        }
      }

      if (categoryText.isNotEmpty) {
        for (final rule in _interestRules) {
          if (categoryText == rule.key ||
              categoryText == rule.label.toLowerCase() ||
              rule.keywords.any((k) => categoryText.contains(k))) {
            interests[rule.key] = math.max(interests[rule.key] ?? 0.0, 1.5);
          }
        }
      }

      for (final rule in _religionRules) {
        final hits = _countKeywordHits(combined, rule.keywords);
        if (hits > 0) {
          religions[rule.key] = math.min(2.5, hits * 0.9);
        }
      }

      for (final rule in _locationRules) {
        final hits = _countKeywordHits(combined, rule.aliases);
        if (hits > 0) {
          locations[rule.key] = math.min(2.5, hits * 1.0);
        }
      }

      for (final rule in _languageRules) {
        var score = 0.0;
        if (rule.scriptPattern != null &&
            rule.scriptPattern!.hasMatch(text)) {
          score += 2.0;
        }
        final hits = _countKeywordHits(normalized, rule.markers);
        if (hits > 0) {
          // Multi-word greetings/distinctive words are stronger than single 'and'
          final multiplier = rule.key == 'english' ? 0.35 : 0.9;
          score += math.min(2.0, hits * multiplier);
        }
        if (score >= 0.65) {
          languages[rule.key] = score;
        }
      }
    }

    if (explicitDistrict != null && explicitDistrict.trim().isNotEmpty) {
      final districtLower = explicitDistrict.trim().toLowerCase();
      var matchedRule = false;
      for (final rule in _locationRules) {
        if (rule.aliases.any((a) => districtLower.contains(a))) {
          locations[rule.key] = (locations[rule.key] ?? 0) + 3.5;
          matchedRule = true;
          break;
        }
      }
      if (!matchedRule) {
        final customKey = _slugify(explicitDistrict);
        if (customKey.isNotEmpty) {
          locations['custom_$customKey'] =
              (locations['custom_$customKey'] ?? 0) + 3.5;
        }
      }
    }

    if (explicitCountry != null && explicitCountry.trim().isNotEmpty) {
      final countryLower = explicitCountry.trim().toLowerCase();
      for (final rule in _locationRules) {
        if (rule.aliases.any((a) => countryLower.contains(a))) {
          locations[rule.key] = (locations[rule.key] ?? 0) + 1.5;
        }
      }
    }

    if (explicitLanguageCode != null &&
        explicitLanguageCode.trim().isNotEmpty) {
      final code = explicitLanguageCode.trim().toLowerCase();
      final mappedKey = switch (code) {
        'en' || 'en_us' || 'en_gb' || 'english' => 'english',
        'sw' || 'swa' || 'swahili' => 'swahili',
        'lg' || 'lug' || 'luganda' => 'luganda',
        'nyn' || 'runyankole' => 'runyankole',
        'ach' || 'luo' || 'acholi' => 'acholi_luo',
        'xog' || 'lusoga' => 'lusoga',
        'fr' || 'fr_fr' || 'french' => 'french',
        'ar' || 'arabic' => 'arabic',
        'am' || 'amharic' => 'amharic',
        _ => null,
      };
      if (mappedKey != null) {
        languages[mappedKey] = (languages[mappedKey] ?? 0) + 2.0;
      }
    }

    return ExtractedPersonaSignals(
      interests: interests,
      religions: religions,
      locations: locations,
      languages: languages,
      creatorId: creatorId,
    );
  }

  /// Applies exponential time decay and folds a new event + extracted signals
  /// into [current], returning a recomputed [UserPersonaProfile].
  static UserPersonaProfile ingestEvent({
    required UserPersonaProfile current,
    required PersonaEventType event,
    String text = '',
    String? explicitCategory,
    String? explicitDistrict,
    String? explicitCountry,
    String? explicitLanguageCode,
    String? creatorId,
    Map<String, String> customLabels = const {},
    DateTime? timestamp,
  }) {
    final now = (timestamp ?? DateTime.now()).toUtc();
    final eventWeight = weightForEvent(event);
    final extracted = extractTextSignals(
      text,
      explicitCategory: explicitCategory,
      explicitDistrict: explicitDistrict,
      explicitCountry: explicitCountry,
      explicitLanguageCode: explicitLanguageCode,
      creatorId: creatorId,
    );

    final scores = Map<String, double>.from(current.rawAffinityScores);
    final counts = Map<String, int>.from(current.evidenceCounts);

    // 1. Exponential time decay relative to the previous snapshot.
    if (current.updatedAt != null) {
      final elapsedHours = math.max(
        0,
        now.difference(current.updatedAt!.toUtc()).inMinutes / 60.0,
      );
      if (elapsedHours > 1.0) {
        final decayFactor = math.pow(
          0.5,
          elapsedHours / (_halfLifeDays * 24.0),
        ).toDouble();
        scores.updateAll((_, value) => value * decayFactor);
      }
    }

    void accumulate(String compositeKey, double delta, {bool countPositive = true}) {
      final prev = scores[compositeKey] ?? 0.0;
      final next = (prev + delta).clamp(-25.0, 200.0);
      if (next.abs() < 0.02) {
        scores.remove(compositeKey);
      } else {
        scores[compositeKey] = next;
      }
      if (delta > 0 && countPositive) {
        counts[compositeKey] = (counts[compositeKey] ?? 0) + 1;
      }
    }

    for (final entry in extracted.interests.entries) {
      accumulate('interest:${entry.key}', entry.value * eventWeight);
    }

    if (current.allowSensitiveInference) {
      for (final entry in extracted.religions.entries) {
        accumulate('religion:${entry.key}', entry.value * eventWeight);
      }
    }

    final positiveMagnitude = eventWeight > 0 ? eventWeight : 0.0;
    if (positiveMagnitude > 0) {
      for (final entry in extracted.locations.entries) {
        accumulate('location:${entry.key}', entry.value * (positiveMagnitude * 0.65));
      }
      for (final entry in extracted.languages.entries) {
        accumulate('language:${entry.key}', entry.value * (positiveMagnitude * 0.65));
      }
      if (creatorId != null && creatorId.trim().isNotEmpty) {
        accumulate('creator:${creatorId.trim()}', positiveMagnitude * 0.8);
      }
    }

    final updatedStats = current.behaviorStats.record(event, now);

    // Build sorted top dimensions with normalized confidence.
    final resolvedLabels = {
      ..._labelLookup,
      if (explicitDistrict != null && explicitDistrict.trim().isNotEmpty)
        'location:custom_${_slugify(explicitDistrict)}':
            '${explicitDistrict.trim()}${explicitCountry != null && explicitCountry.trim().isNotEmpty ? ', ${explicitCountry.trim()}' : ''}',
      ...customLabels,
    };

    final interests = _buildAttributes(
      scores: scores,
      counts: counts,
      prefix: 'interest:',
      category: PersonaCategory.interest,
      minScore: 0.6,
      saturation: 24.0,
      labels: resolvedLabels,
    );

    final passions = _buildPassions(
      interests: interests,
      counts: counts,
    );

    final religions = current.allowSensitiveInference
        ? _buildAttributes(
            scores: scores,
            counts: counts,
            prefix: 'religion:',
            category: PersonaCategory.religion,
            minScore: 2.2,
            saturation: 18.0,
            labels: resolvedLabels,
            limit: 3,
          )
        : const <WeightedPersonaAttribute>[];

    final locations = _buildAttributes(
      scores: scores,
      counts: counts,
      prefix: 'location:',
      category: PersonaCategory.location,
      minScore: 0.8,
      saturation: 20.0,
      labels: resolvedLabels,
      limit: 4,
    );

    final languages = _buildAttributes(
      scores: scores,
      counts: counts,
      prefix: 'language:',
      category: PersonaCategory.language,
      minScore: 0.7,
      saturation: 18.0,
      labels: resolvedLabels,
      limit: 4,
    );

    final characters = _deriveCharacterTraits(
      stats: updatedStats,
      interests: interests,
      passions: passions,
      religions: religions,
      languages: languages,
    );

    return UserPersonaProfile(
      userId: current.userId,
      interests: interests,
      passions: passions,
      religions: religions,
      locations: locations,
      languages: languages,
      characters: characters,
      rawAffinityScores: scores,
      evidenceCounts: counts,
      behaviorStats: updatedStats,
      allowPersonalization: current.allowPersonalization,
      allowSensitiveInference: current.allowSensitiveInference,
      updatedAt: now,
    );
  }

  /// Scores how relevant a Feed post or Shop listing is for [persona].
  /// Range typically lies around `[-0.5, 1.5]` so callers can blend with recency.
  static double scoreContentItem(
    Map<String, dynamic> item,
    UserPersonaProfile persona,
  ) {
    if (!persona.allowPersonalization) return 0.0;

    final textBuffer = StringBuffer()
      ..write(item['title'] ?? '')
      ..write(' ')
      ..write(item['content'] ?? '')
      ..write(' ')
      ..write(item['description'] ?? '')
      ..write(' ')
      ..write(item['tags'] ?? '')
      ..write(' ')
      ..write(item['district'] ?? '')
      ..write(' ')
      ..write(item['category'] ?? '');

    final extracted = extractTextSignals(
      textBuffer.toString(),
      explicitCategory: item['category']?.toString(),
      explicitDistrict: item['district']?.toString(),
      creatorId:
          item['author_id']?.toString() ??
          item['user_id']?.toString() ??
          item['lister_id']?.toString(),
    );

    var score = 0.0;

    for (final interest in persona.interests) {
      final hit = extracted.interests[interest.key];
      if (hit != null && hit > 0) {
        score += interest.confidence * math.min(1.0, hit) * 0.45;
      }
    }

    for (final passion in persona.passions) {
      final hit = extracted.interests[passion.key];
      if (hit != null && hit > 0) {
        score += passion.confidence * 0.35;
      }
    }

    if (persona.allowSensitiveInference) {
      for (final rel in persona.religions) {
        final hit = extracted.religions[rel.key];
        if (hit != null && hit > 0) {
          score += rel.confidence * 0.25;
        }
      }
    }

    for (final loc in persona.locations) {
      final hit = extracted.locations[loc.key];
      if (hit != null && hit > 0) {
        score += loc.confidence * 0.25;
      }
    }

    for (final lang in persona.languages) {
      final hit = extracted.languages[lang.key];
      if (hit != null && hit > 0) {
        score += lang.confidence * 0.2;
      }
    }

    // Penalize topics the user actively disfavors (< 0 raw score).
    for (final entry in extracted.interests.entries) {
      final raw = persona.rawAffinityScores['interest:${entry.key}'] ?? 0.0;
      if (raw < 0) {
        score += math.max(-0.6, raw * 0.1);
      }
    }

    // Boost preferred creators directly.
    final creator = extracted.creatorId;
    if (creator != null && creator.isNotEmpty) {
      final creatorRaw = persona.rawAffinityScores['creator:$creator'] ?? 0.0;
      if (creatorRaw > 0) {
        score += math.min(0.45, creatorRaw / 25.0);
      }
    }

    return score;
  }

  /// Re-ranks [items] using a blend of freshness and [persona] affinity while
  /// never dropping items from the returned list.
  static List<Map<String, dynamic>> rankItems(
    List<Map<String, dynamic>> items,
    UserPersonaProfile persona,
  ) {
    if (!persona.allowPersonalization || !persona.hasAnyInsights || items.length < 2) {
      return items;
    }

    final now = DateTime.now().toUtc();
    final scored = items.asMap().entries.map((entry) {
      final item = entry.value;
      final createdAt = DateTime.tryParse(
        item['created_at']?.toString() ?? '',
      )?.toUtc();
      final ageHours = createdAt == null
          ? 72.0
          : math.max(0.0, now.difference(createdAt).inMinutes / 60.0);
      final freshness = 1.0 / (1.0 + (ageHours / 36.0));
      final affinity = scoreContentItem(item, persona);
      final promotedBoost = item['is_promoted'] == true ? 0.15 : 0.0;
      final totalScore = freshness * 0.45 + affinity * 0.55 + promotedBoost;
      return (item: item, index: entry.key, totalScore: totalScore);
    }).toList();

    scored.sort((a, b) {
      final cmp = b.totalScore.compareTo(a.totalScore);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });

    return scored.map((e) => e.item).toList();
  }

  static List<WeightedPersonaAttribute> _buildAttributes({
    required Map<String, double> scores,
    required Map<String, int> counts,
    required String prefix,
    required PersonaCategory category,
    required double minScore,
    required double saturation,
    required Map<String, String> labels,
    int limit = 8,
  }) {
    final result = <WeightedPersonaAttribute>[];
    scores.forEach((compositeKey, rawScore) {
      if (!compositeKey.startsWith(prefix)) return;
      if (rawScore < minScore) return;
      final key = compositeKey.substring(prefix.length);
      final confidence = (1.0 - math.exp(-rawScore / saturation)).clamp(
        0.05,
        0.99,
      );
      final label = labels[compositeKey] ?? _humanizeKey(key);
      result.add(
        WeightedPersonaAttribute(
          key: key,
          label: label,
          category: category,
          score: rawScore,
          confidence: confidence,
          evidenceCount: counts[compositeKey] ?? 1,
        ),
      );
    });

    result.sort((a, b) => b.score.compareTo(a.score));
    return result.take(limit).toList();
  }

  static List<WeightedPersonaAttribute> _buildPassions({
    required List<WeightedPersonaAttribute> interests,
    required Map<String, int> counts,
  }) {
    final passions = <WeightedPersonaAttribute>[];
    for (final item in interests) {
      final count = counts['interest:${item.key}'] ?? item.evidenceCount;
      // Passions require stronger repeated commitment than casual interests.
      if (item.confidence >= 0.35 || (item.score >= 8.0 && count >= 2)) {
        passions.add(
          WeightedPersonaAttribute(
            key: item.key,
            label: item.label,
            category: PersonaCategory.passion,
            score: item.score,
            confidence: (item.confidence * 0.95).clamp(0.1, 0.99),
            evidenceCount: count,
          ),
        );
      }
    }
    return passions.take(5).toList();
  }

  static List<WeightedPersonaAttribute> _deriveCharacterTraits({
    required PersonaBehaviorStats stats,
    required List<WeightedPersonaAttribute> interests,
    required List<WeightedPersonaAttribute> passions,
    required List<WeightedPersonaAttribute> religions,
    required List<WeightedPersonaAttribute> languages,
  }) {
    final traits = <WeightedPersonaAttribute>[];

    void addTrait(String key, String label, double score, int evidence) {
      final confidence = (1.0 - math.exp(-score / 10.0)).clamp(0.2, 0.98);
      traits.add(
        WeightedPersonaAttribute(
          key: key,
          label: label,
          category: PersonaCategory.character,
          score: score,
          confidence: confidence,
          evidenceCount: evidence,
        ),
      );
    }

    if (stats.giftsSent >= 1) {
      addTrait(
        'generous_supporter',
        'Generous Supporter',
        3.0 + stats.giftsSent * 2.5,
        stats.giftsSent,
      );
    }
    if (stats.postsCreated >= 1) {
      addTrait(
        'creator_storyteller',
        'Creator & Storyteller',
        3.5 + stats.postsCreated * 2.2,
        stats.postsCreated,
      );
    }
    if (stats.comments + stats.chatMessages >= 3) {
      final totalSocial = stats.comments + stats.chatMessages;
      addTrait(
        'community_builder',
        'Community Builder',
        2.0 + totalSocial * 0.9,
        totalSocial,
      );
    }
    if (stats.purchases >= 1) {
      addTrait(
        'active_shopper',
        'Marketplace Patron',
        3.0 + stats.purchases * 2.0,
        stats.purchases,
      );
    }
    if (stats.searches >= 2) {
      addTrait(
        'curious_explorer',
        'Curious Explorer',
        1.8 + stats.searches * 1.1,
        stats.searches,
      );
    }
    if (stats.views >= 3 &&
        stats.completedWatches / math.max(1, stats.views) >= 0.45) {
      addTrait(
        'deep_engager',
        'Focused Listener',
        2.5 + stats.completedWatches * 1.0,
        stats.completedWatches,
      );
    }
    if (languages.length >= 2) {
      addTrait(
        'multilingual',
        'Multilingual Communicator',
        3.5 + languages.length * 1.2,
        languages.length,
      );
    }
    if (religions.isNotEmpty) {
      addTrait(
        'faith_guided',
        'Faith-Guided',
        2.5 + religions.first.score * 0.5,
        religions.first.evidenceCount,
      );
    }

    // Chronotype inference from active hours.
    final totalHoursCount =
        stats.morningActivity +
        stats.afternoonActivity +
        stats.eveningActivity +
        stats.nightActivity;
    if (totalHoursCount >= 4) {
      if (stats.nightActivity > stats.morningActivity &&
          stats.nightActivity >= stats.eveningActivity) {
        addTrait(
          'night_owl',
          'Night Owl',
          2.0 + stats.nightActivity * 0.6,
          stats.nightActivity,
        );
      } else if (stats.morningActivity > stats.nightActivity &&
          stats.morningActivity >= stats.afternoonActivity) {
        addTrait(
          'early_riser',
          'Early Riser',
          2.0 + stats.morningActivity * 0.6,
          stats.morningActivity,
        );
      }
    }

    traits.sort((a, b) => b.score.compareTo(a.score));
    return traits.take(6).toList();
  }

  static int _countKeywordHits(String haystack, List<String> keywords) {
    var hits = 0;
    for (final keyword in keywords) {
      final kw = keyword.toLowerCase();
      if (kw.contains(' ')) {
        if (haystack.contains(kw)) hits++;
      } else {
        final pattern = RegExp(r'\b' + RegExp.escape(kw) + r'\b');
        if (pattern.hasMatch(haystack)) hits++;
      }
    }
    return hits;
  }

  static String _slugify(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^custom_'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static String _humanizeKey(String key) {
    final cleaned = key.replaceFirst(RegExp(r'^custom_'), '');
    return cleaned
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }
}
