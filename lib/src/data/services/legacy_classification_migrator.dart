import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_field_codec.dart';

/// 2.14：老 `aiKnowledgePoints` 文本在对应科目、相邻年级内模糊召回候选。
/// - 高置信度（>= 0.75）：自动关联，source = migration。
/// - 中置信度（0.45–0.75）：写入待确认关联，source = migration_pending。
/// - 低置信度：不关联，旧文本保留在 question_records.aiKnowledgePoints 作为只读备份。
///
/// 2.x 整改：
/// - 迁移只运行一次，完成后写入 `legacy_classification_migrated` 标记；
///   用户之后手动清空关联，再次启动不会“复活”旧关联。
/// - 保证每题至多一个 primary（仅第一条高置信度为主，其余高/中置信度为 secondary）。
/// - “旧名称被候选短名称包含”这类弱包含不再当作高置信度。
class LegacyClassificationMigrator {
  LegacyClassificationMigrator(this._db);

  final AppDatabase _db;

  static const String settingsKey = 'legacy_classification_migrated';
  static const String migrationVersion = '1';

  static const double highThreshold = 0.75;
  static const double mediumThreshold = 0.45;

  static const Map<String, String> _subjectDisplayNames = <String, String>{
    'chinese': '语文',
    'math': '数学',
    'english': '英语',
    'physics': '物理',
    'chemistry': '化学',
    'biology': '生物',
    'history': '历史',
    'geography': '地理',
    'science': '科学',
    'morality': '道德与法治',
    'politics': '思想政治',
  };

  /// 扫描仍有旧知识点文本但尚无新关联的题目并做迁移；返回处理题目数。
  Future<int> migrate() async {
    final marker = await (_db.select(_db.settingsEntries)
          ..where((t) => t.key.equals(settingsKey)))
        .getSingleOrNull();
    if (marker != null && marker.value.trim().isNotEmpty) {
      return 0;
    }
    final hasSeedKnowledgePoints = await (_db.select(_db.knowledgePoints)
          ..where((t) => t.isActive.equals(true))
          ..limit(1))
        .get();
    var migrated = 0;
    await _db.transaction(() async {
      final rows = await (_db.select(_db.questionRecords)
            ..where((t) => t.aiKnowledgePoints.isNotValue('')))
          .get();
      for (final q in rows) {
        final existing = await (_db.select(_db.questionKnowledgePoints)
              ..where((t) => t.questionId.equals(q.id)))
            .get();
        if (existing.isNotEmpty) continue;
        final legacySubject = q.subject.trim();
        final storedSubjectId = q.subjectId;
        final subjectId = (storedSubjectId != null && storedSubjectId.isNotEmpty)
            ? storedSubjectId
            : taxonomySubjectIdFromName(legacySubject, grade: q.grade);
        if (subjectId == null) continue;
        final candidatesQuery = _db.select(_db.knowledgePoints)
          ..where(
              (t) => t.subjectId.equals(subjectId) & t.isActive.equals(true));
        if (q.grade != null) {
          final g = q.grade!;
          candidatesQuery
              .where((t) => t.grade.isBetweenValues(g - 1, g + 1));
        }
        final candidates = await candidatesQuery.get();
        if (candidates.isEmpty) continue;
        final legacyTexts = decodeStoredStringList(q.aiKnowledgePoints)
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final now = DateTime.now();
        // 补全保存时缺失的 subjectId（例如旧“政治”按年级映射为 morality），并确保科目行存在。
        if (storedSubjectId == null || storedSubjectId.isEmpty) {
          await _db.customStatement(
            'INSERT OR IGNORE INTO subjects (id, name, is_seed, is_active) '
            'VALUES (?, ?, 0, 1)',
            [subjectId, _subjectDisplayNames[subjectId] ?? legacySubject],
          );
          await (_db.update(_db.questionRecords)
                ..where((t) => t.id.equals(q.id)))
              .write(
            QuestionRecordsCompanion(
              subjectId: Value(subjectId),
              updatedAt: Value(now),
            ),
          );
        }
        final seenPointIds = <String>{};
        var primaryAssigned = false;
        for (final text in legacyTexts) {
          final best = _bestMatch(text, candidates);
          if (best == null) continue;
          final (kp, score) = best;
          final high = score >= highThreshold;
          final medium = !high && score >= mediumThreshold;
          if (!high && !medium) continue;
          if (!seenPointIds.add(kp.id)) continue;
          final isPrimary = high && !primaryAssigned;
          await _db.into(_db.questionKnowledgePoints).insert(
                QuestionKnowledgePointsCompanion.insert(
                  questionId: q.id,
                  knowledgePointId: kp.id,
                  role: Value(isPrimary ? 'primary' : 'secondary'),
                  confidence: Value(score),
                  source: Value(high ? 'migration' : 'migration_pending'),
                  createdAt: now,
                  updatedAt: now,
                ),
                mode: InsertMode.insertOrIgnore,
              );
          if (isPrimary) primaryAssigned = true;
        }
        migrated++;
      }
      // B6：种子未成功（没有任何可用知识点）时不写完成标记，
      // 否则老题会在以后种子恢复后永久跳过 legacy 迁移。
      if (hasSeedKnowledgePoints.isNotEmpty) {
        await _db.into(_db.settingsEntries).insertOnConflictUpdate(
              SettingsEntriesCompanion(
                key: const Value(settingsKey),
                value: const Value(migrationVersion),
                updatedAt: Value(DateTime.now()),
              ),
            );
      }
    });
    return migrated;
  }

