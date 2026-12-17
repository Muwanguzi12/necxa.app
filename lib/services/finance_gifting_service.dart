import 'finance_backend.dart';
import 'finance_initializer.dart';
import 'crypto_pow_service.dart';
import 'gifting_fraud_prevention_service.dart';
import '../data.dart' show giftPickerImageUrlFor, gifts;

class GiftItem {
  const GiftItem({
    required this.id,
    required this.name,
    required this.emoji,
    required this.ncxValue,
    required this.ugxValue,
    required this.category,
    required this.sortOrder,
    this.isActive = true,
    this.imageUrl,
  });
  final String id, name, emoji, category;
  final int ncxValue, ugxValue, sortOrder;
  final bool isActive;
  final String? imageUrl;
  factory GiftItem.fromJson(Map<String, dynamic> json) => GiftItem(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    emoji: json['emoji']?.toString() ?? '\u{1F48E}',
    ncxValue: (json['ncx_value'] as num?)?.toInt() ?? 0,
    ugxValue: (json['ugx_value'] as num?)?.toInt() ?? 0,
    category: json['category']?.toString() ?? 'standard',
    sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
    isActive: json['is_active'] as bool? ?? true,
    // The client-owned picker catalogue supplies the optimized PNG artwork.
    // A server URL remains a fallback for future dynamic gifts only.
    imageUrl: giftPickerImageUrlFor(json['id']?.toString() ?? '') ??
        json['image_url']?.toString(),
  );
}

class GiftResult {
  const GiftResult({
    required this.success,
    required this.giftId,
    required this.giftEmoji,
    required this.giftName,
    required this.ncxAmount,
    required this.receiverNcx,
    required this.platformFeeNcx,
    required this.ugxEquivalent,
    required this.isHighlighted,
    required this.message,
    this.powProof,
    this.provenanceHash,
    this.chainId = 'necxa-mainnet-ugx',
    this.failureCode,
  });
  final bool success, isHighlighted;
  final String giftId, giftEmoji, giftName, message;
  final int ncxAmount, receiverNcx, platformFeeNcx, ugxEquivalent;
  final PowProof? powProof;
  final String? provenanceHash;
  final String chainId;
  final String? failureCode;
}

class FinanceGiftingService {
  static const List<String> workingGiftOrder = [
    'rose',
    'clap',
    'heart',
    'coffee',
    'star',
    'fire',
    'rocket',
    'crown',
    'diamond',
  ];

