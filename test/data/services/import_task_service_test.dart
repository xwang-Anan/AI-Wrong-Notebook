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

  test('并发 enqueue 相同 clientRequestId 只创建一条任务', () async {
    final results = await Future.wait(<Future<ImportTaskRow>>[
      service.enqueue(clientRequestId: 'req-concurrent'),
      service.enqueue(clientRequestId: 'req-concurrent'),
      service.enqueue(clientRequestId: 'req-concurrent'),
    ]);
    final ids = results.map((r) => r.id).toSet();
    expect(ids.length, 1);
    final all = await db.select(db.importTasks).get();
    expect(all.length, 1);
  });

  test('数据库唯一约束兜底：直接写入重复 clientRequestId 被拒绝', () async {
    final first = await service.enqueue(clientRequestId: 'req-unique');
    await expectLater(
      db.into(db.importTasks).insert(
            ImportTasksCompanion.insert(
              id: 'duplicate',
              clientRequestId: first.clientRequestId,
              createdAt: now,
              updatedAt: now,
            ),
          ),
      throwsA(anything),
    );
    final all = await db
        .select(db.importTasks)
        .get();
    expect(all.where((t) => t.clientRequestId == 'req-unique').length, 1);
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
    expect(claimed1.status, ImportTaskService.statusClaimed);
    expect(claimed1.attempts, 1);
    expect(claimed1.heartbeatAt, now);

    // a 已被领取（claimed），下一次领取直接轮到 b，同一任务不会被重复领取。
    final claimed2 = await service.claimNext();
    expect(claimed2!.id, b.id);
    expect(claimed2.attempts, 1);
  });

  test('并发 claimNext 不会领取同一任务', () async {
    final a = await service.enqueue(clientRequestId: 'req-c-a');
    final b = await service.enqueue(clientRequestId: 'req-c-b');
    final claimed =
        await Future.wait(<Future<ImportTaskRow?>>[service.claimNext(), service.claimNext()]);
    final ids = claimed.whereType<ImportTaskRow>().map((r) => r.id).toList();
    expect(ids.toSet(), <String>{a.id, b.id});
    expect(await service.claimNext(), isNull);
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

  test('resetStale 将陈旧 analyzing/claimed 任务明确标为失败并可重试', () async {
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
    expect(oldRow!.heartbeatAt, isNot(now));
    expect(oldRow.status, ImportTaskService.statusFailed);
    expect(oldRow.errorCode, 'analyze_stale');
    expect(freshRow!.heartbeatAt, freshHeartbeat);
    expect(freshRow.status, ImportTaskService.statusAnalyzing);

    await service.retry(old.id);
    expect((await service.byId(old.id))!.status, ImportTaskService.statusAnalyzing);
  });

  test('resetStale 将陈旧 saving 任务按草稿情况标为可重试失败', () async {
    final withDraft = await service.enqueue(clientRequestId: 'req-stale-save');
    await service.saveDraft(withDraft.id, '{"q":1}');
    await service.beginSaving(withDraft.id);
    final withoutDraft = await service.enqueue(clientRequestId: 'req-stale-save2');
    await (db.update(db.importTasks)
          ..where((t) => t.id.equals(withoutDraft.id)))
        .write(const ImportTasksCompanion(status: Value(ImportTaskService.statusSaving)));

    now = now.add(const Duration(minutes: 30));
    final reset = await service.resetStale(20);
    expect(reset, 2);
    expect((await service.byId(withDraft.id))!.errorCode, 'save_stale');
    expect((await service.byId(withoutDraft.id))!.errorCode, 'save_missing_draft');
    expect(await service.retrySave(withDraft.id), isTrue);
    expect((await service.byId(withDraft.id))!.status, ImportTaskService.statusSaving);
    expect(await service.retrySave(withoutDraft.id), isFalse);
    await service.retry(withoutDraft.id);
    expect((await service.byId(withoutDraft.id))!.status,
        ImportTaskService.statusAnalyzing);
  });

  test('非法状态迁移被明确拒绝，saved 任务不能重试回 analyzing', () async {
    final task = await service.enqueue(clientRequestId: 'req-guard');
    await expectLater(
      service.beginSaving(task.id),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      service.complete(task.id),
      throwsA(isA<StateError>()),
    );
    await service.saveDraft(task.id, '{"q":1}');
    await expectLater(
      service.saveDraft(task.id, '{"q":2}'),
      throwsA(isA<StateError>()),
    );
    await service.beginSaving(task.id);
    await service.complete(task.id);
    await expectLater(
      service.retry(task.id),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      service.fail(task.id, errorCode: 'x'),
      throwsA(isA<StateError>()),
    );
    expect((await service.byId(task.id))!.status, ImportTaskService.statusSaved);
    expect(await service.retrySave(task.id), isFalse);
  });
}
