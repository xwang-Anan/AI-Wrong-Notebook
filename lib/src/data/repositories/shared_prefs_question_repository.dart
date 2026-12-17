import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';

class SharedPrefsQuestionRepository implements QuestionRepository {
  SharedPreferences? _prefs;
  static const String _questionsKey = 'questions_list';

  Future<SharedPreferences> get _preferences async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  @override
  Future<List<QuestionRecord>> listAll() async {
    final prefs = await _preferences;
    final json = prefs.getString(_questionsKey);
    if (json == null || json.isEmpty) return [];
    try {
      final list = jsonDecode(json) as List;
      return list.map((e) => QuestionRecord.fromJson(e as Map<String, dynamic>)).toList();
    } catch (e) {
      return [];
    }
  }

  @override
  Future<QuestionRecord?> getById(String id) async {
    final all = await listAll();
    for (final q in all) {
      if (q.id == id) return q;
    }
    return null;
  }

  @override
  Future<void> saveDraft(QuestionRecord record) async {
    final all = await listAll();
    all.removeWhere((q) => q.id == record.id);
    all.add(record);
    await _saveAll(all);
  }

  @override
  Future<void> saveDrafts(List<QuestionRecord> records) async {
    final all = await listAll();
    for (final record in records) {
      all.removeWhere((q) => q.id == record.id);
      all.add(record);
    }
    await _saveAll(all);
  }

  @override
  Future<void> delete(String id) async {
    final all = await listAll();
    all.removeWhere((q) => q.id == id);
    await _saveAll(all);
  }

  @override
  Future<void> update(QuestionRecord record) async {
    await saveDraft(record);
  }

  @override
  Future<void> saveExercises(
    String questionId,
    List<GeneratedExercise> exercises,
  ) async {
    final all = await listAll();
    final index = all.indexWhere((q) => q.id == questionId);
    if (index < 0) {
      throw QuestionSaveException('练习题保存失败：题目不存在（$questionId）');
    }
    final merged = <String, GeneratedExercise>{
      for (final exercise in all[index].savedExercises) exercise.id: exercise,
    };
    for (var i = 0; i < exercises.length; i++) {
      final exercise = exercises[i];
      final roundIndex = exercise.roundIndex ?? 1;
      final id = exercise.id.trim().isNotEmpty
          ? exercise.id.trim()
          : '$questionId-round-$roundIndex-exercise-${(exercise.order ?? 0) + 1}';
      merged[id] = exercise.copyWith(id: id, questionId: questionId);
    }
    all[index] = all[index].copyWith(savedExercises: merged.values.toList());
    await _saveAll(all);
  }

  @override
  Future<int> updateCustomTags(String id, List<String> customTags) async {
    final all = await listAll();
    final index = all.indexWhere((q) => q.id == id);
    if (index < 0) return 0;
    all[index] = all[index].copyWith(customTags: customTags);
    await _saveAll(all);
    return 1;
  }

  @override
  Future<int> updateReviewState(
    String id, {
    required MasteryLevel masteryLevel,
    required int reviewCount,
  }) async {
    final all = await listAll();
    final index = all.indexWhere((q) => q.id == id);
    if (index < 0) return 0;
    all[index] = all[index].copyWith(
      masteryLevel: masteryLevel,
      reviewCount: reviewCount,
    );
    await _saveAll(all);
    return 1;
  }

  Future<void> _saveAll(List<QuestionRecord> questions) async {
    final json = jsonEncode(questions.map((q) => q.toJson()).toList());
    await (await _preferences).setString(_questionsKey, json);
  }
}
