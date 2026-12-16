# Stable FFmpeg for Play + boot: Vinesh 16KB base + sk3llo libavfilter (subtitles).
# NOTE: Vinesh builds with --disable-mediacodec. JamaisMagic (mediacodec) caused
# immediate app crash on some devices (libc++_shared / native load). Reverted for stability.
# Dart CapCut path still tries h264_mediacodec then falls back to libx264.
$ErrorActionPreference = "Stop"

$vineshVersion = "1.0.7"
$sk3lloAarUrl = "https://github.com/sk3llo/ffmpeg_kit_flutter/releases/download/6.0.2/ffmpeg-kit-full-gpl-6.0.LTS.aar"
$patchRev = "6-stable-boot"

$marker = Join-Path $PSScriptRoot "..\android\.ffmpeg_gpl_patched"
$libsRoot = Join-Path $PSScriptRoot "..\android\ffmpeg_native_libs"

$pubCache = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { Join-Path $env:LOCALAPPDATA "Pub\Cache" }
if (-not (Test-Path $pubCache)) { throw "Pub cache not found: $pubCache" }

$pluginLibs = Join-Path $pubCache "hosted\pub.dev\ffmpeg_kit_16kb-1.0.4\android\libs"
if (-not (Test-Path $pluginLibs)) {
    throw "ffmpeg_kit_16kb libs not found: $pluginLibs (run flutter pub get first)"
}

function Get-NdkBin([string]$name) {
    $ndkRoot = $env:ANDROID_NDK_HOME
    if (-not $ndkRoot) {
        $sdk = $env:ANDROID_HOME
        if (-not $sdk) { $sdk = Join-Path $env:LOCALAPPDATA "Android\Sdk" }
        $ndkRoot = Get-ChildItem (Join-Path $sdk "ndk") -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $ndkRoot) { return $null }
    $bin = Join-Path $ndkRoot "toolchains\llvm\prebuilt\windows-x86_64\bin\$name"
    if (Test-Path $bin) { return $bin }
    return $null
}

function Patch-Elf16Kb([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x7F -or [char]$bytes[1] -ne 'E') {
        throw "Not ELF: $path"
    }
    $targetAlign = [uint64]16384
    $patched = 0
    if ($bytes[4] -eq 2) {
        $ePhoff = [BitConverter]::ToUInt64($bytes, 0x20)
        $ePhentsize = [BitConverter]::ToUInt16($bytes, 0x36)
        $ePhnum = [BitConverter]::ToUInt16($bytes, 0x38)
        for ($i = 0; $i -lt $ePhnum; $i++) {
            $off = [int64]$ePhoff + ($i * $ePhentsize)
            $pType = [BitConverter]::ToUInt32($bytes, $off)
            if ($pType -ne 1) { continue }
            $alignOff = $off + 0x30
            $pAlign = [BitConverter]::ToUInt64($bytes, $alignOff)
            if ($pAlign -lt $targetAlign) {
                [BitConverter]::GetBytes($targetAlign).CopyTo($bytes, $alignOff)
                $patched++
            }
        }
    } elseif ($bytes[4] -eq 1) {
        $ePhoff = [BitConverter]::ToUInt32($bytes, 0x1C)
        $ePhentsize = [BitConverter]::ToUInt16($bytes, 0x2A)
        $ePhnum = [BitConverter]::ToUInt16($bytes, 0x2C)
        $targetAlign32 = [uint32]16384
        for ($i = 0; $i -lt $ePhnum; $i++) {
            $off = [int64]$ePhoff + ($i * $ePhentsize)
            $pType = [BitConverter]::ToUInt32($bytes, $off)
            if ($pType -ne 1) { continue }
            $alignOff = $off + 0x1C
            $pAlign = [BitConverter]::ToUInt32($bytes, $alignOff)
            if ($pAlign -lt $targetAlign32) {
                [BitConverter]::GetBytes($targetAlign32).CopyTo($bytes, $alignOff)
                $patched++
            }
        }
    } else {
        throw "Unknown ELF class in $path"
    }
    if ($patched -gt 0) {
        [System.IO.File]::WriteAllBytes($path, $bytes)
    }
    return $patched
}

function Test-LibavfilterHasSubtitles([string]$path) {
    if (-not (Test-Path $path)) { return $false }
    $strings = Get-NdkBin "llvm-strings.exe"
    if ($strings) {
        $hits = @(& $strings $path 2>$null | Select-String -Pattern "^subtitles$")
        return $hits.Count -gt 0
    }
    return $false
}

function Test-So16KbAligned([string]$path) {
    $readobj = Get-NdkBin "llvm-readobj.exe"
    if (-not $readobj) { return $true }
    $aligns = @(& $readobj -l $path 2>$null | Select-String "^\s+Alignment:" | ForEach-Object {
        [int]($_.Line -replace '\D', '')
    })
    foreach ($a in $aligns) {
        if ($a -ge 4096 -and $a -lt 16384) { return $false }
    }
    return $true
}

