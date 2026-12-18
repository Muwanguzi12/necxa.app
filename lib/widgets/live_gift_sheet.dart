import 'dart:async';
import 'package:flutter/material.dart';
import '../app_state.dart';
import '../data.dart';
import '../models/chat_models.dart';
import '../models/user_persona_model.dart';
import '../services/finance_gifting_service.dart';
import '../services/sound_service.dart';
import '../theme.dart';
import 'vault_buy_shards_overlay.dart';

/// Unified Live & Community gifting sheet matching the working live gifting
/// picker (Rose through Diamond) across Live Studio, Community feed/shop,
/// Creator Hub, Public Profile, and Chat.
class LiveGiftPickerSheet extends StatefulWidget {
  final AppState state;
  final String receiverId;
  final String? receiverName;
  final String? contextType;
  final String? contextId;
  final String? contextNote;
  final List<GiftItem>? initialGifts;
  final VoidCallback onDismiss;
  final void Function(GiftItem gift, GiftResult result)? onGiftSent;

  const LiveGiftPickerSheet({
    super.key,
    required this.state,
    required this.receiverId,
    this.receiverName,
    this.contextType,
    this.contextId,
    this.contextNote,
    this.initialGifts,
    required this.onDismiss,
    this.onGiftSent,
  });

  static Future<void> showForChatRoom(
    BuildContext context,
    AppState state,
    ChatRoom? room,
  ) async {
    final senderId = state.user?.id;
    final receiverId = room?.otherPartyId.trim() ?? '';
    if (senderId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sign in before sending gifts.', style: dm())),
      );
      return;
    }
    if (room == null || room.isSupport || receiverId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Select a chat conversation to send a gift.', style: dm()),
        ),
      );
      return;
    }
    if (senderId.toLowerCase() == receiverId.toLowerCase()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('You cannot send a gift to yourself.', style: dm()),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => LiveGiftPickerSheet(
        state: state,
        receiverId: receiverId,
        receiverName: room.displayName,
        contextType: 'direct',
        contextId: room.id,
        onDismiss: () => Navigator.pop(ctx),
      ),
    );
  }

  @override
  State<LiveGiftPickerSheet> createState() => _LiveGiftPickerSheetState();
}

class _LiveGiftPickerSheetState extends State<LiveGiftPickerSheet> {
  static const List<String> _tabs = [
    'Popular',
    'New',
    'Luxury',
    'Fun',
    'Bundle',
  ];

  static const Map<String, Set<String>> _tabFilters = {
    'Popular': {
      'rose',
      'clap',
      'heart',
      'coffee',
      'star',
      'fire',
      'rocket',
      'crown',
      'diamond',
    },
    'New': {'clap', 'coffee', 'star', 'fire', 'rocket'},
    'Luxury': {'fire', 'rocket', 'crown', 'diamond'},
    'Fun': {'rose', 'clap', 'heart', 'coffee', 'star'},
    'Bundle': {'rose', 'heart', 'fire', 'crown', 'diamond'},
  };

  List<GiftItem> _gifts = [];
  bool _loading = true;
  bool _sending = false;
  String _selectedTab = 'Popular';
  String? _resolvedReceiverName;
  String? _pendingGiftKey;
  String? _pendingIdempotencyKey;

  @override
  void initState() {
    super.initState();
    _resolvedReceiverName = widget.receiverName?.trim();
    _loadCatalog();
    _resolveReceiverNameIfNeeded();
  }

  Future<void> _loadCatalog() async {
    final preloaded = widget.initialGifts;
    if (preloaded != null && preloaded.isNotEmpty) {
      final filtered = FinanceGiftingService.filterWorkingGifts(preloaded);
      _gifts = filtered.isNotEmpty ? filtered : preloaded;
      _loading = false;
      return;
    }

    try {
      final items = await widget.state.financeGifting.fetchGiftItems(
        allowNetwork: !widget.state.isDataSaverMode,
      );
      if (!mounted) return;
      final filtered = FinanceGiftingService.filterWorkingGifts(items);
      setState(() {
        _gifts = filtered.isNotEmpty ? filtered : _fallbackWorkingGifts();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _gifts = _fallbackWorkingGifts();
        _loading = false;
      });
    }

    if (!widget.state.isDataSaverMode && widget.state.user != null) {
      unawaited(widget.state.syncVault());
    }
  }

