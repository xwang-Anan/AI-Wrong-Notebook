import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/ai_timing.dart';

/// 拍照图片处理：上传版压缩（保彩色）、灰度展示图、自适应二值化显示图。
///
/// 6.7：上传版与展示图分开处理：
/// * 上传版长边 1500~2000px、JPEG 约 80，保留彩色（红笔批改等可能被模型使用）；
/// * 展示图入库后生成：灰度、对比增强、轻微锐化，默认用于详情/全屏/重新识别兜底；
/// * 二值化只用于显示模式，按局部亮度自适应阈值现场生成。
class ImageProcessingService {
  ImageProcessingService({
    Future<Directory> Function()? cacheDirectoryProvider,
    this.maxLongEdge = 1800,
    this.jpegQuality = 80,
    this.displayJpegQuality = 82,
  }) : _cacheDirectoryProvider =
            cacheDirectoryProvider ?? _defaultCacheDirectory;

  static final ImageProcessingService shared = ImageProcessingService();

  final Future<Directory> Function() _cacheDirectoryProvider;
  final int maxLongEdge;
  final int jpegQuality;
  final int displayJpegQuality;

  int cacheHits = 0;
  int cacheMisses = 0;
  int compressionFailures = 0;
  final List<String> failureReasons = <String>[];

  static Future<Directory> _defaultCacheDirectory() async {
    try {
      final dir = await getTemporaryDirectory();
      return Directory('${dir.path}/ai_upload_cache');
    } catch (_) {
      return Directory('${Directory.systemTemp.path}/ai_upload_cache');
    }
  }

