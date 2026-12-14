import 'dart:convert';

/// 学生档案：入学年份、各学科教材版本、上次学年确认年份。
class StudentProfile {
  const StudentProfile({
    this.enrollmentYear,
    this.textbookVersions = const {},
    this.lastSchoolYearPrompted,
  });

  /// 小学一年级入学年份，用于推导年级/学段/学年。
  final int? enrollmentYear;

  /// 学科 id → 教材版本标签（例如 "人教版"/"北师大版"）。
  final Map<String, String> textbookVersions;

  /// 最近一次确认学年信息的年份（用于 9 月首次打开弹一次）。
  final int? lastSchoolYearPrompted;

  bool get isConfigured => enrollmentYear != null;

  StudentProfile copyWith({
    int? enrollmentYear,
    bool clearEnrollmentYear = false,
    Map<String, String>? textbookVersions,
    int? lastSchoolYearPrompted,
  }) {
    return StudentProfile(
      enrollmentYear: clearEnrollmentYear
          ? null
          : (enrollmentYear ?? this.enrollmentYear),
      textbookVersions: textbookVersions ?? this.textbookVersions,
      lastSchoolYearPrompted:
          lastSchoolYearPrompted ?? this.lastSchoolYearPrompted,
    );
  }

  factory StudentProfile.fromJson(Map<String, dynamic> json) {
    final versions = json['textbookVersions'];
    return StudentProfile(
      enrollmentYear: (json['enrollmentYear'] as num?)?.toInt(),
      textbookVersions: versions is Map
          ? versions.map((k, v) => MapEntry(k.toString(), v.toString()))
          : const {},
      lastSchoolYearPrompted: (json['lastSchoolYearPrompted'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'enrollmentYear': enrollmentYear,
        'textbookVersions': textbookVersions,
        'lastSchoolYearPrompted': lastSchoolYearPrompted,
      };

  static const String settingsKey = 'student_profile';

  static StudentProfile parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const StudentProfile();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return StudentProfile.fromJson(decoded);
      if (decoded is Map) {
        return StudentProfile.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)));
      }
    } catch (_) {}
    return const StudentProfile();
  }

  String encode() => jsonEncode(toJson());
}
