import 'package:meta/meta.dart';

/// 阶段 F7：语文错字/错词记录。errorType 必须属于固定枚举值。
@immutable
class WrongWordRecord {
  const WrongWordRecord({
    required this.word,
    required this.errorType,
  });

  final String word;
  final String errorType;

  static const String similarShape = '形近';
  static const String homophone = '同音';
  static const String stroke = '笔画';
  static const String missingStroke = '漏写';
  static const String extraStroke = '多写';
  static const List<String> errorTypes = [
    similarShape,
    homophone,
    stroke,
    missingStroke,
    extraStroke,
  ];

  static bool isValidErrorType(String value) => errorTypes.contains(value);

  static const Map<String, String> _legacyErrorTypes = {
    '错别字': similarShape,
    '形近字': similarShape,
    '同音字': homophone,
    '多音字': homophone,
    '用词错误': homophone,
    '笔画错误': stroke,
    '漏写字': missingStroke,
    '多写字': extraStroke,
  };

  factory WrongWordRecord.fromJson(Map<String, dynamic> json) {
    final rawType =
        (json['errorType'] ?? json['type'] ?? similarShape).toString().trim();
    return WrongWordRecord(
      word: (json['word'] ?? json['text'] ?? '').toString().trim(),
      errorType: isValidErrorType(rawType)
          ? rawType
          : _legacyErrorTypes[rawType] ?? similarShape,
    );
  }

  Map<String, dynamic> toJson() => {
        'word': word,
        'errorType': errorType,
      };

  static List<WrongWordRecord> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    final result = <WrongWordRecord>[];
    final seen = <String>{};
    for (final item in raw) {
      final WrongWordRecord? record;
      if (item is Map) {
        record = WrongWordRecord.fromJson(Map<String, dynamic>.from(item));
      } else if (item is String) {
        record = WrongWordRecord(word: item.trim(), errorType: similarShape);
      } else {
        record = null;
      }
      if (record == null || record.word.isEmpty) continue;
      if (seen.add('${record.word}|${record.errorType}')) {
        result.add(record);
      }
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is WrongWordRecord &&
      other.word == word &&
      other.errorType == errorType;

  @override
  int get hashCode => Object.hash(word, errorType);

  @override
  String toString() => 'WrongWordRecord($word, $errorType)';
}

/// 按字/词聚合后的错字统计。
@immutable
class WrongWordStatistic {
  const WrongWordStatistic({
    required this.word,
    required this.count,
    required this.errorTypes,
  });

  final String word;
  final int count;
  final List<String> errorTypes;
}
