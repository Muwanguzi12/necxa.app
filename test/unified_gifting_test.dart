import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/app_state.dart';
import 'package:necxa_flutter/data.dart';
import 'package:necxa_flutter/screens/community/gift_container.dart';
import 'package:necxa_flutter/services/finance_gifting_service.dart';
import 'package:necxa_flutter/widgets/gift_float.dart';
import 'package:necxa_flutter/widgets/live_gift_sheet.dart';

void main() {
  group('Unified working gift catalogue', () {
    test('data.dart gifts contains only the 9 working live gifts', () {
      expect(
        gifts.map((g) => g.id).toList(),
        FinanceGiftingService.workingGiftOrder,
      );
      for (final removed in [
        'trophy',
        'money_bag',
        'sports_car',
        'yacht',
        'mansion',
        'jet',
        'globe',
        'stadium',
        'ressort',
      ]) {
        expect(gifts.any((g) => g.id == removed), isFalse);
      }
    });

    test('filterWorkingGifts strips non-working gifts from remote responses', () {
      final raw = [
        const GiftItem(
          id: 'ressort',
          name: 'Ressort',
          emoji: '🎢',
          ncxValue: 50000,
          ugxValue: 5000000,
          category: 'big',
          sortOrder: 18,
        ),
        const GiftItem(
          id: 'diamond',
          name: 'Diamond',
          emoji: '💎',
          ncxValue: 50,
          ugxValue: 5000,
          category: 'luxury',
          sortOrder: 9,
        ),
        const GiftItem(
          id: 'globe',
          name: 'Globe',
          emoji: '🌍',
          ncxValue: 5000,
          ugxValue: 500000,
          category: 'big',
          sortOrder: 16,
        ),
        const GiftItem(
          id: 'rose',
          name: 'Rose',
          emoji: '🌹',
          ncxValue: 1,
          ugxValue: 100,
          category: 'popular',
          sortOrder: 1,
        ),
      ];

      final filtered = FinanceGiftingService.filterWorkingGifts(raw);
      expect(filtered.map((g) => g.id).toList(), ['rose', 'diamond']);
    });

    test('resolveGiftContext normalizes community, profile, and live contexts', () {
      const userId = '11111111-1111-1111-1111-111111111111';
      const postUuid = '22222222-2222-2222-2222-222222222222';
      const listingUuid = '33333333-3333-3333-3333-333333333333';

      final profileCtx = FinanceGiftingService.resolveGiftContext(
        receiverId: userId,
        contextType: 'public_profile',
      );
      expect(profileCtx.contextType, 'direct');
      expect(profileCtx.contextId, 'direct:$userId');
      expect(profileCtx.purchaseContextType, 'community_gift');

      final postCtx = FinanceGiftingService.resolveGiftContext(
        receiverId: userId,
        contextType: 'creator_post',
        contextId: postUuid,
      );
      expect(postCtx.contextType, 'creator_post');
      expect(postCtx.contextId, postUuid);

      final legacyPostCtx = FinanceGiftingService.resolveGiftContext(
        receiverId: userId,
        contextType: 'creator_post',
        contextId: 'p1',
      );
      expect(legacyPostCtx.contextType, 'direct');
      expect(legacyPostCtx.contextId, 'direct:$userId');

      final listingCtx = FinanceGiftingService.resolveGiftContext(
        receiverId: userId,
        contextType: 'listing',
        contextId: listingUuid,
      );
      expect(listingCtx.contextType, 'listing');
      expect(listingCtx.contextId, listingUuid);

      final liveCtx = FinanceGiftingService.resolveGiftContext(
        receiverId: userId,
        contextType: 'live_stream',
        contextId: 'necxa_live_room_1',
      );
      expect(liveCtx.contextType, 'live_stream');
      expect(liveCtx.contextId, 'necxa_live_room_1');
      expect(liveCtx.purchaseContextType, 'live_stream_gift');
    });
  });

  group('Community gifting uses LiveGiftPickerSheet', () {
    testWidgets(
      'GiftContainer renders live gifting sheet with working gifts only',
      (tester) async {
        final state = AppState();
        addTearDown(state.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GiftContainer(
                state: state,
                receiverId: '11111111-1111-1111-1111-111111111111',
                receiverName: 'muwan',
                postId: '22222222-2222-2222-2222-222222222222',
                contextType: 'creator_post',
                onDismiss: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LiveGiftPickerSheet), findsOneWidget);
        expect(find.text('Send a gift to support muwan!'), findsOneWidget);
        expect(find.text('Popular'), findsOneWidget);
        expect(find.text('Luxury'), findsOneWidget);

        // Working Picture 1 gifts are shown
        for (final name in [
          'Rose',
          'Clap',
          'Heart',
          'Coffee',
          'Star',
          'Fire',
          'Rocket',
          'Crown',
          'Diamond',
        ]) {
          expect(find.text(name), findsOneWidget);
        }

        // Non-working Picture 2 gifts and placeholder banners are absent
        for (final placeholder in [
          'Gift Coins',
          'PoW Secured • Multi-Chain Provenance Audited',
          'Trophy',
          'Money Bag',
          'Sports Car',
          'Yacht',
          'Mansion',
          'Private Jet',
          'Globe',
          'Stadium',
          'Ressort',
        ]) {
          expect(find.text(placeholder), findsNothing);
        }

        // Switching to Luxury tab filters within the working gifts
        await tester.tap(find.text('Luxury'));
        await tester.pumpAndSettle();
        expect(find.text('Diamond'), findsOneWidget);
        expect(find.text('Crown'), findsOneWidget);
        expect(find.text('Rose'), findsNothing);
      },
    );

    testWidgets(
      'AppState tracks optimistic sent gift count deltas by contextId',
      (tester) async {
        final state = AppState();
        addTearDown(state.dispose);
        await tester.pump();

        expect(state.giftCountDeltaFor('post-1'), 0);
        state.recordSentGift(contextId: 'post-1');
        state.recordSentGift(contextId: 'post-1');
        expect(state.giftCountDeltaFor('post-1'), 2);
        expect(state.giftCountDeltaFor('other'), 0);
      },
    );

    testWidgets(
      'GiftFloat renders cleanly without overflow on narrow 320px viewports',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final state = AppState()
          ..targetProfileId = '11111111-1111-1111-1111-111111111111'
          ..listingId = '22222222-2222-2222-2222-222222222222'
          ..giftContextType = 'creator_post'
          ..giftReceiverName = 'muwan'
          ..showGiftFloat = true;
        addTearDown(state.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [GiftFloat(state: state)],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LiveGiftPickerSheet), findsOneWidget);
        expect(find.text('Send a gift to support muwan!'), findsOneWidget);
        expect(find.text('Rose'), findsOneWidget);
      },
    );
  });
}
