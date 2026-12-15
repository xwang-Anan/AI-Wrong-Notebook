import 'dart:async';

/// 6.7：解析流式文本的内存广播。
///
/// 后台队列模式下解析在 AppAnalysisJobRunner 内执行，无法把
/// `onPartialAnalysis` 直接传回前台加载页。这里按题目 id 广播增量文本，
/// 只保存在内存（不落库），加载页订阅后按墨水屏节流刷新。
class AnalysisStreamEvent {
  const AnalysisStreamEvent({
    required this.questionId,
    required this.text,
  });

  final String questionId;
  final String text;
}

class AnalysisStreamHub {
  AnalysisStreamHub._();

  static final StreamController<AnalysisStreamEvent> _controller =
      StreamController<AnalysisStreamEvent>.broadcast(sync: true);
  static final Map<String, String> _latest = <String, String>{};

  static Stream<AnalysisStreamEvent> get stream => _controller.stream;

  static String? latestFor(String questionId) => _latest[questionId];

  static void partial(String questionId, String text) {
    if (questionId.isEmpty || text.isEmpty) return;
    _latest[questionId] = text;
    _controller.add(AnalysisStreamEvent(questionId: questionId, text: text));
  }

  static void clear(String questionId) {
    _latest.remove(questionId);
  }
}
