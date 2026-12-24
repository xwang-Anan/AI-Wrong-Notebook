import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// T2：按 EXIF Orientation 把图片一次性扶正并重置方向标记。
///
/// 返回 true 表示确实做了旋转/保存（原图带非 1 的 Orientation）；
/// 返回 false 表示图片本来就正向（Orientation 缺失或为 1），无需重写。
/// 文件不存在、格式不在 JPG/PNG 范围或解码失败时抛出异常，由调用方记录。
Future<bool> bakeExifOrientationIfNeeded(File file) async {
  final lower = file.path.toLowerCase();
  final bool isPng = lower.endsWith('.png');
  final bool isJpg = lower.endsWith('.jpg') || lower.endsWith('.jpeg');
  if (!isPng && !isJpg) {
    throw UnsupportedError('不支持的图片格式：${_displayExtension(file.path)}');
  }
  if (!await file.exists()) {
    throw FileSystemException('图片文件不存在', file.path);
  }
  final bytes = await file.readAsBytes();
  final encoded = await _encodeOrientedBytes(
    bytes,
    isPng: isPng,
    isJpg: isJpg,
  );
  if (encoded == null) return false;
  await _replaceFileAtomically(file, encoded);
  return true;
}

/// U6：解码/旋转/重编码放到后台 isolate，避免阻塞界面。
/// 返回 null 表示图片本来就正向，无需重写。
Future<Uint8List?> _encodeOrientedBytes(
  Uint8List bytes, {
  required bool isPng,
  required bool isJpg,
}) {
  return Isolate.run(() {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('图片解码失败');
    }
    // image 4.13 的 JPEG 解码器会自动按 EXIF 方向旋转像素并清空方向标记，
    // 因此 JPEG 必须从未解码的原始字节读取 EXIF 方向，否则会误判为“已正向”
    // 而跳过重写，原文件的 Orientation 标记永远残留。
    final orientation = isJpg
        ? (img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1)
        : (decoded.exif.imageIfd.orientation ?? 1);
    if (orientation == 1) return null;
    // JPEG 像素已被解码器扶正；PNG 等格式解码不做方向旋转，需显式 bake。
    final oriented = isJpg ? decoded : img.bakeOrientation(decoded);
    return isPng
        ? img.encodePng(oriented)
        : img.encodeJpg(oriented, quality: 92);
  });
}

/// U6：启动时恢复上次原子替换中断留下的 `.orientation-*.bak/.tmp`。
/// 仅处理数据库仍在引用的目标路径，目标缺失且存在最近备份时先恢复原图。
Future<void> recoverOrientationArtifacts(Iterable<String> targetPaths) async {
  for (final path in targetPaths) {
    final target = File(path);
    final dir = target.parent;
    if (!await dir.exists()) continue;
    final name = p.basename(path);
    final prefix = '$name.orientation-';
    final backups = <File>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final base = p.basename(entity.path);
        if (!base.startsWith(prefix)) continue;
        if (base.endsWith('.bak')) {
          backups.add(entity);
        } else if (base.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      continue;
    }
    if (!await target.exists() && backups.isNotEmpty) {
      backups.sort((a, b) => b.path.compareTo(a.path));
      try {
        await backups.first.rename(target.path);
        backups.removeAt(0);
      } catch (_) {
        // 恢复失败保留备份文件，交给下次启动继续。
        continue;
      }
    }
    if (await target.exists()) {
      for (final backup in backups) {
        try {
          await backup.delete();
        } catch (_) {}
      }
    }
  }
}

/// U6：先写同目录临时文件，再 rename 覆盖原图；任何一步失败都保留原图。
Future<void> _replaceFileAtomically(File target, Uint8List bytes) async {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final temp = File('${target.path}.orientation-$stamp.tmp');
  final backup = File('${target.path}.orientation-$stamp.bak');
  await temp.writeAsBytes(bytes, flush: true);
  await target.copy(backup.path);
  try {
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      // Windows 等不允许 rename 直接覆盖已有文件；此时已有备份，先移除再 rename。
      await target.delete();
      await temp.rename(target.path);
    }
    if (await backup.exists()) {
      await backup.delete();
    }
  } catch (_) {
    if (!await target.exists() && await backup.exists()) {
      await backup.rename(target.path);
    }
    rethrow;
  } finally {
    if (await temp.exists()) {
      try {
        await temp.delete();
      } catch (_) {}
    }
    if (await target.exists() && await backup.exists()) {
      try {
        await backup.delete();
      } catch (_) {}
    }
  }
}

String _displayExtension(String path) {
  final lastDot = path.lastIndexOf('.');
  if (lastDot < 0 || lastDot == path.length - 1) return '(无扩展名)';
  return path.substring(lastDot);
}

class ImageStorageService {
  ImageStorageService();

  Future<String> saveImage(File source) async {
    try {
      final Directory appDir = await getApplicationDocumentsDirectory().timeout(
        const Duration(seconds: 5),
        onTimeout: () => Directory.current,
      );
      final String imagesDir = '${appDir.path}/wrong_question_images';
      await Directory(imagesDir)
          .create(recursive: true)
          .timeout(const Duration(seconds: 5));
      return _saveOriented(source, imagesDir);
    } catch (e) {
      debugPrint('[ImageStorageService] 保存到应用目录失败（${e.runtimeType}），降级到临时目录');
      // Fallback: save to temp directory
      final tempDir = Directory.systemTemp;
      final imagesDir = '${tempDir.path}/wrong_question_images';
      await Directory(imagesDir).create(recursive: true);
      return _saveOriented(source, imagesDir);
    }
  }

  /// T2：入库即按 EXIF Orientation 扶正，存下来的原图本身就是正向；
  /// 重新编码不携带 Orientation 标记，避免下游再次旋转。
  Future<String> _saveOriented(File source, String imagesDir) async {
    final String id = const Uuid().v4();
    String ext = _getExtension(source.path);
    final Uint8List bytes = await source.readAsBytes();
    final lower = ext.toLowerCase();
    final bool isPng = lower == '.png';
    final bool isJpg = lower == '.jpg' || lower == '.jpeg';
    Uint8List? encoded;
    try {
      encoded = await _encodeOrientedBytes(
        bytes,
        isPng: isPng,
        isJpg: isJpg,
      );
    } catch (_) {
      encoded = null;
    }
    if (encoded != null) {
      if (!isPng && !isJpg) {
        // 非 JPG/PNG 的带方向图统一转存为 JPG，确保存储扩展名与实际编码一致。
        ext = '.jpg';
      }
      final newPath = '$imagesDir/$id$ext';
      await File(newPath).writeAsBytes(encoded, flush: true);
      return newPath;
    }
    final newPath = '$imagesDir/$id$ext';
    await File(newPath).writeAsBytes(bytes, flush: true);
    return newPath;
  }

  String _getExtension(String path) {
    final lastDot = path.lastIndexOf('.');
    if (lastDot < 0) return '.jpg';
    return path.substring(lastDot);
  }

  /// 删除图片文件。返回是否成功（文件本就不存在也视为成功），
  /// 失败不再静默吞掉，由调用方记录并提示。
  Future<bool> deleteImage(String imagePath) async {
    try {
      final File file = File(imagePath);
      if (await file.exists()) {
        await file.delete();
      }
      return true;
    } catch (e) {
      return false;
    }
  }
}
