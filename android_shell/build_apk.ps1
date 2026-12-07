<#
  打包「Ultimate 安卓版」（连接电脑的外壳 APK）。

  工具链默认在 E:\android_toolchain（JDK 17 / Android SDK / Gradle / Gradle 缓存），
  只对本次进程设置 JAVA_HOME、ANDROID_HOME、GRADLE_USER_HOME，不改系统环境变量。
  签名沿用 build/packagers.json 里 android 段配置的 keystore。

  用法：powershell -NoProfile -ExecutionPolicy Bypass -File android_shell/build_apk.ps1 [-Debug] [-Toolchain E:\android_toolchain]
  输出：output/android/Ultimate-<版本>.apk
#>
param(
    [string]$Toolchain = 'E:\android_toolchain',
    [string]$VersionName = '',
    [switch]$Debug
)

$ErrorActionPreference = 'Stop'
$shell = $PSScriptRoot
$repo = Split-Path $shell -Parent

$env:JAVA_HOME = Join-Path $Toolchain 'jdk17'
$env:ANDROID_HOME = Join-Path $Toolchain 'sdk'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:GRADLE_USER_HOME = Join-Path $Toolchain 'gradle-home'
$env:Path = (Join-Path $env:JAVA_HOME 'bin') + ';' + $env:Path
$gradle = Join-Path $Toolchain 'gradle\bin\gradle.bat'
foreach ($p in @($env:JAVA_HOME, $env:ANDROID_HOME, $gradle)) {
    if (-not (Test-Path $p)) { throw "缺少工具链：$p" }
}
Set-Content -Path (Join-Path $shell 'local.properties') -Value ('sdk.dir=' + ($env:ANDROID_HOME -replace '\\', '\\')) -Encoding ASCII

# 版本号：默认跟前端 package.json 的版本走，versionCode 用日期保证递增
if (-not $VersionName) {
    $VersionName = '1.0.0'
    $pkg = Get-Content (Join-Path $repo 'comic_frontend\package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($pkg.version -match '^\d+(\.\d+)*' -and $Matches[0] -ne '0.0.0') { $VersionName = $Matches[0] }
}
$versionCode = [int]((Get-Date).ToString('yyMMddHH'))

$packagers = Get-Content (Join-Path $repo 'build\packagers.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$android = $packagers.packagers.android
if (-not $android) { $android = $packagers.android }
$keystore = Join-Path $repo $android.android_signing_keystore

$gradleArgs = @('-p', $shell, '--no-daemon', '--console=plain',
    "-PulwVersionName=$VersionName", "-PulwVersionCode=$versionCode")
if (-not $Debug -and (Test-Path $keystore)) {
    $gradleArgs += @("-PulwStoreFile=$keystore",
        "-PulwStorePassword=$($android.android_signing_store_password)",
        "-PulwKeyAlias=$($android.android_signing_key_alias)",
        "-PulwKeyPassword=$($android.android_signing_key_password)")
}
$task = if ($Debug) { 'assembleDebug' } else { 'assembleRelease' }
& $gradle @gradleArgs $task
if ($LASTEXITCODE -ne 0) { throw "Gradle 构建失败（$LASTEXITCODE）" }

$variant = if ($Debug) { 'debug' } else { 'release' }
$apk = Get-ChildItem (Join-Path $shell "app\build\outputs\apk\$variant") -Filter '*.apk' | Select-Object -First 1
if (-not $apk) { throw '没有找到生成的 APK' }
$outDir = Join-Path $repo 'output\android'
New-Item -ItemType Directory -Force $outDir | Out-Null
$suffix = if ($Debug) { '-debug' } else { '' }
$target = Join-Path $outDir "Ultimate-$VersionName$suffix.apk"
Copy-Item $apk.FullName $target -Force
Write-Host "APK: $target ($([math]::Round($apk.Length / 1MB, 2)) MB)"
