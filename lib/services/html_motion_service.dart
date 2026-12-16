import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_16kb/ffmpeg_kit.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/html_motion_broll_prompt.dart';
import '../utils/html_motion_prompt.dart';
import 'gemini_service.dart';
import 'html_motion_sfx.dart';
import 'html_motion_speech.dart' show AudioNarration;

class HtmlMotionResult {
  final String title;
  final double durationSec;
  final List<String> spoken;
  final List<double> beatTimes;
  final String aspect;
  final String html;
  final String provider;
  final String model;
  final List<MotionCue> sfxCues;

  const HtmlMotionResult({
    required this.title,
    required this.durationSec,
    required this.spoken,
    required this.beatTimes,
    required this.aspect,
    required this.html,
    required this.provider,
    this.model = '',
    this.sfxCues = const [],
  });

  HtmlMotionResult copyWith({String? aspect, String? provider, String? model}) {
    return HtmlMotionResult(
      title: title,
      durationSec: durationSec,
      spoken: spoken,
      beatTimes: beatTimes,
      aspect: aspect ?? this.aspect,
      html: html,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      sfxCues: sfxCues,
    );
  }
}

typedef _Parse = HtmlMotionResult Function(String text);

class _PromptBundle {
  final String system;
  final String user;
  final _Parse parse;
  final int maxOut;
  const _PromptBundle({
    required this.system,
    required this.user,
    required this.parse,
    required this.maxOut,
  });
}

class HtmlMotionService {
  final http.Client _client;
  HtmlMotionService({http.Client? client}) : _client = client ?? http.Client();

  Future<HtmlMotionResult> generate({
    required String topic,
    required String geminiKey,
    String aspect = 'portrait',
    AudioNarration? audioNarration,
    void Function(double progress, String label)? onProgress,
  }) async {
    onProgress?.call(0.08, 'Siapkan prompt…');
    final bundle = _fullBundle(topic, aspect, audioNarration);
    onProgress?.call(0.15, 'Kirim ke Gemini…');
    final result = await _geminiBundle(
      apiKey: geminiKey,
      bundle: bundle,
      onProgress: onProgress,
    );
    onProgress?.call(0.95, 'Siap preview');
    return result.copyWith(aspect: aspect);
  }

  /// Silent short motion graphic for a clip B-roll insert (`mode: "broll-hit"` desktop).
  Future<HtmlMotionResult> generateBrollHit({
    required String topic,
    required String geminiKey,
    String aspect = 'portrait',
    double durationSec = 5.5,
    void Function(double progress, String label)? onProgress,
  }) async {
    final bundle = _brollBundle(topic, aspect, durationSec);
    final result = await _geminiBundle(
      apiKey: geminiKey,
      bundle: bundle,
      onProgress: onProgress,
    );
    return result.copyWith(aspect: aspect);
  }

  _PromptBundle _fullBundle(
    String topic,
    String aspect,
    AudioNarration? audioNarration,
  ) {
    return _PromptBundle(
      system: kHtmlMotionSystemPrompt,
      user:
          buildHtmlMotionUserPrompt(topic: topic, aspect: aspect) +
          (audioNarration != null
              ? '\nEXISTING AUDIO — do not write new narration. Copy spoken, beatTimes and durationSec EXACTLY from this JSON. Design each scene for the corresponding recorded words and absolute times. This overrides default duration and beat count:\n${jsonEncode(audioNarration.toJson())}'
              : ''),
      parse: (text) {
        final parsed = parseHtmlMotionJson(text);
        if (audioNarration != null &&
            (jsonEncode(parsed.spoken) != jsonEncode(audioNarration.spoken) ||
                jsonEncode(parsed.beatTimes) !=
                    jsonEncode(audioNarration.beatTimes) ||
                parsed.durationSec != audioNarration.durationSec)) {
          throw Exception(
            'Salin spoken, beatTimes dan durationSec audio upload persis tanpa perubahan.',
          );
        }
        return HtmlMotionResult(
          title: parsed.title,
          durationSec: parsed.durationSec,
          spoken: parsed.spoken,
          beatTimes: parsed.beatTimes,
          aspect: 'portrait',
          html: ensureSeekableHtml(
            addMotionPresentation(parsed.html, parsed.beatTimes),
            parsed.durationSec,
          ),
          provider: '',
          sfxCues: parsed.sfxCues,
        );
      },
      maxOut: 65536,
    );
  }

