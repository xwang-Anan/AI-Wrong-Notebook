import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';

void main() {
  group('SchoolCalendar 学年学期', () {
    test('9 月及以后学年起始年为当年，1-8 月为去年', () {
      expect(SchoolCalendar.schoolYearStartYear(DateTime(2026, 9, 1)), 2026);
      expect(SchoolCalendar.schoolYearStartYear(DateTime(2026, 12, 31)), 2026);
      expect(SchoolCalendar.schoolYearStartYear(DateTime(2027, 1, 15)), 2026);
      expect(SchoolCalendar.schoolYearStartYear(DateTime(2027, 8, 31)), 2026);
    });

    test('学年标签形如 2026-2027', () {
      expect(SchoolCalendar.schoolYearLabel(2026), '2026-2027');
    });

    test('学期：9 月至 1 月为上学期，2 月至 8 月为下学期', () {
      expect(SchoolCalendar.semesterFor(DateTime(2026, 9, 1)), '上学期');
      expect(SchoolCalendar.semesterFor(DateTime(2027, 1, 31)), '上学期');
      expect(SchoolCalendar.semesterFor(DateTime(2027, 2, 1)), '下学期');
      expect(SchoolCalendar.semesterFor(DateTime(2027, 8, 31)), '下学期');
    });

    test('按入学年份解析年级（小学→初中→高中）', () {
      // 2026-2027 学年入学 => 1 年级
      final g1 = SchoolCalendar.resolve(DateTime(2026, 10, 1), 2026);
      expect(g1.grade, 1);
      expect(g1.stage, SchoolStage.primary);
      expect(g1.schoolYear, '2026-2027');
      expect(g1.semester, '上学期');

      // 2017 年入学，2026-2027 学年 => 10 年级（高一）
      final g10 = SchoolCalendar.resolve(DateTime(2027, 3, 1), 2017);
      expect(g10.grade, 10);
      expect(g10.stage, SchoolStage.senior);
      expect(g10.semester, '下学期');

      // 2015 年入学 => 12 年级（高三）
      final g12 = SchoolCalendar.resolve(DateTime(2026, 11, 1), 2015);
      expect(g12.grade, 12);

      // 超出范围夹到 1..12
      final later = SchoolCalendar.resolve(DateTime(2026, 10, 1), 2000);
      expect(later.grade, 12);
    });

    test('学年提示只在 9 月且尚未提示时触发', () {
      expect(
        SchoolCalendar.shouldPromptSchoolYear(DateTime(2026, 9, 3), null),
        isTrue,
      );
      expect(
        SchoolCalendar.shouldPromptSchoolYear(DateTime(2026, 9, 3), 2026),
        isFalse,
      );
      expect(
        SchoolCalendar.shouldPromptSchoolYear(DateTime(2026, 10, 3), null),
        isFalse,
      );
    });

    test('promptLine 含学年/学期/学段/年级', () {
      final term = SchoolCalendar.resolve(DateTime(2026, 10, 1), 2021);
      final line = term.promptLine;
      expect(line, contains('2026-2027'));
      expect(line, contains('上学期'));
      expect(line, contains('小学'));
      expect(line, contains('6年级'));
    });
  });
}