  static final Set<String> workingGiftIds = workingGiftOrder.toSet();

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Filters any gift list down to the active, working gifts shown in live
  /// gifting (Picture 1) and preserves canonical order.
  static List<GiftItem> filterWorkingGifts(List<GiftItem> items) {
    final byId = <String, GiftItem>{};
    for (final item in items) {
      if (!item.isActive) continue;
      if (!workingGiftIds.contains(item.id)) continue;
      byId.putIfAbsent(item.id, () => item);
    }
    return [
      for (final id in workingGiftOrder)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  /// Normalizes UI gifting contexts into contracts accepted by finance-engine.
  static ({
    String contextType,
    String contextId,
    String purchaseContextType,
  }) resolveGiftContext({
    required String receiverId,
    String? contextType,
    String? contextId,
  }) {
    final rawType = (contextType ?? '').trim();
    final trimmedId = (contextId ?? '').trim();

    if (rawType == 'live_stream' || rawType == 'live') {
      return (
        contextType: 'live_stream',
        contextId: trimmedId.isNotEmpty ? trimmedId : 'live:$receiverId',
        purchaseContextType: 'live_stream_gift',
      );
    }

    if (rawType == 'listing' && _uuidPattern.hasMatch(trimmedId)) {
      return (
        contextType: 'listing',
        contextId: trimmedId,
        purchaseContextType: 'community_gift',
      );
    }

    if ((rawType == 'creator_post' || rawType.isEmpty) &&
        _uuidPattern.hasMatch(trimmedId)) {
      return (
        contextType: 'creator_post',
        contextId: trimmedId,
        purchaseContextType: 'community_gift',
      );
    }

    // public_profile, direct, or non-UUID fallback posts use direct transfer.
    return (
      contextType: 'direct',
      contextId: 'direct:$receiverId',
      purchaseContextType: 'community_gift',
    );
  }

  List<GiftItem>? _catalogCache;

  Future<List<GiftItem>> fetchGiftItems({bool allowNetwork = true}) async {
    final cached = _catalogCache;
    if (cached != null) return List<GiftItem>.of(cached);

    if (!allowNetwork) return _builtInGiftItems();

    try {
      await FinanceInitializer.instance.ensureInitialized();
      final result = await FinanceBackend.instance.invoke('list_gift_items');
      final remoteItems = (result['giftItems'] as List? ?? const [])
          .map(
            (item) => GiftItem.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList();

      final workingRemote = filterWorkingGifts(remoteItems);
      if (workingRemote.isNotEmpty) {
        _catalogCache = workingRemote;
        return List<GiftItem>.of(_catalogCache!);
      }
    } catch (_) {
      // Fall back to the built-in working gift catalogue if offline/unavailable.
    }

    // This is display-only continuity while Finance is temporarily
    // unavailable. sendGift still requires the Finance service and cannot
    // transfer a locally invented item.
    _catalogCache = _builtInGiftItems();
    return List<GiftItem>.of(_catalogCache!);
  }

  List<GiftItem> _builtInGiftItems() {
    return gifts
        .map(
          (gift) => GiftItem(
            id: gift.id,
            name: gift.name,
            emoji: gift.emoji,
            ncxValue: gift.price,
            ugxValue: gift.price * 100,
            category: gift.price >= 20 ? 'luxury' : 'popular',
            sortOrder: gifts.indexOf(gift) + 1,
            isActive: true,
            imageUrl: gift.imageUrl,
          ),
        )
        .toList();
  }

  Future<GiftResult> sendGift({
    required String senderId,
    required String receiverId,
    required String giftItemId,
    required int ncxAmount,
    required String contextType,
    String? contextId,
    String? contextNote,
    String? senderName,
    String? senderAvatar,
    bool isAnonymous = false,
    String? idempotencyKey,
    double currentBalance = double.infinity,
    String targetChain = 'necxa-mainnet-ugx',
  }) async {
    final effectiveIdempotencyKey =
        idempotencyKey ?? 'gift-${DateTime.now().microsecondsSinceEpoch}';

    // ── Pre-flight Security & Fraud Verification ───────────────────────────
    final preflight = await GiftingFraudPreventionService.instance
        .verifyAndPrepareGift(
          senderId: senderId,
          receiverId: receiverId,
          giftItemId: giftItemId,
          ncxAmount: ncxAmount,
          currentBalance: currentBalance,
          idempotencyKey: effectiveIdempotencyKey,
          targetChain: targetChain,
        );

    if (!preflight.isAllowed) {
      return GiftResult(
        success: false,
        giftId: '',
        giftEmoji: '\u{1F48E}',
        giftName: '',
        ncxAmount: ncxAmount,
        receiverNcx: 0,
        platformFeeNcx: 0,
        ugxEquivalent: 0,
        isHighlighted: false,
        message: preflight.reason,
        failureCode: preflight.failureCode,
        chainId: targetChain,
      );
    }

    try {
      await FinanceInitializer.instance.ensureInitialized();
      final result = await FinanceBackend.instance.invoke(
        'send_gift',
        body: {
          'senderId': senderId,
          'receiverId': receiverId,
          'giftItemId': giftItemId,
          'ncxAmount': ncxAmount,
          'contextType': contextType,
          'contextId': contextId ?? 'direct:$receiverId',
          'contextNote': contextNote,
          'isAnonymous': isAnonymous,
          'metadata': {
            'context_note': contextNote,
            'sender_name': senderName,
            'sender_avatar': senderAvatar,
            'pow_proof': preflight.powProof?.toJson(),
            'coin_provenance': preflight.provenanceMetadata,
            'chain_audit': preflight.chainAudit,
          },
          'idempotencyKey': effectiveIdempotencyKey,
        },
      );
      return GiftResult(
        success: true,
        giftId: result['giftId']?.toString() ?? '',
        giftEmoji: result['giftEmoji']?.toString() ?? '\u{1F48E}',
        giftName: result['giftName']?.toString() ?? '',
        ncxAmount: (result['ncxAmount'] as num?)?.toInt() ?? 0,
        receiverNcx: (result['receiverNcx'] as num?)?.toInt() ?? 0,
        platformFeeNcx: (result['platformFeeNcx'] as num?)?.toInt() ?? 0,
        ugxEquivalent: (result['ugxEquivalent'] as num?)?.toInt() ?? 0,
        isHighlighted: result['isHighlighted'] == true,
        message: result['message']?.toString() ?? 'Gift sent.',
        powProof: preflight.powProof,
        provenanceHash: preflight.provenanceMetadata['provenance_hash']?.toString(),
        chainId: targetChain,
      );
    } catch (error) {
      return GiftResult(
        success: false,
        giftId: '',
        giftEmoji: '\u{1F48E}',
        giftName: '',
        ncxAmount: ncxAmount,
        receiverNcx: 0,
        platformFeeNcx: 0,
        ugxEquivalent: 0,
        isHighlighted: false,
        message: error.toString(),
        powProof: preflight.powProof,
        provenanceHash: preflight.provenanceMetadata['provenance_hash']?.toString(),
        chainId: targetChain,
        failureCode: 'BACKEND_TRANSFER_ERROR',
      );
    }
  }

  Future<Map<String, dynamic>> fetchLiveGiftSnapshot(String contextId) async {
    await FinanceInitializer.instance.ensureInitialized();
    final result = await FinanceBackend.instance.invoke(
      'list_live_gifts',
      body: {'contextId': contextId},
    );
    return Map<String, dynamic>.from(result);
  }

  Stream<Map<String, dynamic>> watchLiveGifts(String contextId) async* {
    final seen = <String>{};
    var initialized = false;
    while (true) {
      try {
        await FinanceInitializer.instance.ensureInitialized();
        final result = await fetchLiveGiftSnapshot(contextId);
        final gifts = (result['gifts'] as List? ?? const [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        if (!initialized) {
          seen.addAll(gifts.map((gift) => gift['id']?.toString() ?? ''));
          initialized = true;
        } else {
          for (final gift in gifts.reversed) {
            final id = gift['id']?.toString() ?? '';
            if (id.isNotEmpty && seen.add(id)) yield gift;
          }
        }
      } catch (_) {
        // A temporary network failure must not terminate live gift updates.
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
}
