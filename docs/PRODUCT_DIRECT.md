# KlipPod Direct (APK berbayar)

Source repo: `jenovatech1/klippod-direct` (dulu `yt-downloader`)

## Produk

- **Nama UI:** KlipPod Direct
- **applicationId:** `com.jenovatech.klippod.direct`
- **Distribusi:** jual APK (Lynk.id), **bukan** Google Play
- **Base UI/fitur:** sama seperti KlipPod Android (Play)
- **Tambahan:** paste/download YouTube (dari YT Downloader)

## Isolasi dari produk lain

| Produk | applicationId | Update channel |
|--------|---------------|----------------|
| KlipPod Play | `com.jenovatech.klippod` | Play In-App Update |
| YT Downloader (gratis lama) | `com.agung.ytdownloader.yt_downloader` | release lama di repo ini (redirect dari `yt-downloader`) |
| **KlipPod Direct** | `com.jenovatech.klippod.direct` | `jenovatech1/klippod-direct-releases` |

Jangan publish APK Direct ke **Releases** source repo ini — user gratis lama masih cek channel lama (redirect). Upload APK Direct hanya ke `klippod-direct-releases`.

## Monetisasi

Pembeli APK → Pro terbuka (`ProductFlavor.unlockAllFeatures`).
Tidak ada Play Billing di jalur Direct.

## Catatan repo

Kode YT Downloader lama di-backup di `_port_yt/` untuk port fitur YouTube.
