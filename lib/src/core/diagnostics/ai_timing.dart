import 'dart:async';

import 'package:flutter/foundation.dart';

/// 拍题→解析链路的分段耗时记录（6.7）。
///
/// 只记录阶段名与毫秒数，绝不携带题面正文、图片路径、API Key 或学生数据。
class AiTiming {
  AiTiming._();

  static const List<String> stages = <String>[
    'imageCompress',
    'upload',
    'firstToken',
    'extractDone',
    'analysisDone',
    'classificationDone',
  ];

  static void Function(String line)? logSink;
  static final List<String> _recent = <String>[];

  static List<String> get recent => List<String>.unmodifiable(_recent);

  static void reset() => _recent.clear();

  /// 供真机证据采集导出：只包含阶段名与毫秒数，可一次复制整组题目的记录。
  static String exportText() => _recent.join('\n');

  static void record(String stage, Duration elapsed) {
    final ms = elapsed.inMilliseconds < 0 ? 0 : elapsed.inMilliseconds;
    final line = '[AiTiming] $stage elapsedMs=$ms';
    _recent.add(line);
    if (_recent.length > 300) {
      _recent.removeAt(0);
    }
    final sink = logSink;
    if (sink != null) {
      sink(line);
    } else {
      debugPrint(line);
    }
  }

  static Future<T> measure<T>(String stage, Future<T> Function() action) async {
    final stopwatch = Stopwatch()..start();
    try {
      return await action();
    } finally {
      stopwatch.stop();
      record(stage, stopwatch.elapsed);
    }
  }

  static void recordSince(String stage, Stopwatch stopwatch) {
    stopwatch.stop();
    record(stage, stopwatch.elapsed);
  }
}