  _PromptBundle _brollBundle(String topic, String aspect, double durationSec) {
    return _PromptBundle(
      system: kHtmlMotionBrollHitSystemPrompt,
      user: buildHtmlMotionBrollHitUserPrompt(topic, aspect, durationSec),
      parse: (text) {
        final parsed = finalizeBrollHitHtml(parseHtmlMotionBrollHitJson(text));
        return parsed;
      },
      maxOut: 24000,
    );
  }

  Future<File> encodeFromFrames({
    required Directory framesDir,
    File? audio,
    required int width,
    required int height,
    required int fps,
    required int frameCount,
  }) async {
    final out = File(
      p.join(
        (await getTemporaryDirectory()).path,
        'html_motion_${DateTime.now().microsecondsSinceEpoch}.mp4',
      ),
    );
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgba',
      '-s',
      '${width}x$height',
      '-r',
      '$fps',
      '-i',
      p.join(framesDir.path, 'frames.rgba'),
      if (audio != null) ...['-i', audio.path],
      '-frames:v',
      '$frameCount',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      if (audio != null) ...['-c:a', 'aac', '-shortest'] else '-an',
      '-movflags',
      '+faststart',
      out.path,
    ]);
    final rc = await session.getReturnCode();
    if (rc == null || !rc.isValueSuccess() || !await out.exists()) {
      throw Exception('Gagal encode HTML Motion.');
    }
    return out;
  }

  /// Port `tryGemini` (route.ts): model fallbacks + feed validation error back to the model.
  Future<HtmlMotionResult> _geminiBundle({
    required String apiKey,
    required _PromptBundle bundle,
    void Function(double progress, String label)? onProgress,
  }) async {
    final models = [
      GeminiService.defaultTextModel,
      ...GeminiService.fallbackTextModels,
    ];
    final prompt = '${bundle.system}\n\n${bundle.user}';
    String? last;
    for (var i = 0; i < models.length; i++) {
      final model = models[i];
      final short = model.replaceFirst('gemini-', '');
      onProgress?.call(
        0.18 + 0.2 * i,
        'Gemini $short menulis HTML (bisa 1–3 menit)…',
      );
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeComponent(apiKey)}',
        );
        final contents = <Map<String, dynamic>>[
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
            ],
          },
          if (last != null)
            {
              'role': 'user',
              'parts': [
                {
                  'text':
                      'Previous attempt failed validation or request: ${last.substring(0, math.min(600, last.length))}. Return a complete valid document with matching beatTimes and spoken.',
                },
              ],
            },
        ];
        final res = await _client
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': contents,
                'generationConfig': {
                  'temperature': 0.85,
                  'responseMimeType': 'application/json',
                  'maxOutputTokens': bundle.maxOut,
                },
              }),
            )
            .timeout(const Duration(seconds: 180));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          last = 'Gemini $short gagal (${res.statusCode})';
          if (res.statusCode == 401 || res.statusCode == 403) break;
          continue;
        }
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final candidates = json['candidates'] as List?;
        final candidate = (candidates == null || candidates.isEmpty)
            ? null
            : candidates.first as Map?;
        if (candidate?['finishReason'] == 'MAX_TOKENS') {
          throw Exception(
            'HTML terpotong karena batas output. Gunakan kode lebih ringkas.',
          );
        }
        final parts = (candidate?['content'] as Map?)?['parts'] as List? ?? const [];
        final buf = StringBuffer();
        for (final part in parts) {
          if (part is Map && part['text'] is String) {
            buf.write(part['text']);
          }
        }
        final text = buf.toString().trim();
        if (text.isEmpty) {
          last = 'Gemini $short kosong';
          continue;
        }
        onProgress?.call(0.88, 'Parse HTML…');
        final parsed = bundle.parse(text);
        return parsed.copyWith(provider: 'Gemini', model: model);
      } on TimeoutException {
        last = 'Gemini $short timeout (3 menit). Coba topik lebih pendek.';
        break;
      } catch (e) {
        last = e.toString().replaceFirst('Exception: ', '');
      }
    }
    throw Exception('HTML Motion gagal: $last');
  }
}

// ── Parse (desktop parse.ts / parse-broll-hit.ts) ───────────────────────────

