import 'dart:convert';

/// Categories of user attributes inferred by [UserPersonaEngine].
enum PersonaCategory {
  interest,
  passion,
  religion,
  location,
  language,
  character,
}

/// Behavioral event types used to score user affinities and traits.
enum PersonaEventType {
  profileBio,
  impression,
  watchShort,
  watchComplete,
  like,
  comment,
  share,
  search,
  follow,
  giftSent,
  purchase,
  postCreated,
  chatMessage,
  notInterested,
}

/// A scored attribute inside one persona category (e.g. Interest: Music -> 0.84).
class WeightedPersonaAttribute {
  const WeightedPersonaAttribute({
    required this.key,
    required this.label,
    required this.category,
    required this.score,
    required this.confidence,
    this.evidenceCount = 1,
  });

  final String key;
  final String label;
  final PersonaCategory category;
  final double score;
  final double confidence; // 0.0 .. 1.0
  final int evidenceCount;

  Map<String, dynamic> toJson() => {
    'key': key,
    'label': label,
    'category': category.name,
    'score': double.parse(score.toStringAsFixed(4)),
    'confidence': double.parse(confidence.toStringAsFixed(4)),
    'evidenceCount': evidenceCount,
  };

  factory WeightedPersonaAttribute.fromJson(Map<String, dynamic> json) {
    final categoryName = json['category']?.toString() ?? 'interest';
    final category = PersonaCategory.values.firstWhere(
      (c) => c.name == categoryName,
      orElse: () => PersonaCategory.interest,
    );
    return WeightedPersonaAttribute(
      key: json['key']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      category: category,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      evidenceCount: (json['evidenceCount'] as num?)?.toInt() ?? 1,
    );
  }
}

/// Raw activity counters used to derive behavioral character traits cleanly.
class PersonaBehaviorStats {
  const PersonaBehaviorStats({
    this.views = 0,
    this.completedWatches = 0,
    this.likes = 0,
    this.comments = 0,
    this.shares = 0,
    this.searches = 0,
    this.giftsSent = 0,
    this.purchases = 0,
    this.postsCreated = 0,
    this.chatMessages = 0,
    this.follows = 0,
    this.morningActivity = 0,
    this.afternoonActivity = 0,
    this.eveningActivity = 0,
    this.nightActivity = 0,
  });

  final int views;
  final int completedWatches;
  final int likes;
  final int comments;
  final int shares;
  final int searches;
  final int giftsSent;
  final int purchases;
  final int postsCreated;
  final int chatMessages;
  final int follows;
  final int morningActivity;
  final int afternoonActivity;
  final int eveningActivity;
  final int nightActivity;

  PersonaBehaviorStats record(PersonaEventType event, DateTime timestamp) {
    final hour = timestamp.hour;
    final isMorning = hour >= 5 && hour < 12;
    final isAfternoon = hour >= 12 && hour < 17;
    final isEvening = hour >= 17 && hour < 22;
    final isNight = hour >= 22 || hour < 5;

    return PersonaBehaviorStats(
      views:
          views +
          (event == PersonaEventType.impression ||
                  event == PersonaEventType.watchShort ||
                  event == PersonaEventType.watchComplete
              ? 1
              : 0),
      completedWatches:
          completedWatches + (event == PersonaEventType.watchComplete ? 1 : 0),
      likes: likes + (event == PersonaEventType.like ? 1 : 0),
      comments: comments + (event == PersonaEventType.comment ? 1 : 0),
      shares: shares + (event == PersonaEventType.share ? 1 : 0),
      searches: searches + (event == PersonaEventType.search ? 1 : 0),
      giftsSent: giftsSent + (event == PersonaEventType.giftSent ? 1 : 0),
      purchases: purchases + (event == PersonaEventType.purchase ? 1 : 0),
      postsCreated:
          postsCreated + (event == PersonaEventType.postCreated ? 1 : 0),
      chatMessages:
          chatMessages + (event == PersonaEventType.chatMessage ? 1 : 0),
      follows: follows + (event == PersonaEventType.follow ? 1 : 0),
      morningActivity: morningActivity + (isMorning ? 1 : 0),
      afternoonActivity: afternoonActivity + (isAfternoon ? 1 : 0),
      eveningActivity: eveningActivity + (isEvening ? 1 : 0),
      nightActivity: nightActivity + (isNight ? 1 : 0),
    );
  }

