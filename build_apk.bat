@echo off
setlocal EnableExtensions
rem ============================================================
rem  AI 错题本 - 一键构建 BOOX Tab10C Pro 可安装 APK (Windows)
rem  在项目根目录双击运行；产物：build\app\outputs\flutter-apk\
rem  说明：本机 Flutter / Android SDK / JDK 全部位于 .toolchain 目录，
rem        使用 8.3 短路径规避路径空格导致 Dart 原生资源钩子失败的问题。
rem ============================================================

set "SHORT=D:\VIDEOG~1\ai-wrong-notebook"
if not exist "%SHORT%" (
  echo [ERROR] 找不到短路径 %SHORT%
  echo 请先执行: cmd /c for %I in ^("D:\ videog coding\ai-wrong-notebook"^) do @echo %~sI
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
set "JAVA_HOME=%SHORT%\.toolchain\jdk-17.0.14+7"
set "ANDROID_HOME=%SHORT%\.toolchain\android-sdk"
set "ANDROID_SDK_ROOT=%ANDROID_HOME%"
set "ANDROID_USER_HOME=%SHORT%\.toolchain\android-home"
set "GRADLE_USER_HOME=%SHORT%\.toolchain\gradle-home"
set "PATH=%JAVA_HOME%\bin;%ANDROID_HOME%\platform-tools;%PATH%"

cd /d "%SHORT%"
if not exist "android\key.properties" (
  echo [INFO] 未找到 android\key.properties，release 包将使用 debug 签名（可直接安装）。
)

call "%FLUTTER_ROOT%\bin\flutter.bat" build apk --release --target-platform android-arm64 %*
if errorlevel 1 (
  echo.
  echo [FAILED] 构建失败，请查看上面的错误信息。
  exit /b 1
)

echo.
echo [OK] APK 输出目录: %SHORT%\build\app\outputs\flutter-apk\
dir /b "build\app\outputs\flutter-apk\*.apk"
endlocal