  List<GiftItem> _fallbackWorkingGifts() {
    return gifts
        .map(
          (g) => GiftItem(
            id: g.id,
            name: g.name,
            emoji: g.emoji,
            ncxValue: g.price,
            ugxValue: g.price * 100,
            category: g.price >= 20 ? 'luxury' : 'popular',
            sortOrder: gifts.indexOf(g) + 1,
            imageUrl: g.imageUrl,
          ),
        )
        .toList();
  }

  Future<void> _resolveReceiverNameIfNeeded() async {
    if (_resolvedReceiverName != null && _resolvedReceiverName!.isNotEmpty) {
      return;
    }
    final targetId = widget.receiverId.trim();
    if (targetId.isEmpty) return;
    try {
      final profile = await widget.state.getProfile(targetId);
      if (!mounted || profile == null) return;
      final resolved = NecxaUser.name(profile).trim();
      if (resolved.isNotEmpty) {
        setState(() => _resolvedReceiverName = resolved);
      }
    } catch (_) {}
  }

  List<GiftItem> get _visibleGifts {
    final allowedIds = _tabFilters[_selectedTab];
    if (allowedIds == null || _selectedTab == 'Popular') {
      return _gifts;
    }
    final subset = _gifts.where((g) => allowedIds.contains(g.id)).toList();
    return subset.isNotEmpty ? subset : _gifts;
  }

