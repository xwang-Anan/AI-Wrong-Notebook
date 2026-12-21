import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';

/// N4：学段归档。
///
/// 默认只展示当前学段的题目；旧学段的题目自动归档（不删除），
/// 用户主动打开“含归档”后仍可查看、复习或组卷携带。
class SchoolArchiveService {
  const SchoolArchiveService();

  /// 旧数据没有学段快照时不能推断，按“当前学段”保留，避免误归档。
  bool isArchived(QuestionRecord question, SchoolTerm? term) {
    if (term == null) return false;
    final raw = (question.stage ?? '').trim();
    if (raw.isEmpty) return false;
    SchoolStage? stage;
    for (final candidate in SchoolStage.values) {
      if (candidate.name == raw || candidate.label == raw) {
        stage = candidate;
        break;
      }
    }
    if (stage == null) return false;
    return stage != term.stage;
  }

  List<QuestionRecord> active(
    Iterable<QuestionRecord> questions, {
    required SchoolTerm? term,
  }) {
    return questions.where((q) => !isArchived(q, term)).toList();
  }

  List<QuestionRecord> archived(
    Iterable<QuestionRecord> questions, {
    required SchoolTerm? term,
  }) {
    return questions.where((q) => isArchived(q, term)).toList();
  }
}
