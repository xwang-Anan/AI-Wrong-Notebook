import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/analysis_stream_hub.dart';

void main() {
  setUp(() {
    for (final id in <String>['q1', 'q2']) {
      AnalysisStreamHub.clear(id);
    }
  });

  test('按题目 id 广播流式文本并保留最新值', () async {
    final events = <AnalysisStreamEvent>[];
    final subscription = AnalysisStreamHub.stream.listen(events.add);
    addTearDown(subscription.cancel);

    AnalysisStreamHub.partial('q1', '第一段');
    AnalysisStreamHub.partial('q2', '别的题');
    AnalysisStreamHub.partial('q1', '第一段第二段');

    expect(AnalysisStreamHub.latestFor('q1'), '第一段第二段');
    expect(AnalysisStreamHub.latestFor('q2'), '别的题');
    expect(events.length, 3);
    expect(events.first.questionId, 'q1');
    expect(events.last.text, '第一段第二段');
  });

  test('clear 清空指定题目且不发送空文本', () async {
    AnalysisStreamHub.partial('q1', '内容');
    AnalysisStreamHub.partial('q1', '');
    expect(AnalysisStreamHub.latestFor('q1'), '内容');
    AnalysisStreamHub.clear('q1');
    expect(AnalysisStreamHub.latestFor('q1'), isNull);
  });
}
