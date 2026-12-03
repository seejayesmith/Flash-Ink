import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/widgets/flash_image.dart';

void main() {
  group('FlashImage.computeCacheKey', () {
    test('normalizes Places v1 media URLs across widths and API keys', () {
      const url800 =
          'https://places.googleapis.com/v1/places/ChIJ123/photos/AXCi456/media?maxWidthPx=800&key=KEY_A';
      const url1000 =
          'https://places.googleapis.com/v1/places/ChIJ123/photos/AXCi456/media?maxWidthPx=1000&key=KEY_B';

      final keyA = FlashImage.computeCacheKey(url800);
      final keyB = FlashImage.computeCacheKey(url1000);

      expect(keyA, 'places_photo:/v1/places/ChIJ123/photos/AXCi456/media');
      expect(keyA, equals(keyB));
      expect(
        FlashImage.computeCacheKey('  $url800 \n'),
        equals(keyA),
      );
    });

    test('normalizes legacy Places photo URLs by photo_reference', () {
      const url400 =
          'https://maps.googleapis.com/maps/api/place/photo?maxwidth=400&photo_reference=ref_abc&key=KEY_A';
      const url900 =
          'https://maps.googleapis.com/maps/api/place/photo?maxwidth=900&photo_reference=ref_abc&key=KEY_B';

      final keyA = FlashImage.computeCacheKey(url400);
      final keyB = FlashImage.computeCacheKey(url900);

      expect(keyA, 'places_photo_legacy:ref_abc');
      expect(keyA, equals(keyB));
    });

    test('returns null for non-Places URLs so default URL cache key is used', () {
      expect(
        FlashImage.computeCacheKey(
          'https://images.unsplash.com/photo-1598371839696-5c5bb00bdc28',
        ),
        isNull,
      );
      expect(
        FlashImage.computeCacheKey(
          'https://firebasestorage.googleapis.com/v0/b/flash-ink/o/studio.jpg?alt=media&token=123',
        ),
        isNull,
      );
      expect(FlashImage.computeCacheKey('assets/images/tattoo_setup.png'), isNull);
    });
  });
}
