import java.io.FileInputStream
import java.util.Properties

// Patch ffmpeg_kit_16kb → Vinesh+sk3llo 16KB (boot-stable; libass subtitles).
val patchFfmpegGpl = tasks.register<Exec>("patchFfmpegGplLibs") {
    workingDir = rootProject.projectDir.parentFile
    commandLine(
        "powershell",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        "tool/patch_ffmpeg_gpl_libs.ps1",
    )
}

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.jenovatech.klippod"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion
    // Whisper needs NDK 29; other plugins are backward compatible.
    ndkVersion = "29.0.13113456"

    // Agar path ada sebelum evaluasi sourceSets; isi .so diisi preBuild patch.
    file("${rootProject.projectDir}/ffmpeg_native_libs").mkdirs()

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        // Produk terpisah dari KlipPod Play (com.jenovatech.klippod)
        // dan YT Downloader lama (com.agung.ytdownloader.yt_downloader).
        applicationId = "com.jenovatech.klippod.direct"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            // Direct APK: arm64 saja biar ukuran turun; HP 32-bit lama tidak didukung.
            abiFilters += listOf("arm64-v8a")
        }
    }

    // .so hasil patch GPL — dipaketkan ke app; pickFirst agar menang vs plugin min.
    val ffmpegNativeLibs = file("${rootProject.projectDir}/ffmpeg_native_libs")
    sourceSets.getByName("main").jniLibs.srcDir(ffmpegNativeLibs)

    packaging {
        jniLibs {
            // yt-dlp + ffmpeg_kit butuh extract .so ke filesystem.
            useLegacyPackaging = true
            keepDebugSymbols += "**/*.so"
            excludes += listOf(
                "lib/x86/**",
                "lib/x86_64/**",
                "lib/armeabi-v7a/**",
                "**/armeabi-v7a/**",
            )
            val ffmpegPick = listOf(
                "libavutil",
                "libswscale",
                "libswresample",
                "libavcodec",
                "libavformat",
                "libavfilter",
                "libavdevice",
                "libffmpegkit",
                "libffmpegkit_abidetect",
                "libc++_shared",
            ).flatMap { base ->
                listOf("arm64-v8a").map { abi -> "lib/$abi/$base.so" }
            }
            pickFirsts += ffmpegPick
            pickFirsts += "**/libc++_shared.so"
        }
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it as String) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            // Pakai release keystore jika tersedia, fallback ke debug agar build lokal tetap jalan.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.22.0")
    // YouTube download engine (dari YT Downloader) — bukan Play listing.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
    implementation("io.github.junkfood02.youtubedl-android:ffmpeg:0.18.1")
}

tasks.named("preBuild").configure { dependsOn(patchFfmpegGpl) }
