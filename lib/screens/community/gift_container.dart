import 'package:flutter/material.dart';
import '../../app_state.dart';
import '../../services/finance_gifting_service.dart';
import '../../widgets/live_gift_sheet.dart';

/// Community and profile gifting entry point, unified with Live Gifting.
class GiftContainer extends StatelessWidget {
  final AppState state;
  final String receiverId;
  final String? receiverName;
  final String? postId;
  final String? contextType;
  final VoidCallback onDismiss;
  final void Function(GiftItem gift, GiftResult result)? onGiftSent;

  const GiftContainer({
    super.key,
    required this.state,
    required this.receiverId,
    this.receiverName,
    this.postId,
    this.contextType,
    required this.onDismiss,
    this.onGiftSent,
  });

  @override
  Widget build(BuildContext context) {
    return LiveGiftPickerSheet(
      state: state,
      receiverId: receiverId,
      receiverName: receiverName,
      contextType: contextType,
      contextId: postId,
      onDismiss: onDismiss,
      onGiftSent: onGiftSent,
    );
  }
}
