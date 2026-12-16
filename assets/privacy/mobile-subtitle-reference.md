# Mobile Subtitle Reference

Dokumen ini merangkum gaya subtitle yang sudah dipakai di KlipPod web/desktop agar nanti bisa dijadikan referensi saat membuat versi Flutter/mobile.

## Tujuan

- Menyamakan rasa visual subtitle antara web/desktop dan mobile.
- Memberi brief yang jelas ke AI/engineer Flutter tanpa harus bongkar code source lagi.
- Menjelaskan mana yang termasuk preset siap pakai, mana yang termasuk engine render subtitle.

## Model Subtitle Di Project Ini

Subtitle di project ini dibentuk dari kombinasi:

- `subtitlePresetId`: posisi vertikal subtitle
- `subtitleStylePresetId`: kombinasi gaya visual siap pakai
- `subtitleStyle.captionStyle`: engine animasi/highlight subtitle
- `subtitleStyle.captionCase`: transform huruf
- `subtitleStyle.fontKey`: font subtitle
- `subtitleStyle.fontSize`: ukuran font
- `subtitleStyle.colors`: warna normal dan warna aktif
- `subtitleOffsetMs`: delay subtitle terhadap audio

Referensi source utama:

- `src/lib/clip-composition.ts`
- `src/lib/subtitle-fonts.ts`
- `src/components/ClipSubtitleEditor.tsx`
- `src/app/api/cut-video/route.ts`

## Default Saat Membuat Composition Baru

- Layout default: `standard`
- Subtitle position preset: `bottom-safe`
- Subtitle style preset: `clean-creator`
- Subtitle margin: `50`
- Subtitle offset: `120 ms`
- Font default: `league-spartan`
- Font size default: `42`
- Base text: `#ffffff`
- Base background: `#101010`
- Active text: `#9f4cff`
- Active background: `#9f4cff`

## Preset Posisi Subtitle

Preset ini hanya mengubah posisi area subtitle dari bawah layar:

- `bottom-safe`: margin `50`
- `lifted-hook`: margin `92`
- `center-punch`: margin `145`

Catatan implementasi:

- Range UI saat ini `10..260`
- Semakin besar nilainya, subtitle makin naik
- Di renderer video, nilai ini dipetakan ulang ke posisi vertikal sebenarnya berdasarkan tinggi frame output

## Font Subtitle Yang Tersedia

- `league-spartan`
  - Label: `League Spartan (Recommended)`
  - Karakter: clean, modern, tebal, aman untuk edukasi/talking-head
- `anton`
  - Karakter: sangat bold, cocok untuk short-form punchy ala TikTok
- `archivo-black`
  - Karakter: tebal dan padat, cocok untuk neon/highlight box
- `montserrat`
  - Karakter: lebih netral dan rapi
- `arial`
  - Fallback aman lintas platform

Saran untuk Flutter:

- Kalau font custom belum siap, minimal siapkan fallback dekat ini:
  - `League Spartan` -> gunakan font geometric bold
  - `Anton` -> gunakan condensed bold display
  - `Archivo Black` -> gunakan black weight sans-serif

## Transform Huruf

- `none`: teks asli
- `upper`: huruf besar semua
- `lower`: huruf kecil semua
- `title`: Title Case

## Style Preset Siap Pakai

Ini preset yang paling berguna untuk direplikasi dulu di mobile karena sudah punya arah visual yang jelas:

### 1. `clean-creator`

- Label: `Clean Creator`
- Note: minimal, clean, edukatif
- Caption style: `basic`
- Case: `none`
- Font: `league-spartan`
- Font size: `38`
- Colors:
  - baseText: `#ffffff`
  - baseBg: `#111111`
  - activeText: `#ffffff`
  - activeBg: `#111111`

Rasa visual:

- Subtitle rapi, stabil, aman untuk video edukasi, podcast clip, dan talking-head formal
- Lebih penting keterbacaan daripada efek

### 2. `tiktok-pop`

- Label: `TikTok Pop`
- Note: punch word, tebal, cepat
- Caption style: `punch-word`
- Case: `upper`
- Font: `anton`
- Font size: `46`
- Colors:
  - baseText: `#ffffff`
  - baseBg: `#101010`
  - activeText: `#ffd84d`
  - activeBg: `#ffd84d`

