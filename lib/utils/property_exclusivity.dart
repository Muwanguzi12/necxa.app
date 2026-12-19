/// Rules and helpers for Necxa's 10-Day Property Exclusivity & Transparency
/// commitment.
///
/// When an owner or listing agent lists a house/property on Necxa, they are
/// bound not to give out that house off-platform for 10 days from listing so
/// buyers and tenants get honest, transparent availability. After 10 days, if
/// not taken through Necxa, the owner or agent is free to give it out to any
/// person off-platform or on any other platform.
class PropertyExclusivityHelper {
  PropertyExclusivityHelper._();

  static const int exclusivityDays = 10;

  static PropertyExclusivityStatus evaluate({
    DateTime? startedAt,
    DateTime? endsAt,
    DateTime? createdAt,
    bool policyAccepted = true,
    int extensionsCount = 0,
    DateTime? lastExtendedAt,
    bool isSold = false,
    bool isActive = true,
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now()).toUtc();
    final effectiveStart = (startedAt ?? createdAt)?.toUtc();
    final effectiveEnd = endsAt?.toUtc() ??
        effectiveStart?.add(const Duration(days: exclusivityDays));

    if (effectiveEnd == null) {
      return PropertyExclusivityStatus(
        startedAt: effectiveStart,
        endsAt: null,
        policyAccepted: policyAccepted,
        isLocked: false,
        remaining: Duration.zero,
        extensionsCount: extensionsCount,
        lastExtendedAt: lastExtendedAt?.toUtc(),
        isSold: isSold,
        isActive: isActive,
      );
    }

    final remaining = effectiveEnd.difference(current);
    final isLocked = !remaining.isNegative && remaining > Duration.zero;

    return PropertyExclusivityStatus(
      startedAt: effectiveStart,
      endsAt: effectiveEnd,
      policyAccepted: policyAccepted,
      isLocked: isLocked,
      remaining: isLocked ? remaining : Duration.zero,
      extensionsCount: extensionsCount,
      lastExtendedAt: lastExtendedAt?.toUtc(),
      isSold: isSold,
      isActive: isActive,
    );
  }

  /// Computes the new exclusivity end timestamp when an owner extends property
  /// availability by another 10 days (starting from max(now, currentEndsAt)).
  static DateTime computeExtendedEndsAt({
    DateTime? currentEndsAt,
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now()).toUtc();
    final existingEnd = currentEndsAt?.toUtc();
    final base = existingEnd != null && existingEnd.isAfter(current)
        ? existingEnd
        : current;
    return base.add(const Duration(days: exclusivityDays));
  }

  static PropertyExclusivityStatus fromJson(
    Map<String, dynamic> json, {
    DateTime? now,
  }) {
    final escrowStatus =
        json['escrow_status']?.toString().trim().toLowerCase() ?? 'available';
    final isSold = json['is_sold'] == true || escrowStatus == 'sold';
    final isActive = json['is_active'] != false;
    return evaluate(
      startedAt: _parseDate(
        json['exclusivity_started_at'] ?? json['listed_at'],
      ),
      endsAt: _parseDate(json['exclusivity_ends_at']),
      createdAt: _parseDate(json['created_at']),
      policyAccepted: json['exclusivity_policy_accepted'] as bool? ?? true,
      extensionsCount:
          (json['exclusivity_extensions_count'] as num?)?.toInt() ?? 0,
      lastExtendedAt: _parseDate(json['last_extended_at']),
      isSold: isSold,
      isActive: isActive,
      now: now,
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }

  static String formatDuration(Duration duration) {
    if (duration <= Duration.zero) return '0d 0h left';
    final days = duration.inDays;
    final hours = duration.inHours.remainder(24);
    final minutes = duration.inMinutes.remainder(60);
    if (days > 0) {
      return '${days}d ${hours}h left';
    }
    if (hours > 0) {
      return '${hours}h ${minutes}m left';
    }
    return '${minutes}m left';
  }
}

class PropertyExclusivityStatus {
  final DateTime? startedAt;
  final DateTime? endsAt;
  final bool policyAccepted;
  final bool isLocked;
  final Duration remaining;
  final int extensionsCount;
  final DateTime? lastExtendedAt;
  final bool isSold;
  final bool isActive;

  const PropertyExclusivityStatus({
    required this.startedAt,
    required this.endsAt,
    required this.policyAccepted,
    required this.isLocked,
    required this.remaining,
    this.extensionsCount = 0,
    this.lastExtendedAt,
    this.isSold = false,
    this.isActive = true,
  });

  bool get canExtend => !isSold && isActive;

  int get remainingDaysCeil {
    if (!isLocked) return 0;
    return (remaining.inMinutes / Duration.minutesPerDay).ceil();
  }

  String get countdownLabel =>
      isLocked ? PropertyExclusivityHelper.formatDuration(remaining) : '10d passed';

  String get shortBadgeLabel {
    final extSuffix = extensionsCount > 0 ? ' · EXT ×$extensionsCount' : '';
    return isLocked
        ? '10D EXCLUSIVE · $countdownLabel$extSuffix'
        : 'OPEN OFF-PLATFORM (10D+ PASSED)$extSuffix';
  }

  String get ownerExplanation => isLocked
      ? 'For transparency, agents and owners are not allowed to give out this house outside Necxa during the 10-day exclusive window ($countdownLabel). After 10 days, you are free to give it out to anyone off Necxa or on any other platform — or extend availability for another 10 days if not taken.'
      : 'The 10-day Necxa exclusive window is complete. If this property has not been taken externally, you can extend availability for another 10 days on Necxa or are free to give it out to any other person off-platform or on any other platform.';

  String get seekerTransparencyExplanation => isLocked
      ? '10-Day Necxa Transparency Guarantee ($countdownLabel): The owner/agent has committed not to give out this property outside Necxa for 10 days from listing so your viewing and Escrow reservation stay protected.'
      : '10-Day Exclusive Window Completed: After 10 days on Necxa, the owner or agent is free to offer this house to any taker on or off Necxa. Verify availability via Necxa Unlock/Escrow before paying.';
}
