import 'package:flutter/foundation.dart';

/// 学段：小学 / 初中 / 高中。
enum SchoolStage {
  primary('小学'),
  junior('初中'),
  senior('高中');

  const SchoolStage(this.label);
  final String label;

  static SchoolStage fromGrade(int grade) {
    if (grade <= 6) return SchoolStage.primary;
    if (grade <= 9) return SchoolStage.junior;
    return SchoolStage.senior;
  }

  static SchoolStage fromName(String? name) {
    for (final s in SchoolStage.values) {
      if (s.name == name || s.label == name) return s;
    }
    return SchoolStage.primary;
  }
}

/// 由入学年份与当前时间推导出的学段/年级/学期/学年。
@immutable
class SchoolTerm {
  const SchoolTerm({
    required this.schoolYear,
    required this.schoolYearStartYear,
    required this.grade,
    required this.stage,
    required this.semester,
  });

  /// 形如 "2025-2026"。
  final String schoolYear;
  final int schoolYearStartYear;

  /// 1..12。
  final int grade;
  final SchoolStage stage;

  /// 上学期 / 下学期。
  final String semester;

  String get gradeLabel => '$grade年级';

  String get promptLine =>
      '当前学年 ${schoolYear}（${schoolYearStartYear}年9月—${schoolYearStartYear + 1}年8月），'
      '${stage.label}${gradeLabel}，$semester。';

  @override
  bool operator ==(Object other) =>
      other is SchoolTerm &&
      other.schoolYear == schoolYear &&
      other.grade == grade &&
      other.stage == stage &&
      other.semester == semester;

  @override
  int get hashCode => Object.hash(schoolYear, grade, stage, semester);
}

/// 学年/学期判定：
/// - 学年从 9 月开始：9 月—次年 8 月为同一学年；9 月—次年 1 月为上学期，2 月—8 月为下学期。
/// - 年级 = 当前学年起始年 - 入学年 + 1；小学 1 年级入学，上限 12 年级。
class SchoolCalendar {
  const SchoolCalendar._();

  static int schoolYearStartYear(DateTime now) =>
      now.month >= 9 ? now.year : now.year - 1;

  static String schoolYearLabel(int startYear) =>
      '$startYear-${startYear + 1}';

  static String semesterFor(DateTime now) {
    // 9,10,11,12,1 月 → 上学期；2..8 月 → 下学期。
    final m = now.month;
    return (m >= 9 || m == 1) ? '上学期' : '下学期';
  }

  /// 由入学年份与当前时间推导学段/年级/学期；入学年无效时按 1 年级处理。
  static SchoolTerm resolve(DateTime now, int? enrollmentYear) {
    final startYear = schoolYearStartYear(now);
    var grade = 1;
    if (enrollmentYear != null && enrollmentYear > 1970) {
      grade = startYear - enrollmentYear + 1;
    }
    if (grade < 1) grade = 1;
    if (grade > 12) grade = 12;
    return SchoolTerm(
      schoolYear: schoolYearLabel(startYear),
      schoolYearStartYear: startYear,
      grade: grade,
      stage: SchoolStage.fromGrade(grade),
      semester: semesterFor(now),
    );
  }

  /// 每学年 9 月是否应弹出一次学年确认。
  static bool shouldPromptSchoolYear(DateTime now, int? lastPromptedYear) {
    if (now.month != 9) return false;
    return lastPromptedYear != now.year;
  }
}
