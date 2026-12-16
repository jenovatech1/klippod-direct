import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../services/html_motion_service.dart';

const htmlMotionCaptureChannel = MethodChannel(
  'com.jenovatech.klippod/webview_capture',
);

/// WebView that loads a generated HTML Motion document (laid out at its design size).
WebViewController buildHtmlMotionController(
  String html,
  String aspect, {
  Completer<void>? loaded,
}) {
  final controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0xFF0B1220))
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (_) {
          if (loaded != null && !loaded.isCompleted) loaded.complete();
        },
      ),
    );
  final platform = controller.platform;
  if (platform is AndroidWebViewController) {
    unawaited(platform.setUseWideViewPort(true).catchError((_) {}));
  }
  unawaited(controller.loadHtmlString(htmlMotionWithViewport(html, aspect)));
  return controller;
}

Future<void> seekHtmlMotion(WebViewController web, double t) async {
  await web.runJavaScript(
    'window.__klipPause && window.__klipPause(); '
    'window.__klipSeek && window.__klipSeek(${t.toStringAsFixed(3)});',
  );
}

/// Waits until the injected seek contract is installed (desktop `onIframeLoad`).
Future<void> waitHtmlMotionReady(WebViewController web) async {
  for (var i = 0; i < 40; i++) {
    try {
      final r = await web.runJavaScriptReturningResult(
        "(typeof window.__klipSeek==='function' && window.__klipReady===true)",
      );
      if (r.toString() == 'true') return;
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw Exception('HTML B-roll belum punya __klipSeek');
}

Future<Uint8List> capturePngFromWebView() async {
  final shot = await htmlMotionCaptureChannel.invokeMethod<Uint8List>('capture');
  if (shot == null || shot.isEmpty) {
    throw Exception('WebView tidak bisa screenshot.');
  }
  return shot;
}

Future<Uint8List> pngToRgba(Uint8List png, int w, int h) async {
  final codec = await ui.instantiateImageCodec(
    png,
    targetWidth: w,
    targetHeight: h,
  );
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  frame.image.dispose();
  if (data == null) throw Exception('Frame gagal');
  return data.buffer.asUint8List();
}

/// Port `exportHtmlMotionBrollSilentMp4`: render a generated hit into a silent MP4 via the
/// on-screen WebView capture path (a modal host keeps the WebView attached while capturing).
Future<File> renderHtmlMotionSilentMp4({
  required BuildContext context,
  required HtmlMotionService service,
  required String html,
  required double durationSec,
  String aspect = 'portrait',
  int fps = 10,
  void Function(double progress)? onProgress,
}) async {
  final landscape = aspect == 'landscape';
  final duration = durationSec.clamp(4.2, 6.8).toDouble();
  final w = landscape ? 960 : 540;
  final h = landscape ? 540 : 960;
  final frames = math.max(1, (duration * fps).ceil());

  final loaded = Completer<void>();
  final controller = buildHtmlMotionController(html, aspect, loaded: loaded);
  final label = ValueNotifier<String>('Render HTML Motion…');
  final navigator = Navigator.of(context, rootNavigator: true);
  var dialogOpen = true;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(
          backgroundColor: const Color(0xFF0B1220),
          insetPadding: const EdgeInsets.all(24),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: landscape ? 320 : 220,
                  height: landscape ? 180 : 391,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: WebViewWidget(controller: controller),
                  ),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String>(
                  valueListenable: label,
                  builder: (_, text, __) =>
                      Text(text, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      dialogOpen = false;
    }),
  );

  Directory? dir;
  try {
    await loaded.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw Exception('Iframe HTML timeout'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await waitHtmlMotionReady(controller);
    onProgress?.call(0.05);

    dir = Directory(
      p.join(
        (await getTemporaryDirectory()).path,
        'html_motion_broll_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await dir.create(recursive: true);
    final raw = File(p.join(dir.path, 'frames.rgba'));
    final sink = raw.openWrite();
    try {
      for (var i = 0; i < frames; i++) {
        final t = math.min(duration, i / fps);
        await seekHtmlMotion(controller, t);
        final err = await controller.runJavaScriptReturningResult(
          'window.__klipError||""',
        );
        final errText = err.toString().replaceAll('"', '').trim();
        if (errText.isNotEmpty) throw Exception('Animasi HTML: $errText');
        await Future<void>.delayed(const Duration(milliseconds: 120));
        sink.add(await pngToRgba(await capturePngFromWebView(), w, h));
        label.value = 'Frame ${i + 1}/$frames';
        onProgress?.call(0.05 + 0.8 * (i + 1) / frames);
      }
    } finally {
      await sink.close();
    }
    label.value = 'Encode video…';
    final out = await service.encodeFromFrames(
      framesDir: dir,
      width: w,
      height: h,
      fps: fps,
      frameCount: frames,
    );
    onProgress?.call(1);
    return out;
  } finally {
    if (dialogOpen && navigator.mounted) navigator.pop();
    try {
      await dir?.delete(recursive: true);
    } catch (_) {}
  }
}
