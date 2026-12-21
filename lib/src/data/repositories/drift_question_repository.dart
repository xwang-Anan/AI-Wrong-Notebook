import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart' as db;
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart'
    as domain;
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_field_codec.dart';
import 'dart:convert';
import 'dart:io';

class DriftQuestionRepository implements QuestionRepository {
  DriftQuestionRepository(
    this._db, {
    this.profileLoader,
  });
  final db.AppDatabase _db;

  /// 读取当前学生档案（用于保存新题时自动写入学段/年级快照）。
  final Future<StudentProfile> Function()? profileLoader;

  static const String _seqNoKey = 'question_seq_next';
  static const int _seqNoStart = 1000;

  Future<SchoolTerm?> _currentTerm() async {
    final loader = profileLoader;
    if (loader == null) return null;
    try {
      final profile = await loader();
      if (!profile.isConfigured) return null;
      return SchoolCalendar.resolve(DateTime.now(), profile.enrollmentYear);
    } catch (_) {
      return null;
    }
  }

  Future<int> _allocateSeqNo() async {
    final row = await (_db.select(_db.settingsEntries)
          ..where((t) => t.key.equals(_seqNoKey)))
        .getSingleOrNull();
    final current = int.tryParse(row?.value ?? '') ?? _seqNoStart;
    final next = current + 1;
    await _db.into(_db.settingsEntries).insertOnConflictUpdate(
          db.SettingsEntriesCompanion(
            key: const Value(_seqNoKey),
            value: Value('$next'),
            updatedAt: Value(DateTime.now()),
          ),
        );
    return current;
  }

  static String shortIdFor(int seqNo) {
    // 6 位短 ID：数字序号的 36 进制大写补零（1000 → 000RS）。
    final code = seqNo.toRadixString(36).toUpperCase();
    if (code.length >= 6) return code.substring(code.length - 6);
    return code.padLeft(6, '0');
  }

  static String _normalizeForHash(String text) =>
      text.replaceAll(RegExp(r'\s+'), '').trim();

