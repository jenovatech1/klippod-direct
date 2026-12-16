import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/models/clip_models.dart';
import 'package:klippod/services/render_output_validation.dart';

void main() {
  VideoSourceInfo info(int ms, {int width = 720, int size = 100}) =>
      VideoSourceInfo(
        duration: Duration(milliseconds: ms),
        width: width,
        height: 1280,
        sizeBytes: size,
      );
  test('86-second request rejects a successful but 30-second encode', () {
    expect(
      () => validateRenderOutput(
        info(30000),
        expectedDuration: const Duration(seconds: 86),
      ),
      throwsFormatException,
    );
  });
  test('codec rounding is accepted', () {
    validateRenderOutput(
      info(86034),
      expectedDuration: const Duration(seconds: 86),
      expectedWidth: 720,
      expectedHeight: 1280,
    );
  });
  test('wrong aspect ratio and empty file are rejected', () {
    expect(
      () => validateRenderOutput(
        info(86000, width: 1280),
        expectedDuration: const Duration(seconds: 86),
        expectedWidth: 720,
      ),
      throwsFormatException,
    );
    expect(
      () => validateRenderOutput(
        info(86000, size: 0),
        expectedDuration: const Duration(seconds: 86),
      ),
      throwsFormatException,
    );
  });
  test('expected duration can include an intentional title intro', () {
    validateRenderOutput(
      info(89010),
      expectedDuration: const Duration(seconds: 89),
    );
  });
  test('short clips do not accept a missing half second', () {
    expect(
      () => validateRenderOutput(
        info(500),
        expectedDuration: const Duration(seconds: 1),
      ),
      throwsFormatException,
    );
  });
}
