import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/import_task_service.dart';

void main() {
  late AppDatabase db;
  late ImportTaskService service;
  var now = DateTime(2026, 2, 20, 10);

  setUp(() async {
    db = AppDatabase.memory();
    now = DateTime(2026, 2, 20, 10);
    service = ImportTaskService(db, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  test('同一 clientRequestId 幂等返回同一条任务，默认 review 模式', () async {
    final first = await service.enqueue(clientRequestId: 'req-1', inputJson: '{"a":1}');
    final second = await service.enqueue(clientRequestId: 'req-1', inputJson: '{"a":1}');
    final other = await service.enqueue(clientRequestId: 'req-2');
    expect(second.id, first.id);
    expect(second.status, ImportTaskService.statusAnalyzing);
    expect(second.mode, ImportTaskService.modeReview);
    expect(other.id, isNot(first.id));
    expect(other.mode, ImportTaskService.modeReview);
    final all = await db.select(db.importTasks).get();
    expect(all.length, 2);
  });

  test('auto 模式仅作为任务记录，不改变幂等与状态流转', () async {
    final task = await service.enqueue(
      clientRequestId: 'req-auto',
      mode: ImportTaskMode.auto,
    );
    expect(task.mode, ImportTaskService.modeAuto);
    expect(ImportTaskMode.parse(task.mode), ImportTaskMode.auto);
    expect(ImportTaskMode.parse('unknown'), ImportTaskMode.review);
  });

  test('领取任务按入队顺序，累计尝试次数与心跳', () async {
    final a = await service.enqueue(clientRequestId: 'req-a');
    now = now.add(const Duration(minutes: 1));
    final b = await service.enqueue(clientRequestId: 'req-b');

    final claimed1 = await service.claimNext();
    expect(claimed1!.id, a.id);
    expect(claimed1.status, ImportTaskService.statusAnalyzing);
    expect(claimed1.attempts, 1);
    expect(claimed1.heartbeatAt, now);

    // a 进入 review 后，下一次领取才会轮到 b。
    await service.saveDraft(a.id, '{"draft":true}');
    final claimed2 = await service.claimNext();
    expect(claimed2!.id, b.id);
    expect(claimed2.attempts, 1);
  });

  test('完整状态流转：analyzing → review → saving → saved，保存草稿与标记已读', () async {
    final task = await service.enqueue(clientRequestId: 'req-flow');
    await service.claimNext();
    now = now.add(const Duration(seconds: 30));
    await service.saveDraft(task.id, '{"questions":[1]}');

    final review = await service.byId(task.id);
    expect(review!.status, ImportTaskService.statusReview);
    expect(review.draftJson, '{"questions":[1]}');
    expect(review.heartbeatAt, now);
    expect(await service.listReviewQueue(), hasLength(1));

    await service.beginSaving(task.id);
    final saving = await service.byId(task.id);
    expect(saving!.status, ImportTaskService.statusSaving);

    await service.complete(task.id);
    final done = await service.byId(task.id);
    expect(done!.status, ImportTaskService.statusSaved);
    expect(done.finishedAt, now);
    expect(done.draftJson, '{"questions":[1]}');
    expect(await service.listReviewQueue(), isEmpty);

    await service.markRead(task.id);
    final read = await service.byId(task.id);
    expect(read!.readAt, now);
  });

  test('失败记录 errorCode，重试回到 analyzing 且清空 finishedAt', () async {
    final task = await service.enqueue(clientRequestId: 'req-fail');
    await service.claimNext();
    await service.fail(task.id, errorCode: 'ai_failed');
    final failed = await service.byId(task.id);
    expect(failed!.status, ImportTaskService.statusFailed);
    expect(failed.errorCode, 'ai_failed');
    expect(failed.finishedAt, isNotNull);

    now = now.add(const Duration(minutes: 5));
    await service.retry(task.id);
    final retried = await service.byId(task.id);
    expect(retried!.status, ImportTaskService.statusAnalyzing);
    expect(retried.errorCode, isNull);
    expect(retried.finishedAt, isNull);
    expect(retried.attempts, 1);

    final claimed = await service.claimNext();
    expect(claimed!.attempts, 2);
  });

  test('保存阶段失败只重试落库，不重新调用 AI', () async {
    final task = await service.enqueue(clientRequestId: 'req-save');
    await service.claimNext();
    await service.saveDraft(task.id, '{"records":[{"id":"q1"}]}');
    await service.beginSaving(task.id);
    await service.fail(task.id, errorCode: 'save_db_error');

    now = now.add(const Duration(minutes: 1));
    await service.retry(task.id);
    final retried = await service.byId(task.id);
    expect(retried!.status, ImportTaskService.statusSaving);
    expect(retried.errorCode, isNull);
    expect(retried.draftJson, '{"records":[{"id":"q1"}]}');
    expect(retried.attempts, 1);

    // 无草稿的保存失败不能走仅落库重试。
    final noDraft = await service.enqueue(clientRequestId: 'req-save-nodraft');
    await service.fail(noDraft.id, errorCode: 'save_db_error');
    expect(await service.retrySave(noDraft.id), isFalse);
    await service.retry(noDraft.id);
    expect((await service.byId(noDraft.id))!.status,
        ImportTaskService.statusAnalyzing);
  });

  test('retrySave 将失败草稿任务置为 saving', () async {
    final task = await service.enqueue(clientRequestId: 'req-retry-save');
    await service.saveDraft(task.id, '{"q":1}');
    await service.fail(task.id, errorCode: 'save_io');
    expect(await service.retrySave(task.id), isTrue);
    final row = await service.byId(task.id);
    expect(row!.status, ImportTaskService.statusSaving);
    expect(row.errorCode, isNull);
    expect(row.finishedAt, isNull);
  });

  test('resetStale 刷新长时间无心跳的 analyzing 任务心跳', () async {
    final old = await service.enqueue(clientRequestId: 'req-old');
    await service.claimNext();
    // 模拟 old 领取后长期无心跳；fresh 为最近领取的任务。
    now = now.add(const Duration(minutes: 2));
    final fresh = await service.enqueue(clientRequestId: 'req-fresh');
    await (db.update(db.importTasks)..where((t) => t.id.equals(fresh.id))).write(
      ImportTasksCompanion(
        attempts: const Value(1),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    final freshHeartbeat = (await service.byId(fresh.id))!.heartbeatAt;

    now = now.add(const Duration(minutes: 19));
    final reset = await service.resetStale(20);
    expect(reset, 1);
    final oldRow = await service.byId(old.id);
    final freshRow = await service.byId(fresh.id);
    expect(oldRow!.heartbeatAt, now);
    expect(oldRow.status, ImportTaskService.statusAnalyzing);
    expect(freshRow!.heartbeatAt, freshHeartbeat);
  });
}