  static String _fnv1aHex(String text) {
    var hash = 0x811c9dc5;
    for (final code in text.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  @override
  Future<List<domain.QuestionRecord>> listAll() async {
    final rows = await (_db.select(_db.questionRecords)
          ..where((t) => t.deletedAt.isNull()))
        .get();
    final records = <domain.QuestionRecord>[];
    for (final row in rows) {
      records.add(await _toModel(row));
    }
    return records;
  }

  @override
  Future<domain.QuestionRecord?> getById(String id) async {
    final row = await (_db.select(_db.questionRecords)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row != null ? _toModel(row) : null;
  }

  @override
  Future<void> saveDraft(domain.QuestionRecord record) async {
    try {
      await _db.transaction(
        () => _saveRecord(record, includeExercises: true),
      );
    } on QuestionSaveException {
      rethrow;
    } catch (error) {
      throw QuestionSaveException(
        '题目保存失败（${record.id}）：${_briefError(error)}',
        cause: error,
      );
    }
  }

  @override
  Future<void> saveDrafts(List<domain.QuestionRecord> records) async {
    if (records.isEmpty) return;
    try {
      await _db.transaction(() async {
        for (var index = 0; index < records.length; index++) {
          final record = records[index];
          try {
            await _saveRecord(record, includeExercises: true);
          } catch (error) {
            throw QuestionSaveException(
              '批量保存失败：第 ${index + 1} 题（${record.id}）保存失败，'
              '整批已回滚：${_briefError(error)}',
              cause: error,
            );
          }
        }
      });
    } on QuestionSaveException {
      rethrow;
    } catch (error) {
      throw QuestionSaveException(
        '批量保存失败：整批已回滚：${_briefError(error)}',
        cause: error,
      );
    }
  }

  @override
  Future<void> delete(String id) async {
    // 硬删除语义：题目及其专属数据在同一事务内全部删除。
    // 保留规则：试卷本身与试卷题目快照保留，仅把 paper_items.question_id
    // 置空；历史答题对应的 paper_attempt_items.attempt_id 置空。
    final mastery = MasteryService(_db);
    // C5：先收集可能变为孤儿的图片路径；事务提交后再按引用关系清理文件。
    final candidateImages = <String>{};
    await _db.transaction(() async {
      final questionRow = await (_db.select(_db.questionRecords)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      void collect(String? path) {
        final trimmed = (path ?? '').trim();
        if (trimmed.isNotEmpty) candidateImages.add(trimmed);
      }
      if (questionRow != null) {
        collect(questionRow.originalImagePath);
        collect(questionRow.displayImagePath);
      }
      final questionAttachments = await (_db.select(_db.questionAttachments)
            ..where((t) => t.questionId.equals(id)))
          .get();
      for (final attachment in questionAttachments) {
        collect(attachment.imagePath);
      }
      final materialId = (questionRow?.materialId ?? '').trim();
      if (materialId.isNotEmpty) {
        final materialAttachments =
            await (_db.select(_db.questionAttachments)
                  ..where((t) => t.materialId.equals(materialId)))
                .get();
        for (final attachment in materialAttachments) {
          collect(attachment.imagePath);
        }
        final materialPages = await (_db.select(_db.materialPages)
              ..where((t) => t.materialId.equals(materialId)))
            .get();
        for (final page in materialPages) {
          collect(page.imagePath);
        }
        final pageIds = <String>[for (final page in materialPages) page.id];
        if (pageIds.isNotEmpty) {
          final pageAttachments =
              await (_db.select(_db.questionAttachments)
                    ..where((t) => t.pageId.isIn(pageIds)))
                  .get();
          for (final attachment in pageAttachments) {
            collect(attachment.imagePath);
          }
        }
      }
      final attemptRows = await (_db.select(_db.attempts)
            ..where((t) => t.questionId.equals(id)))
          .get();
      final attemptIds = <String>[for (final row in attemptRows) row.id];
      final affectedPoints = <String>{};
      if (attemptIds.isNotEmpty) {
        final links = await (_db.select(_db.attemptKnowledgePoints)
              ..where((t) => t.attemptId.isIn(attemptIds)))
            .get();
        affectedPoints.addAll(links.map((link) => link.knowledgePointId));
        await (_db.delete(_db.attemptKnowledgePoints)
              ..where((t) => t.attemptId.isIn(attemptIds)))
            .go();
        await (_db.update(_db.paperAttemptItems)
              ..where((t) => t.attemptId.isIn(attemptIds)))
            .write(const db.PaperAttemptItemsCompanion(
          attemptId: Value(null),
        ));
      }
      final partRows = await (_db.select(_db.questionParts)
            ..where((t) => t.questionId.equals(id)))
          .get();
      final partIds = <String>[for (final row in partRows) row.id];
      if (partIds.isNotEmpty) {
        await (_db.delete(_db.questionPartKnowledgePoints)
              ..where((t) => t.questionPartId.isIn(partIds)))
            .go();
        await (_db.delete(_db.questionParts)
              ..where((t) => t.id.isIn(partIds)))
            .go();
      }
      await (_db.delete(_db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.questionTags)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.questionAttachments)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.analyses)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.reviewLogs)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.aiConversationMessages)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.generatedExercises)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.attempts)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.delete(_db.analysisJobs)
            ..where((t) => t.parentQuestionId.equals(id)))
          .go();
      await (_db.update(_db.paperItems)
            ..where((t) => t.questionId.equals(id)))
          .write(const db.PaperItemsCompanion(questionId: Value(null)));
      await (_db.delete(_db.settingsEntries)
            ..where((t) => t.key.equals('pending_classification_$id')))
          .go();
      // C5：清理该题尚未完成的导入草稿/审阅任务，避免草稿指向已删除题目。
      await (_db.delete(_db.importTasks)
            ..where((t) => t.clientRequestId.equals(id)))
          .go();
      await (_db.delete(_db.questionRecords)
            ..where((t) => t.id.equals(id)))
          .go();
      if (materialId.isNotEmpty) {
        final remaining = await (_db.select(_db.questionRecords)
              ..where((t) =>
                  t.materialId.equals(materialId) & t.deletedAt.isNull()))
            .get();
        if (remaining.isEmpty) {
          final pages = await (_db.select(_db.materialPages)
                ..where((t) => t.materialId.equals(materialId)))
              .get();
          final pageIds = <String>[for (final page in pages) page.id];
          await (_db.delete(_db.questionAttachments)
                ..where((t) => t.materialId.equals(materialId)))
              .go();
          if (pageIds.isNotEmpty) {
            await (_db.delete(_db.questionAttachments)
                  ..where((t) => t.pageId.isIn(pageIds)))
                .go();
          }
          await (_db.delete(_db.materialPages)
                ..where((t) => t.materialId.equals(materialId)))
              .go();
          await (_db.delete(_db.stimulusMaterials)
                ..where((t) => t.id.equals(materialId)))
              .go();
        }
      }
      for (final pointId in affectedPoints) {
        await mastery.recomputePoint(pointId);
      }
    });
    await _cleanupUnreferencedImages(candidateImages);
  }

  /// C5：删除数据库已不再引用的图片；失败收集后抛出可见错误。
  Future<void> _cleanupUnreferencedImages(Set<String> candidatePaths) async {
    if (candidatePaths.isEmpty) return;
    final failed = <String>[];
    for (final path in candidatePaths) {
      final file = File(path);
      if (!await file.exists()) continue;
      if (await _isImageReferenced(path)) continue;
      try {
        await file.delete();
      } catch (error) {
        failed.add('$path（$error）');
      }
    }
    if (failed.isNotEmpty) {
      throw QuestionDeleteException(
        '题目数据已删除，但 ${failed.length} 张图片清理失败：${failed.join('；')}',
        failedPaths: failed,
      );
    }
  }

  Future<bool> _isImageReferenced(String path) async {
    final questionRef = await (_db.select(_db.questionRecords)
          ..where((t) =>
              t.originalImagePath.equals(path) |
              t.displayImagePath.equals(path))
          ..limit(1))
        .get();
    if (questionRef.isNotEmpty) return true;
    final attachmentRef = await (_db.select(_db.questionAttachments)
          ..where((t) => t.imagePath.equals(path))
          ..limit(1))
        .get();
    if (attachmentRef.isNotEmpty) return true;
    final pageRef = await (_db.select(_db.materialPages)
          ..where((t) => t.imagePath.equals(path))
          ..limit(1))
        .get();
    if (pageRef.isNotEmpty) return true;
    // 导入任务草稿/输入 JSON 中仍引用的文件不能删除。
    final tasks = await _db.select(_db.importTasks).get();
    for (final task in tasks) {
      if (task.inputJson.contains(path)) return true;
      if ((task.draftJson ?? '').contains(path)) return true;
    }
    return false;
  }

  /// 普通题目更新只写题目表，不触碰练习题（P0-3）。
  @override
  Future<void> update(domain.QuestionRecord record) async {
    try {
      await _db.transaction(
        () => _saveRecord(record, includeExercises: false),
      );
    } on QuestionSaveException {
      rethrow;
    } catch (error) {
      throw QuestionSaveException(
        '题目更新失败（${record.id}）：${_briefError(error)}',
        cause: error,
      );
    }
  }

  @override
  Future<void> saveExercises(
    String questionId,
    List<GeneratedExercise> exercises,
  ) async {
    if (exercises.isEmpty) return;
    try {
      await _db.transaction(() async {
        final exists = await (_db.select(_db.questionRecords)
              ..where((t) => t.id.equals(questionId) & t.deletedAt.isNull()))
            .getSingleOrNull();
        if (exists == null) {
          throw QuestionSaveException(
            '练习题保存失败：题目不存在（$questionId）',
          );
        }
        await _saveExercises(questionId, exercises);
      });
    } on QuestionSaveException {
      rethrow;
    } catch (error) {
      throw QuestionSaveException(
        '练习题保存失败（$questionId）：${_briefError(error)}',
        cause: error,
      );
    }
  }

  @override
  Future<int> updateCustomTags(String id, List<String> customTags) async {
    return (_db.update(_db.questionRecords)..where((t) => t.id.equals(id)))
        .write(
      db.QuestionRecordsCompanion(
        customTags: Value(customTags.join(',')),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  @override
  Future<int> updateReviewState(
    String id, {
    required MasteryLevel masteryLevel,
    required int reviewCount,
  }) async {
    return (_db.update(_db.questionRecords)..where((t) => t.id.equals(id)))
        .write(
      db.QuestionRecordsCompanion(
        masteryLevel: Value(masteryLevel.name),
        reviewCount: Value(reviewCount),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> _saveRecord(
    domain.QuestionRecord record, {
    required bool includeExercises,
  }) async {
    final existingRecord = await (_db.select(_db.questionRecords)
          ..where((t) => t.id.equals(record.id)))
        .getSingleOrNull();
    // 新题分配短 ID 序号；同时写入分类/学段快照。
    int? seqNo = record.seqNo;
    if (seqNo == null && record.parentQuestionId == null) {
      seqNo = await _allocateSeqNo();
    }
    SchoolTerm? term;
    if (record.stage == null || record.grade == null) {
      term = await _currentTerm();
    }
    final text = record.normalizedQuestionText.trim().isNotEmpty
        ? record.normalizedQuestionText
        : record.extractedQuestionText;
    final normalized = _normalizeForHash(text);

    await _db.into(_db.questionRecords).insertOnConflictUpdate(
          db.QuestionRecordsCompanion(
            id: Value(record.id),
            subject: Value(record.subject.name),
            originalImagePath: Value(record.imagePath),
            displayImagePath: Value(
              record.displayImagePath ?? existingRecord?.displayImagePath,
            ),
            originalText: Value(record.extractedQuestionText),
            correctedText: Value(record.normalizedQuestionText),
            masteryLevel: Value(record.masteryLevel.name),
            contentStatus: Value(record.contentStatus.name),
            reviewCount: Value(record.reviewCount),
            nextReviewAt: Value(record.lastReviewedAt),
            createdAt: Value(record.createdAt),
            updatedAt: Value(record.updatedAt),
            aiAnalysisJson: Value(record.analysisResult != null
                ? jsonEncode(record.analysisResult!.toJson())
                : existingRecord?.aiAnalysisJson),
            tags: Value(record.tags.join(',')),
            aiTags: Value(encodeStoredStringList(record.aiTags)),
            aiKnowledgePoints:
                Value(encodeStoredStringList(record.aiKnowledgePoints)),
            customTags: Value(record.customTags.join(',')),
            parentQuestionId: Value(record.parentQuestionId),
            rootQuestionId: Value(record.rootQuestionId),
            splitOrder: Value(record.splitOrder),
            subjectId: Value(record.subjectId ??
                taxonomySubjectIdFor(
                  record.subject,
                  grade: record.grade ?? term?.grade,
                )),
            materialId: Value(record.materialId ?? existingRecord?.materialId),
            shortId: Value(record.shortId ??
                (seqNo != null ? shortIdFor(seqNo) : null)),
            seqNo: Value(seqNo),
            questionType: Value(record.questionType),
            difficulty: Value(record.difficulty),
            errorType: Value(record.errorType),
            source: Value(record.source),
            sourceType: Value(record.sourceType),
            normalizedHash: Value(record.normalizedHash ??
                (_fnv1aHex(normalized) +
                    _fnv1aHex('${normalized.length}:'
                        '${normalized.codeUnits.fold<int>(0, (a, b) => a ^ (b * 31)) & 0xffffffff}'))),
            normalizedLength: Value(record.normalizedLength > 0
                ? record.normalizedLength
                : normalized.length),
            stage: Value(record.stage ?? term?.stage.name),
            grade: Value(record.grade ?? term?.grade),
            semester: Value(record.semester ?? term?.semester),
            schoolYear: Value(record.schoolYear ?? term?.schoolYear),
            deletedAt: Value(record.deletedAt),
            questionTypeDecisionJson: Value(
              record.questionTypeDecision != null
                  ? jsonEncode(record.questionTypeDecision!.toJson())
                  : existingRecord?.questionTypeDecisionJson,
            ),
            questionTypeLocked: Value(record.questionTypeLocked),
            printedQuestionText: Value(record.printedQuestionText),
            studentHandwriting: Value(record.studentHandwriting),
            teacherMarks: Value(record.teacherMarks),
          ),
        );

    if (!includeExercises) return;
    // P0-3：不再先删除再重建练习题；只对传入的练习题做保留元数据的 upsert。
    // 空列表不会清空数据库已有练习题。
    await _saveExercises(record.id, record.savedExercises);
  }

  Future<void> _saveExercises(
    String questionId,
    List<GeneratedExercise> exercises,
  ) async {
    if (exercises.isEmpty) return;
    final existingRows = await (_db.select(_db.generatedExercises)
          ..where((t) => t.questionId.equals(questionId)))
        .get();
    final existingById = <String, db.GeneratedExercise>{
      for (final row in existingRows) row.id: row,
    };
    final usedIds = <String>{};
    final prepared = <({String id, GeneratedExercise exercise})>[];
    for (final exercise in exercises) {
      final roundIndex = exercise.roundIndex ?? 1;
      final explicitId = exercise.id.trim();
      final baseId = explicitId.isNotEmpty
          ? explicitId
          : '$questionId-round-$roundIndex-exercise-${(exercise.order ?? 0) + 1}';
      var candidate = baseId;
      var suffix = 1;
      while (usedIds.contains(candidate) ||
          await _exerciseIdOwnedByOtherQuestion(candidate, questionId)) {
        suffix++;
        candidate = '$baseId-$suffix';
      }
      usedIds.add(candidate);
      prepared.add((id: candidate, exercise: exercise));
    }
    await _db.batch((batch) {
      for (final item in prepared) {
        final exercise = item.exercise;
        final existing = existingById[item.id];
        batch.insert(
          _db.generatedExercises,
          db.GeneratedExercisesCompanion(
            id: Value(item.id),
            questionId: Value(questionId),
            generationMode: Value(exercise.generationMode.name),
            orderIndex: Value(exercise.order),
            difficulty: Value(exercise.difficulty),
            question: Value(exercise.question),
            answer: Value(exercise.answer),
            explanation: Value(exercise.explanation),
            optionsJson: Value(exercise.options == null
                ? existing?.optionsJson
                : jsonEncode(exercise.options)),
            userAnswer: Value(exercise.userAnswer ?? existing?.userAnswer),
            isCorrect: Value(exercise.isCorrect ?? existing?.isCorrect),
            roundIndex: Value(exercise.roundIndex),
            roundTotal: Value(exercise.roundTotal),
            roundGroupId: Value(exercise.roundGroupId ?? existing?.roundGroupId),
            sourceExerciseId:
                Value(exercise.sourceExerciseId ?? existing?.sourceExerciseId),
            diagramDataJson: Value(exercise.diagramData == null
                ? existing?.diagramDataJson
                : jsonEncode(exercise.diagramData)),
            createdAt: Value(existing?.createdAt ?? exercise.createdAt),
            knowledgePointId: Value(
                exercise.knowledgePointId ?? existing?.knowledgePointId),
            source: Value(exercise.source ?? existing?.source ?? 'ai'),
            seedQuestionId:
                Value(exercise.seedQuestionId ?? existing?.seedQuestionId),
            analysisVersion:
                Value(exercise.analysisVersion ?? existing?.analysisVersion),
            qualityStatus:
                Value(exercise.qualityStatus ?? existing?.qualityStatus),
            questionType:
                Value(exercise.questionType ?? existing?.questionType),
            generationLevel: Value(
                exercise.generationLevel?.name ?? existing?.generationLevel),
            planJson: Value(exercise.plan != null
                ? jsonEncode(exercise.plan)
                : existing?.planJson),
            verificationJson: Value(exercise.verification != null
                ? jsonEncode(exercise.verification)
                : existing?.verificationJson),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<bool> _exerciseIdOwnedByOtherQuestion(
    String id,
    String questionId,
  ) async {
    final row = await (_db.select(_db.generatedExercises)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row != null && row.questionId != questionId;
  }

  static String _briefError(Object error) {
    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > 200 ? '${text.substring(0, 200)}…' : text;
  }

  Future<domain.QuestionRecord> _toModel(db.QuestionRecord row) async {
    AnalysisResult? analysisResult;
    List<GeneratedExercise> legacyExercises = <GeneratedExercise>[];

    if (row.aiAnalysisJson != null && row.aiAnalysisJson!.isNotEmpty) {
      try {
        final decoded = jsonDecode(row.aiAnalysisJson!) as Map<String, dynamic>;
        analysisResult = AnalysisResult.fromJson(decoded);
        legacyExercises = ((decoded['generatedExercises'] as List?) ?? const [])
            .map((e) => GeneratedExercise.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        analysisResult = null;
      }
    }

    final exerciseRows = await (_db.select(_db.generatedExercises)
          ..where((t) => t.questionId.equals(row.id))
          ..orderBy([
            (t) => OrderingTerm.asc(t.roundIndex),
            (t) => OrderingTerm.asc(t.orderIndex),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .get();

    final savedExercises = exerciseRows.isNotEmpty
        ? exerciseRows.map(_toExerciseModel).toList()
        : legacyExercises
            .asMap()
            .entries
            .map((entry) => entry.value.copyWith(
                  questionId: row.id,
                  order: entry.value.order ?? entry.key,
                ))
            .toList();

    return domain.QuestionRecord(
      id: row.id,
      imagePath: row.originalImagePath ?? '',
      displayImagePath: row.displayImagePath,
      subject: Subject.values.firstWhere((s) => s.name == row.subject,
          orElse: () => Subject.unknown),
      extractedQuestionText: row.originalText,
      normalizedQuestionText: row.correctedText,
      contentFormat: domain.QuestionContentFormat.plain,
      tags: row.tags.isNotEmpty ? row.tags.split(',') : <String>[],
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      lastReviewedAt: row.nextReviewAt,
      reviewCount: row.reviewCount,
      isFavorite: false,
      contentStatus: ContentStatus.values.firstWhere(
          (c) => c.name == row.contentStatus,
          orElse: () => ContentStatus.processing),
      masteryLevel: MasteryLevel.values.firstWhere(
          (m) => m.name == row.masteryLevel,
          orElse: () => MasteryLevel.newQuestion),
      analysisResult: analysisResult,
      savedExercises: savedExercises,
      aiTags: decodeStoredStringList(row.aiTags),
      aiKnowledgePoints: decodeStoredStringList(row.aiKnowledgePoints),
      customTags:
          row.customTags.isNotEmpty ? row.customTags.split(',') : <String>[],
      parentQuestionId: row.parentQuestionId,
      rootQuestionId: row.rootQuestionId,
      splitOrder: row.splitOrder,
      subjectId: row.subjectId,
      materialId: row.materialId,
      shortId: row.shortId,
      seqNo: row.seqNo,
      questionType: row.questionType,
      difficulty: row.difficulty,
      errorType: row.errorType,
      source: row.source,
      sourceType: row.sourceType,
      normalizedHash: row.normalizedHash,
      normalizedLength: row.normalizedLength,
      stage: row.stage,
      grade: row.grade,
      semester: row.semester,
      schoolYear: row.schoolYear,
      deletedAt: row.deletedAt,
      questionTypeDecision: _parseJsonObject(row.questionTypeDecisionJson)
          ?._toQuestionTypeDecision(),
      questionTypeLocked: row.questionTypeLocked,
      printedQuestionText: row.printedQuestionText ?? '',
      studentHandwriting: row.studentHandwriting ?? '',
      teacherMarks: row.teacherMarks ?? '',
    );
  }

  GeneratedExercise _toExerciseModel(db.GeneratedExercise row) {
    final options = row.optionsJson == null || row.optionsJson!.isEmpty
        ? null
        : List<String>.from(jsonDecode(row.optionsJson!) as List);

    Map<String, dynamic>? diagramData;
    if (row.diagramDataJson != null && row.diagramDataJson!.isNotEmpty) {
      try {
        diagramData = jsonDecode(row.diagramDataJson!) as Map<String, dynamic>;
      } catch (_) {
        diagramData = null;
      }
    }

    return GeneratedExercise(
      id: row.id,
      questionId: row.questionId,
      generationMode: ExerciseGenerationMode.values.firstWhere(
        (mode) => mode.name == row.generationMode,
        orElse: () => ExerciseGenerationMode.practice,
      ),
      difficulty: row.difficulty,
      question: row.question,
      answer: row.answer,
      explanation: row.explanation ?? '',
      createdAt: row.createdAt,
      order: row.orderIndex,
      isCorrect: row.isCorrect,
      options: options,
      userAnswer: row.userAnswer,
      roundIndex: row.roundIndex,
      roundTotal: row.roundTotal,
      roundGroupId: row.roundGroupId,
      sourceExerciseId: row.sourceExerciseId,
      diagramData: diagramData,
      knowledgePointId: row.knowledgePointId,
      source: row.source,
      seedQuestionId: row.seedQuestionId,
      analysisVersion: row.analysisVersion,
      qualityStatus: row.qualityStatus,
      questionType: row.questionType,
      generationLevel: row.generationLevel == null
          ? null
          : ExerciseGenerationLevelSpec.parse(row.generationLevel),
      plan: _parseJsonObject(row.planJson),
      verification: _parseJsonObject(row.verificationJson),
    );
  }

  static Map<String, dynamic>? _parseJsonObject(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }
}

extension _DecisionMapX on Map<String, dynamic> {
  ExerciseQuestionTypeDecision? _toQuestionTypeDecision() {
    try {
      return ExerciseQuestionTypeDecision.fromJson(this);
    } catch (_) {
      return null;
    }
  }
}