  (KnowledgePointRow, double)? _bestMatch(
    String text,
    List<KnowledgePointRow> candidates,
  ) {
    final needle = _normalize(text);
    if (needle.isEmpty) return null;
    (KnowledgePointRow, double)? best;
    for (final kp in candidates) {
      final names = <String>[
        kp.name,
        for (final alias in _aliases(kp.aliasesJson)) alias,
      ];
      for (final name in names) {
        final candidate = _normalize(name);
        if (candidate.isEmpty) continue;
        double score;
        if (candidate == needle) {
          score = 1.0;
        } else if (needle.contains(candidate) || candidate.contains(needle)) {
          // 短名称被长文本包含时容易误命中（如“乘法运算”含“乘法”），降为中置信度待确认。
          final shorter =
              needle.length < candidate.length ? needle.length : candidate.length;
          score = shorter >= 4 ? 0.82 : 0.62;
        } else {
          score = _bigramDice(needle, candidate);
        }
        if (best == null || score > best.$2) {
          best = (kp, score);
        }
      }
    }
    return best;
  }

  List<String> _aliases(String aliasesJson) {
    try {
      final decoded = jsonDecode(aliasesJson);
      if (decoded is List) {
        return decoded
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } on FormatException {
      return const [];
    }
    return const [];
  }

  String _normalize(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final code = rune;
      final isCjk = code >= 0x4e00 && code <= 0x9fff;
      final isAlnum = (code >= 0x30 && code <= 0x39) ||
          (code >= 0x61 && code <= 0x7a) ||
          (code >= 0x41 && code <= 0x5a);
      if (isCjk || isAlnum) {
        buffer.write(ch.toLowerCase());
      }
    }
    return buffer.toString();
  }

  /// 字符 bigram Dice 相似度，中文字符串适用。
  double _bigramDice(String a, String b) {
    final a2 = a.length < 2 ? <String>{a} : _bigrams(a);
    final b2 = b.length < 2 ? <String>{b} : _bigrams(b);
    if (a2.isEmpty || b2.isEmpty) return 0;
    var overlap = 0;
    for (final g in a2) {
      if (b2.contains(g)) overlap++;
    }
    return 2 * overlap / (a2.length + b2.length);
  }

  Set<String> _bigrams(String s) {
    final out = <String>{};
    for (var i = 0; i < s.length - 1; i++) {
      out.add(s.substring(i, i + 2));
    }
    return out;
  }
}
