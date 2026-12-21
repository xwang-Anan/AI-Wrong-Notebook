import 'package:drift/drift.dart';

@TableIndex(name: 'idx_question_subject', columns: {#subjectId})
@TableIndex(name: 'idx_question_material', columns: {#materialId})
@TableIndex(name: 'idx_question_grade', columns: {#grade})
@TableIndex(name: 'idx_question_semester', columns: {#semester})
@TableIndex(name: 'idx_question_school_year', columns: {#schoolYear})
@TableIndex(name: 'idx_question_created_at', columns: {#createdAt})
@TableIndex(name: 'idx_question_norm_hash', columns: {#normalizedHash})
@TableIndex(name: 'idx_question_norm_len', columns: {#normalizedLength})
class QuestionRecords extends Table {
  TextColumn get id => text()();
  TextColumn get subject => text()();
  TextColumn get originalImagePath => text().nullable()();
  TextColumn get displayImagePath => text().nullable()();
  TextColumn get originalText => text()();
  TextColumn get correctedText => text()();
  TextColumn get masteryLevel => text()();
  TextColumn get contentStatus => text()();
  IntColumn get reviewCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextReviewAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get aiAnalysisJson => text().nullable()();
  TextColumn get tags => text().withDefault(const Constant(''))();
  TextColumn get aiTags => text().withDefault(const Constant(''))();
  TextColumn get aiKnowledgePoints => text().withDefault(const Constant(''))();
  TextColumn get customTags => text().withDefault(const Constant(''))();
  TextColumn get parentQuestionId => text().nullable()();
  TextColumn get rootQuestionId => text().nullable()();
  IntColumn get splitOrder => integer().nullable()();

  // 以下为 v9 新增：学科外键、阅读材料归属、导入元数据、学段学年、软删除标记。
  TextColumn get subjectId => text().nullable()();
  TextColumn get materialId => text().nullable()();
  TextColumn get shortId => text().nullable()();
  IntColumn get seqNo => integer().nullable()();
  TextColumn get questionType => text().nullable()();
  TextColumn get difficulty => text().nullable()();
  TextColumn get errorType => text().nullable()();
  TextColumn get source => text().withDefault(const Constant('capture'))();
  TextColumn get sourceType => text().withDefault(const Constant('single'))();
  TextColumn get normalizedHash => text().nullable()();
  IntColumn get normalizedLength =>
      integer().withDefault(const Constant(0))();
  TextColumn get stage => text().nullable()();
  IntColumn get grade => integer().nullable()();
  TextColumn get semester => text().nullable()();
  TextColumn get schoolYear => text().nullable()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  // v17（J11）：题型判定结果（JSON）与家长纠正锁定。
  TextColumn get questionTypeDecisionJson => text().nullable()();
  BoolColumn get questionTypeLocked =>
      boolean().withDefault(const Constant(false))();

  // v18（K1）：印刷题干、学生手写、教师批改痕迹三部分提取结果。
  TextColumn get printedQuestionText => text().nullable()();
  TextColumn get studentHandwriting => text().nullable()();
  TextColumn get teacherMarks => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
