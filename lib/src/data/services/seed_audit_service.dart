import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 8.4：发布前抽样审核与纠错清单。
///
/// - 按当前年级对语文/数学/英语抽样知识点、诊断题和种子题（同版本+年级可复现）；
/// - 审核结论写入本地纠错记录（settings 表 `seed_audit_corrections`），
///   知识点名称/描述纠错可同时写入用户覆盖层 `knowledge_point_overrides`；
/// - 支持导出 JSON / CSV 纠错清单，便于回馈上游种子数据仓库。
class SeedAuditItem {
  const SeedAuditItem({
    required this.targetType,
    required this.targetId,
    required this.subjectId,
    required this.title,
    required this.grade,
    required this.semester,
    required this.detail,
    this.parentKnowledgePointId,
  });

  /// knowledgePoint / diagnosticQuestion / seedQuestion
  final String targetType;
  final String targetId;
  final String subjectId;
  final String title;
  final int grade;
  final String semester;
  final Map<String, dynamic> detail;
  final String? parentKnowledgePointId;

  String get stableKey => '$targetType:$targetId';
}

class SeedAuditCorrection {
  const SeedAuditCorrection({
    required this.targetType,
    required this.targetId,
    required this.subjectId,
    required this.status,
    required this.createdAt,
    this.issueType = '',
    this.note = '',
    this.correctionText = '',
  });

  final String targetType;
  final String targetId;
  final String subjectId;

  /// issue（发现问题）/ ok（审核通过）
  final String status;
  final String issueType;
  final String note;
  final String correctionText;
  final String createdAt;

  Map<String, dynamic> toJson() => {
        'targetType': targetType,
        'targetId': targetId,
        'subjectId': subjectId,
        'status': status,
        'issueType': issueType,
        'note': note,
        'correctionText': correctionText,
        'createdAt': createdAt,
      };

  static SeedAuditCorrection fromJson(Map<String, dynamic> json) {
    return SeedAuditCorrection(
      targetType: json['targetType'] as String? ?? '',
      targetId: json['targetId'] as String? ?? '',
      subjectId: json['subjectId'] as String? ?? '',
      status: json['status'] as String? ?? 'issue',
      issueType: json['issueType'] as String? ?? '',
      note: json['note'] as String? ?? '',
      correctionText: json['correctionText'] as String? ?? '',
      createdAt: json['createdAt'] as String? ?? '',
    );
  }
}

