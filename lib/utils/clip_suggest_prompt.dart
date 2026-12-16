import '../models/clip_models.dart';
import 'hook_title_prompt.dart';

/// Max length for optional user AI clip instruction (project detail).
const kAiClipInstructionMaxChars = 300;

/// Shared AI clip-planning prompt (aligned with desktop viral Get Clip).
String buildClipSuggestPrompt({
  required String transcript,
  required Duration videoDuration,
  required GroqPromptMode promptMode,
  required AutoClipEngine engine,
  required String clipDurationHint,
  int? minClips,
  int? maxClips,
  List<(Duration start, Duration end)>? excludeRanges,
  String? customPrompt,
}) {
  final modeGuidance = switch (promptMode) {
    GroqPromptMode.balanced =>
      'Seimbangkan kualitas hook, konteks utuh, dan variasi durasi.',
    GroqPromptMode.viral =>
      'PRIORITASKAN potensi viral: opening 1-3 detik kuat, rasa penasaran/emosi/debat, '
          'ide utama jelas, payoff cukup. Cari pengakuan mengejutkan, opini tajam, '
          'rahasia/trik, fakta kontra-intuitif, konflik, atau cerita singkat berpayoff.',
    GroqPromptMode.deepContext =>
      'Prioritaskan konteks kuat, payoff jelas, dan transisi natural tanpa memotong argumen.',
    GroqPromptMode.recap =>
      'MODE HIGHLIGHT RECAP: hasilkan banyak potongan highlight PENDEK 15-40 detik '
          '(bukan klip 1-3 menit). Tiap potongan = 1 hook/punchline/payoff singkat. '
          'Sebarkan awal/tengah/akhir. Hindari overlap & filler.',
  };
  final engineHint = switch (engine) {
    AutoClipEngine.classic =>
      'Pilih hook yang aman dan stabil seperti editor short-form berpengalaman.',
    AutoClipEngine.anythingLite =>
      'Boleh lebih eksploratif selama momen tetap relevan dan tidak random.',
  };

  final minC = minClips ?? 8;
  final maxC = maxClips ?? 15;
  final countGuidance =
      'Targetkan $minC–$maxC klip (jangan memaksa jumlah penuh jika kualitas kurang). '
      'Sebarkan klip di sepanjang video (awal/tengah/akhir), hindari overlap.';

  final lateClip = videoDuration.inSeconds > 15 * 60
      ? ' WAJIB sertakan minimal 1 klip dari 70–100% akhir video jika ada momen kuat di sana.'
      : '';

  final exclude = excludeRanges ?? const <(Duration, Duration)>[];
  final excludeLine = exclude.isEmpty
      ? ''
      : ' LARANGAN KERAS: JANGAN pilih klip yang overlap >5 detik dengan rentang '
            'yang sudah ada: ${exclude.map((r) {
              final a = r.$1.inMilliseconds / 1000.0;
              final b = r.$2.inMilliseconds / 1000.0;
              return '[${a.toStringAsFixed(1)}s-${b.toStringAsFixed(1)}s]';
            }).join(', ')}. '
            'Cari momen BARU saja.';

  final trimmedCustom = customPrompt?.trim() ?? '';
  final customLine = trimmedCustom.isEmpty
      ? ''
      : '\nInstruksi tambahan dari pengguna: '
            '${trimmedCustom.length > kAiClipInstructionMaxChars ? trimmedCustom.substring(0, kAiClipInstructionMaxChars) : trimmedCustom}. '
            'PRIORITASKAN momen yang memenuhi instruksi ini (tetap wajib dari transkrip).';

  return '$modeGuidance $engineHint '
      'Video durasi ${videoDuration.inSeconds}s (rentang proses yang dipilih user). '
      '$countGuidance$lateClip$excludeLine$customLine '
      'Tiap klip HARUS $clipDurationHint. WAJIB bervariasi: JANGAN semua sama/tepat di batas bawah. '
      'Transkrip berisi timestamp seperti [HH:MM:SS.mmm-HH:MM:SS.mmm]. '
      'WAJIB: pilih start_time/end_time dari timestamp yang ada (copy persis), '
      'end_time jatuh di akhir kalimat/pause natural (jangan potong di tengah omongan). '
      'Jika mode UTUH: prioritaskan payoff/kesimpulan selesai sebelum end. '
      'HINDARI filler, basa-basi, setup terlalu panjang, dan overlap. '
      'hook_text WAJIB bahasa sama dengan transkrip, 4-10 kata, clickbait OK tapi sesuai isi window. '
      'Sertakan score 1-100. '
      '${hookTitleReasonInstructions()} '
      'Balas HANYA JSON: {"clips":[{"start_time":"00:00:05.000","end_time":"00:01:10.000",'
      '"hook_text":"Why is this AI so expensive?","score":85,"keywords":["ai"]}]}. '
      'Timestamp relatif ke awal rentang proses. '
      'Transcript:\n$transcript';
}

({int min, int max}) clipCountBounds(AiClipCountPreset preset) {
  return switch (preset) {
    AiClipCountPreset.threeToFive => (min: 3, max: 5),
    AiClipCountPreset.fiveToEight => (min: 5, max: 8),
    AiClipCountPreset.eightToTwelve => (min: 8, max: 12),
    AiClipCountPreset.twelveToFifteen => (min: 12, max: 15),
    AiClipCountPreset.fifteenToTwenty => (min: 15, max: 20),
    AiClipCountPreset.auto => (min: 8, max: 15),
  };
}
