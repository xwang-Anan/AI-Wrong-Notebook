/// 有限并发执行工具（6.7 多题拆分/解析使用）。
Future<List<T>> runLimitedConcurrency<T>(
  List<Future<T> Function()> tasks, {
  int maxConcurrency = 3,
}) async {
  if (tasks.isEmpty) return <T>[];
  final limit = maxConcurrency < 1 ? 1 : maxConcurrency;
  final results = List<T?>.filled(tasks.length, null);
  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      final index = nextIndex;
      if (index >= tasks.length) return;
      nextIndex++;
      results[index] = await tasks[index]();
    }
  }

  final workers = <Future<void>>[];
  final workerCount = limit < tasks.length ? limit : tasks.length;
  for (var i = 0; i < workerCount; i++) {
    workers.add(worker());
  }
  await Future.wait(workers);
  return results.cast<T>();
}