  Map<String, dynamic> toJson() => {
    'views': views,
    'completedWatches': completedWatches,
    'likes': likes,
    'comments': comments,
    'shares': shares,
    'searches': searches,
    'giftsSent': giftsSent,
    'purchases': purchases,
    'postsCreated': postsCreated,
    'chatMessages': chatMessages,
    'follows': follows,
    'morningActivity': morningActivity,
    'afternoonActivity': afternoonActivity,
    'eveningActivity': eveningActivity,
    'nightActivity': nightActivity,
  };

  factory PersonaBehaviorStats.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const PersonaBehaviorStats();
    return PersonaBehaviorStats(
      views: (json['views'] as num?)?.toInt() ?? 0,
      completedWatches: (json['completedWatches'] as num?)?.toInt() ?? 0,
      likes: (json['likes'] as num?)?.toInt() ?? 0,
      comments: (json['comments'] as num?)?.toInt() ?? 0,
      shares: (json['shares'] as num?)?.toInt() ?? 0,
      searches: (json['searches'] as num?)?.toInt() ?? 0,
      giftsSent: (json['giftsSent'] as num?)?.toInt() ?? 0,
      purchases: (json['purchases'] as num?)?.toInt() ?? 0,
      postsCreated: (json['postsCreated'] as num?)?.toInt() ?? 0,
      chatMessages: (json['chatMessages'] as num?)?.toInt() ?? 0,
      follows: (json['follows'] as num?)?.toInt() ?? 0,
      morningActivity: (json['morningActivity'] as num?)?.toInt() ?? 0,
      afternoonActivity: (json['afternoonActivity'] as num?)?.toInt() ?? 0,
      eveningActivity: (json['eveningActivity'] as num?)?.toInt() ?? 0,
      nightActivity: (json['nightActivity'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Complete inferred persona snapshot for a single user.
class UserPersonaProfile {
  const UserPersonaProfile({
    required this.userId,
    this.interests = const [],
    this.passions = const [],
    this.religions = const [],
    this.locations = const [],
    this.languages = const [],
    this.characters = const [],
    this.rawAffinityScores = const {},
    this.evidenceCounts = const {},
    this.behaviorStats = const PersonaBehaviorStats(),
    this.allowPersonalization = true,
    this.allowSensitiveInference = true,
    this.updatedAt,
  });

  final String userId;
  final List<WeightedPersonaAttribute> interests;
  final List<WeightedPersonaAttribute> passions;
  final List<WeightedPersonaAttribute> religions;
  final List<WeightedPersonaAttribute> locations;
  final List<WeightedPersonaAttribute> languages;
  final List<WeightedPersonaAttribute> characters;

  /// Canonical weighted accumulator keyed by `<category>:<key>`.
  final Map<String, double> rawAffinityScores;
  final Map<String, int> evidenceCounts;
  final PersonaBehaviorStats behaviorStats;
  final bool allowPersonalization;
  final bool allowSensitiveInference;
  final DateTime? updatedAt;

  String? get primaryInterest =>
      interests.isNotEmpty ? interests.first.label : null;
  String? get primaryPassion =>
      passions.isNotEmpty ? passions.first.label : null;
  String? get primaryReligion =>
      religions.isNotEmpty ? religions.first.label : null;
  String? get primaryLocation =>
      locations.isNotEmpty ? locations.first.label : null;
  String? get primaryLanguage =>
      languages.isNotEmpty ? languages.first.label : null;
  String? get primaryCharacter =>
      characters.isNotEmpty ? characters.first.label : null;

  bool get hasAnyInsights =>
      interests.isNotEmpty ||
      passions.isNotEmpty ||
      religions.isNotEmpty ||
      locations.isNotEmpty ||
      languages.isNotEmpty ||
      characters.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'interests': interests.map((e) => e.toJson()).toList(),
    'passions': passions.map((e) => e.toJson()).toList(),
    'religions': religions.map((e) => e.toJson()).toList(),
    'locations': locations.map((e) => e.toJson()).toList(),
    'languages': languages.map((e) => e.toJson()).toList(),
    'characters': characters.map((e) => e.toJson()).toList(),
    'rawAffinityScores': rawAffinityScores.map(
      (k, v) => MapEntry(k, double.parse(v.toStringAsFixed(4))),
    ),
    'evidenceCounts': evidenceCounts,
    'behaviorStats': behaviorStats.toJson(),
    'allowPersonalization': allowPersonalization,
    'allowSensitiveInference': allowSensitiveInference,
    'updatedAt': (updatedAt ?? DateTime.now().toUtc()).toIso8601String(),
  };

  /// Compact payload formatted for Supabase `user_persona_profiles`.
  Map<String, dynamic> toSupabaseRow() => {
    'user_id': userId,
    'interests': interests.map((e) => e.toJson()).toList(),
    'passions': passions.map((e) => e.toJson()).toList(),
    'religions': allowSensitiveInference
        ? religions.map((e) => e.toJson()).toList()
        : const <Map<String, dynamic>>[],
    'locations': locations.map((e) => e.toJson()).toList(),
    'languages': languages.map((e) => e.toJson()).toList(),
    'characters': characters.map((e) => e.toJson()).toList(),
    'primary_location': primaryLocation,
    'primary_language': primaryLanguage,
    'allow_personalization': allowPersonalization,
    'allow_sensitive_inference': allowSensitiveInference,
    'raw_scores': {
      'scores': rawAffinityScores.map(
        (k, v) => MapEntry(k, double.parse(v.toStringAsFixed(4))),
      ),
      'counts': evidenceCounts,
      'stats': behaviorStats.toJson(),
    },
    'updated_at': (updatedAt ?? DateTime.now().toUtc()).toIso8601String(),
  };

  String toEncodedString() => jsonEncode(toJson());

  factory UserPersonaProfile.fromEncodedString(String raw) =>
      UserPersonaProfile.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );

  factory UserPersonaProfile.fromJson(Map<String, dynamic> json) {
    List<WeightedPersonaAttribute> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
            (e) =>
                WeightedPersonaAttribute.fromJson(Map<String, dynamic>.from(e)),
          )
          .where((e) => e.key.isNotEmpty)
          .toList();
    }

    final rawScoresMap = <String, double>{};
    final rawScoresSource = json['rawAffinityScores'];
    if (rawScoresSource is Map) {
      rawScoresSource.forEach((key, value) {
        final v = (value as num?)?.toDouble();
        if (v != null) rawScoresMap[key.toString()] = v;
      });
    }

    final rawCountsMap = <String, int>{};
    final rawCountsSource = json['evidenceCounts'];
    if (rawCountsSource is Map) {
      rawCountsSource.forEach((key, value) {
        final v = (value as num?)?.toInt();
        if (v != null) rawCountsMap[key.toString()] = v;
      });
    }

    return UserPersonaProfile(
      userId: json['userId']?.toString() ?? json['user_id']?.toString() ?? '',
      interests: parseList(json['interests']),
      passions: parseList(json['passions']),
      religions: parseList(json['religions']),
      locations: parseList(json['locations']),
      languages: parseList(json['languages']),
      characters: parseList(json['characters']),
      rawAffinityScores: rawScoresMap,
      evidenceCounts: rawCountsMap,
      behaviorStats: PersonaBehaviorStats.fromJson(
        json['behaviorStats'] is Map
            ? Map<String, dynamic>.from(json['behaviorStats'] as Map)
            : null,
      ),
      allowPersonalization: json['allowPersonalization'] as bool? ?? true,
      allowSensitiveInference: json['allowSensitiveInference'] as bool? ?? true,
      updatedAt: DateTime.tryParse(
        json['updatedAt']?.toString() ?? json['updated_at']?.toString() ?? '',
      ),
    );
  }
}
