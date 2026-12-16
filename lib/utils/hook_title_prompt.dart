/// Instruksi field `reason` (title card) — clickbait OK, bahasa = bahasa transcript.
String hookTitleReasonInstructions() => '''
Field reason = JUDUL TITLE CARD yang bikin orang berhenti scroll (boleh clickbait/curiosity).
WAJIB bahasa SAMA dengan transcript:
- Transcript English → reason MUST be English (do NOT translate to Indonesian).
- Transcript Indonesia → reason MUST be Indonesian (jangan auto-translate English).
- Bahasa lain → ikut bahasa transcript.
Aturan reason:
- 4–9 kata, punchy, spesifik ke momen di rentang start–end itu.
- WAJIB mencerminkan klaim/topik yang BENAR-BENAR diucapkan di window clip —
  bukan teaser topik lain, bukan clickbait palsu.
- LARANGAN: judul generik/topic-label ("Technology and Finance", "Artificial Intelligence",
  "Tips Bisnis", "Motivasi") tanpa konflik/angka/pertanyaan.
- WAJIB salah satu pola hook: pertanyaan penasaran, kontradiksi/twist,
  janji hasil, angka mengejutkan, "don't do X", atau cliffhanger.
Contoh BAGUS English: "Why is this AI so expensive?", "Banks closed — he still won"
Contoh BAGUS Indonesia: "Kenapa AI ini lebih mahal?", "Bank tutup, dia malah untung"
Max ~9 kata. Score = 0-100 seberapa kuat hook-nya.
'''.trim();
