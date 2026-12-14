@echo off
setlocal EnableExtensions
rem Build a release APK for BOOX Tab10C Pro (arm64) using the local toolchain.
rem The out-of-process Java/Gradle processes are only allowed to write inside this
rem workspace, and Dart's native-assets hook cannot handle spaces in paths, so the
rem whole build is driven through the 8.3 short path of the repository root.

for %%I in ("%~dp0.") do set "SHORT=%%~sI"
if not exist "%SHORT%\.toolchain\flutter\bin\flutter.bat" (
  echo [ERROR] Flutter SDK not found at %SHORT%\.toolchain\flutter
  exit /b 1
)

set "FLUTTER_ROOT=%SHORT%\.toolchain\flutter"
set "PUB_CACHE=%SHORT%\.toolchain\pub-cache"
set "TEMP=%SHORT%\.toolchain\tmp"
set "TMP=%TEMP%"
set "USERPROFILE=%SHORT%\.toolchain\home"
set "HOME=%USERPROFILE%"
set "APPDATA=%USERPROFILE%\AppData\Roaming"
set "LOCALAPPDATA=%USERPROFILE%\AppData\Local"
set "ANDROID_USER_HOME=%USERPROFILE%\.android"
set "JAVA_HOME=%SHORT%\.toolchain\jdk-17.0.14+7"
set "ANDROID_HOME=%SHORT%\.toolchain\android-sdk"
set "ANDROID_SDK_ROOT=%ANDROID_HOME%"
set "GRADLE_USER_HOME=%SHORT%\.toolchain\gradle-home"
set "PATH=%JAVA_HOME%\bin;%ANDROID_HOME%\platform-tools;%PATH%"
for %%D in ("%TEMP%" "%ANDROID_USER_HOME%" "%GRADLE_USER_HOME%") do if not exist "%%~D" mkdir "%%~D" >nul 2>nul

rem Point Android's Flutter Gradle plugin at the short-path SDK (spaces break it).
powershell -NoProfile -Command "$p = Join-Path (Get-Location) 'android\local.properties'; if (Test-Path $p) { $l = Get-Content $p; $sdk = $env:FLUTTER_ROOT.Replace('\','\\'); if ($l -match '^flutter\.sdk=') { $l = $l -replace '^flutter\.sdk=.*$', ('flutter.sdk=' + $sdk) } else { $l += ('flutter.sdk=' + $sdk) }; Set-Content $p $l -Encoding ASCII }"
if errorlevel 1 (
  echo [WARN] failed to update android\local.properties flutter.sdk
)

cd /d "%SHORT%"
call "%FLUTTER_ROOT%\bin\flutter.bat" build apk --release --target-platform android-arm64 %*
if errorlevel 1 (
  echo [FAILED] build failed
  exit /b 1
)
echo [OK] APK output:
dir /b "build\app\outputs\flutter-apk\*.apk"
endlocal