  static img.Image _flattenOnWhite(img.Image image) {
    if (!image.hasAlpha) return image;
    final white = img.Image(
      width: image.width,
      height: image.height,
      numChannels: 3,
    );
    img.fill(white, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(white, image);
    return white;
  }

  static img.Image _resizeLongEdge(
    img.Image source,
    int longEdge,
    img.Interpolation interpolation,
  ) {
    final longest = math.max(source.width, source.height);
    if (longest <= longEdge) return source;
    final scale = longEdge / longest;
    final width = math.max(1, (source.width * scale).round());
    final height = math.max(1, (source.height * scale).round());
    return img.copyResize(
      source,
      width: width,
      height: height,
      interpolation: interpolation,
    );
  }

  static Uint8List buildUploadJpeg(
    Uint8List bytes, {
    int maxLongEdge = 1800,
    int quality = 80,
  }) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('无法解码图片');
    }
    final oriented = img.bakeOrientation(decoded);
    final flat = _flattenOnWhite(oriented);
    final resized =
        _resizeLongEdge(flat, maxLongEdge, img.Interpolation.average);
    return img.encodeJpg(resized, quality: quality);
  }

  static Uint8List buildDisplayJpeg(
    Uint8List bytes, {
    int maxLongEdge = 1800,
    int quality = 82,
  }) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('无法解码图片');
    }
    final oriented = img.bakeOrientation(decoded);
    final flat = _flattenOnWhite(oriented);
    var gray = img.grayscale(flat);
    gray = img.adjustColor(gray, contrast: 1.35, brightness: 1.04);
    gray = img.convolution(
      gray,
      filter: const <num>[0, -1, 0, -1, 5, -1, 0, -1, 0],
    );
    final resized =
        _resizeLongEdge(gray, maxLongEdge, img.Interpolation.average);
    return img.encodeJpg(resized, quality: quality);
  }

  /// 自适应阈值二值化（使用积分图按局部均值计算阈值），返回 PNG。
  static Uint8List buildBinaryPng(
    Uint8List bytes, {
    int? blockSize,
  }) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('无法解码图片');
    }
    final gray = img.grayscale(img.bakeOrientation(decoded));
    final w = gray.width;
    final h = gray.height;
    final lum = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final value = gray.getPixel(x, y).luminance;
        lum[y * w + x] = value.round().clamp(0, 255).toInt();
      }
    }
    final integral = Int32List((w + 1) * (h + 1));
    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      for (var x = 0; x < w; x++) {
        rowSum += lum[y * w + x];
        integral[(y + 1) * (w + 1) + (x + 1)] =
            integral[y * (w + 1) + (x + 1)] + rowSum;
      }
    }
    var block = blockSize ?? math.max(9, (math.min(w, h) ~/ 32) | 1);
    if (block % 2 == 0) block++;
    final radius = block ~/ 2;
    final out = img.Image(width: w, height: h, numChannels: 3);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(h - 1, y + radius);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - radius);
        final x1 = math.min(w - 1, x + radius);
        final area = (y1 - y0 + 1) * (x1 - x0 + 1);
        final sum = integral[(y1 + 1) * (w + 1) + (x1 + 1)] -
            integral[y0 * (w + 1) + (x1 + 1)] -
            integral[(y1 + 1) * (w + 1) + x0] +
            integral[y0 * (w + 1) + x0];
        final mean = sum / area;
        // 阈值略低于局部均值：浅灰印刷线/浅铅笔线仍能保留为黑色前景。
        final threshold = mean - 10;
        final black = lum[y * w + x] < threshold;
        final v = black ? 0 : 255;
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return img.encodePng(out);
  }

  /// 返回上传版字节：按原图内容 SHA-256 缓存复用；失败回退原图并记录原因。
  Future<Uint8List> uploadBytesForFile(String path) async {
    final stopwatch = Stopwatch()..start();
    final original = await File(path).readAsBytes();
    final hash = sha256.convert(original).toString();
    final cacheDir = await _cacheDirectoryProvider();
    final cacheFile = File('${cacheDir.path}/upload_$hash.jpg');
    try {
      if (await cacheFile.exists()) {
        final cached = await cacheFile.readAsBytes();
        cacheHits++;
        AiTiming.record('imageCompress', stopwatch.elapsed);
        return cached;
      }
    } catch (_) {
      // 缓存读取失败时继续重新生成。
    }
    try {
      final processed = await Isolate.run(() => buildUploadJpeg(
            original,
            maxLongEdge: maxLongEdge,
            quality: jpegQuality,
          ));
      await cacheDir.create(recursive: true);
      final temp = File('${cacheFile.path}.tmp');
      await temp.writeAsBytes(processed, flush: true);
      await temp.rename(cacheFile.path);
      cacheMisses++;
      AiTiming.record('imageCompress', stopwatch.elapsed);
      return processed;
    } catch (error) {
      compressionFailures++;
      final reason = error.toString();
      failureReasons.add(reason);
      debugPrint('[ImageProcessing] 上传版生成失败，回退原图: $reason');
      AiTiming.record('imageCompress', stopwatch.elapsed);
      return original;
    }
  }

  Future<Uint8List> uploadBytesForBytes(Uint8List original) async {
    final hash = sha256.convert(original).toString();
    final cacheDir = await _cacheDirectoryProvider();
    final cacheFile = File('${cacheDir.path}/upload_$hash.jpg');
    try {
      if (await cacheFile.exists()) {
        cacheHits++;
        return cacheFile.readAsBytes();
      }
    } catch (_) {}
    try {
      final processed = await Isolate.run(() => buildUploadJpeg(
            original,
            maxLongEdge: maxLongEdge,
            quality: jpegQuality,
          ));
      await cacheDir.create(recursive: true);
      await cacheFile.writeAsBytes(processed, flush: true);
      cacheMisses++;
      return processed;
    } catch (error) {
      cacheMisses++;
      compressionFailures++;
      failureReasons.add(error.toString());
      debugPrint('[ImageProcessing] 上传版生成失败，回退原图: $error');
      return original;
    }
  }

  /// 6.7 显示模式“黑白二值”：按源图内容哈希缓存现场生成的二值图。
  Future<File> binaryDisplayFile(String sourcePath) async {
    final stopwatch = Stopwatch()..start();
    final source = File(sourcePath);
    final original = await source.readAsBytes();
    final hash = sha256.convert(original).toString();
    final cacheDir = await _cacheDirectoryProvider();
    final cacheFile = File('${cacheDir.path}/binary_$hash.png');
    try {
      if (await cacheFile.exists()) {
        cacheHits++;
        AiTiming.record('imageBinary', stopwatch.elapsed);
        return cacheFile;
      }
    } catch (_) {
      // 缓存读取失败时继续重新生成。
    }
    final png = await Isolate.run(() => buildBinaryPng(original));
    await cacheDir.create(recursive: true);
    final temp = File('${cacheFile.path}.tmp');
    await temp.writeAsBytes(png, flush: true);
    await temp.rename(cacheFile.path);
    cacheMisses++;
    AiTiming.record('imageBinary', stopwatch.elapsed);
    return cacheFile;
  }
}
