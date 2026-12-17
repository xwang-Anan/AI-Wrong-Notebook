import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/ai_timing.dart';

void main() {
  tearDown(() {
    AiTiming.reset();
    AiTiming.logSink = null;
  });

  test('exportText joins recorded stages in order without extra data', () {
    AiTiming.reset();
    final logs = <String>[];
    AiTiming.logSink = logs.add;
    AiTiming.record('imageCompress', const Duration(milliseconds: 120));
    AiTiming.record('upload', const Duration(milliseconds: 250));

    expect(
      AiTiming.exportText(),
      '[AiTiming] imageCompress elapsedMs=120\n'
      '[AiTiming] upload elapsedMs=250',
    );
    expect(logs, <String>[
      '[AiTiming] imageCompress elapsedMs=120',
      '[AiTiming] upload elapsedMs=250',
    ]);
  });

  test('exportText keeps at most the latest 300 lines', () {
    for (var i = 0; i < 305; i++) {
      AiTiming.record('upload', Duration(milliseconds: i));
    }

    final lines = AiTiming.exportText().split('\n');
    expect(lines, hasLength(300));
    expect(lines.first, '[AiTiming] upload elapsedMs=5');
    expect(lines.last, '[AiTiming] upload elapsedMs=304');
  });

  test('negative elapsed is clamped to zero', () {
    AiTiming.record('upload', const Duration(milliseconds: -5));
    expect(AiTiming.exportText(), '[AiTiming] upload elapsedMs=0');
  });
}
