import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/app_state.dart';
import 'package:necxa_flutter/models/chat_models.dart';
import 'package:necxa_flutter/screens/creator_chat_detail_screen.dart';
import 'package:necxa_flutter/screens/creator_chat_list_screen.dart';
import 'package:necxa_flutter/screens/new_chat_screen.dart';
import 'package:necxa_flutter/services/commerce_service.dart';
import 'package:necxa_flutter/utils/product_thumbnail.dart';

void main() {
  group('Social chat wording and inbox gifting', () {
    testWidgets('CreatorChatDetailScreen shows SOCIAL header and gift icon', (
      tester,
    ) async {
      final state = AppState();
      addTearDown(state.dispose);
      await tester.pump();

      state.activeConversation = ChatRoom(
        id: 'room-1',
        agentId: 'peer-2',
        otherName: 'Creator Peer',
        createdAt: DateTime.utc(2026, 12, 18),
        metadata: const {'interaction_context': 'social'},
      );

      await tester.pumpWidget(
        MaterialApp(home: CreatorChatDetailScreen(state: state)),
      );
      await tester.pump();

      expect(find.text('SOCIAL'), findsOneWidget);
      expect(find.text('SOCIAL / CREATOR INTERACTION'), findsNothing);
      expect(find.byTooltip('Send Gift'), findsOneWidget);
    });

    testWidgets(
      'NewChatScreen and CreatorChatListScreen show gift icon in inbox rows',
      (tester) async {
        final state = AppState();
        addTearDown(state.dispose);
        await tester.pump();

        final peerRoom = ChatRoom(
          id: 'room-peer',
          agentId: 'peer-2',
          otherName: 'Alice',
          createdAt: DateTime.utc(2026, 12, 18),
          metadata: const {'interaction_context': 'social'},
        );
        final vendorRoom = ChatRoom(
          id: 'room-vendor',
          agentId: 'vendor-3',
          otherName: 'Shop Vendor',
          createdAt: DateTime.utc(2026, 12, 18),
          metadata: const {'interaction_context': 'vendor'},
        );
        final supportRoom = ChatRoom(
          id: 'room-support',
          agentId: 'support-1',
          otherName: 'Necxa Support',
          createdAt: DateTime.utc(2026, 12, 18),
          metadata: const {'interaction_context': 'support'},
        );

        state.rooms = [vendorRoom, supportRoom, peerRoom];
        await tester.pumpWidget(MaterialApp(home: NewChatScreen(state: state)));
        await tester.pump();

        // Only the peer vendor conversation should expose a gift icon, not Necxa Support.
        expect(find.byTooltip('Send Gift'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(home: CreatorChatListScreen(state: state)),
        );
        await tester.pump();

        expect(find.byTooltip('Send Gift'), findsOneWidget);
      },
    );
  });

  group('Shared product thumbnail resolution', () {
    test('prefers Shop miniature photos and thumbnail_url over video media_url', () {
      const thumb = 'https://cdn.example.com/thumb.jpg';
      const video = 'https://cdn.example.com/product.mp4';

      expect(
        resolveProductThumbnailUrl({
          'miniature_photos': [thumb],
          'media_url': video,
        }),
        thumb,
      );

      expect(
        resolveProductThumbnailUrl({
          'thumbnail_url': thumb,
          'media_url': video,
        }),
        thumb,
      );

      expect(
        resolveProductThumbnailUrl({
          'media_url': video,
        }),
        isNull,
      );
    });

    test('CommerceOrder resolves Shop thumbnails into orders and purchases', () {
      const thumb = 'https://cdn.example.com/product-thumb.jpg';
      final order = CommerceOrder.fromJson({
        'id': 'order-1',
        'order_number': 'ORD-42',
        'buyer_id': 'buyer-1',
        'seller_id': 'seller-1',
        'listing_id': 'listing-1',
        'product_title': 'Studio Headphones',
        'product_media_url': 'https://cdn.example.com/demo.mp4',
        'thumbnail_url': thumb,
        'quantity': 1,
        'unit_price_ugx': 50000,
        'delivery_fee_ugx': 5000,
        'total_ugx': 55000,
        'status': 'confirmed',
        'payment_status': 'COMPLETED',
        'settlement_status': 'held',
        'delivery_address': 'Kampala',
        'created_at': '2026-12-18T10:00:00Z',
      });

      expect(order.resolvedThumbnailUrl, thumb);

      final upgraded = CommerceOrder.fromJson({
        'id': 'order-2',
        'order_number': 'ORD-43',
        'buyer_id': 'buyer-1',
        'seller_id': 'seller-1',
        'listing_id': 'listing-2',
        'product_title': 'Camera Kit',
        'product_media_url': 'https://cdn.example.com/demo.mp4',
        'quantity': 1,
        'unit_price_ugx': 120000,
        'delivery_fee_ugx': 5000,
        'total_ugx': 125000,
        'status': 'processing',
        'payment_status': 'COMPLETED',
        'settlement_status': 'held',
        'delivery_address': 'Kampala',
        'created_at': '2026-12-18T10:00:00Z',
      }).copyWithThumbnail(thumb);

      expect(upgraded.resolvedThumbnailUrl, thumb);
      expect(upgraded.productMediaUrl, thumb);
    });
  });
}
