# Mobile App Feature Reference

Dokumen ini adalah ringkasan fitur yang sudah ada di app Windows/Desktop KlipPod dan perlu diketahui saat mengembangkan versi Flutter/mobile.

Dokumen ini sengaja fokus ke fitur produk dan perilaku workflow, bukan detail implementation web/Tauri.

## Scope Mobile

Versi Flutter/mobile harus mengetahui dan sebisa mungkin mempertahankan semua fitur inti dari app Windows saat ini, dengan satu pengecualian penting:

- `JANGAN implement fitur download source dari YouTube`

Artinya:

- sumber video di mobile diasumsikan dari file lokal/device
- upload/import video lokal tetap ada
- seluruh fitur editing, subtitle, layout, render, preset, dan workflow Groq tetap perlu diketahui

## Referensi Subtitle

Untuk sistem subtitle, style preset, engine highlight per kata, font, warna, case transform, dan posisi subtitle:

- pakai note ini sebagai referensi utama:
  - [mobile-subtitle-reference.md](/c:/Agung%20Mahendra/Proyek/klippod/docs/mobile-subtitle-reference.md)

Kalau nanti briefing ke AI Flutter, minta dia membaca dokumen ini dan `mobile-subtitle-reference.md` bersama-sama.

## Gambaran Besar Workflow App Saat Ini

Workflow utama di app Windows sekarang:

1. User pilih source video lokal.
2. User bisa memilih mode auto clip via Groq atau mode manual.
3. User dapat mengaktifkan subtitle.
4. User dapat mengedit tiap klip di editor:
   - video/framing
   - subtitle
   - brand/watermark
   - timeline/scene
5. User render satu klip atau batch beberapa klip sekaligus.
6. Hasil render bisa disimpan per project, diunduh satu-satu, atau dijadikan ZIP untuk batch.

## Fitur Yang Harus Diketahui Di Mobile

### 1. Source video lokal

Harus ada:

- import/upload video lokal dari device
- source utama
- source kedua untuk mode split tertentu

Catatan:

- Di desktop sekarang ada mode `upload` dan `YouTube`
- Untuk mobile, hanya pertahankan jalur `upload/local file`

### 2. Auto clip via Groq dan mode manual

App sekarang punya dua mode utama:

- `Groq`
  - AI membuat rencana klip otomatis
  - user bisa pilih model clip AI
  - user bisa pilih prompt mode
- `Manual`
  - user isi rentang klip sendiri
  - subtitle opsional jika API key Groq tersedia

Mode prompt clip yang ada:

- `balanced`
- `viral`
- `deep-context`

Engine auto clip yang ada:

- `classic`
- `anything-lite` (eksperimental)

### 3. Daftar klip hasil generate

Setelah plan terbentuk, app punya daftar klip dengan kemampuan:

- pilih/centang klip
- lihat hook text
- lihat status render
- lihat progress render
- filter klip
- cari hook/caption
- render satu klip
- render banyak klip

### 4. Editor per klip

Editor klip di Windows sekarang dibagi ke beberapa area/tab:

- `Video`
- `Subtitle`
- `Brand`
- `Timeline`

Ini penting karena versi mobile sebaiknya tetap punya struktur mental yang sama, walau layout UI bisa berbeda.

### 5. Layout video / composition modes

App saat ini mendukung 3 mode layout utama:

- `standard`
- `gamer`
- `dual`

Penjelasan:

- `standard`
  - satu video utama
  - bisa pakai auto face focus
- `gamer split`
  - dua panel
  - framing panel atas dan bawah terpisah
- `dual split`
  - dua panel
  - panel atas = video 1
  - panel bawah = video 2
  - framing masing-masing panel terpisah

Setiap mode punya:

- viewport sendiri
- zoom sendiri
- offset horizontal sendiri
- offset vertikal sendiri
- split ratio sendiri untuk mode split

### 6. Background fill

Untuk composition, ada background fill:

- `black`
- `blur`

Ini berlaku terutama saat framing tidak penuh atau saat split layout dipakai.

### 7. Auto face focus

Khusus `mode standard`, saat ini ada auto framing:

- `autoFaceFocus: true/false`

Mode-nya:

- `speaker-auto`
- `two-speaker-lock`

Makna:

- `speaker-auto`
  - fokus pindah mengikuti pembicara dominan
