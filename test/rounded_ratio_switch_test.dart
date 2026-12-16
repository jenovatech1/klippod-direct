import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/state/clip_form.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final ratio in RatioOption.values) {
    test('Rounded to ${ratio.name} respects the selected ratio', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final notifier = ClipFormNotifier(PrefsService());
      addTearDown(notifier.dispose);
      for (var i = 0; i < 100 && !notifier.state.prefsLoaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(notifier.state.prefsLoaded, isTrue);
      notifier.setLayoutTemplate(ClipLayoutTemplate.roundedCornerVideo);
      final originalStyle = notifier.state.subtitleStyle;
      notifier.setRatio(ratio);
      expect(notifier.state.ratio, ratio);
      expect(notifier.state.includeSubtitles, isTrue);
      expect(notifier.state.subtitleStyle.textColor, originalStyle.textColor);
      expect(
        notifier.state.subtitleStyle.subtitleOffsetMs,
        originalStyle.subtitleOffsetMs,
      );
      expect(
        notifier.state.layoutTemplate,
        ratio == RatioOption.rounded
            ? ClipLayoutTemplate.roundedCornerVideo
            : ClipLayoutTemplate.none,
      );
      expect(
        notifier.state.subtitleStyle.captionStyle,
        ratio == RatioOption.rounded
            ? SubtitleCaptionStyle.roundedStory
            : SubtitleCaptionStyle.basic,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
  }
}
