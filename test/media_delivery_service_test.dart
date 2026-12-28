import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/services/media_delivery_service.dart';

void main() {
  group('MediaDeliveryService security boundaries', () {
    final service = MediaDeliveryService.instance;

    test('blocks financial endpoints from public CDN caching', () {
      expect(
        service.isPublicCacheEligible(
          'https://ayvescksetiuekoyfqar.supabase.co/functions/v1/finance-engine',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/functions/v1/payment-webhook',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/functions/v1/pesapal-ipn',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/functions/v1/mtn-disbursement-callback',
        ),
        isFalse,
      );
    });

    test('blocks signed, authenticated, KYC, identity, and receipt URLs', () {
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/sign/community-media/a.jpg?token=abc',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/authenticated/avatars/u1.png',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/kyc-docs/id.jpg',
        ),
        isFalse,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/listing-photos/receipt_123.pdf',
        ),
        isFalse,
      );
    });

    test('allows eligible public media buckets', () {
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/community-media/post1.jpg',
        ),
        isTrue,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/listing-photos/p1.webp',
        ),
        isTrue,
      );
      expect(
        service.isPublicCacheEligible(
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/avatars/user1.png',
        ),
        isTrue,
      );
    });

    test('tracks fallback telemetry and returns origin URL when flag is unset', () {
      const origin =
          'https://lzdtrmjcwzalckszdzpt.supabase.co/storage/v1/object/public/community-media/p.jpg';
      expect(
        service.resolveUrl(origin, variant: MediaVariant.feedThumb),
        equals(origin),
      );
      final before = service.getMetricsSnapshot()['originFallbacks'] as int;
      service.recordOriginFallback('https://media.necxa.app/test.jpg');
      final after = service.getMetricsSnapshot()['originFallbacks'] as int;
      expect(after, equals(before + 1));
    });
  });
}
