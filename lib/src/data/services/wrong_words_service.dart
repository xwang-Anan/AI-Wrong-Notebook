import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';

/// 阶段 F7：语文错字/错词落库与统计。
class WrongWordsService {
  WrongWordsService(this._db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// 保存/重算分析结果后的统一写入钩子：分析结果不存在时不触碰已有记录。
  Future<int> saveForQuestion(QuestionRecord question) async {
    final analysis = question.analysisResult;
    if (analysis == null) return 0;
    final subjectId = (question.subjectId ?? '').trim().isNotEmpty
        ? question.subjectId!.trim()
        : (taxonomySubjectIdFor(question.subject, grade: question.grade) ?? '');
    return replaceForQuestion(
      question.id,
      analysis.wrongWords,
      subjectId: subjectId,
      grade: question.grade ?? 0,
    );
  }

  Future<int> replaceForQuestion(
    String questionId,
    Iterable<WrongWordRecord> records, {
    String subjectId = '',
    int grade = 0,
    String? analysisVersion,
  }) async {
    final now = _clock();
    final unique = <String, WrongWordRecord>{};
    for (final record in records) {
      final word = record.word.trim();
      if (word.isEmpty) continue;
      if (!WrongWordRecord.isValidErrorType(record.errorType)) continue;
      unique['$word|${record.errorType}'] =
          WrongWordRecord(word: word, errorType: record.errorType);
    }
    return _db.transaction(() async {
      await (_db.delete(_db.wrongWords)
            ..where((t) => t.questionId.equals(questionId)))
          .go();
      var index = 0;
      for (final record in unique.values) {
        index++;
        await _db.into(_db.wrongWords).insert(
          WrongWordsCompanion(
            id: Value('${questionId}_$index'),
            questionId: Value(questionId),
            word: Value(record.word),
            errorType: Value(record.errorType),
            subjectId: Value(subjectId),
            grade: Value(grade),
            analysisVersion: Value(analysisVersion),
            createdAt: Value(now),
          ),
        );
      }
      return unique.length;
    });
  }

  Future<void> clearForQuestion(String questionId) async {
    await (_db.delete(_db.wrongWords)
          ..where((t) => t.questionId.equals(questionId)))
        .go();
  }

  Future<List<WrongWordRecord>> listForQuestion(String questionId) async {
    final rows = await (_db.select(_db.wrongWords)
          ..where((t) => t.questionId.equals(questionId))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
    return rows
        .map((row) => WrongWordRecord(
              word: row.word,
              errorType: row.errorType,
            ))
        .toList();
  }

  /// 按字/词聚合，统计包含该字/词的错题数，可按科目/年级过滤。
  Future<List<WrongWordStatistic>> aggregate({
    String? subjectId,
    int? grade,
  }) async {
    final where = <String>[
      'q.deleted_at IS NULL',
    ];
    final variables = <Variable<Object>>[];
    if (subjectId != null && subjectId.isNotEmpty) {
      where.add('q.subject_id = ?');
      variables.add(Variable.withString(subjectId));
    }
    if (grade != null && grade > 0) {
      where.add('q.grade = ?');
      variables.add(Variable.withInt(grade));
    }
    final rows = await _db.customSelect(
      '''
SELECT w.word AS word,
       COUNT(DISTINCT w.question_id) AS cnt,
       GROUP_CONCAT(DISTINCT w.error_type) AS types
FROM wrong_words w
INNER JOIN question_records q ON q.id = w.question_id
WHERE ${where.join(' AND ')}
GROUP BY w.word
ORDER BY cnt DESC, w.word ASC
''',
      variables: variables,
      readsFrom: {_db.wrongWords, _db.questionRecords},
    ).get();
    return rows
        .map((row) {
          final types = (row.read<String?>('types') ?? '')
              .split(',')
              .where((e) => e.isNotEmpty)
              .toList();
          return WrongWordStatistic(
            word: row.read<String>('word'),
            count: row.read<int>('cnt'),
            errorTypes: types,
          );
        })
        .toList();
  }
}
