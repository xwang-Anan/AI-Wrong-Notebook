import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 8.1：完整备份 / 恢复服务。
///
/// 备份文件为 gzip 压缩的 JSON 信封，包含：
/// - 数据库结构版本、导出时间与备份清单（表数量、记录数量、图片数量、校验信息）；
/// - 用户数据表（错题、生成练习、作答记录、掌握度、计划、试卷快照、
///   小问、阅读材料页、标签、知识点关联、分析版本等）；
/// - 用户自建的学科/单元/知识点与用户覆盖层；
/// - 题目图片、阅读材料页图片；
/// - 非敏感设置（仅白名单内的显示设置、学生档案、提示词等）。
///
/// 安全边界：
/// - 不导出 AI 服务商配置 / API Key（`ai_` 前缀设置一律排除）；
/// - 不导出种子题与种子知识体系（可由内置种子包恢复，且体积大）；
/// - 流式限额解压，解压超过 [maxUncompressedBytes] 立即停止累积（防 zip bomb）；
/// - 通过 SHA-256 校验载荷完整性，校验失败拒绝导入；
/// - 写入任何文件或数据库前，先校验表名、字段、版本、引用关系与图片清单；
/// - 图片先写临时目录，数据库事务成功后才移动到目标目录，失败自动清理；
/// - 设置按白名单整体替换（保留 AI 配置与种子元数据），不残留旧设置；
/// - 自定义 taxonomy 父表先于用户关联表恢复；
/// - 恢复后把运行中的 analysis / import 任务规范化为失败或待校对状态。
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
    'knowledge_point_normalizations',
    'taxonomy_merge_logs',
    'wrong_words',
  ];

  /// 仅备份用户自建行（is_seed = 0）的种子表。
  static const List<String> customTaxonomyTables = <String>[
    'subjects',
    'curriculum_units',
    'knowledge_points',
  ];

  /// 自定义先修关系边：两端任一为自定义知识点（is_seed = 0）时随备份保存。
  static const String customPrerequisiteTable = 'knowledge_prerequisites';

  /// 图片路径列：[表名, 列名]。
  static const List<List<String>> _imageColumns = <List<String>>[
    ['question_records', 'original_image_path'],
    ['question_records', 'display_image_path'],
    ['question_attachments', 'image_path'],
    ['material_pages', 'image_path'],
  ];

  static const Set<String> _excludedSettingPrefixes = <String>{
    'ai_',
    'seed_',
  };

  /// 可备份/恢复的设置白名单（完整键名）。
  static const Set<String> _allowedSettingKeys = <String>{
    'theme_mode',
    'student_profile',
    'onboarding_done',
    'question_seq_next',
    'system_prompt',
    'extraction_system_prompt',
    'import_review_before_save',
    'seed_audit_corrections',
    'legacy_classification_migrated',
  };

  /// 可备份/恢复的设置白名单（前缀）。
  static const List<String> _allowedSettingPrefixes = <String>[
    'display_',
    'pending_classification_',
  ];

  static bool _isExcludedSetting(String key) =>
      !_allowedSettingKeys.contains(key) &&
      _excludedSettingPrefixes.any(key.startsWith);

  static bool _isAllowedSetting(String key) =>
      _allowedSettingKeys.contains(key) ||
      _allowedSettingPrefixes.any(key.startsWith);

  static final RegExp _identifier = RegExp(r'^[a-z_][a-z0-9_]*$');

  String? _resolvedAppVersion;

  /// C4：读取真实应用版本；单元测试环境无平台通道时回退读取仓库 pubspec。
  Future<String> _appVersion() async {
    final cached = _resolvedAppVersion;
    if (cached != null) return cached;
    try {
      final info = await PackageInfo.fromPlatform();
      final version = info.version.trim();
      final build = info.buildNumber.trim();
      if (version.isNotEmpty) {
        return _resolvedAppVersion =
            build.isEmpty ? version : '$version+$build';
      }
    } catch (_) {}
    try {
      final file = File('pubspec.yaml');
      if (await file.exists()) {
        for (final line in await file.readAsLines()) {
          if (line.startsWith('version:')) {
            return _resolvedAppVersion = line.substring(8).trim();
          }
        }
      }
    } catch (_) {}
    return _resolvedAppVersion = 'unknown';
  }

  /// 导出完整备份字节（gzip JSON）。成功返回：[summary] 与压缩后的字节。
  Future<({Uint8List bytes, BackupSummary summary})> exportBackup() async {
    final built = await _buildPayload();
    final payload = built.payload;
    final payloadJson = jsonEncode(payload);
    final checksum = sha256.convert(utf8.encode(payloadJson)).toString();
    final exportedAt = _clock().toUtc().toIso8601String();
    final tables = payload['tables'] as Map<String, dynamic>;
    final images = payload['images'] as List;
    var recordCount = 0;
    for (final rows in tables.values) {
      recordCount += (rows as List).length;
    }
    final manifest = <String, dynamic>{
      'formatVersion': formatVersion,
      'schemaVersion': _db.schemaVersion,
      'tableCount': tables.length,
      'recordCount': recordCount,
      'imageCount': images.length,
      'missingImageCount': built.missingImagePaths.length,
      'missingImages': built.missingImagePaths,
      'checksumAlgorithm': 'sha256',
      'checksum': checksum,
    };
    final envelope = <String, dynamic>{
      'format': formatName,
      'formatVersion': formatVersion,
      'appVersion': await _appVersion(),
      'exportedAt': exportedAt,
      'checksumAlgorithm': 'sha256',
      'checksum': checksum,
      'manifest': manifest,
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
      questionCount: (tables['question_records'] as List).length,
      exerciseCount: (tables['generated_exercises'] as List).length,
      attemptCount: (tables['attempts'] as List).length,
      paperCount: (tables['papers'] as List).length,
      imageCount: images.length,
      uncompressedBytes: raw.length,
      compressedBytes: compressed.length,
      missingImagePaths: built.missingImagePaths,
      tableCount: tables.length,
      recordCount: recordCount,
    );
    return (bytes: compressed, summary: summary);
  }

  Future<({Map<String, dynamic> payload, List<String> missingImagePaths})>
      _buildPayload() async {
    final tables = <String, dynamic>{};
    for (final table in userTables) {
      tables[table] = await _selectAll(table);
    }
    for (final table in customTaxonomyTables) {
      tables[table] = await _db
          .customSelect('SELECT * FROM $table WHERE is_seed = 0')
          .get()
          .then((rows) => [
                for (final r in rows) Map<String, dynamic>.from(r.data)
          ]);
    }
    final customPrerequisites = await _db
        .customSelect(
          'SELECT * FROM $customPrerequisiteTable '
          "WHERE source = 'custom' OR knowledge_point_id NOT IN ("
          'SELECT id FROM knowledge_points WHERE is_seed = 1'
          ') OR prerequisite_id NOT IN ('
          'SELECT id FROM knowledge_points WHERE is_seed = 1'
          ')',
        )
        .get()
        .then((rows) => [
              for (final r in rows) Map<String, dynamic>.from(r.data)
            ]);
    if (customPrerequisites.isNotEmpty) {
      tables[customPrerequisiteTable] = customPrerequisites;
    }

    final settingsRows =
        await _db.customSelect('SELECT * FROM settings_entries').get();
    final settings = <Map<String, dynamic>>[];
    for (final row in settingsRows) {
      final key = row.data['key'] as String? ?? '';
      if (key.isEmpty) continue;
      if (_isExcludedSetting(key)) continue;
      if (!_isAllowedSetting(key)) continue;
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
    final missingImagePaths = <String>[];
    var index = 0;
    for (final path in imagePaths) {
      final file = File(path);
      if (!await file.exists()) {
        missingImagePaths.add(path);
        continue;
      }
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

    return (
      payload: <String, dynamic>{
        'schemaVersion': _db.schemaVersion,
        'tables': tables,
        'settings': settings,
        'images': images,
      },
      missingImagePaths: missingImagePaths,
    );
  }

  Future<List<Map<String, dynamic>>> _selectAll(String table) async {
    final rows = await _db.customSelect('SELECT * FROM $table').get();
    return [for (final r in rows) Map<String, dynamic>.from(r.data)];
  }

  /// 解析并校验备份字节；校验失败抛出 [BackupException]。
  Future<Map<String, dynamic>> validateBackup(Uint8List bytes) async {
    final validated = await _decodeAndValidate(bytes);
    return validated.envelope;
  }

  Future<_ValidatedBackup> _decodeAndValidate(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw const BackupException('备份文件为空');
    }
    if (bytes.length > maxCompressedBytes) {
      throw const BackupException('备份文件过大，已拒绝导入');
    }
    final raw = _gunzipLimited(bytes);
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
    final allowedTables = <String>{
      ...userTables,
      ...customTaxonomyTables,
      customPrerequisiteTable,
    };

    // 先校验表名、字段，再校验其余结构；此时尚未写入任何东西。
    var recordCount = 0;
    for (final entry in tables.entries) {
      final table = entry.key;
      if (!allowedTables.contains(table)) {
        throw BackupException('备份包含未知数据表：$table');
      }
      final rows = entry.value;
      if (rows is! List) {
        throw BackupException('备份数据表格式不正确：$table');
      }
      recordCount += rows.length;
      final columns = await _tableColumns(table);
      for (final item in rows) {
        if (item is! Map) {
          throw BackupException('备份数据行格式不正确：$table');
        }
        for (final column in item.keys) {
          if (column is! String || !_identifier.hasMatch(column)) {
            throw BackupException('备份包含非法列名：$table.$column');
          }
          if (!columns.contains(column)) {
            throw BackupException('备份包含未知字段：$table.$column');
          }
        }
      }
    }

    final settingsRaw = payload['settings'];
    if (settingsRaw != null && settingsRaw is! List) {
      throw const BackupException('备份设置数据格式不正确');
    }
    final settings = <Map<String, dynamic>>[];
    for (final item in (settingsRaw as List?) ?? const <dynamic>[]) {
      if (item is! Map) {
        throw const BackupException('备份设置项格式不正确');
      }
      final key = item['key'];
      final value = item['value'];
      if (key is! String || key.isEmpty || value is! String) {
        throw const BackupException('备份设置项格式不正确');
      }
      if (_isExcludedSetting(key) || !_isAllowedSetting(key)) {
        throw BackupException('备份包含不支持的设置项：$key');
      }
      final rawUpdatedAt = item['updated_at'];
      final updatedAt = rawUpdatedAt is int
          ? rawUpdatedAt
          : _clock().millisecondsSinceEpoch ~/ 1000;
      settings.add(<String, dynamic>{
        'key': key,
        'value': value,
        'updated_at': updatedAt,
      });
    }

    final decodedImages = <_DecodedImage>[];
    final imageNames = <String>{};
    final imagePaths = <String>{};
    for (final item in (images as List?) ?? const <dynamic>[]) {
      if (item is! Map) {
        throw const BackupException('备份图片项格式不正确');
      }
      final name = item['name'];
      final originalPath = item['originalPath'];
      final data = item['data'];
      final expectedSha = item['sha256'];
      if (name is! String ||
          name.isEmpty ||
          originalPath is! String ||
          originalPath.isEmpty ||
          data is! String ||
          name.contains('/') ||
          name.contains('\\') ||
          name.contains('..') ||
          expectedSha is! String ||
          expectedSha.isEmpty) {
        throw const BackupException('备份图片项格式不正确');
      }
      if (!imageNames.add(name)) {
        throw BackupException('备份图片文件名重复：$name');
      }
      List<int> decodedBytes;
      try {
        decodedBytes = base64Decode(data);
      } catch (_) {
        throw const BackupException('备份图片数据已损坏');
      }
      if (sha256.convert(decodedBytes).toString() != expectedSha) {
        throw BackupException('备份图片校验失败：$name');
      }
      imagePaths.add(originalPath);
      decodedImages.add(
        _DecodedImage(
          name: name,
          originalPath: originalPath,
          bytes: decodedBytes,
        ),
      );
    }

    // 图片清单：所有被引用的图片路径都必须在备份中。
    final referencedImagePaths = _collectReferencedImagePaths(tables);
    final missingRefs = referencedImagePaths.difference(imagePaths);
    if (missingRefs.isNotEmpty) {
      throw BackupException(
        '备份不完整，缺少图片文件：${missingRefs.take(5).join('、')}'
        '${missingRefs.length > 5 ? ' 等 ${missingRefs.length} 个' : ''}',
      );
    }

    // 备份清单校验（旧备份可能没有 manifest，保持兼容）。
    final manifest = decoded['manifest'];
    if (manifest != null) {
      if (manifest is! Map<String, dynamic>) {
        throw const BackupException('备份清单格式不正确');
      }
      if (manifest['formatVersion'] != version) {
        throw const BackupException('备份清单的格式版本不一致');
      }
      if (manifest['schemaVersion'] is int &&
          manifest['schemaVersion'] != payloadSchema) {
        throw const BackupException('备份清单的数据库版本不一致');
      }
      if (manifest['tableCount'] is int &&
          manifest['tableCount'] != tables.length) {
        throw const BackupException('备份清单的表数量不一致');
      }
      if (manifest['recordCount'] is int &&
          manifest['recordCount'] != recordCount) {
        throw const BackupException('备份清单的记录数量不一致');
      }
      if (manifest['imageCount'] is int &&
          manifest['imageCount'] != decodedImages.length) {
        throw const BackupException('备份清单的图片数量不一致');
      }
      final missingCount = manifest['missingImageCount'];
      if (missingCount is int && missingCount > 0) {
        throw BackupException(
          '备份不完整：导出时缺少 $missingCount 张图片，已拒绝恢复',
        );
      }
      if (manifest['checksum'] is String && manifest['checksum'] != checksum) {
        throw const BackupException('备份清单的校验信息不一致');
      }
    }

    // 引用关系校验（在删除/写入任何数据前完成）。
    await _validateReferences(tables);

    return _ValidatedBackup(
      envelope: decoded,
      payload: payload,
      tables: tables,
      settings: settings,
      images: decodedImages,
    );
  }

  List<int> _gunzipLimited(Uint8List compressed) {
    final builder = BytesBuilder(copy: false);
    var exceeded = false;
    final sink = _LimitedSink((chunk) {
      if (exceeded) return;
      if (builder.length + chunk.length > maxUncompressedBytes) {
        exceeded = true;
        return;
      }
      builder.add(chunk);
    });
    try {
      final input = gzip.decoder.startChunkedConversion(sink);
      input.add(compressed);
      input.close();
    } catch (_) {
      throw const BackupException('备份文件已损坏或不是有效的备份文件');
    }
    if (exceeded) {
      final limitMb = maxUncompressedBytes ~/ (1024 * 1024);
      throw BackupException('备份解压后超过 ${limitMb}MB 上限，已拒绝导入');
    }
    return builder.takeBytes();
  }

  Future<Set<String>> _tableColumns(String table) async {
    final rows = await _db.customSelect('PRAGMA table_info($table)').get();
    return <String>{
      for (final row in rows)
        if (row.data['name'] is String) row.data['name'] as String,
    };
  }

  Set<String> _collectReferencedImagePaths(Map<String, dynamic> tables) {
    final paths = <String>{};
    for (final entry in _imageColumns) {
      final table = entry[0];
      final column = entry[1];
      final rows = tables[table];
      if (rows is! List) continue;
      for (final row in rows) {
        final value = (row as Map)[column];
        if (value is String && value.trim().isNotEmpty) {
          paths.add(value);
        }
      }
    }
    return paths;
  }

  Set<String> _idsOf(Map<String, dynamic> tables, String table) {
    final rows = tables[table];
    if (rows is! List) return <String>{};
    final ids = <String>{};
    for (final row in rows) {
      final id = (row as Map)['id'];
      if (id is String && id.isNotEmpty) ids.add(id);
    }
    return ids;
  }

  Future<Set<String>> _seedIds(String table) async {
    final rows =
        await _db.customSelect('SELECT id FROM $table WHERE is_seed = 1').get();
    return <String>{
      for (final row in rows)
        if (row.data['id'] is String) row.data['id'] as String,
    };
  }

  Future<void> _validateReferences(Map<String, dynamic> tables) async {
    final qIds = _idsOf(tables, 'question_records');
    final tagIds = _idsOf(tables, 'tags');
    final materialIds = _idsOf(tables, 'stimulus_materials');
    final pageIds = _idsOf(tables, 'material_pages');
    final partIds = _idsOf(tables, 'question_parts');
    final attemptIds = _idsOf(tables, 'attempts');
    final paperIds = _idsOf(tables, 'papers');
    final paperItemIds = _idsOf(tables, 'paper_items');
    final paperAttemptIds = _idsOf(tables, 'paper_attempts');
    final subjectIds = {
      ..._idsOf(tables, 'subjects'),
      ...await _seedIds('subjects'),
    };
    final unitIds = {
      ..._idsOf(tables, 'curriculum_units'),
      ...await _seedIds('curriculum_units'),
    };
    final kpIds = {
      ..._idsOf(tables, 'knowledge_points'),
      ...await _seedIds('knowledge_points'),
    };

    void check(
      String table,
      String column,
      Set<String> valid,
      String target, {
      bool allowNull = false,
      bool allowEmpty = false,
    }) {
      final rows = tables[table];
      if (rows is! List) return;
      for (final item in rows) {
        final value = (item as Map)[column];
        final absent = value == null || (allowEmpty && value == '');
        if (absent) {
          if (allowNull || allowEmpty) continue;
          throw BackupException('备份数据缺少引用字段：$table.$column');
        }
        if (value is! String || !valid.contains(value)) {
          throw BackupException(
            '备份数据引用关系无效：$table.$column=$value'
            ' 未找到对应 $target 记录',
          );
        }
      }
    }

    check('curriculum_units', 'subject_id', subjectIds, 'subjects');
    check('knowledge_points', 'subject_id', subjectIds, 'subjects');
    check('knowledge_points', 'unit_id', unitIds, 'curriculum_units',
        allowNull: true, allowEmpty: true);
    check('subject_overrides', 'subject_id', subjectIds, 'subjects');
    check('knowledge_point_overrides', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('question_knowledge_points', 'question_id', qIds, 'question_records');
    check('question_knowledge_points', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check(customPrerequisiteTable, 'knowledge_point_id', kpIds,
        'knowledge_points');
    check(customPrerequisiteTable, 'prerequisite_id', kpIds,
        'knowledge_points');
    check('question_parts', 'question_id', qIds, 'question_records');
    check('question_part_knowledge_points', 'question_part_id', partIds,
        'question_parts');
    check('question_part_knowledge_points', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('question_tags', 'question_id', qIds, 'question_records');
    check('question_tags', 'tag_id', tagIds, 'tags');
    check('material_pages', 'material_id', materialIds, 'stimulus_materials');
    check('question_attachments', 'question_id', qIds, 'question_records');
    check('question_attachments', 'material_id', materialIds,
        'stimulus_materials', allowNull: true, allowEmpty: true);
    check('question_attachments', 'page_id', pageIds, 'material_pages',
        allowNull: true, allowEmpty: true);
    check('question_records', 'material_id', materialIds, 'stimulus_materials',
        allowNull: true, allowEmpty: true);
    check('generated_exercises', 'question_id', qIds, 'question_records');
    check('generated_exercises', 'knowledge_point_id', kpIds,
        'knowledge_points', allowNull: true, allowEmpty: true);
    check('analyses', 'question_id', qIds, 'question_records');
    check('review_logs', 'question_id', qIds, 'question_records');
    check('ai_conversation_messages', 'question_id', qIds, 'question_records');
    check('analysis_jobs', 'parent_question_id', qIds, 'question_records');
    check('attempts', 'question_id', qIds, 'question_records',
        allowNull: true, allowEmpty: true);
    check('attempt_knowledge_points', 'attempt_id', attemptIds, 'attempts');
    check('attempt_knowledge_points', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('knowledge_mastery', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('knowledge_point_schedules', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('paper_items', 'paper_id', paperIds, 'papers');
    check('paper_items', 'question_id', qIds, 'question_records',
        allowNull: true, allowEmpty: true);
    check('paper_attempts', 'paper_id', paperIds, 'papers');
    check('paper_attempt_items', 'paper_attempt_id', paperAttemptIds,
        'paper_attempts');
    check('paper_attempt_items', 'paper_item_id', paperItemIds, 'paper_items');
    check('paper_attempt_items', 'attempt_id', attemptIds, 'attempts',
        allowNull: true, allowEmpty: true);
    check('knowledge_point_normalizations', 'knowledge_point_id', kpIds,
        'knowledge_points');
    check('taxonomy_merge_logs', 'subject_id', subjectIds, 'subjects');
    check('taxonomy_merge_logs', 'source_point_id', kpIds, 'knowledge_points');
    check('taxonomy_merge_logs', 'target_point_id', kpIds, 'knowledge_points');
    check('wrong_words', 'question_id', qIds, 'question_records');
  }

  /// 校验并恢复备份。整个数据库写入在一个事务中完成；图片先写临时目录，
  /// 事务成功后才移动到目标目录，失败时清理已移动文件。
  Future<BackupSummary> restoreBackup(
    Uint8List bytes, {
    Directory? imageDirectory,
  }) async {
    final validated = await _decodeAndValidate(bytes);
    final envelope = validated.envelope;
    final payload = validated.payload;
    final tables = validated.tables;
    final settings = validated.settings;
    final decodedImages = validated.images;

    final targetDir = imageDirectory ?? await _defaultImageDirectory();
    final parentDir = targetDir.parent;
    await parentDir.create(recursive: true);
    final stagingDir = Directory(
      p.join(
        parentDir.path,
        '.restore_staging_${_clock().millisecondsSinceEpoch}_'
            '${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await stagingDir.create(recursive: true);

    final movedTargets = <String>[];
    var committed = false;
    try {
      for (final image in decodedImages) {
        await File(p.join(stagingDir.path, image.name))
            .writeAsBytes(image.bytes, flush: true);
      }

      await _db.transaction(() async {
        // 清空用户数据（保留种子体系与 AI 设置）。
        for (final table in userTables.reversed) {
          await _db.customStatement('DELETE FROM $table');
        }
        await _db.customStatement(
          'DELETE FROM $customPrerequisiteTable '
          "WHERE source = 'custom' OR knowledge_point_id IN ("
          'SELECT id FROM knowledge_points WHERE is_seed = 0'
          ') OR prerequisite_id IN ('
          'SELECT id FROM knowledge_points WHERE is_seed = 0'
          ')',
        );
        for (final table in customTaxonomyTables) {
          await _db.customStatement('DELETE FROM $table WHERE is_seed = 0');
        }

        // 自定义 taxonomy 父表先于用户关联表恢复。
        for (final table in customTaxonomyTables) {
          final rows = tables[table];
          if (rows == null) continue;
          await _insertRows(table, rows);
        }
        final prerequisiteRows = tables[customPrerequisiteTable];
        if (prerequisiteRows is List) {
          // 备份中只含自建先修边；恢复时强制 source='custom'，且不覆盖同主键种子边。
          for (final raw in prerequisiteRows) {
            if (raw is! Map) {
              throw const BackupException(
                  '备份数据行格式不正确：知识先修关系');
            }
            final row = Map<String, dynamic>.from(raw);
            row['source'] = 'custom';
            final existing = await _db.customSelect(
              'SELECT source FROM $customPrerequisiteTable '
              'WHERE knowledge_point_id = ? AND prerequisite_id = ?',
              variables: [
                Variable<String>('${row['knowledge_point_id']}'),
                Variable<String>('${row['prerequisite_id']}'),
              ],
            ).getSingleOrNull();
            if (existing != null && existing.data['source'] == 'seed') {
              continue;
            }
            await _insertRows(customPrerequisiteTable, [row]);
          }
        }
        for (final table in userTables) {
          final rows = tables[table];
          if (rows == null) continue;
          await _insertRows(table, rows);
        }

        // 设置按白名单整体替换：先清除非排除项，再写入备份中的白名单设置。
        final existingSettings =
            await _db.customSelect('SELECT key FROM settings_entries').get();
        final keysToDelete = <String>[
          for (final row in existingSettings)
            if (row.data['key'] is String &&
                !_isExcludedSetting(row.data['key'] as String))
              row.data['key'] as String,
        ];
        for (final key in keysToDelete) {
          await _db.customStatement(
            'DELETE FROM settings_entries WHERE key = ?',
            [key],
          );
        }
        final questionIds = _idsOf(tables, 'question_records');
        for (final item in settings) {
          final key = item['key'] as String;
          if (key.startsWith('pending_classification_') &&
              !questionIds.contains(
                key.substring('pending_classification_'.length),
              )) {
            continue;
          }
          await _db.customStatement(
            'INSERT OR REPLACE INTO settings_entries (key, value, updated_at) '
            'VALUES (?, ?, ?)',
            [key, item['value'], item['updated_at']],
          );
        }

        // 规范化运行中任务，不得把备份里的“运行中”任务复活为假运行。
        await _normalizeRestoredTasks();

        // 数据库写入完成后切换图片：临时目录 → 目标目录（不覆盖已有文件）。
        final restoredPathByOriginal = <String, String>{};
        if (decodedImages.isNotEmpty) {
          await targetDir.create(recursive: true);
          for (final image in decodedImages) {
            final finalPath = _uniqueTargetPath(targetDir.path, image.name);
            await File(p.join(stagingDir.path, image.name)).rename(finalPath);
            movedTargets.add(finalPath);
            restoredPathByOriginal[image.originalPath] = finalPath;
          }
          for (final entry in _imageColumns) {
            for (final pathEntry in restoredPathByOriginal.entries) {
              await _db.customStatement(
                'UPDATE ${entry[0]} SET ${entry[1]} = ? WHERE ${entry[1]} = ?',
                [pathEntry.value, pathEntry.key],
              );
            }
          }
        }
      });
      committed = true;
    } finally {
      if (!committed) {
        for (final path in movedTargets) {
          try {
            await File(path).delete();
          } catch (_) {}
        }
      }
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
    }

    return BackupSummary(
      formatVersion: envelope['formatVersion'] as int,
      schemaVersion: payload['schemaVersion'] as int,
      exportedAt: envelope['exportedAt'] as String? ?? '',
      questionCount: (tables['question_records'] as List?)?.length ?? 0,
      exerciseCount: (tables['generated_exercises'] as List?)?.length ?? 0,
      attemptCount: (tables['attempts'] as List?)?.length ?? 0,
      paperCount: (tables['papers'] as List?)?.length ?? 0,
      imageCount: decodedImages.length,
      uncompressedBytes: 0,
      compressedBytes: bytes.length,
    );
  }

  Future<void> _normalizeRestoredTasks() async {
    final now = _clock();
    await _db.customUpdate(
      "UPDATE analysis_jobs SET status = 'failed', error_message = ? "
      "WHERE status IN ('running', 'queued')",
      variables: [const Variable<String>('恢复备份时任务中断，请重新发起解析')],
    );
    await _db.customUpdate(
      "UPDATE import_tasks SET status = 'failed', "
      "error_code = 'restore_interrupted', finished_at = ? "
      "WHERE status IN ('analyzing', 'queued')",
      variables: [Variable<DateTime>(now)],
    );
    await _db.customUpdate(
      "UPDATE import_tasks SET status = 'failed', "
      "error_code = 'restore_interrupted', finished_at = ? "
      "WHERE status = 'saving' AND (draft_json IS NULL OR TRIM(draft_json) = '')",
      variables: [Variable<DateTime>(now)],
    );
    await _db.customUpdate(
      "UPDATE import_tasks SET status = 'review', error_code = NULL, "
      "finished_at = NULL, heartbeat_at = NULL WHERE status = 'saving'",
    );
  }

  String _uniqueTargetPath(String dirPath, String name) {
    var candidate = p.join(dirPath, name);
    if (!File(candidate).existsSync()) return candidate;
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    var index = 1;
    while (File(candidate).existsSync()) {
      candidate = p.join(dirPath, '${base}_$index$ext');
      index++;
    }
    return candidate;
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

class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this._onChunk);

  final void Function(List<int> chunk) _onChunk;

  @override
  void add(List<int> chunk) => _onChunk(chunk);

  @override
  void close() {}
}

class _ValidatedBackup {
  const _ValidatedBackup({
    required this.envelope,
    required this.payload,
    required this.tables,
    required this.settings,
    required this.images,
  });

  final Map<String, dynamic> envelope;
  final Map<String, dynamic> payload;
  final Map<String, dynamic> tables;
  final List<Map<String, dynamic>> settings;
  final List<_DecodedImage> images;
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
    this.missingImagePaths = const <String>[],
    this.tableCount = 0,
    this.recordCount = 0,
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

  /// 导出时缺失的图片路径（非空表示备份不完整）。
  final List<String> missingImagePaths;
  final int tableCount;
  final int recordCount;

  bool get isComplete => missingImagePaths.isEmpty;

  @override
  String toString() {
    return 'BackupSummary(questions=$questionCount, exercises=$exerciseCount, '
        'attempts=$attemptCount, papers=$paperCount, images=$imageCount, '
        'missingImages=${missingImagePaths.length}, '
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
