import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/utils/tiktok_caption.dart';

void main() {
  test('appends Sumber line when sourceChannel is set', () {
    final text = buildTikTokCaption(
      const TikTokCaptionInput(
        hookText: 'Hook singkat',
        sourceChannel: 'Nama Channel',
      ),
    );
    expect(text.contains('Sumber: Nama Channel'), isTrue);
  });

  test('skips Sumber when channel missing or youtube', () {
    expect(
      buildTikTokCaption(const TikTokCaptionInput(hookText: 'Hook'))
          .contains('Sumber:'),
      isFalse,
    );
    expect(
      buildTikTokCaption(
        const TikTokCaptionInput(hookText: 'Hook', sourceChannel: 'YouTube'),
      ).contains('Sumber:'),
      isFalse,
    );
  });
}
