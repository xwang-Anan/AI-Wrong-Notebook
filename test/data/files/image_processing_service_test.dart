import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/data/files/image_processing_service.dart';

img.Image _sampleImage() {
  final image = img.Image(width: 240, height: 160, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  // 黑色“文字”块
  img.fillRect(image, x1: 20, y1: 20, x2: 120, y2: 60, color: img.ColorRgb8(0, 0, 0));
  // 红笔批改块（上传版需保留彩色）
  img.fillRect(image, x1: 140, y1: 90, x2: 220, y2: 140, color: img.ColorRgb8(220, 30, 30));
  return image;
}

void main() {
  final sampleBytes = Uint8List.fromList(img.encodeJpg(_sampleImage(), quality: 95));

  test('上传版压缩保留彩色与内容', () {
    final upload = ImageProcessingService.buildUploadJpeg(
      sampleBytes,
      maxLongEdge: 1800,
      quality: 80,
    );
    expect(upload, isNotEmpty);
    final decoded = img.decodeImage(upload)!;
    expect(decoded.width, 240);
    expect(decoded.height, 160);
    final red = decoded.getPixel(180, 115);
    expect(red.r, greaterThan(150));
    expect(red.g, lessThan(110));
    expect(red.b, lessThan(110));
  });

  test('上传版按长边限制缩放', () {
    final upload = ImageProcessingService.buildUploadJpeg(
      sampleBytes,
      maxLongEdge: 120,
      quality: 80,
    );
    final decoded = img.decodeImage(upload)!;
    expect(decoded.width, 120);
    expect(decoded.height, 80);
  });

  test('灰度展示图输出灰度 JPEG，并保留尺寸', () {
    final display = ImageProcessingService.buildDisplayJpeg(sampleBytes);
    final decoded = img.decodeImage(display)!;
    expect(decoded.width, 240);
    expect(decoded.height, 160);
    final red = decoded.getPixel(180, 115);
    expect((red.r - red.g).abs(), lessThanOrEqualTo(3));
    expect((red.g - red.b).abs(), lessThanOrEqualTo(3));
  });

  test('二值化 PNG 仅含黑白像素并保持黑块', () {
    // 细笔画（3px 黑线）在自适应阈值中应保留为黑色前景。
    final lineImage = img.Image(width: 240, height: 160, numChannels: 3);
    img.fill(lineImage, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(lineImage, x1: 20, y1: 79, x2: 200, y2: 81, color: img.ColorRgb8(0, 0, 0));
    final png = ImageProcessingService.buildBinaryPng(
      Uint8List.fromList(img.encodeJpg(lineImage, quality: 95)),
      blockSize: 15,
    );
    final decoded = img.decodeImage(png)!;
    expect(decoded.width, 240);
    expect(decoded.height, 160);
    final black = decoded.getPixel(70, 80);
    final white = decoded.getPixel(70, 30);
    expect(black.r, 0);
    expect(black.g, 0);
    expect(black.b, 0);
    expect(white.r, 255);
    expect(white.g, 255);
    expect(white.b, 255);
  });

  test('无法解码的图片会被拒绝', () {
    expect(
      () => ImageProcessingService.buildUploadJpeg(Uint8List.fromList(<int>[1, 2, 3])),
      throwsFormatException,
    );
    expect(
      () => ImageProcessingService.buildDisplayJpeg(Uint8List.fromList(<int>[1, 2, 3])),
      throwsFormatException,
    );
  });

  test('上传版按文件内容 SHA-256 缓存复用', () async {
    final dir = await Directory.systemTemp.createTemp('image_proc_cache_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/question.jpg');
    await source.writeAsBytes(sampleBytes);
    final cacheDir = Directory('${dir.path}/cache');
    final service = ImageProcessingService(cacheDirectoryProvider: () async => cacheDir);

    final first = await service.uploadBytesForFile(source.path);
    expect(service.cacheMisses, 1);
    expect(service.cacheHits, 0);
    expect(service.compressionFailures, 0);
    final files = cacheDir.listSync().whereType<File>().toList();
    expect(files, hasLength(1));
    expect(files.single.path, contains('upload_'));

    final second = await service.uploadBytesForFile(source.path);
    expect(service.cacheMisses, 1);
    expect(service.cacheHits, 1);
    expect(second, orderedEquals(first));
  });

  test('压缩失败回退原图并记录原因', () async {
    final dir = await Directory.systemTemp.createTemp('image_proc_fallback_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/broken.jpg');
    final broken = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
    await source.writeAsBytes(broken);
    final service = ImageProcessingService(
      cacheDirectoryProvider: () async => Directory('${dir.path}/cache'),
    );
    final bytes = await service.uploadBytesForFile(source.path);
    expect(bytes, orderedEquals(broken));
    expect(service.compressionFailures, 1);
    expect(service.failureReasons, isNotEmpty);
  });

  test('黑白二值显示图按源图哈希缓存', () async {
    final dir = await Directory.systemTemp.createTemp('image_proc_binary_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/display.jpg');
    await source.writeAsBytes(sampleBytes);
    final service = ImageProcessingService(
      cacheDirectoryProvider: () async => Directory('${dir.path}/cache'),
    );
    final first = await service.binaryDisplayFile(source.path);
    expect(await first.exists(), isTrue);
    expect(first.path, endsWith('.png'));
    final second = await service.binaryDisplayFile(source.path);
    expect(second.path, first.path);
    expect(service.cacheHits, 1);
    expect(service.cacheMisses, 1);
  });
}