String _stripFence(String text) {
  final trimmed = text.trim();
  final matches = RegExp(
    r'```(?:json|html)?\s*([\s\S]*?)\s*```',
    caseSensitive: false,
  ).allMatches(trimmed).toList();
  final last = matches.isEmpty ? null : matches.last.group(1)?.trim();
  return (last != null && last.isNotEmpty) ? last : trimmed;
}

double _jsNumber(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final t = v.trim();
    if (t.isEmpty) return 0;
    return double.tryParse(t) ?? double.nan;
  }
  if (v == null) return 0;
  return double.nan;
}

String _jsString(Object? v, String fallback) {
  if (v == null) return fallback;
  if (v is String) return v.isEmpty ? fallback : v;
  if (v == false || v == 0) return fallback;
  return v.toString();
}

Map<String, dynamic> _decodeJsonObject(String cleaned, String notObjectMsg) {
  dynamic parsed;
  try {
    parsed = jsonDecode(cleaned);
  } catch (_) {
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw Exception('AI tidak mengembalikan JSON yang valid.');
    }
    parsed = jsonDecode(cleaned.substring(start, end + 1));
  }
  if (parsed is! Map) throw Exception(notObjectMsg);
  return Map<String, dynamic>.from(parsed);
}

String _extractHtml(Map<String, dynamic> obj, String cleaned) {
  var html = _jsString(obj['html'], '').trim();
  if (html.isEmpty && obj['document'] is String) {
    html = (obj['document'] as String).trim();
  }
  if (!html.startsWith('<')) {
    // sometimes model puts html outside json — last resort
    final m = RegExp(
      r'<!DOCTYPE html>|<html[\s>]',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (m != null) html = cleaned.substring(m.start).trim();
  }
  return html;
}

String _slice(String s, int n) => s.length <= n ? s : s.substring(0, n);

HtmlMotionResult parseHtmlMotionJson(String raw) {
  final cleaned = _stripFence(raw);
  final obj = _decodeJsonObject(
    cleaned,
    'Respons HTML Motion harus berupa objek JSON.',
  );
  final titleRaw = _slice(_jsString(obj['title'], 'HTML Motion').trim(), 160);
  final title = titleRaw.isEmpty ? 'HTML Motion' : titleRaw;
  final durationSec = _jsNumber(obj['durationSec']);
  if (!durationSec.isFinite || durationSec < 5 || durationSec > 90) {
    throw Exception('Durasi HTML harus 5–90 detik.');
  }
  final spoken = obj['spoken'] is List
      ? (obj['spoken'] as List)
            .map((s) => _jsString(s, '').trim())
            .where((s) => s.isNotEmpty)
            .take(20)
            .toList()
      : <String>[];
  final html = _extractHtml(obj, cleaned);
  if (html.isEmpty || html.length < 80) {
    throw Exception('AI tidak menghasilkan dokumen HTML.');
  }
  if (spoken.isEmpty) {
    throw Exception(
      'Naskah suara kosong; AI harus menyertakan spoken untuk setiap adegan.',
    );
  }
  if (html.length > 160000) {
    throw Exception(
      'Dokumen HTML terlalu besar; sederhanakan geometri dan gunakan pengulangan untuk partikel.',
    );
  }
  // Backward compatibility for existing documents; new generation supplies exact boundaries.
  final weights = spoken
      .map((s) => math.max(1, s.split(RegExp(r'\s+')).length))
      .toList();
  final total = weights.fold<int>(0, (a, b) => a + b);
  final fallback = <double>[0];
  for (final w in weights) {
    fallback.add(fallback.last + w / total * durationSec);
  }
  fallback[fallback.length - 1] = durationSec;
  final Object? rawBeats = obj.containsKey('beatTimes')
      ? obj['beatTimes']
      : fallback;
  const beatErr =
      'beatTimes harus dimulai 0, berurutan, dan berakhir pada durationSec; satu rentang per kalimat.';
  if (rawBeats is! List || rawBeats.length != spoken.length + 1) {
    throw Exception(beatErr);
  }
  final beatTimes = <double>[];
  for (var i = 0; i < rawBeats.length; i++) {
    final t = rawBeats[i];
    if (t is! num || !t.isFinite) throw Exception(beatErr);
    if (i > 0 && t <= beatTimes[i - 1]) throw Exception(beatErr);
    beatTimes.add(t.toDouble());
  }
  if (beatTimes.first != 0 || (beatTimes.last - durationSec).abs() > .001) {
    throw Exception(beatErr);
  }
  return HtmlMotionResult(
    title: title,
    durationSec: durationSec,
    spoken: spoken,
    beatTimes: beatTimes,
    aspect: 'portrait',
    html: html,
    provider: '',
    sfxCues: parseMotionCues(obj['sfxCues'], durationSec),
  );
}

/// Parse AI JSON for silent B-roll hits (~5–6.5s, 1 beat).
HtmlMotionResult parseHtmlMotionBrollHitJson(String raw) {
  final cleaned = _stripFence(raw);
  final obj = _decodeJsonObject(
    cleaned,
    'Respons HTML Motion B-roll harus berupa objek JSON.',
  );
  final titleRaw = _slice(_jsString(obj['title'], 'Motion hit').trim(), 120);
  final title = titleRaw.isEmpty ? 'Motion hit' : titleRaw;
  var durationSec = _jsNumber(obj['durationSec']);
  if (!durationSec.isFinite) durationSec = 5.5;
  durationSec = math.min(6.5, math.max(4.5, durationSec));

  var spoken = obj['spoken'] is List
      ? (obj['spoken'] as List)
            .map((s) => _jsString(s, '').trim())
            .where((s) => s.isNotEmpty)
            .take(2)
            .toList()
      : <String>[];
  if (spoken.isEmpty) {
    final t = _slice(title, 40);
    spoken = [t.isEmpty ? 'hit' : t];
  }
  final html = _extractHtml(obj, cleaned);
  if (html.isEmpty || html.length < 80) {
    throw Exception('AI tidak menghasilkan dokumen HTML.');
  }
  if (html.length > 100000) {
    throw Exception('Dokumen HTML terlalu besar untuk B-roll hit.');
  }
  return HtmlMotionResult(
    title: title,
    durationSec: durationSec,
    spoken: [spoken.first],
    beatTimes: [0, durationSec],
    aspect: 'portrait',
    html: html,
    provider: '',
  );
}

HtmlMotionResult finalizeBrollHitHtml(HtmlMotionResult parsed) {
  final html = ensureSeekableHtml(
    addMotionPresentationBrollHit(parsed.html, parsed.beatTimes),
    parsed.durationSec,
  );
  return HtmlMotionResult(
    title: parsed.title,
    durationSec: parsed.durationSec,
    spoken: parsed.spoken,
    beatTimes: parsed.beatTimes,
    aspect: parsed.aspect,
    html: html,
    provider: parsed.provider,
    sfxCues: parsed.sfxCues,
  );
}

// ── Presentation / seek injection (desktop presentation.ts, parse.ts) ───────

final _bodyClose = RegExp(r'</body>', caseSensitive: false);

String _injectBeforeBodyClose(String html, String injection) =>
    html.replaceFirstMapped(_bodyClose, (_) => '$injection</body>');

List<int> _beatIndexes(String html) => [
  for (final m in RegExp(
    r'''data-klip-beat\s*=\s*["'](\d+)["']''',
    caseSensitive: false,
  ).allMatches(html))
    int.parse(m.group(1)!),
];

void _assertSceneRoot(String html) {
  if (!_bodyClose.hasMatch(html)) {
    throw Exception('HTML harus memiliki penutup body yang lengkap.');
  }
  if (!RegExp(r'''id\s*=\s*["']klip-scene["']''', caseSensitive: false)
      .hasMatch(html)) {
    throw Exception(
      'HTML harus memiliki satu root id="klip-scene" untuk visual, tanpa caption narasi.',
    );
  }
}

/// Transparent scene stage with one visible beat at a time. No narration subtitles.
String addMotionPresentation(String html, List<double> beatTimes) {
  _assertSceneRoot(html);
  final beats = _beatIndexes(html);
  if (beats.length != beatTimes.length - 1 ||
      beats.asMap().entries.any((e) => e.value != e.key)) {
    throw Exception(
      'Buat satu scene data-klip-beat="0", "1", dst. berurutan per beat narasi. Setiap scene punya visual dan highlight sendiri.',
    );
  }
  final data = jsonEncode({'beatTimes': beatTimes});
  return _injectBeforeBodyClose(
    html,
    _kPresentationInjection.replaceFirst('__DATA__', data),
  );
}

/// Layout B-roll: stage lebih ke atas (bukan dead-center).
String addMotionPresentationBrollHit(String html, List<double> beatTimes) {
  _assertSceneRoot(html);
  final beats = _beatIndexes(html);
  if (beats.length != beatTimes.length - 1 ||
      beats.asMap().entries.any((e) => e.value != e.key)) {
    throw Exception('Buat satu scene data-klip-beat="0" saja untuk B-roll hit.');
  }
  final data = jsonEncode({'beatTimes': beatTimes});
  return _injectBeforeBodyClose(
    html,
    _kBrollPresentationInjection.replaceFirst('__DATA__', data),
  );
}

const _kPresentationInjection = r'''<style data-klip-layout>
html,body{margin:0!important;width:100%!important;height:100%!important;background:transparent!important;color-scheme:light!important;overflow:hidden!important}
body::before,body::after{display:none!important}
#klip-scene{position:absolute!important;left:5%!important;top:10%!important;width:90%!important;height:80%!important;overflow:hidden!important;contain:paint;background:transparent!important;box-sizing:border-box!important}
#klip-scene > [data-klip-beat]{position:absolute;inset:0;width:100%;height:100%;box-sizing:border-box;background:transparent}
</style>
<script data-klip-presentation>
(function(){
  var data=__DATA__;
  function install(){
    var seek=window.__klipSeek;
    var scene=document.getElementById('klip-scene');
    var beats=Array.from(scene.querySelectorAll('[data-klip-beat]'));
    var adjusted=[];
    var displayOverrides=[];
    function overrideDisplay(beat,value){
      displayOverrides.push([beat,beat.style.getPropertyValue('display'),beat.style.getPropertyPriority('display')]);
      beat.style.setProperty('display',value,'important');
    }
    function containLabels(){
      if(!scene || !scene.querySelectorAll)return;
      var labels=Array.from(scene.querySelectorAll('*')).filter(function(el){
        return el.namespaceURI==='http://www.w3.org/1999/xhtml'&&!el.children.length&&el.textContent.trim()&&getComputedStyle(el).position==='absolute';
      });
      var occupied=[];
      labels.forEach(function(el){
        var r=el.getBoundingClientRect(), parent=el.offsetParent||scene, bounds=parent.getBoundingClientRect();
        if(!r.width||!r.height)return;
        var dx=Math.max(bounds.left-r.left,Math.min(0,bounds.right-r.right));
        var dy=Math.max(bounds.top-r.top,Math.min(0,bounds.bottom-r.bottom));
        var candidate={left:r.left+dx,right:r.right+dx,top:r.top+dy,bottom:r.bottom+dy};
        occupied.forEach(function(other){
          if(candidate.left<other.right+12&&candidate.right>other.left-12&&candidate.top<other.bottom+12&&candidate.bottom>other.top-12){
            var shift=other.bottom+12-candidate.top;
            if(candidate.bottom+shift<=bounds.bottom){dy+=shift;candidate.top+=shift;candidate.bottom+=shift;}
          }
        });
        if(dx||dy){adjusted.push([el,el.style.translate]);el.style.translate=dx+'px '+dy+'px';}
        occupied.push(candidate);
      });
    }
    window.__klipSeek=function(t){
      adjusted.forEach(function(item){item[0].style.translate=item[1];});adjusted=[];
      // Remove only host-owned overrides before the generated code measures or updates scenes.
      displayOverrides.forEach(function(item){
        if(item[1])item[0].style.setProperty('display',item[1],item[2]);
        else item[0].style.removeProperty('display');
      });displayOverrides=[];
      if(typeof seek!=='function')throw new Error('Animasi belum menyediakan fungsi seek.');
      seek(t);
      var i=data.beatTimes.findIndex(function(end,j){return j>0&&t<end;})-1;
      if(i<0)i=t<=0?0:data.beatTimes.length-2;
      beats.forEach(function(beat){
        if(Number(beat.getAttribute('data-klip-beat'))===i){
          // Preserve flex/grid layouts. A generated hidden default must not hide the active beat.
          if(getComputedStyle(beat).display==='none')overrideDisplay(beat,'block');
        }else overrideDisplay(beat,'none');
      });
      containLabels();
    };
  }
  if(document.readyState==='complete')install();else window.addEventListener('load',install,{once:true});
})();
</script>''';

const _kBrollPresentationInjection = r'''<style data-klip-layout>
html,body{margin:0!important;width:100%!important;height:100%!important;background:transparent!important;color-scheme:light!important;overflow:hidden!important}
body::before,body::after{display:none!important}
/* Upper-mid frame — avoid dead vertical center */
#klip-scene{position:absolute!important;left:5%!important;top:7%!important;width:90%!important;height:58%!important;overflow:hidden!important;contain:paint;background:transparent!important;box-sizing:border-box!important}
#klip-scene > [data-klip-beat]{position:absolute;inset:0;width:100%;height:100%;box-sizing:border-box;background:transparent;display:flex!important;flex-direction:column!important;align-items:center!important;justify-content:flex-start!important;padding-top:5%!important}
</style>
<script data-klip-presentation>
(function(){
  var data=__DATA__;
  function install(){
    var seek=window.__klipSeek;
    var scene=document.getElementById('klip-scene');
    var beats=Array.from(scene.querySelectorAll('[data-klip-beat]'));
    window.__klipSeek=function(t){
      if(typeof seek!=='function')throw new Error('Animasi belum menyediakan fungsi seek.');
      seek(t);
      var i=data.beatTimes.findIndex(function(end,j){return j>0&&t<end;})-1;
      if(i<0)i=t<=0?0:data.beatTimes.length-2;
      beats.forEach(function(beat){
        if(Number(beat.getAttribute('data-klip-beat'))===i)beat.style.removeProperty('display');
        else beat.style.setProperty('display','none','important');
      });
    };
  }
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',install);
  else install();
})();
</script>''';

/// Install after the document's own initialization, and expose failures rather than hiding them.
String ensureSeekableHtml(String html, double durationSec) {
  final d = durationSec.isFinite && durationSec != 0 ? durationSec : 18;
  final dText = d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  final inject = _kSeekInjection.replaceFirst('__D__', dText);
  if (_bodyClose.hasMatch(html)) {
    return _injectBeforeBodyClose(html, inject);
  }
  return '$html\n$inject';
}

const _kSeekInjection = r'''
<script data-klip-seek>
(function(){
  var D = __D__;
  window.__klipDuration = D;
  window.__klipReady = false;
  function animations(){return document.getAnimations ? document.getAnimations({subtree:true}) : [];}
  function pause(){animations().forEach(function(a){a.pause();});}
  function fallbackSeek(t){
    var list=animations(), svgs=Array.from(document.querySelectorAll('svg'));
    if(!list.length && !document.querySelector('animate,animateTransform,animateMotion'))throw new Error('HTML tidak memiliki fungsi seek atau animasi yang dapat dikendalikan.');
    list.forEach(function(a){a.pause();a.currentTime=t*1000;});
    svgs.forEach(function(svg){if(svg.pauseAnimations)svg.pauseAnimations();if(svg.setCurrentTime)svg.setCurrentTime(t);});
  }
  function install(){
    if(window.__klipReady)return;
    var userSeek=window.__klipSeek;
    window.__klipPause=pause;
    window.__klipSeek=function(t){
      t=Math.min(D,Math.max(0,Number(t)||0));
      window.__klipError='';
      try{
        pause();
        if(typeof userSeek==='function')userSeek(t);else fallbackSeek(t);
        pause();
      }catch(e){window.__klipError=String(e && e.message || e);throw e;}
    };
    window.__klipReady=true;
    try{window.__klipSeek(0);}catch(e){}
  }
  if(document.readyState==='complete')install();else window.addEventListener('load',install,{once:true});
})();
</script>
<style data-klip-bg>
html,body{background:#0B1220!important}
</style>''';

/// WebView (Android) has no iframe scaling like desktop: lay the document out at its design
/// size (1080x1920 / 1920x1080) so the viewport is scaled to fit the view, as on desktop.
String htmlMotionWithViewport(String html, String aspect) {
  final w = aspect == 'landscape' ? 1920 : 1080;
  final meta = '<meta name="viewport" content="width=$w">';
  final head = RegExp(r'<head(?:\s[^>]*)?>', caseSensitive: false);
  if (head.hasMatch(html)) {
    return html.replaceFirstMapped(head, (m) => '${m.group(0)}$meta');
  }
  return '$meta$html';
}
