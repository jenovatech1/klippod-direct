import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klippod/services/local_whisper_service.dart';
import 'package:klippod/services/video_pipeline.dart';

const _modelSize = 147951465;
const _ggmlMagic = [0x6c, 0x6d, 0x67, 0x67];

class _DownloadClient extends MockClient {
  bool closed = false;

  _DownloadClient(super.handler) : super.streaming();

  @override
  void close() {
    closed = true;
    super.close();
  }
}

Future<void> _writeSizedFile(File file, int length, List<int> header) async {
  final handle = await file.open(mode: FileMode.write);
  try {
    await handle.writeFrom(header);
    await handle.truncate(length);
  } finally {
    await handle.close();
  }
}

Stream<List<int>> _completeModel() async* {
  yield _ggmlMagic;
  final block = Uint8List(1024 * 1024);
  var remaining = _modelSize - _ggmlMagic.length;
  while (remaining > 0) {
    final length = remaining < block.length ? remaining : block.length;
    yield length == block.length
        ? block
        : Uint8List.sublistView(block, 0, length);
    remaining -= length;
  }
}

void main() {
  late Directory directory;
  late File model;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('klippod-whisper-test-');
    model = File('${directory.path}${Platform.pathSeparator}ggml-base.bin');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  LocalWhisperService service({http.Client Function()? clientFactory}) {
    return LocalWhisperService(
      pipeline: VideoPipeline(),
      modelPathProvider: () async => model.path,
      downloadClientFactory: clientFactory,
    );
  }

  test('unavailable model path is reported as not installed', () async {
    final unavailable = LocalWhisperService(
      pipeline: VideoPipeline(),
      modelPathProvider: () async => throw const FileSystemException('no path'),
    );

    expect(await unavailable.isInstalled(), isFalse);
  });

  test('legacy partial model larger than 20 MB is not installed', () async {
    await _writeSizedFile(model, 24 * 1024 * 1024, _ggmlMagic);

    expect(await service().isInstalled(), isFalse);
  });

  test('an unfinished .part file is never treated as installed', () async {
    await _writeSizedFile(File('${model.path}.part'), _modelSize, _ggmlMagic);

    expect(await service().isInstalled(), isFalse);
  });

  test('wrong GGML header is rejected even with the expected size', () async {
    await _writeSizedFile(model, _modelSize, [0, 0, 0, 0]);

    expect(await service().isInstalled(), isFalse);
  });

  test(
    'install preserves a complete model without requesting download',
    () async {
      await _writeSizedFile(model, _modelSize, _ggmlMagic);
      final installer = service(
        clientFactory: () => throw StateError('must not download'),
      );

      await installer.install();

      expect(await installer.isInstalled(), isTrue);
      expect(await model.length(), _modelSize);
    },
  );

  test(
    'wrong Content-Length preserves the old file and cleans partial',
    () async {
      await model.writeAsString('old partial');
      final partial = File('${model.path}.part');
      await partial.writeAsString('interrupted previous attempt');
      final client = _DownloadClient((request, body) async {
        return http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
          contentLength: 3,
        );
      });

      await expectLater(
        service(clientFactory: () => client).install(),
        throwsA(isA<Exception>()),
      );

      expect(await model.readAsString(), 'old partial');
      expect(await partial.exists(), isFalse);
      expect(client.closed, isTrue);
    },
  );

  test('stream failure closes download and removes unfinished file', () async {
    final client = _DownloadClient((request, body) async {
      final stream = Stream<List<int>>.multi((controller) {
        controller.add(_ggmlMagic);
        controller.addError(const SocketException('connection dropped'));
        controller.close();
      });
      return http.StreamedResponse(stream, 200, contentLength: _modelSize);
    });

    await expectLater(
      service(clientFactory: () => client).install(),
      throwsA(isA<SocketException>()),
    );

    expect(await model.exists(), isFalse);
    expect(await File('${model.path}.part').exists(), isFalse);
    expect(client.closed, isTrue);
  });

  test('short response without Content-Length is not published', () async {
    final client = _DownloadClient((request, body) async {
      return http.StreamedResponse(Stream.value(_ggmlMagic), 200);
    });

    await expectLater(
      service(clientFactory: () => client).install(),
      throwsA(isA<Exception>()),
    );

    expect(await model.exists(), isFalse);
    expect(await File('${model.path}.part').exists(), isFalse);
    expect(client.closed, isTrue);
  });

  test(
    'complete download replaces an old file only after validation',
    () async {
      await model.writeAsString('old partial');
      final client = _DownloadClient((request, body) async {
        expect(await model.readAsString(), 'old partial');
        return http.StreamedResponse(
          _completeModel(),
          200,
          contentLength: _modelSize,
        );
      });
      final installer = service(clientFactory: () => client);
      var checkedDownload = false;

      await installer.install(
        onProgress: (progress, label) {
          if (progress > 0.02 && progress < 1) {
            checkedDownload = true;
            expect(model.readAsStringSync(), 'old partial');
          }
        },
      );

      expect(checkedDownload, isTrue);
      expect(await installer.isInstalled(), isTrue);
      expect(await File('${model.path}.part').exists(), isFalse);
      expect(client.closed, isTrue);
    },
  );
}
