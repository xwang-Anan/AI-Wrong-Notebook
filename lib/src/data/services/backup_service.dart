import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 8.1：完整备份 / 恢复服务。
///
/// 备份文件为 gzip 压缩的 JSON 信封，包含：
/// - 数据库结构版本、种子版本、导出时间；
/// - 用户数据表（错题、生成练习、作答记录、掌握度、计划、试卷快照、
///   小问、阅读材料页、标签、知识点关联、分析版本等）；
/// - 用户自建的学科/单元/知识点与用户覆盖层；
/// - 题目图片、阅读材料页图片；
/// - 非敏感设置（显示设置、学生档案、提示词等）。
///
/// 安全边界：
/// - 不导出 AI 服务商配置 / API Key（`ai_` 前缀设置一律排除）；
/// - 不导出种子题与种子知识体系（可由内置种子包恢复，且体积大）；
/// - 解压后体积超过 [maxUncompressedBytes] 的文件直接拒绝（防 zip bomb）；
/// - 通过 SHA-256 校验载荷完整性，校验失败拒绝导入；
/// - 校验不通过时不会写入任何数据（先校验后写入）。
class BackupService {
  BackupService(
    this._db, {
    Future<Directory> Function()? imageDirectoryProvider,
    DateTime Function()? clock,
    this.maxUncompressedBytes = defaultMaxUncompressedBytes,
  })  : _imageDirectoryProvider = imageDirectoryProvider,
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Future<Directory> Function()? _imageDirectoryProvider;
  final DateTime Function() _clock;

  /// 解压后体积上限（构造可覆盖，便于测试高压缩比文件）。
  final int maxUncompressedBytes;

  static const String formatName = 'smart_wrong_notebook_backup';
  static const int formatVersion = 1;
  static const String appVersion = '1.0.0+1';
  static const int defaultMaxUncompressedBytes = 256 * 1024 * 1024;
  static const int maxCompressedBytes = 512 * 1024 * 1024;

  /// 用户数据表（按依赖顺序：先父表后子表）。
  static const List<String> userTables = <String>[
    'question_records',
    'generated_exercises',
    'review_logs',
    'ai_conversation_messages',
    'analysis_jobs',
    'tags',
    'question_tags',
    'question_knowledge_points',
    'question_parts',
    'question_part_knowledge_points',
    'stimulus_materials',
    'material_pages',
    'question_attachments',
    'import_tasks',
    'analyses',
    'attempts',
    'attempt_knowledge_points',
    'knowledge_mastery',
    'knowledge_point_schedules',
    'papers',
    'paper_items',
    'paper_attempts',
    'paper_attempt_items',
    'subject_overrides',
    'knowledge_point_overrides',
  ];

  /// 仅备份用户自建行（is_seed = 0）的种子表。
  static const List<String> customTaxonomyTables = <String>[
    'subjects',
    'curriculum_units',
    'knowledge_points',
  ];

  /// 图片路径列：[表名, 列名]。
  static const List<List<String>> _imageColumns = <List<String>>[
    ['question_records', 'original_image_path'],
    ['question_attachments', 'image_path'],
    ['material_pages', 'image_path'],
  ];

  static const Set<String> _excludedSettingPrefixes = <String>{
    'ai_',
    'seed_',
  };

  static final RegExp _identifier = RegExp(r'^[a-z_][a-z0-9_]*$');

