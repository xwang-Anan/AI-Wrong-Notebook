import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';

/// 题目保存失败（P0-3）：批量保存失败时整批回滚并返回明确错误。
class QuestionSaveException implements Exception {
  QuestionSaveException(this.message, {this.cause});

  /// 面向用户的说明（包含第几题失败、整批是否回滚）。
  final String message;

  /// 原始异常，仅用于诊断。
  final Object? cause;

  @override
  String toString() => 'QuestionSaveException: $message';
}

abstract class QuestionRepository {
  Future<void> saveDraft(QuestionRecord record);
  Future<void> saveDrafts(List<QuestionRecord> records);
  Future<List<QuestionRecord>> listAll();
  Future<QuestionRecord?> getById(String id);
  Future<void> delete(String id);
  Future<void> update(QuestionRecord record);

  /// 仅更新用户标签（不影响练习题、分析结果等其它字段），返回受影响行数。
  Future<int> updateCustomTags(String id, List<String> customTags);

  /// 仅更新复习状态（掌握度与复习次数），返回受影响行数。
  Future<int> updateReviewState(
    String id, {
    required MasteryLevel masteryLevel,
    required int reviewCount,
  });
}

class InMemoryQuestionRepository implements QuestionRepository {
  final List<QuestionRecord> _items = <QuestionRecord>[];

  @override
  Future<List<QuestionRecord>> listAll() async => List<QuestionRecord>.unmodifiable(_items);

  @override
  Future<QuestionRecord?> getById(String id) async {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<void> saveDraft(QuestionRecord record) async {
    _items.removeWhere((QuestionRecord item) => item.id == record.id);
    _items.add(record);
  }

  @override
  Future<void> saveDrafts(List<QuestionRecord> records) async {
    for (final record in records) {
      _items.removeWhere((QuestionRecord item) => item.id == record.id);
      _items.add(record);
    }
  }

  @override
  Future<void> delete(String id) async {
    _items.removeWhere((QuestionRecord item) => item.id == id);
  }

  @override
  Future<void> update(QuestionRecord record) async {
    final index = _items.indexWhere((QuestionRecord item) => item.id == record.id);
    if (index >= 0) {
      _items[index] = record;
    }
  }

  @override
  Future<int> updateCustomTags(String id, List<String> customTags) async {
    final index = _items.indexWhere((QuestionRecord item) => item.id == id);
    if (index < 0) return 0;
    _items[index] = _items[index].copyWith(customTags: customTags);
    return 1;
  }

  @override
  Future<int> updateReviewState(
    String id, {
    required MasteryLevel masteryLevel,
    required int reviewCount,
  }) async {
    final index = _items.indexWhere((QuestionRecord item) => item.id == id);
    if (index < 0) return 0;
    _items[index] = _items[index].copyWith(
      masteryLevel: masteryLevel,
      reviewCount: reviewCount,
    );
    return 1;
  }
}
