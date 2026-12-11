# Isolates Android build toolchain on D: without modifying global Java 1.8
# or the company ~/.gradle/init.gradle configuration.
#
# Usage in PowerShell:
#   . .\scripts\android_env.ps1
#   flutter devices
#   flutter run

$env:JAVA_HOME = "D:\android-dev\jdk-21"
$env:ANDROID_HOME = "D:\android-dev\sdk"
$env:ANDROID_SDK_ROOT = "D:\android-dev\sdk"
$env:GRADLE_USER_HOME = "D:\android-dev\gradle-home"

$androidPaths = @(
  "D:\android-dev\sdk\platform-tools",
  "D:\android-dev\sdk\cmdline-tools\latest\bin",
  "$env:USERPROFILE\AppData\AndroidCLI"
)

foreach ($dir in $androidPaths) {
  if ($env:Path -notlike "*$dir*") {
    $env:Path = "$dir;$env:Path"
  }
}

# Sync active HTTP_PROXY / HTTPS_PROXY into isolated D:\android-dev\gradle-home\gradle.properties
$proxyUrl = if ($env:HTTPS_PROXY) { $env:HTTPS_PROXY } elseif ($env:HTTP_PROXY) { $env:HTTP_PROXY } else { $null }
if ($proxyUrl) {
  try {
    $uri = [System.Uri]$proxyUrl
    $gradleProps = Join-Path $env:GRADLE_USER_HOME "gradle.properties"
    @(
      "systemProp.http.proxyHost=$($uri.Host)"
      "systemProp.http.proxyPort=$($uri.Port)"
      "systemProp.https.proxyHost=$($uri.Host)"
      "systemProp.https.proxyPort=$($uri.Port)"
      "org.gradle.jvmargs=-Xmx896m -XX:MaxMetaspaceSize=256m -XX:ReservedCodeCacheSize=96m"
      "kotlin.daemon.jvm.options=-Xmx384m"
      "org.gradle.workers.max=2"
    ) | Set-Content -Path $gradleProps -Encoding ASCII
  } catch {}
}

Write-Host "Android build env ready (isolated on D:\android-dev\):" -ForegroundColor Green
Write-Host "  JAVA_HOME        = $env:JAVA_HOME"
Write-Host "  ANDROID_HOME     = $env:ANDROID_HOME"
Write-Host "  GRADLE_USER_HOME = $env:GRADLE_USER_HOME"
Write-Host ""
Write-Host "Wireless ADB tip:" -ForegroundColor Cyan
Write-Host "  1. adb pair <phone-ip>:<pair-port> <6-digit-code>"
Write-Host "  2. adb connect <phone-ip>:<debug-port>"
Write-Host "  3. flutter run"