  /// 导出完整备份字节（gzip JSON）。成功返回：[summary] 与压缩后的字节。
  Future<({Uint8List bytes, BackupSummary summary})> exportBackup() async {
    final payload = await _buildPayload();
    final payloadJson = jsonEncode(payload);
    final checksum = sha256.convert(utf8.encode(payloadJson)).toString();
    final exportedAt = _clock().toUtc().toIso8601String();
    final envelope = <String, dynamic>{
      'format': formatName,
      'formatVersion': formatVersion,
      'appVersion': appVersion,
      'exportedAt': exportedAt,
      'checksumAlgorithm': 'sha256',
      'checksum': checksum,
      'attribution':
          '知识体系数据来自 CN-curriculum-taxonomy，按 CC BY-NC 4.0 许可使用。',
      'payload': payload,
    };
    final raw = utf8.encode(jsonEncode(envelope));
    final compressed = Uint8List.fromList(gzip.encode(raw));
    final summary = BackupSummary(
      formatVersion: formatVersion,
      schemaVersion: _db.schemaVersion,
      exportedAt: exportedAt,
      questionCount: (payload['tables']['question_records'] as List).length,
      exerciseCount: (payload['tables']['generated_exercises'] as List).length,
      attemptCount: (payload['tables']['attempts'] as List).length,
      paperCount: (payload['tables']['papers'] as List).length,
      imageCount: (payload['images'] as List).length,
      uncompressedBytes: raw.length,
      compressedBytes: compressed.length,
    );
    return (bytes: compressed, summary: summary);
  }

  Future<Map<String, dynamic>> _buildPayload() async {
    final tables = <String, dynamic>{};
    for (final table in userTables) {
      tables[table] =
          await _selectAll(table);
    }
    for (final table in customTaxonomyTables) {
      tables[table] = await _db
          .customSelect('SELECT * FROM $table WHERE is_seed = 0')
          .get()
          .then((rows) => [for (final r in rows) Map<String, dynamic>.from(r.data)]);
    }

    final settingsRows = await _db.customSelect('SELECT * FROM settings_entries').get();
    final settings = <Map<String, dynamic>>[];
    for (final row in settingsRows) {
      final key = row.data['key'] as String? ?? '';
      if (key.isEmpty) continue;
      if (_excludedSettingPrefixes.any(key.startsWith)) continue;
      settings.add(Map<String, dynamic>.from(row.data));
    }

    final imagePaths = <String>{};
    for (final entry in _imageColumns) {
      for (final row in tables[entry[0]] as List<dynamic>) {
        final value = (row as Map<String, dynamic>)[entry[1]];
        if (value is String && value.trim().isNotEmpty) {
          imagePaths.add(value);
        }
      }
    }
    final images = <Map<String, dynamic>>[];
    var index = 0;
    for (final path in imagePaths) {
      final file = File(path);
      if (!await file.exists()) continue;
      final bytes = await file.readAsBytes();
      final ext = p.extension(path).toLowerCase();
      final safeExt = ext.isNotEmpty && ext.length <= 8 ? ext : '.bin';
      images.add(<String, dynamic>{
        'name': 'image_${(++index).toString().padLeft(5, '0')}$safeExt',
        'originalPath': path,
        'bytes': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
        'data': base64Encode(bytes),
      });
    }

    return <String, dynamic>{
      'schemaVersion': _db.schemaVersion,
      'tables': tables,
      'settings': settings,
      'images': images,
    };
  }

  Future<List<Map<String, dynamic>>> _selectAll(String table) async {
    final rows = await _db.customSelect('SELECT * FROM $table').get();
    return [for (final r in rows) Map<String, dynamic>.from(r.data)];
  }

