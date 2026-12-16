# Build APK KlipPod Direct lalu unggah ke repo update KHUSUS Direct.
# JANGAN publish ke Releases source repo jenovatech1/klippod-direct.
param(
    [string]$Notes = ""
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $Root

$ReleaseRepo = "jenovatech1/klippod-direct-releases"
$PackageId = "com.jenovatech.klippod.direct"

$pubspec = Get-Content -Raw "pubspec.yaml"
if ($pubspec -notmatch '(?m)^version:\s*([0-9.]+)\+(\d+)') {
    throw "version: x.y.z+build tidak ditemukan di pubspec.yaml"
}
$versionName = $Matches[1]
$versionCode = $Matches[2]
$tag = "v$versionName-$versionCode"
$apkName = "klippod-direct.apk"

Write-Host "Building $tag for $ReleaseRepo ..."
flutter pub get
flutter build apk --release

$src = Join-Path $Root "build\app\outputs\flutter-apk\app-release.apk"
if (-not (Test-Path $src)) { throw "APK tidak ketemu: $src" }
Copy-Item $src $apkName -Force

$url = "https://github.com/$ReleaseRepo/releases/download/$tag/$apkName"
$notesText = if ($Notes) { $Notes } else { "KlipPod Direct $versionName" }

$latestObj = [ordered]@{
    package     = $PackageId
    version     = $versionName
    versionCode = [int]$versionCode
    notes       = $notesText
    apk         = $apkName
    url         = $url
}
$latest = $latestObj | ConvertTo-Json
[System.IO.File]::WriteAllText(
    (Join-Path $Root "latest.json"),
    $latest,
    [System.Text.UTF8Encoding]::new($false)
)

$exists = $false
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
gh release view $tag --repo $ReleaseRepo 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) { $exists = $true }
$ErrorActionPreference = $prevEap

if ($exists) {
    Write-Host "Release $tag already exists - reupload assets"
    gh release upload $tag $apkName latest.json --repo $ReleaseRepo --clobber
} else {
    gh release create $tag $apkName latest.json --repo $ReleaseRepo --title "KlipPod Direct v$versionName" --notes $notesText --latest
}

Write-Host "Done: https://github.com/$ReleaseRepo/releases/tag/$tag"
Write-Host "YT Downloader was NOT updated."
