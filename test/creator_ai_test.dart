import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/services/creator_ai.dart';
import 'package:klippod/services/groq_service.dart';

void main() {
  test('Word timings, unicode and separate sentences', () {
    final result = timedCues([
      {
        'text': 'Olá dunia!',
        'annotations': [
          {'type': 'word_info', 'end_offset': '0.5s', 'end_index': 4},
          {
            'type': 'word_info',
            'start_offset': '0.51s',
            'end_offset': '1.4s',
            'text': 'dunia!',
          },
          {
            'type': 'word_info',
            'start_offset': '1.5s',
            'end_offset': '2s',
            'text': 'Tes',
          },
        ],
      },
    ]);
    expect(result.cues.first.text, 'Olá dunia!');
    expect(result.cues.last.start.inMilliseconds, 1500);
    expect(result.cues.first.wordTimings!.length, 2);
  });
  test(
    'Reject missing word timings',
    () => expect(() => timedCues([]), throwsFormatException),
  );
  test(
    'Preserve optional Cloudflare model',
    () => expect(GroqService.normalizeClipModelId('cf-gemma'), 'cf-gemma'),
  );
  test(
    'Reject missing YouTube URL before any upload',
    () => expect(agentVideo('', null, ''), throwsFormatException),
  );
}
