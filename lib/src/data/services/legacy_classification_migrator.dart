import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 2.14：老 `aiKnowledgePoints` 文本在对应科目、相邻年级内模糊召回候选。
/// - 高置信度（>= 0.75）：自动关联，source = migration。
/// - 中置信度（0.45–0.75）：写入待确认关联，source = migration_pending。
/// - 低置信度：不关联，旧文本保留在 question_records.aiKnowledgePoints 作为只读备份。
class LegacyClassificationMigrator {
  LegacyClassificationMigrator(this._db);

  final AppDatabase _db;

  static const double highThreshold = 0.75;
  static const double mediumThreshold = 0.45;

  static const Map<String, String> _subjectNameToId = <String, String>{
    '语文': 'chinese',
    '数学': 'math',
    '英语': 'english',
    '物理': 'physics',
    '化学': 'chemistry',
    '生物': 'biology',
    '历史': 'history',
    '地理': 'geography',
    '科学': 'science',
    '道德与法治': 'morality',
    '思想政治': 'politics',
    '政治': 'morality',
  };

  /// 扫描仍有旧知识点文本但尚无新关联的题目并做迁移；返回处理题目数。
  Future<int> migrate() async {
    final rows = await (_db.select(_db.questionRecords)
          ..where((t) => t.aiKnowledgePoints.isNotValue('')))
        .get();
    var migrated = 0;
    for (final q in rows) {
      final existing = await (_db.select(_db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(q.id)))
          .get();
      if (existing.isNotEmpty) continue;
      final existingSubjectId = q.subjectId;
      final legacySubject = q.subject.trim();
      final subjectId = (existingSubjectId != null &&
              existingSubjectId.isNotEmpty)
          ? existingSubjectId
          : (_subjectNameToId[legacySubject] ??
              (_subjectNameToId.values.contains(legacySubject)
                  ? legacySubject
                  : null));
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
      final legacyTexts = q.aiKnowledgePoints
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final now = DateTime.now();
      var order = 0;
      for (final text in legacyTexts) {
        final best = _bestMatch(text, candidates);
        if (best == null) continue;
        final (kp, score) = best;
        final high = score >= highThreshold;
        final medium = !high && score >= mediumThreshold;
        if (!high && !medium) continue;
        await _db.into(_db.questionKnowledgePoints).insert(
              QuestionKnowledgePointsCompanion.insert(
                questionId: q.id,
                knowledgePointId: kp.id,
                role: Value(order == 0 ? 'primary' : 'secondary'),
                confidence: Value(score),
                source: Value(high ? 'migration' : 'migration_pending'),
                createdAt: now,
                updatedAt: now,
              ),
              mode: InsertMode.insertOrIgnore,
            );
        if (high) order++;
      }
      migrated++;
    }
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
          score = 0.82;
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
    } catch (_) {}
    return const [];
  }

  String _normalize(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final code = rune;
      final isCjk = code >= 0x4e00 && code <= 0x9fff;
      final isAlnum =
          (code >= 0x30 && code <= 0x39) ||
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