Rasa visual:

- Word-by-word active punch
- Khas short-form cepat dan agresif
- Cocok untuk hook, konten motivasi, dan konten dengan tempo cepat

### 3. `tiktok-pop-reveal`

- Label: `TikTok Pop Reveal`
- Note: muncul per kata, kata aktif tetap punch
- Caption style: `punch-reveal`
- Case: `upper`
- Font: `anton`
- Font size: `46`
- Colors sama seperti `tiktok-pop`

Rasa visual:

- Kata belum terucap masih tersembunyi
- Kata aktif muncul sambil pop
- Lebih dramatis daripada `tiktok-pop`

### 4. `karaoke-flare`

- Label: `Karaoke Flare`
- Note: word highlight ala short-form
- Caption style: `karaoke-sweep`
- Case: `upper`
- Font: `archivo-black`
- Font size: `44`
- Colors:
  - baseText: `#ffffff`
  - baseBg: `#101010`
  - activeText: `#72f5ff`
  - activeBg: `#72f5ff`

Rasa visual:

- Ala karaoke/CapCut
- Highlight berjalan mengikuti kata
- Bagus untuk subtitle yang ingin terasa hidup tapi tetap mudah dibaca

### 5. `neon-focus`

- Label: `Neon Focus`
- Note: keyword boxed highlight
- Caption style: `border-pop`
- Case: `upper`
- Font: `archivo-black`
- Font size: `46`
- Colors:
  - baseText: `#ffffff`
  - baseBg: `#101010`
  - activeText: `#111111`
  - activeBg: `#9cff57`

Rasa visual:

- Kata aktif diberi box neon hijau
- Keyword terasa sangat menonjol
- Cocok untuk konten hook, argument, atau listicle

### 6. `neon-focus-reveal`

- Label: `Neon Focus Reveal`
- Note: muncul per kata, kata aktif boxed neon
- Caption style: `border-reveal`
- Case: `upper`
- Font: `archivo-black`
- Font size: `46`
- Colors sama seperti `neon-focus`

Rasa visual:

- Per kata muncul progresif
- Kata aktif punya neon box
- Lebih dramatis dan staged daripada `neon-focus`

### 7. `opus-story`

- Label: `Opus Story`
- Note: dramatic, story-led, premium
- Caption style: `opus-beat`
- Case: `title`
- Font: `league-spartan`
- Font size: `44`
- Colors:
  - baseText: `#ffffff`
  - baseBg: `#101010`
  - activeText: `#ffffff`
  - activeBg: `#ff4fd8`

Rasa visual:

- Premium, cinematic, sedikit theatrical
- Kata aktif punya feel beat/pulse dan sedikit tilt
- Cocok untuk storytelling atau emotional hook

## Caption Style Engine Yang Ada

Ini level implementasi render. Kalau nanti di Flutter tidak semua ingin dibuat, prioritaskan style yang paling sering dipakai dulu.

### `basic`

Perilaku:

- Subtitle tampil sebagai caption biasa
- Bisa pecah sampai 2 baris
- Jika terlalu panjang, caption dibagi menjadi beberapa page

Cocok untuk:

- Konten edukasi
- Talking-head aman
- UI yang ingin simpel dan ringan

### `word-tilt`

Perilaku:

- Tampil 1 kata per timing
- Kata aktif punya animasi pop + tilt
- Maksimal 1 baris

Karakter:

- Sangat kinetic
- Lebih cocok sebagai style khusus, bukan default

### `border-pop`

Perilaku:

- Semua teks tampil sebagai base line
- Kata aktif diberi box neon
- Highlight berjalan per kata

Karakter:

- Fokus pada keyword
- Kontras tinggi

### `fill-flash`

Perilaku:

- Semua caption tetap tampil
- Kata aktif berubah fill color
- Tidak memakai box aktif besar

Karakter:

- Lebih subtle daripada `border-pop`
- Bagus kalau mau highlight tanpa terlalu ramai

### `karaoke-sweep`

Perilaku:

- Highlight kata berjalan progresif ala karaoke
- Kata-kata sebelumnya dianggap sudah “terbaca”