- `two-speaker-lock`
  - fokus hanya ke sisi kiri/kanan
  - tidak jatuh ke area tengah kosong

Kalau mobile belum sempat mendukung penuh di tahap awal, fitur ini tetap harus diketahui dan dicatat sebagai roadmap parity.

### 8. Subtitle

Subtitle adalah fitur inti.

Yang sudah ada di app Windows:

- subtitle bisa on/off per clip
- subtitle bisa dihasilkan dari transkrip Groq Whisper
- subtitle bisa manual per segment
- subtitle bisa diterjemahkan
- subtitle punya preset style dan engine style
- subtitle bisa diedit per klip
- subtitle punya preview style template
- subtitle punya pengaturan warna, font, ukuran, case, margin, offset

Referensi lengkap subtitle:

- [mobile-subtitle-reference.md](/c:/Agung%20Mahendra/Proyek/klippod/docs/mobile-subtitle-reference.md)

### 9. Bahasa subtitle dan transkrip

Pilihan bahasa sumber audio saat ini:

- `auto`
- `id`
- `en`
- `zh`
- `ar`

Pilihan bahasa output subtitle saat ini:

- `source`
- `id`
- `en`
- `zh`

Catatan:

- terjemahan subtitle berusaha mempertahankan timing asli semaksimal mungkin
- timing level kata bisa sedikit berubah jika struktur bahasa berubah

### 10. Watermark / brand

App Windows sekarang sudah punya sistem brand/watermark yang cukup lengkap:

- watermark logo
- watermark teks
- bisa aktif/nonaktif terpisah
- bisa atur:
  - waktu tampil mulai
  - waktu tampil sampai
  - size
  - opacity
  - posisi horizontal
  - posisi vertikal

Preset watermark yang ada:

- `brand-corner`
- `creator-stack`
- `clean-footer`

### 11. Brand preset / channel preset

Ada sistem preset brand/channel untuk menyimpan kombinasi:

- layout mode
- framing
- subtitle settings
- watermark settings

Kemampuan yang ada:

- simpan preset dari klip aktif
- pakai preset ke klip aktif
- pakai preset ke semua klip terpilih
- jadikan preset sebagai default untuk klip baru

Ini penting untuk mobile karena user creator biasanya bekerja per channel/brand.

### 12. Timeline / scene editor

Editor Windows sekarang mendukung `scene track` dalam satu clip:

- satu klip bisa punya lebih dari satu scene range
- beberapa scene digabung jadi satu output render
- user bisa:
  - tambah scene
  - split di playhead
  - reset ke satu scene
  - ubah start/end per scene
  - naik/turunkan urutan scene
  - hapus scene

Ini artinya clip editor di KlipPod bukan cuma trim tunggal, tetapi mini timeline scene composer.

### 13. Preview dan framing

App sekarang punya preview source/editor yang dipakai untuk:

- cek framing video
- cek split layout
- cek subtitle area
- cek watermark
- ambil frame preview dari source

Untuk mobile, minimal harus ada:

- preview video utama
- preview subtitle overlay
- preview framing/transform

### 14. Render

Kemampuan render di app Windows:

- render satu klip
- render banyak klip
- antrean render
- progress render
- cancel render
- simpan hasil render per clip
- render batch lalu ZIP

Untuk mobile, walau UI-nya bisa lebih sederhana, konsep ini tetap penting:

- user bisa render clip individual
- user bisa render beberapa clip
- user bisa lihat progress

### 15. Penyimpanan hasil render

App sekarang menyimpan hasil render per project/clip.

User-facing behavior yang penting:

- hasil render bisa dipanggil lagi
- clip yang sudah pernah dirender punya status output
- batch render bisa menghasilkan banyak file

### 16. Project library / persistence

App Windows punya penyimpanan project lokal:

- state source
- daftar clip
- transcript segments
- model Groq terpilih
- subtitle settings
- brand preset terkait
- composition per clip

Untuk mobile, AI Flutter perlu tahu bahwa project persistence adalah fitur penting, bukan fitur tambahan.

### 17. Cache management

App Windows punya cache lokal untuk:

- upload
- runtime temp
- rendered data
- info cache

Ada juga UI/logic untuk:

- melihat cache
- membersihkan cache
- menghapus item cache tertentu

Di mobile bisa dibuat lebih sederhana, tapi konsep file management tetap perlu diperhatikan.

