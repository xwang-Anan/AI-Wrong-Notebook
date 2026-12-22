import 'package:drift/drift.dart';

/// 种子版本：记录已导入的知识点体系来源与许可。
@DataClassName('TaxonomyVersionRow')
class TaxonomyVersions extends Table {
  TextColumn get id => text()();
  TextColumn get sourceCommit => text().withDefault(const Constant(''))();
  TextColumn get license => text().withDefault(const Constant(''))();
  TextColumn get bundleSha256 => text().withDefault(const Constant(''))();
  DateTimeColumn get importedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 系统学科（种子 + 用户新增），可被 SubjectOverrides 覆盖显示名/颜色/隐藏/归档。
@DataClassName('SubjectRow')
class Subjects extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get stageRange => text().withDefault(const Constant('1-12'))();
  TextColumn get colorHex => text().withDefault(const Constant('555555'))();
  TextColumn get icon => text().withDefault(const Constant(''))();
  BoolColumn get isSeed => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  TextColumn get successorSubjectIds =>
      text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SubjectOverrideRow')
class SubjectOverrides extends Table {
  TextColumn get subjectId => text()();
  TextColumn get customName => text().nullable()();
  TextColumn get colorHex => text().nullable()();
  TextColumn get icon => text().nullable()();
  IntColumn get sortOrder => integer().nullable()();
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {subjectId};
}

/// 教材单元（从种子章节派生，可新增/修改/停用）。
@TableIndex(name: 'idx_unit_subject', columns: {#subjectId})
@TableIndex(name: 'idx_unit_grade', columns: {#grade})
@TableIndex(name: 'idx_unit_subject_grade', columns: {#subjectId, #grade})
@DataClassName('CurriculumUnitRow')
class CurriculumUnits extends Table {
  TextColumn get id => text()();
  TextColumn get subjectId => text()();
  IntColumn get grade => integer()();
  TextColumn get semester => text()();
  TextColumn get volume => text().withDefault(const Constant(''))();
  TextColumn get name => text()();
  TextColumn get textbookVersion => text().withDefault(const Constant('通用'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isSeed => boolean().withDefault(const Constant(true))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 知识点（4412 个种子 + 用户自建/复核修订），id 稳定不复用。
@TableIndex(name: 'idx_kp_subject', columns: {#subjectId})
@TableIndex(name: 'idx_kp_unit', columns: {#unitId})
@TableIndex(name: 'idx_kp_grade', columns: {#grade})
@TableIndex(name: 'idx_kp_subject_grade', columns: {#subjectId, #grade})
@DataClassName('KnowledgePointRow')
class KnowledgePoints extends Table {
  TextColumn get id => text()();
  TextColumn get subjectId => text()();
  TextColumn get unitId => text().nullable()();
  TextColumn get name => text()();
  TextColumn get aliasesJson => text().withDefault(const Constant('[]'))();
  IntColumn get grade => integer()();
  TextColumn get semester => text()();
  TextColumn get domain => text().withDefault(const Constant(''))();
  TextColumn get type => text().withDefault(const Constant('conceptual'))();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get masteryCriteriaJson =>
      text().withDefault(const Constant('[]'))();
  TextColumn get diagnosticQuestionJson => text().nullable()();
  TextColumn get standardsJson => text().withDefault(const Constant('[]'))();
  TextColumn get lesson => text().withDefault(const Constant(''))();
  TextColumn get framesJson => text().withDefault(const Constant('[]'))();
  TextColumn get source => text().withDefault(const Constant('seed'))();
  TextColumn get taxonomyVersion => text().withDefault(const Constant(''))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  BoolColumn get isSeed => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('KnowledgePointOverrideRow')
class KnowledgePointOverrides extends Table {
  TextColumn get knowledgePointId => text()();
  TextColumn get customName => text().nullable()();
  TextColumn get note => text().nullable()();
  IntColumn get sortOrder => integer().nullable()();
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {knowledgePointId};
}

/// 先决依赖（有向边：knowledgePointId 依赖 prerequisiteId）。
@TableIndex(name: 'idx_prereq_prerequisite', columns: {#prerequisiteId})
@TableIndex(name: 'idx_prereq_dependent', columns: {#knowledgePointId})
@DataClassName('KnowledgePrerequisiteRow')
class KnowledgePrerequisites extends Table {
  TextColumn get knowledgePointId => text()();
  TextColumn get prerequisiteId => text()();
  TextColumn get strength => text().withDefault(const Constant('hard'))();
  TextColumn get reason => text().withDefault(const Constant(''))();
  TextColumn get taxonomyVersion => text().withDefault(const Constant(''))();
  IntColumn get depth => integer().withDefault(const Constant(1))();

  /// 先修边来源：seed（随种子包维护）或 custom（用户/AI 自动建点建立）。
  TextColumn get source => text().withDefault(const Constant('seed'))();

  @override
  Set<Column> get primaryKey => {knowledgePointId, prerequisiteId};
}

/// 种子题目（用来出题/组卷/复习，不进 "AI 凭空补题" 路径）。
@TableIndex(name: 'idx_seed_question_topic', columns: {#topicId})
@TableIndex(name: 'idx_seed_question_difficulty', columns: {#difficulty})
@DataClassName('SeedQuestionRow')
class SeedQuestions extends Table {
  TextColumn get id => text()();
  TextColumn get topicId => text()();
  TextColumn get difficulty => text().withDefault(const Constant('basic'))();
  TextColumn get type => text().withDefault(const Constant('choice'))();
  TextColumn get prompt => text()();
  TextColumn get answer => text().nullable()();
  TextColumn get explanation => text().withDefault(const Constant(''))();
  TextColumn get verify => text().nullable()();
  TextColumn get choicesJson => text().nullable()();
  TextColumn get acceptJson => text().nullable()();
  RealColumn get percent => real().nullable()();
  BoolColumn get hideChoiceText =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get fixedFromSource =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get unordered => boolean().withDefault(const Constant(false))();
  TextColumn get taxonomyVersion => text().withDefault(const Constant(''))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 题目来源别名 / 教材版本映射（旧 id 或教材版 → 种子知识点）。
@DataClassName('TaxonomyAliasRow')
class TaxonomyAliases extends Table {
  TextColumn get oldId => text()();
  TextColumn get newId => text()();
  TextColumn get aliasType => text().withDefault(const Constant('legacy'))();
  TextColumn get textbookVersion => text().withDefault(const Constant(''))();
  TextColumn get mappingJson => text().nullable()();
  TextColumn get taxonomyVersion => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {oldId, aliasType, textbookVersion};
}

/// 标签（去重），题目与标签多对多。
@DataClassName('TagRow')
class Tags extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_question_tag_tag', columns: {#tagId})
@DataClassName('QuestionTagRow')
class QuestionTags extends Table {
  TextColumn get questionId => text()();
  TextColumn get tagId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {questionId, tagId};
}

/// 题目 ↔ 知识点 多对多：带角色（primary 主考点/secondary 次考点/related 相关）、
/// 置信度、来源（analysis/user/import）、是否锁定与对应分析版本。
@TableIndex(name: 'idx_qkp_knowledge_point', columns: {#knowledgePointId})
@TableIndex(name: 'idx_qkp_question', columns: {#questionId})
@DataClassName('QuestionKnowledgePointRow')
class QuestionKnowledgePoints extends Table {
  TextColumn get questionId => text()();
  TextColumn get knowledgePointId => text()();
  TextColumn get role => text().withDefault(const Constant('primary'))();
  RealColumn get confidence => real().withDefault(const Constant(1))();
  TextColumn get source => text().withDefault(const Constant('analysis'))();
  BoolColumn get locked => boolean().withDefault(const Constant(false))();

  /// 该知识点是否与本题错因相关（J8）；false 时不计入错因知识点与薄弱点。
  BoolColumn get mistakeRelated =>
      boolean().withDefault(const Constant(true))();
  IntColumn get analysisVersion => integer().withDefault(const Constant(1))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {questionId, knowledgePointId, role};
}

/// 小问拆分：每道题的 1..n 个小问（母题为综合题时拆分）。
@DataClassName('QuestionPartRow')
class QuestionParts extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text()();
  IntColumn get partNo => integer()();
  TextColumn get label => text().withDefault(const Constant(''))();
  TextColumn get stem => text()();
  TextColumn get answer => text().withDefault(const Constant(''))();
  RealColumn get score => real().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_qpkp_knowledge_point', columns: {#knowledgePointId})
@DataClassName('QuestionPartKnowledgePointRow')
class QuestionPartKnowledgePoints extends Table {
  TextColumn get questionPartId => text()();
  TextColumn get knowledgePointId => text()();
  TextColumn get role => text().withDefault(const Constant('primary'))();
  RealColumn get confidence => real().withDefault(const Constant(1))();
  TextColumn get source => text().withDefault(const Constant('analysis'))();
  BoolColumn get locked => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {questionPartId, knowledgePointId, role};
}

/// 阅读材料（原文与题目分离存储，原文只存一份）。
@TableIndex(name: 'idx_material_fingerprint', columns: {#fingerprint})
@DataClassName('StimulusMaterialRow')
class StimulusMaterials extends Table {
  TextColumn get id => text()();
  TextColumn get subjectId => text()();
  TextColumn get materialType => text().withDefault(const Constant('text'))();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get language => text().withDefault(const Constant('zh'))();
  TextColumn get ocrText => text().withDefault(const Constant(''))();
  TextColumn get ocrStatus => text().withDefault(const Constant('done'))();
  TextColumn get source => text().withDefault(const Constant('capture'))();
  TextColumn get stage => text().nullable()();
  IntColumn get grade => integer().nullable()();
  TextColumn get semester => text().nullable()();
  TextColumn get schoolYear => text().nullable()();
  TextColumn get fingerprint => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_material_page_material', columns: {#materialId})
@DataClassName('MaterialPageRow')
class MaterialPages extends Table {
  TextColumn get id => text()();
  TextColumn get materialId => text()();
  IntColumn get pageOrder => integer()();
  TextColumn get imagePath => text().withDefault(const Constant(''))();
  TextColumn get imageHash => text().withDefault(const Constant(''))();
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();
  TextColumn get cropJson => text().nullable()();
  TextColumn get ocrText => text().withDefault(const Constant(''))();
  RealColumn get ocrConfidence => real().nullable()();
  TextColumn get recognitionStatus =>
      text().withDefault(const Constant('pending'))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('QuestionAttachmentRow')
class QuestionAttachments extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text()();
  TextColumn get materialId => text().nullable()();
  TextColumn get pageId => text().nullable()();
  TextColumn get role => text().withDefault(const Constant('question'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get imagePath => text().withDefault(const Constant(''))();
  TextColumn get imageHash => text().withDefault(const Constant(''))();
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();
  TextColumn get cropJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 导入任务（分析/录入幂等队列，带状态与失败码）。
@DataClassName('ImportTaskRow')
class ImportTasks extends Table {
  TextColumn get id => text()();
  TextColumn get clientRequestId => text()();
  TextColumn get mode => text().withDefault(const Constant('single'))();
  TextColumn get status => text().withDefault(const Constant('queued'))();
  TextColumn get inputJson => text().withDefault(const Constant('{}'))();
  TextColumn get draftJson => text().nullable()();
  TextColumn get errorCode => text().nullable()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get heartbeatAt => dateTime().nullable()();
  DateTimeColumn get readAt => dateTime().nullable()();
  DateTimeColumn get finishedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  /// D5：同一 clientRequestId 只允许一条导入任务，作为事务幂等之外的数据库兜底。
  @override
  List<Set<Column>> get uniqueKeys => [
        {clientRequestId},
      ];
}

/// 一次分析的结构化记录（同一题可多版本，可回滚）。
@DataClassName('AnalysisRow')
class Analyses extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get model => text().withDefault(const Constant(''))();
  TextColumn get promptVersion => text().withDefault(const Constant(''))();
  TextColumn get resultJson => text().withDefault(const Constant('{}'))();
  TextColumn get source => text().withDefault(const Constant('ai'))();
  TextColumn get status => text().withDefault(const Constant('success'))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {questionId, version};
}

/// 作答记录。
@TableIndex(name: 'idx_attempt_question', columns: {#questionId})
@TableIndex(name: 'idx_attempt_created_at', columns: {#createdAt})
@TableIndex(name: 'idx_attempt_context', columns: {#context})
@TableIndex(name: 'idx_attempt_seed_question', columns: {#seedQuestionId})
@DataClassName('AttemptRow')
class Attempts extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text().nullable()();
  TextColumn get questionPartId => text().nullable()();
  TextColumn get materialId => text().nullable()();
  TextColumn get exerciseId => text().nullable()();
  TextColumn get seedQuestionId => text().nullable()();
  TextColumn get paperItemId => text().nullable()();
  TextColumn get context => text().withDefault(const Constant('review'))();
  TextColumn get userAnswer => text().nullable()();
  TextColumn get result => text().withDefault(const Constant('pending'))();
  RealColumn get score => real().nullable()();

  /// 6.4：题目分值（points）与得分率（0..1）分开保存，部分得分语义明确。
  RealColumn get points => real().nullable()();
  RealColumn get scoreRate => real().nullable()();
  BoolColumn get isCorrect => boolean().nullable()();
  IntColumn get responseTimeMs => integer().nullable()();
  BoolColumn get hintUsed => boolean().withDefault(const Constant(false))();
  TextColumn get errorType => text().nullable()();
  IntColumn get analysisVersion => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_akp_knowledge_point', columns: {#knowledgePointId})
@DataClassName('AttemptKnowledgePointRow')
class AttemptKnowledgePoints extends Table {
  TextColumn get attemptId => text()();
  TextColumn get knowledgePointId => text()();
  RealColumn get weight => real().withDefault(const Constant(1))();
  TextColumn get role => text().withDefault(const Constant('primary'))();

  @override
  Set<Column> get primaryKey => {attemptId, knowledgePointId, role};
}

/// 知识点掌握度（可追溯：由哪些作答推导、原因、来源）。
@DataClassName('KnowledgeMasteryRow')
class KnowledgeMastery extends Table {
  TextColumn get knowledgePointId => text()();
  RealColumn get score => real().withDefault(const Constant(0))();
  IntColumn get evidenceCount => integer().withDefault(const Constant(0))();
  TextColumn get cause => text().withDefault(const Constant(''))();
  TextColumn get source => text().withDefault(const Constant('auto'))();
  DateTimeColumn get evaluatedAt => dateTime()();

  /// R4：本题知识点最近一次达成“已掌握”的时间（编辑题目不刷新）。
  DateTimeColumn get masteredAt => dateTime().nullable()();

  /// R1：已掌握点被“新拍同主题错题”重开的时间；出现更晚的作答证据后清除。
  DateTimeColumn get reopenedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {knowledgePointId};
}

/// 知识点级复习计划（SM-2 简化）。
@DataClassName('KnowledgePointScheduleRow')
class KnowledgePointSchedules extends Table {
  TextColumn get knowledgePointId => text()();
  DateTimeColumn get nextReviewAt => dateTime().nullable()();
  DateTimeColumn get lastReviewedAt => dateTime().nullable()();
  IntColumn get intervalDays => integer().withDefault(const Constant(1))();
  IntColumn get reviewCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {knowledgePointId};
}

/// 组卷 / 作业。
@DataClassName('PaperRow')
class Papers extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get source => text().withDefault(const Constant('ai'))();
  TextColumn get status => text().withDefault(const Constant('ready'))();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// 7.7：组卷科目与蓝图快照，卷面生成后不随蓝图设置变化。
  TextColumn get subjectId => text().withDefault(const Constant(''))();
  TextColumn get blueprintJson => text().withDefault(const Constant('{}'))();
  RealColumn get totalScore => real().nullable()();
  IntColumn get durationMin => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PaperItemRow')
class PaperItems extends Table {
  TextColumn get id => text()();
  TextColumn get paperId => text()();
  TextColumn get questionId => text().nullable()();
  TextColumn get seedQuestionId => text().nullable()();

  /// 7.7：original / variant / seed / diagnostic。
  TextColumn get source => text().withDefault(const Constant('original'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get section => text().withDefault(const Constant(''))();

  /// 7.7：题目与答案快照，原题或种子数据后续更新/删除不影响已生成的卷。
  TextColumn get questionSnapshotJson =>
      text().withDefault(const Constant('{}'))();
  TextColumn get answerSnapshot => text().withDefault(const Constant(''))();
  TextColumn get knowledgePointId => text().nullable()();
  TextColumn get unitId => text().nullable()();
  RealColumn get points => real().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PaperAttemptRow')
class PaperAttempts extends Table {
  TextColumn get id => text()();
  TextColumn get paperId => text()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get submittedAt => dateTime().nullable()();
  RealColumn get totalScore => real().nullable()();
  IntColumn get correctCount => integer().withDefault(const Constant(0))();
  IntColumn get totalCount => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().nullable()();
  TextColumn get status => text().withDefault(const Constant('in_progress'))();

  /// 6.2：作答草稿（逐题答案 JSON）、当前题号与最后活动时间，支持退出/崩溃恢复。
  TextColumn get answersJson => text().withDefault(const Constant('{}'))();
  IntColumn get currentIndex => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastActivityAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PaperAttemptItemRow')
class PaperAttemptItems extends Table {
  TextColumn get id => text()();
  TextColumn get paperAttemptId => text()();
  TextColumn get paperItemId => text()();
  TextColumn get userAnswer => text().nullable()();
  BoolColumn get isCorrect => boolean().nullable()();
  RealColumn get score => real().nullable()();
  TextColumn get errorType => text().nullable()();
  TextColumn get attemptId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 阶段 F：用户层知识点规范化映射（不覆盖种子原始行，种子升级后仍可增量重建）。
@DataClassName('KnowledgePointNormalizationRow')
class KnowledgePointNormalizations extends Table {
  TextColumn get knowledgePointId => text()();
  TextColumn get originalName => text()();
  TextColumn get normalizedName => text()();
  TextColumn get aliasesJson => text().withDefault(const Constant('[]'))();
  TextColumn get granularity => text().withDefault(const Constant('topic'))();
  TextColumn get source => text().withDefault(const Constant('seed'))();
  TextColumn get updateStatus => text().withDefault(const Constant('auto'))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {knowledgePointId};
}

/// 阶段 F：知识点合并操作记录。
@DataClassName('TaxonomyMergeLogRow')
class TaxonomyMergeLogs extends Table {
  TextColumn get id => text()();
  TextColumn get subjectId => text()();
  TextColumn get sourcePointId => text()();
  TextColumn get targetPointId => text()();
  TextColumn get reason => text().withDefault(const Constant(''))();
  TextColumn get operatorType => text().withDefault(const Constant('manual'))();
  IntColumn get migratedLinkCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 阶段 F：语文错字/错词记录（按题目保存，独立于解析结果 JSON）。
@TableIndex(name: 'idx_wrong_words_question', columns: {#questionId})
@TableIndex(name: 'idx_wrong_words_word', columns: {#word})
@DataClassName('WrongWordRow')
class WrongWords extends Table {
  TextColumn get id => text()();
  TextColumn get questionId => text()();
  TextColumn get word => text()();
  TextColumn get errorType => text()();
  TextColumn get subjectId => text().withDefault(const Constant(''))();
  IntColumn get grade => integer().withDefault(const Constant(0))();
  TextColumn get analysisVersion => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
