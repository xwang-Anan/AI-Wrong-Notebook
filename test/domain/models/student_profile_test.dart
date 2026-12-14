import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';

void main() {
  group('StudentProfile 序列化', () {
    test('从 JSON 编码往返', () {
      const profile = StudentProfile(
        enrollmentYear: 2023,
        textbookVersions: {'math': '人教版', 'english': '外研版'},
        lastSchoolYearPrompted: 2025,
      );
      final decoded = StudentProfile.parse(profile.encode());
      expect(decoded.enrollmentYear, 2023);
      expect(decoded.textbookVersions, {'math': '人教版', 'english': '外研版'});
      expect(decoded.lastSchoolYearPrompted, 2025);
      expect(decoded.isConfigured, isTrue);
    });

    test('空/损坏输入回退为未配置', () {
      expect(StudentProfile.parse(null).isConfigured, isFalse);
      expect(StudentProfile.parse('').isConfigured, isFalse);
      expect(StudentProfile.parse('not json').isConfigured, isFalse);
      expect(StudentProfile.parse('{"enrollmentYear":"abc"}').isConfigured,
          isFalse);
    });

    test('copyWith 可以清除入学年份', () {
      const profile = StudentProfile(enrollmentYear: 2020);
      final cleared = profile.copyWith(clearEnrollmentYear: true);
      expect(cleared.enrollmentYear, isNull);
      expect(cleared.isConfigured, isFalse);
    });

    test('setTextbookVersion 移除空版本', () {
      const profile = StudentProfile(
        enrollmentYear: 2020,
        textbookVersions: {'math': '人教版'},
      );
      final removed = profile.copyWith(textbookVersions: {'math': '人教版'});
      expect(removed.textbookVersions, {'math': '人教版'});
      final next = profile.copyWith(textbookVersions: {});
      expect(next.textbookVersions, isEmpty);
    });
  });
}
