import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:klippod/ui/klippod_credits.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/klippod_ai.dart';
import 'package:klippod/services/groq_service.dart';
import 'package:klippod/services/prefs_service.dart';
import 'package:klippod/services/project_defaults.dart';
import 'package:klippod/state/clip_form.dart';
import 'package:klippod/models/clip_models.dart';

class SimulatedAudio extends KlippodAi {
  SimulatedAudio(http.Client c) : super(client: c);
  @override
  Future<Directory> temporaryFolder() =>
      Directory.systemTemp.createTemp('credit_test_');
  @override
  Future<Uint8List> readAudio(
    File source,
    File pcm,
    int startMs,
    int spanMs,
  ) async => Uint8List(spanMs * 32);
}

void main() {
  testWidgets('Offer once per build without forcing a login', (tester) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Direct',
      packageName: 'direct',
      version: '2',
      buildNumber: '99',
      buildSignature: '',
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('home'))),
    );
    final ctx = tester.element(find.text('home'));
    final shown = offerKlippodAi(ctx, () => true);
    await tester.pumpAndSettle();
    expect(find.text('Masuk dengan email'), findsOneWidget);
    await tester.tap(find.text('Nanti'));
    await tester.pumpAndSettle();
    await shown;
    await offerKlippodAi(ctx, () => true);
    await tester.pumpAndSettle();
    expect(find.text('Masuk dengan email'), findsNothing);
  });
  test(
    'Update restores mode, network failure keeps session, expiry clears it',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'klippod.ai.session.v1': 'demo',
        'klippod.ai.enabled': '1',
      });
      var state = 0;
      final ai = KlippodAi(
        client: MockClient((r) async {
          if (state == 0) throw const SocketException('offline');
          if (state == 1) return http.Response('{"seconds":0}', 200);
          return http.Response('{"error":"login_required"}', 401);
        }),
      );
      await ai.restore();
      expect(ai.connected && ai.enabled, true);
      state = 1;
      await ai.balance();
      expect(ai.seconds, 0);
      expect(ai.enabled, true);
      state = 2;
      await expectLater(ai.balance(), throwsA(isA<AiProblem>()));
      expect(ai.connected, false);
      expect(ai.enabled, false);
      expect(ai.expired, true);
    },
  );
  testWidgets(
    'QRIS waits for confirmation and reloads shared balance after payment',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      var payments = 0, paid = false;
      final service = KlippodAi(
        client: MockClient((r) async {
          http.Response ok(Map d) => http.Response(jsonEncode(d), 200);
          if (r.url.path == '/login') return ok({'token': 'demo'});
          if (r.url.path == '/balance')
            return ok({'seconds': paid ? 18000 : 0});
          final d = jsonDecode(r.body);
          if (d['action'] == 'quote')
            return ok({
              'state': 'quote',
              'minutes': 300,
              'price': 15000,
              'total': 15105,
            });
          if (d['action'] == 'pay') {
            expect(d['id'].length, 36);
            expect(d['total'], 15105);
            payments++;
            return ok({
              'state': 'pending',
              'qr': 'TEST',
              'id': 'q1',
              'total': 15105,
              'expires': DateTime.now().millisecondsSinceEpoch + 60000,
            });
          }
          if (d['id'] == 'q1') {
            paid = true;
            return ok({'state': 'paid'});
          }
          return ok({
            'state': 'select',
            'plans': [
              {'minutes': 300, 'price': 15000},
            ],
          });
        }),
      );
      await service.login('test@example.com', '123456');
      await tester.pumpWidget(MaterialApp(home: CreditPage(service: service)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('300 menit'));
      await tester.pumpAndSettle();
      expect(payments, 0);
      await tester.tap(find.text('Buat QRIS · Rp15.105'));
      await tester.pumpAndSettle();
      expect(payments, 1);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(service.seconds, 18000);
      expect(payments, 1);
    },
  );
  test(
    'Groq switches after long limit and reuses complete parts only',
    () async {
      final f = File('pubspec.yaml');
      int calls = 0;
      final service = GroqService(
        client: MockClient((r) async {
          if (++calls == 1)
            return http.Response('', 429, headers: {'retry-after': '500'});
          return http.Response(
            jsonEncode({
              'text': 'Hari ini saya ingin berbicara.',
              'segments': [
                {
                  'start': 0,
                  'end': 3,
                  'text': 'Hari ini saya ingin berbicara.',
                },
              ],
            }),
            200,
          );
        }),
      );
      for (int i = 0; i < 2; i++) {
        await service.transcribeAudio(
          audioFile: f,
          apiKey: 'test',
          model: 'whisper-large-v3-turbo',
        );
      }
      expect(calls, 2);
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });
  test(
    'No subtitle survives template changes, defaults and YouTube metadata',
    () async {
      final n = ClipFormNotifier(PrefsService());
      addTearDown(n.dispose);
      for (int i = 0; i < 100 && !n.state.prefsLoaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      n.toggleSubtitles(false);
      n.setLayoutTemplate(ClipLayoutTemplate.roundedCornerVideo);
      expect(n.state.includeSubtitles, false);
      n.applyImportedTranscript(
        full: const TranscriptResult(text: 'test', cues: []),
        perClip: {},
      );
      expect(n.state.includeSubtitles, false);
      n.toggleSubtitles(true);
      expect(n.state.includeSubtitles, true);
      await n.applyProjectDefaults(
        const ProjectDefaults(captionPresetId: kNoSubtitlePresetId),
      );
      expect(n.state.includeSubtitles, false);
    },
  );
  test('audio chunks cover all milliseconds including subsecond tail', () {
    for (final ms in [15000, 300000, 300001, 600907, 3600000, 7200000]) {
      final parts = KlippodAi.chunks(ms);
      expect(parts.reduce((a, b) => a + b), ms);
      expect(parts.every((v) => v >= 1000 && v <= 300000), true);
    }
  });
  test('Groq respects short retry-after, skips long or daily waits', () {
    int? retry(String header, [String body = '']) => whisperRetrySeconds(
      http.Response(body, 429, headers: {'retry-after': header}),
    );
    expect(retry('1.7'), 2);
    expect(retry('60'), 60);
    expect(retry('79'), null);
    expect(retry('25', 'audio seconds per day'), null);
  });
  test(
    'shared login, credit opt-in, retry does not charge earlier audio twice',
    () async {
      final ids = <String>{};
      var fail = true, analyses = 0;
      final ai = SimulatedAudio(
        MockClient((r) async {
          http.Response ok(Map data) => http.Response(jsonEncode(data), 200);
          if (r.url.path == '/login') return ok({'token': 'demo'});
          expect(r.headers['Authorization'], 'Bearer demo');
          if (r.url.path == '/balance') return ok({'seconds': 18000});
          final id = r.headers['Idempotency-Key']!;
          if (r.url.path == '/transcribe') {
            if (ids.isNotEmpty && !ids.contains(id) && fail) {
              fail = false;
              return http.Response(
                '{"error":"transcription_failed_refunded"}',
                502,
              );
            }
            ids.add(id);
            return ok({
              'text': 'halo',
              'words': [
                {'start': 0, 'end': 1, 'word': 'halo'},
              ],
            });
          }
          expect(r.url.path, '/moments');
          analyses++;
          final input = jsonDecode(r.body);
          if (analyses == 1) {
            expect(input['parts'], ids.toList());
            expect(input['count'], 5);
          } else {
            expect(input['previous'], isNotEmpty);
            expect(input.containsKey('parts'), false);
            expect(input['count'], analyses == 2 ? 2 : 5);
          }
          return ok({
            'clips': [
              {
                'start': 300,
                'end': 319,
                'title': 'test',
                'score': 92,
                'hook': 'intro',
              },
            ],
          });
        }),
      );
      await ai.login('demo@example.com', '123456');
      expect(ai.enabled, false);
      await ai.use(true);
      Future<AiResult> run() => ai.analyze(
        File('pubspec.yaml'),
        Duration.zero,
        const Duration(seconds: 320),
      );
      await expectLater(run(), throwsA(isA<AiProblem>()));
      expect(analyses, 0);
      expect(ids.length, 1);
      final result = await run();
      await ai.analyze(
        File("pubspec.yaml"),
        Duration.zero,
        const Duration(seconds: 320),
        count: 2,
      );
      expect(await ai.more(result.transcript, []), hasLength(1));
      expect(analyses, 3);
      expect(ids.length, 2);
      expect(result.clips.single.start, const Duration(seconds: 300));
      expect(
        result.transcript.cues.last.wordTimings!.single.start,
        const Duration(seconds: 300),
      );
    },
  );
}