  Future<void> _openTopUp({GiftItem? targetGift}) async {
    final resolvedContext = FinanceGiftingService.resolveGiftContext(
      receiverId: widget.receiverId.trim(),
      contextType: widget.contextType,
      contextId: widget.contextId,
    );

    if (widget.state.coinPacks.isEmpty) {
      widget.state.coinPacks = await widget.state.financeCoinPurchases.packs();
    }
    if (!mounted) return;
    if (widget.state.coinPacks.isEmpty) {
      _showSnack('Coin packs are temporarily unavailable.');
      return;
    }

    final minimumNcx = targetGift == null
        ? 0
        : (targetGift.ncxValue - widget.state.coinBalance.toInt()).clamp(
            0,
            1000000,
          );

    final purchased = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => VaultBuyShardsOverlay(
        state: widget.state,
        minimumNcx: minimumNcx,
        purchaseContextType: resolvedContext.purchaseContextType,
        purchaseContextId: resolvedContext.contextId,
        targetGiftItemId: targetGift?.id,
      ),
    );
    if (!mounted) return;
    if (purchased == true) {
      await widget.state.syncVault();
      if (mounted) setState(() {});
    }
  }

  Future<void> _sendGift(GiftItem gift) async {
    if (_sending) return;
    final senderId = widget.state.user?.id;
    final receiverId = widget.receiverId.trim();
    if (senderId == null || receiverId.isEmpty) {
      _showSnack('Sign in and select a creator before sending gifts.');
      return;
    }
    if (senderId.toLowerCase() == receiverId.toLowerCase()) {
      _showSnack('You cannot send a gift to yourself.');
      return;
    }
    if (!widget.state.isOnline) {
      _showSnack('Connect to the internet before sending a gift.');
      return;
    }

    final resolvedContext = FinanceGiftingService.resolveGiftContext(
      receiverId: receiverId,
      contextType: widget.contextType,
      contextId: widget.contextId,
    );

    if (widget.state.coinBalance < gift.ncxValue) {
      await _openTopUp(targetGift: gift);
      if (!mounted) return;
      if (widget.state.coinBalance < gift.ncxValue) {
        _showSnack('The wallet still needs more NCX for this gift.');
        return;
      }
    }

    final attemptKey = '${gift.id}:$receiverId:${resolvedContext.contextId}';
    if (_pendingGiftKey != attemptKey || _pendingIdempotencyKey == null) {
      _pendingGiftKey = attemptKey;
      _pendingIdempotencyKey =
          'gift-${gift.id}-${DateTime.now().microsecondsSinceEpoch}';
    }
    final idempotencyKey = _pendingIdempotencyKey!;

    setState(() => _sending = true);
    try {
      unawaited(SoundService().playGiftSound());
    } catch (_) {}

    final receiverLabel = (_resolvedReceiverName?.isNotEmpty ?? false)
        ? _resolvedReceiverName!
        : 'this creator';
    final isLive = resolvedContext.contextType == 'live_stream';
    final note =
        widget.contextNote ??
        (isLive
            ? 'Live gift for $receiverLabel: ${gift.name}'
            : 'Community gift for $receiverLabel: ${gift.name}');

    final GiftResult result;
    try {
      result = await widget.state.financeGifting.sendGift(
        senderId: senderId,
        receiverId: receiverId,
        giftItemId: gift.id,
        ncxAmount: gift.ncxValue,
        contextType: resolvedContext.contextType,
        contextId: resolvedContext.contextId,
        contextNote: note,
        senderName: NecxaUser.name(
          widget.state.myProfile,
          email: widget.state.user?.email,
          fallback: widget.state.myDisplayName ?? 'Necxa User',
        ),
        senderAvatar: widget.state.myAvatarUrl,
        idempotencyKey: idempotencyKey,
        currentBalance: widget.state.coinBalance,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showSnack('Could not send gift. Please try again.');
      return;
    }

    if (!mounted) return;
    if (!result.success) {
      setState(() => _sending = false);
      _showSnack(result.message);
      return;
    }

    _pendingGiftKey = null;
    _pendingIdempotencyKey = null;
    widget.state.recordSentGift(contextId: resolvedContext.contextId);
    unawaited(
      widget.state.persona.recordInteraction(
        event: PersonaEventType.giftSent,
        text: note,
        creatorId: receiverId,
      ),
    );
    unawaited(widget.state.syncVault());
    widget.onGiftSent?.call(gift, result);
    if (!isLive) {
      _showSnack('Sent ${gift.name} ${gift.emoji} (${gift.ncxValue} NCX)!');
    }
    widget.onDismiss();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message, style: dm())));
  }

  @override
  Widget build(BuildContext context) {
    final receiverLabel = (_resolvedReceiverName?.isNotEmpty ?? false)
        ? _resolvedReceiverName!
        : 'this creator';
    final visibleGifts = _visibleGifts;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0C0E14),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(context).padding.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: C.dim,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Send a gift to support $receiverLabel!',
                  style: syne(sz: 12, w: FontWeight.bold, c: C.text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              if (_sending)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                ListenableBuilder(
                  listenable: widget.state,
                  builder: (context, _) => GestureDetector(
                    onTap: () => _openTopUp(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: C.text.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.amber.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.monetization_on,
                            color: Colors.amber,
                            size: 12,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${widget.state.coinBalance.toInt()}',
                            style: dm(
                              sz: 11,
                              w: FontWeight.w800,
                              c: Colors.amber,
                            ),
                          ),
                          const SizedBox(width: 3),
                          const Icon(
                            Icons.add_circle_outline,
                            color: Colors.amber,
                            size: 12,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: _tabs.map((tab) {
                    final isSelected = tab == _selectedTab;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedTab = tab),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Text(
                          tab,
                          style: syne(
                            sz: 12,
                            w: isSelected ? FontWeight.bold : FontWeight.normal,
                            c: isSelected ? C.brand : C.dim,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 64),
              child: Center(child: CircularProgressIndicator(color: C.brand)),
            )
          else
            Flexible(
              child: SingleChildScrollView(
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.9,
                  ),
                  itemCount: visibleGifts.length,
                  itemBuilder: (context, index) {
                    final gift = visibleGifts[index];
                    return GestureDetector(
                      onTap: _sending ? null : () => _sendGift(gift),
                      child: Container(
                        decoration: BoxDecoration(
                          color: C.text.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: C.dim),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: Text(
                                  gift.emoji,
                                  style: const TextStyle(fontSize: 32),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              gift.name,
                              style: dm(sz: 11, w: FontWeight.bold, c: C.text),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.monetization_on,
                                  color: Colors.amber,
                                  size: 10,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  '${gift.ncxValue}',
                                  style: dm(
                                    sz: 10,
                                    w: FontWeight.w900,
                                    c: Colors.amber,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