  /// 解析并校验备份字节；校验失败抛出 [BackupException]。
  Future<Map<String, dynamic>> validateBackup(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw const BackupException('备份文件为空');
    }
    if (bytes.length > maxCompressedBytes) {
      throw const BackupException('备份文件过大，已拒绝导入');
    }
    List<int> raw;
    try {
      raw = gzip.decode(bytes);
    } catch (_) {
      throw const BackupException('备份文件已损坏或不是有效的备份文件');
    }
    if (raw.length > maxUncompressedBytes) {
      throw const BackupException('备份解压后超过 256MB 上限，已拒绝导入');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(raw));
    } catch (_) {
      throw const BackupException('备份内容不是有效的 JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupException('备份格式不正确');
    }
    if (decoded['format'] != formatName) {
      throw const BackupException('不是本应用的备份文件');
    }
    final version = decoded['formatVersion'];
    if (version is! int || version < 1) {
      throw const BackupException('备份格式版本无效');
    }
    if (version > formatVersion) {
      throw const BackupException('备份来自更新版本的 App，请先升级 App 再导入');
    }
    final payload = decoded['payload'];
    if (payload is! Map<String, dynamic>) {
      throw const BackupException('备份内容缺少数据载荷');
    }
    final payloadSchema = payload['schemaVersion'];
    if (payloadSchema is! int) {
      throw const BackupException('备份缺少数据库版本信息');
    }
    if (payloadSchema > _db.schemaVersion) {
      throw BackupException(
        '备份来自更新版本的 App（数据库版本 $payloadSchema），'
        '当前 App 版本为 ${_db.schemaVersion}，请先升级 App',
      );
    }
    final checksum = decoded['checksum'];
    if (checksum is! String || checksum.isEmpty) {
      throw const BackupException('备份缺少校验信息');
    }
    final actual = sha256.convert(utf8.encode(jsonEncode(payload))).toString();
    if (actual != checksum) {
      throw const BackupException('备份校验失败，文件可能已被修改或损坏');
    }
    final tables = payload['tables'];
    if (tables is! Map<String, dynamic>) {
      throw const BackupException('备份数据表格式不正确');
    }
    final images = payload['images'];
    if (images != null && images is! List) {
      throw const BackupException('备份图片数据格式不正确');
    }
    return decoded;
  }

  /// 校验并恢复备份。整个数据库写入在事务中完成。
  Future<BackupSummary> restoreBackup(
    Uint8List bytes, {
    Directory? imageDirectory,
  }) async {
    final envelope = await validateBackup(bytes);
    final payload = envelope['payload'] as Map<String, dynamic>;
    final tables = payload['tables'] as Map<String, dynamic>;
    final images = (payload['images'] as List?) ?? const <dynamic>[];
    final settings = (payload['settings'] as List?) ?? const <dynamic>[];

    // 先解码图片到内存，避免写入一半失败导致数据库与图片不一致。
    final decodedImages = <_DecodedImage>[];
    for (final item in images) {
      if (item is! Map) {
        throw const BackupException('备份图片项格式不正确');
      }
      final name = item['name'];
      final originalPath = item['originalPath'];
      final data = item['data'];
      if (name is! String ||
          originalPath is! String ||
          data is! String ||
          name.contains('/') ||
          name.contains('\\') ||
          name.contains('..')) {
        throw const BackupException('备份图片项格式不正确');
      }
      List<int> decodedBytes;
      try {
        decodedBytes = base64Decode(data);
      } catch (_) {
        throw const BackupException('备份图片数据已损坏');
      }
      final expected = item['sha256'];
      if (expected is String &&
          expected.isNotEmpty &&
          sha256.convert(decodedBytes).toString() != expected) {
        throw BackupException('备份图片校验失败：$name');
      }
      decodedImages.add(
        _DecodedImage(name: name, originalPath: originalPath, bytes: decodedBytes),
      );
    }

    final targetDir = imageDirectory ?? await _defaultImageDirectory();
    await targetDir.create(recursive: true);
    final restoredPathByOriginal = <String, String>{};
    for (final image in decodedImages) {
      final target = p.join(targetDir.path, image.name);
      await File(target).writeAsBytes(image.bytes, flush: true);
      restoredPathByOriginal[image.originalPath] = target;
    }

    final allowedTables = <String>{
      ...userTables,
      ...customTaxonomyTables,
    };

    await _db.transaction(() async {
      // 清空用户数据（保留种子体系与 AI 设置）。
      for (final table in userTables.reversed) {
        await _db.customStatement('DELETE FROM $table');
      }
      for (final table in customTaxonomyTables) {
        await _db.customStatement('DELETE FROM $table WHERE is_seed = 0');
      }
      // 写入备份数据。
      for (final table in userTables) {
        final rows = tables[table];
        if (rows == null) continue;
        await _insertRows(table, rows);
      }
      for (final table in customTaxonomyTables) {
        final rows = tables[table];
        if (rows == null) continue;
        await _insertRows(table, rows);
      }
      // 未知表直接拒绝，避免静默丢数据。
      for (final table in tables.keys) {
        if (!allowedTables.contains(table)) {
          throw BackupException('备份包含未知数据表：$table');
        }
      }
      // 恢复非敏感设置。
      for (final item in settings) {
        if (item is! Map) continue;
        final key = item['key'];
        final value = item['value'];
        if (key is! String || key.isEmpty || value is! String) continue;
        if (_excludedSettingPrefixes.any(key.startsWith)) continue;
        final updatedAt = item['updated_at'] is int
            ? item['updated_at'] as int
            : DateTime.now().millisecondsSinceEpoch ~/ 1000;
        await _db.customStatement(
          'INSERT OR REPLACE INTO settings_entries (key, value, updated_at) '
          'VALUES (?, ?, ?)',
          [key, value, updatedAt],
        );
      }
      // 重写图片路径到恢复后的位置。
      for (final entry in _imageColumns) {
        for (final pathEntry in restoredPathByOriginal.entries) {
          await _db.customStatement(
            'UPDATE ${entry[0]} SET ${entry[1]} = ? WHERE ${entry[1]} = ?',
            [pathEntry.value, pathEntry.key],
          );
        }
      }
    });

    final payloadTables = tables;
    return BackupSummary(
      formatVersion: envelope['formatVersion'] as int,
      schemaVersion: payload['schemaVersion'] as int,
      exportedAt: envelope['exportedAt'] as String? ?? '',
      questionCount: (payloadTables['question_records'] as List?)?.length ?? 0,
      exerciseCount:
          (payloadTables['generated_exercises'] as List?)?.length ?? 0,
      attemptCount: (payloadTables['attempts'] as List?)?.length ?? 0,
      paperCount: (payloadTables['papers'] as List?)?.length ?? 0,
      imageCount: decodedImages.length,
      uncompressedBytes: 0,
      compressedBytes: bytes.length,
    );
  }

  Future<void> _insertRows(String table, dynamic rows) async {
    if (rows is! List) {
      throw BackupException('备份数据表格式不正确：$table');
    }
    for (final item in rows) {
      if (item is! Map) {
        throw BackupException('备份数据行格式不正确：$table');
      }
      final row = Map<String, dynamic>.from(item);
      if (row.isEmpty) continue;
      final columns = row.keys.toList();
      for (final column in columns) {
        if (!_identifier.hasMatch(column)) {
          throw BackupException('备份包含非法列名：$table.$column');
        }
      }
      final columnList = columns.join(', ');
      final placeholders = List<String>.filled(columns.length, '?').join(', ');
      final values = [for (final column in columns) row[column]];
      await _db.customStatement(
        'INSERT OR REPLACE INTO $table ($columnList) VALUES ($placeholders)',
        values,
      );
    }
  }

  Future<Directory> _defaultImageDirectory() async {
    if (_imageDirectoryProvider != null) {
      return _imageDirectoryProvider();
    }
    final docs = await getApplicationDocumentsDirectory();
    final stamp = _clock().millisecondsSinceEpoch;
    return Directory(p.join(docs.path, 'restored_images', '$stamp'));
  }
}

class _DecodedImage {
  const _DecodedImage({
    required this.name,
    required this.originalPath,
    required this.bytes,
  });

  final String name;
  final String originalPath;
  final List<int> bytes;
}

/// 备份摘要（导出后或恢复后返回）。
class BackupSummary {
  const BackupSummary({
    required this.formatVersion,
    required this.schemaVersion,
    required this.exportedAt,
    required this.questionCount,
    required this.exerciseCount,
    required this.attemptCount,
    required this.paperCount,
    required this.imageCount,
    required this.uncompressedBytes,
    required this.compressedBytes,
  });

  final int formatVersion;
  final int schemaVersion;
  final String exportedAt;
  final int questionCount;
  final int exerciseCount;
  final int attemptCount;
  final int paperCount;
  final int imageCount;
  final int uncompressedBytes;
  final int compressedBytes;

  @override
  String toString() {
    return 'BackupSummary(questions=$questionCount, exercises=$exerciseCount, '
        'attempts=$attemptCount, papers=$paperCount, images=$imageCount, '
        'uncompressed=$uncompressedBytes, compressed=$compressedBytes)';
  }
}

/// 备份校验或恢复失败时抛出，message 可直接展示给用户。
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}