Karakter:

- Mirip editor subtitle short-form populer
- Sangat cocok untuk mobile bila ingin efek familiar

### `punch-word`

Perilaku:

- Semua teks tampil
- Kata aktif scale-up cepat
- Timing aktif pindah kata demi kata

Karakter:

- Cepat
- Tegas
- TikTok-ish

### `punch-reveal`

Perilaku:

- Kata belum terucap disembunyikan
- Kata aktif muncul sambil scale-up
- Kata yang sudah lewat tetap terlihat

Karakter:

- Progressive reveal
- Lebih dramatis

### `border-reveal`

Perilaku:

- Mirip `punch-reveal`
- Tetapi kata aktif diberi neon box

Karakter:

- Reveal + boxed emphasis
- Sangat kuat untuk hook

### `dual-tone`

Perilaku:

- Kata aktif punya warna aktif + aksen glow/background
- Kata non-aktif tetap tampil dengan warna dasar

Karakter:

- Lebih modern daripada `basic`
- Lebih lembut daripada `neon-focus`

### `opus-beat`

Perilaku:

- Kata aktif punya pulse, scale, blur halus, dan tilt kecil
- Non-active word tetap rapi

Karakter:

- Cinematic
- Premium
- Story-driven

## Warna Yang Dipakai

Model warna subtitle saat ini dibagi empat:

- `baseText`: warna teks default
- `baseBg`: warna background/stroke dasar
- `activeText`: warna kata aktif
- `activeBg`: warna glow, box, atau background kata aktif

Catatan penting:

- Tidak semua engine memakai semua warna dengan cara yang sama
- Pada style boxed/neon, `activeBg` biasanya dipakai sangat dominan
- Pada style basic, warna active bisa hampir tidak terasa bedanya

## Timing dan Perilaku Segment

- Subtitle segment punya `start`, `end`, `text`
- Segment dinormalisasi dan diurutkan
- Minimum durasi dijaga agar subtitle tidak 0
- Ada `subtitleOffsetMs` dengan rentang `-250 .. 400 ms`
- Default offset `120 ms`, artinya subtitle sedikit ditunda agar terasa lebih sinkron secara visual

## Batasan Layout Saat Ini

- Umumnya subtitle dibungkus maksimal 2 baris
- `word-tilt` dibatasi 1 baris
- Posisi subtitle terutama di bagian bawah video
- Untuk layout `dual` atau `gamer`, subtitle tetap mengikuti video utama

## Prioritas Replikasi Untuk Mobile

Kalau implementasi Flutter ingin bertahap, urutan yang disarankan:

1. `clean-creator`
2. `tiktok-pop`
3. `karaoke-flare`
4. `neon-focus`
5. `opus-story`

Kalau ingin mulai dari engine paling berguna:

1. `basic`
2. `punch-word`
3. `karaoke-sweep`
4. `border-pop`
5. `opus-beat`

## Brief Singkat Untuk AI Flutter

Kalau nanti mau kasih ke AI lain, bisa pakai brief ini:

> Buat sistem subtitle short-form untuk Flutter yang meniru gaya subtitle di KlipPod. Dukung preset posisi `bottom-safe`, `lifted-hook`, `center-punch`. Dukung font `League Spartan`, `Anton`, `Archivo Black`, `Montserrat`, dan fallback `Arial`. Dukung case transform `none`, `upper`, `lower`, `title`. Implementasikan caption style engine minimal: `basic`, `punch-word`, `punch-reveal`, `karaoke-sweep`, `border-pop`, `border-reveal`, `opus-beat`. Model warna terdiri dari `baseText`, `baseBg`, `activeText`, `activeBg`. Subtitle segment memiliki `start`, `end`, `text`, dan ada `subtitleOffsetMs`. Prioritas visual: subtitle tebal, mudah dibaca di video portrait, kuat untuk TikTok/Reels/Shorts, dan efek aktif bergerak per kata.

## File Referensi Code

- `src/lib/clip-composition.ts`
- `src/lib/subtitle-fonts.ts`
- `src/components/ClipSubtitleEditor.tsx`
- `src/app/api/cut-video/route.ts`