## Fitur Yang Tidak Perlu Dibawa Ke Mobile Saat Ini

Pengecualian eksplisit:

- `download source dari YouTube`
- `list format YouTube`
- `cookiesPath untuk source YouTube`
- `progress download YouTube`

Kalau ada teks atau logic lama yang masih menyebut YouTube, anggap itu `desktop-only` dan jangan dibawa ke Android.

## Cara Handle API Key Groq Di Mobile

Versi mobile tetap harus mendukung API key Groq milik user sendiri.

Perilaku yang diinginkan:

- user bisa mengisi API key Groq
- user bisa memilih apakah API key disimpan di device
- tanpa API key:
  - mode manual tanpa subtitle tetap bisa jalan
  - mode auto clip dan subtitle otomatis tidak aktif

## Cara Selalu Pakai Model Groq Terbaru

Ini penting.

Di app Windows sekarang, daftar model tidak seharusnya di-hardcode saja. App punya endpoint untuk mengambil daftar model terbaru dari:

- `https://api.groq.com/openai/v1/models`

Behavior yang perlu dipertahankan di mobile:

1. Saat user memasukkan API key Groq, app harus bisa `refresh` daftar model langsung dari endpoint model Groq.
2. Daftar model clip dan transcription dibangun dari hasil API milik akun user tersebut.
3. Kalau fetch gagal, app boleh fallback ke default model yang aman.
4. Tapi UI tetap harus memberi tahu apakah daftar model sudah sinkron dari Groq atau masih fallback.

Model default/fallback yang dipakai saat ini:

- transcription default:
  - `whisper-large-v3-turbo`
- clip planning default:
  - `llama-3.3-70b-versatile`

Catatan penting untuk AI Flutter:

- Jangan desain sistem yang mengunci model AI ke string lama secara permanen.
- Gunakan flow:
  - fetch latest models from Groq
  - classify into `transcription` vs `clip`
  - simpan pilihan user
  - fallback ke default only jika perlu

Prinsip produk yang diinginkan:

- `selalu coba pakai daftar model terbaru dari Groq untuk API key user`
- `fallback aman hanya saat sinkron gagal atau model lama sudah tidak tersedia`

## Rule Groq Yang Perlu Diketahui

Di app sekarang:

- clip planning model dan transcription model dipilih terpisah
- transcribe dan clip planning punya fallback model kalau model yang dipilih sudah tidak valid
- kalau model decommission / unsupported / not found, app fallback ke default yang aman
- Groq rate limit dan invalid API key sudah ditangani sebagai kondisi produk yang normal

Jadi mobile juga sebaiknya punya UX yang paham:

- invalid API key
- rate limit
- gagal fetch model catalog
- fallback model sedang dipakai

## Prioritas Fitur Untuk Parity Mobile

Kalau implementasi Flutter dilakukan bertahap, urutan yang disarankan:

1. Import video lokal
2. Manual clip creation
3. Subtitle system
4. Standard layout + framing
5. Dual split + gamer split
6. Watermark + brand preset
7. Auto clip via Groq
8. Scene track editor
9. Batch render + ZIP
10. Cache/project persistence yang lebih lengkap

## Brief Singkat Untuk AI Flutter

> Bangun versi Flutter/mobile dari KlipPod dengan parity fitur terhadap app Windows, kecuali fitur download source dari YouTube. Support source video lokal, mode auto clip via Groq dan mode manual, editor per klip dengan tab konsep Video/Subtitle/Brand/Timeline, layout mode `standard`, `gamer split`, dan `dual split`, pengaturan framing per viewport, background fill `black`/`blur`, subtitle lengkap sesuai dokumen `mobile-subtitle-reference.md`, watermark logo dan teks dengan preset dan rentang waktu tampil, brand preset/channel preset, scene track editor dalam satu clip, render satu clip dan batch render, serta penyimpanan project lokal. Untuk Groq, jangan hardcode model lama: fetch daftar model terbaru dari endpoint model Groq untuk API key user, pisahkan model transcription dan clip planning, simpan pilihan user, dan fallback ke model default hanya jika sinkron gagal atau model yang dipilih sudah tidak tersedia.

## File Referensi Yang Perlu Dibaca Bersama

- [mobile-subtitle-reference.md](mobile-subtitle-reference.md)
