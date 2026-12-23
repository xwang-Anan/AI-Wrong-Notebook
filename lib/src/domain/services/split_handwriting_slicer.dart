import 'package:smart_wrong_notebook/src/domain/models/question_split_result.dart';

/// U5：把整页学生手写按子题编号切分。
///
/// 只接受能明确对应到子题的编号片段；无法确认归属时返回空字符串，
/// 让下游按 inferred 处理，禁止把整页手写继承给每个子题。
class SplitHandwritingSlicer {
  SplitHandwritingSlicer._();

  static final RegExp _lineMarker = RegExp(
    r'^\s*(?:\((\d{1,2})\)|（(\d{1,2})）|(\d{1,2})\s*[\.．、\)）:：]|([①-⑳]))',
  );

  static List<String> slice({
    required String handwriting,
    required List<QuestionSplitCandidate> candidates,
  }) {
    final trimmed = handwriting.trim();
    if (candidates.length <= 1) {
      return <String>[trimmed];
    }
    if (trimmed.isEmpty) {
      return List<String>.filled(candidates.length, '');
    }

    final chunksByOrder = <int, StringBuffer>{};
    var currentOrder = 0;
    var matchedMarker = false;
    for (final line in trimmed.split('\n')) {
      final match = _lineMarker.firstMatch(line);
      if (match != null) {
        final marker = _markerNumber(match);
        if (marker != null) {
          currentOrder = marker;
          matchedMarker = true;
          chunksByOrder.putIfAbsent(currentOrder, StringBuffer.new);
          final rest = line.substring(match.end).trim();
          if (rest.isNotEmpty) {
            chunksByOrder[currentOrder]!.writeln(rest);
          }
          continue;
        }
      }
      if (currentOrder > 0) {
        chunksByOrder[currentOrder]!.writeln(line.trim());
      }
    }

    if (!matchedMarker) {
      return List<String>.filled(candidates.length, '');
    }

    return candidates.map((candidate) {
      final buffer = chunksByOrder[candidate.order];
      return buffer?.toString().trim() ?? '';
    }).toList(growable: false);
  }

  static int? _markerNumber(RegExpMatch match) {
    for (var group = 1; group <= 3; group++) {
      final value = match.group(group);
      if (value != null) return int.tryParse(value);
    }
    final circled = match.group(4);
    if (circled == null || circled.isEmpty) return null;
    final code = circled.runes.first;
    if (code >= 0x2460 && code <= 0x2473) {
      return code - 0x2460 + 1;
    }
    return null;
  }
}