class SeedAuditService {
  SeedAuditService(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  static const String settingsKey = 'seed_audit_corrections';
  static const List<String> defaultSubjects = <String>['chinese', 'math', 'english'];

  /// 当前种子版本（最近导入的）。
  Future<String> seedVersion() async {
    final rows = await (db.select(db.taxonomyVersions)
          ..orderBy([(t) => OrderingTerm.desc(t.importedAt)]))
        .get();
    return rows.isEmpty ? '' : rows.first.id;
  }

  /// 按当前年级抽样：每个科目 [perSubject] 个知识点，并附带其诊断题与一道种子题。
  Future<List<SeedAuditItem>> sampleCurrentGrade({
    required int grade,
    List<String> subjectIds = defaultSubjects,
    int perSubject = 4,
  }) async {
    final version = await seedVersion();
    final items = <SeedAuditItem>[];
    for (final subjectId in subjectIds) {
      final pool = await (db.select(db.knowledgePoints)
            ..where((t) =>
                t.subjectId.equals(subjectId) &
                t.grade.equals(grade) &
                t.isActive.equals(true) &
                t.isSeed.equals(true))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();
      if (pool.isEmpty) continue;
      final rng = Random(_seed(version, grade, subjectId));
      final indices = List<int>.generate(pool.length, (i) => i)..shuffle(rng);
      final picked = indices
          .take(perSubject.clamp(1, pool.length))
          .map((i) => pool[i])
          .toList()
        ..sort((a, b) => a.id.compareTo(b.id));
      for (final kp in picked) {
        items.add(SeedAuditItem(
          targetType: 'knowledgePoint',
          targetId: kp.id,
          subjectId: kp.subjectId,
          title: kp.name,
          grade: kp.grade,
          semester: kp.semester,
          detail: {
            'domain': kp.domain,
            'type': kp.type,
            'description': kp.description,
            'masteryCriteria': _decodeJson(kp.masteryCriteriaJson),
            'lesson': kp.lesson,
          },
        ));
        final diag = _decodeJson(kp.diagnosticQuestionJson);
        if (diag is Map<String, dynamic>) {
          items.add(SeedAuditItem(
            targetType: 'diagnosticQuestion',
            targetId: kp.id,
            subjectId: kp.subjectId,
            title: '诊断题 · ${kp.name}',
            grade: kp.grade,
            semester: kp.semester,
            detail: diag,
            parentKnowledgePointId: kp.id,
          ));
        }
        final questions = await (db.select(db.seedQuestions)
              ..where((t) => t.topicId.equals(kp.id) & t.isActive.equals(true))
              ..orderBy([(t) => OrderingTerm.asc(t.id)])
              ..limit(1))
            .get();
        if (questions.isNotEmpty) {
          final q = questions.first;
          items.add(SeedAuditItem(
            targetType: 'seedQuestion',
            targetId: q.id,
            subjectId: kp.subjectId,
            title: '种子题 · ${kp.name}',
            grade: kp.grade,
            semester: kp.semester,
            detail: {
              'prompt': q.prompt,
              'type': q.type,
              'difficulty': q.difficulty,
              'choices': _decodeJson(q.choicesJson),
              'answer': q.answer,
              'explanation': q.explanation,
              'verify': q.verify,
            },
            parentKnowledgePointId: kp.id,
          ));
        }
      }
    }
    return items;
  }

  Future<List<SeedAuditCorrection>> listCorrections() async {
    final row = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals(settingsKey)))
        .getSingleOrNull();
    if (row == null || row.value.isEmpty) return const [];
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is! List) return const [];
      return [
        for (final raw in decoded)
          if (raw is Map<String, dynamic>) SeedAuditCorrection.fromJson(raw),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// 保存/更新一条审核结论（按 targetType+targetId 覆盖旧记录）。
  /// [applyOverride] 为 true 且目标是知识点时，同时写入用户覆盖层。
  Future<void> saveCorrection(
    SeedAuditCorrection correction, {
    bool applyOverride = false,
  }) async {
    final all = (await listCorrections()).toList();
    all.removeWhere((c) =>
        c.targetType == correction.targetType &&
        c.targetId == correction.targetId);
    all.add(correction);
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: settingsKey,
            value: jsonEncode([for (final c in all) c.toJson()]),
            updatedAt: _clock(),
          ),
        );
    if (applyOverride && correction.targetType == 'knowledgePoint') {
      final existing = await (db.select(db.knowledgePointOverrides)
            ..where((t) => t.knowledgePointId.equals(correction.targetId)))
          .getSingleOrNull();
      final corrected = correction.correctionText.trim();
      final note = correction.note.trim();
      await db.into(db.knowledgePointOverrides).insertOnConflictUpdate(
            KnowledgePointOverridesCompanion(
              knowledgePointId: Value(correction.targetId),
              customName: corrected.isNotEmpty
                  ? Value(corrected)
                  : Value(existing?.customName),
              note: note.isNotEmpty ? Value(note) : Value(existing?.note),
              sortOrder: Value(existing?.sortOrder),
              hidden: Value(existing?.hidden ?? false),
              updatedAt: Value(_clock()),
            ),
          );
    }
  }

  Future<void> removeCorrection(String targetType, String targetId) async {
    final all = (await listCorrections()).toList()
      ..removeWhere((c) => c.targetType == targetType && c.targetId == targetId);
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: settingsKey,
            value: jsonEncode([for (final c in all) c.toJson()]),
            updatedAt: _clock(),
          ),
        );
  }

  Future<Map<String, dynamic>> exportJson() async {
    return {
      'format': 'aiwn_seed_audit',
      'formatVersion': 1,
      'seedVersion': await seedVersion(),
      'exportedAt': _clock().toIso8601String(),
      'corrections': [
        for (final c in await listCorrections()) c.toJson(),
      ],
    };
  }

  Future<String> exportCsv() async {
    final corrections = await listCorrections();
    const header = 'target_type,target_id,subject_id,status,issue_type,note,correction,created_at';
    final lines = <String>[header];
    for (final c in corrections) {
      lines.add([
        c.targetType,
        c.targetId,
        c.subjectId,
        c.status,
        c.issueType,
        c.note,
        c.correctionText,
        c.createdAt,
      ].map(_csvEscape).join(','));
    }
    return lines.join('\n');
  }

  static String _csvEscape(String value) {
    final normalized = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (normalized.contains(',') ||
        normalized.contains('"') ||
        normalized.contains('\n')) {
      return '"${normalized.replaceAll('"', '""')}"';
    }
    return normalized;
  }

  static Object? _decodeJson(String? raw) {
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return raw;
    }
  }

  static int _seed(String version, int grade, String subjectId) {
    var hash = 0x811c9dc5;
    for (final unit in '$version|$grade|$subjectId'.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }
}