function Expand-AarTo([string]$aarPath, [string]$destDir, [string]$tmpDir) {
    $zipPath = Join-Path $tmpDir ([IO.Path]::GetFileNameWithoutExtension($aarPath) + ".zip")
    Copy-Item $aarPath $zipPath -Force
    if (Test-Path $destDir) { Remove-Item -Recurse -Force $destDir }
    Expand-Archive -Path $zipPath -DestinationPath $destDir -Force
}

$probeFilter = Join-Path $pluginLibs "arm64-v8a\libavfilter.so"
$expectedMarker = "patched=vinesh-$vineshVersion+sk3llo-sub-16kb-rev$patchRev"
$probeOk = (Test-Path $probeFilter) -and (Test-LibavfilterHasSubtitles $probeFilter) -and (Test-So16KbAligned $probeFilter)

if ((Test-Path $marker) -and $probeOk) {
    $markerText = Get-Content $marker -Raw -ErrorAction SilentlyContinue
    if ($markerText -match [regex]::Escape($expectedMarker)) {
        Write-Host "FFmpeg libs sudah di-patch (stable boot rev $patchRev)."
        exit 0
    }
    Write-Host "Marker lama / libs tidak valid - patch ulang..."
    Remove-Item $marker -Force -ErrorAction SilentlyContinue
}

$tmpDir = Join-Path $env:TEMP "klippod_ffmpeg_stable_$patchRev"
Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

Write-Host "Download Vinesh 16KB ..."
$vineshUrl = "https://jitpack.io/com/github/VineshChauhan24/ffmpeg-kit-android-16kb-lts-full-gpl/$vineshVersion/ffmpeg-kit-android-16kb-lts-full-gpl-$vineshVersion.aar"
$vineshAar = Join-Path $tmpDir "vinesh.aar"
Invoke-WebRequest -Uri $vineshUrl -OutFile $vineshAar -UseBasicParsing
$vineshExtract = Join-Path $tmpDir "vinesh"
Expand-AarTo $vineshAar $vineshExtract $tmpDir
$vineshJni = Join-Path $vineshExtract "jni"
if (-not (Test-Path $vineshJni)) { throw "jni/ missing in Vinesh AAR" }

Write-Host "Download sk3llo full-gpl (libavfilter + subtitles) ..."
$sk3lloAar = Join-Path $tmpDir "sk3llo.aar"
Invoke-WebRequest -Uri $sk3lloAarUrl -OutFile $sk3lloAar -UseBasicParsing
$sk3lloExtract = Join-Path $tmpDir "sk3llo"
Expand-AarTo $sk3lloAar $sk3lloExtract $tmpDir
$sk3lloJni = Join-Path $sk3lloExtract "jni"
if (-not (Test-Path $sk3lloJni)) { throw "jni/ missing in sk3llo AAR" }

New-Item -ItemType Directory -Path $libsRoot -Force | Out-Null
foreach ($abi in @("arm64-v8a", "armeabi-v7a")) {
    $src = Join-Path $vineshJni $abi
    if (-not (Test-Path $src)) { continue }

    $skLf = Join-Path (Join-Path $sk3lloJni $abi) "libavfilter.so"
    if (-not (Test-Path $skLf)) { throw "sk3llo libavfilter missing for $abi" }
    if (-not (Test-LibavfilterHasSubtitles $skLf)) {
        throw "sk3llo libavfilter.so tidak punya filter subtitles ($abi)"
    }

    $dst = Join-Path $libsRoot $abi
    Remove-Item -Recurse -Force $dst -ErrorAction SilentlyContinue
    Copy-Item -Recurse $src $dst
    Copy-Item -Force $skLf (Join-Path $dst "libavfilter.so")

    $outLf = Join-Path $dst "libavfilter.so"
    $n = Patch-Elf16Kb $outLf
    Write-Host "ELF 16KB patch ${abi}: $n PT_LOAD segment(s)"
    if (-not (Test-So16KbAligned $outLf)) {
        throw "libavfilter masih tidak 16KB-aligned setelah patch ($abi)"
    }
    if (-not (Test-LibavfilterHasSubtitles $outLf)) {
        throw "libavfilter kehilangan filter subtitles setelah patch ($abi)"
    }

    $pluginDst = Join-Path $pluginLibs $abi
    Remove-Item -Recurse -Force $pluginDst -ErrorAction SilentlyContinue
    Copy-Item -Recurse $dst $pluginDst
    Write-Host "Copied $abi (Vinesh + sk3llo libavfilter 16KB)"
}

$finalProbe = Join-Path $pluginLibs "arm64-v8a\libavfilter.so"
if (-not (Test-LibavfilterHasSubtitles $finalProbe)) {
    throw "Patch gagal: libavfilter masih tanpa filter subtitles"
}
if (-not (Test-So16KbAligned $finalProbe)) {
    throw "Patch gagal: libavfilter masih tidak 16KB-aligned"
}

$stamp = Get-Date -Format "o"
Set-Content -Path $marker -Value "$expectedMarker at $stamp"
Write-Host "Selesai. Stable FFmpeg (boot-safe) + subtitles + 16KB."
