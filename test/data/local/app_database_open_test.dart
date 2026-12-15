import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/local/database_open_exception.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('aiwn_database_open_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('损坏的数据库文件抛出 DatabaseOpenException 且不回退内存库', () async {
    final file = File(p.join(tempDir.path, 'corrupt.db'));
    file.writeAsBytesSync(List<int>.generate(512, (i) => (i * 7) % 251));

    await expectLater(
      AppDatabase.openConnected(path: file.path),
      throwsA(isA<DatabaseOpenException>()),
    );

    // 再次尝试仍然失败，不能悄悄返回一个可写的内存数据库。
    await expectLater(
      AppDatabase.openConnected(path: file.path),
      throwsA(isA<DatabaseOpenException>()),
    );
  });

  test('数据库目录不可用时抛出 DatabaseOpenException，不创建内存数据库', () async {
    final blocked = File(p.join(tempDir.path, 'not_a_directory'));
    blocked.writeAsStringSync('x');
    final dbPath = p.join(blocked.path, 'smart_wrong_notebook.db');

    await expectLater(
      AppDatabase.openConnected(path: dbPath),
      throwsA(isA<DatabaseOpenException>()),
    );
    expect(File(dbPath).existsSync(), isFalse);
  });

  test('正常数据库文件可打开并持久化数据', () async {
    final dbPath = p.join(tempDir.path, 'ok.db');
    final db = await AppDatabase.openConnected(path: dbPath);
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion(
            key: const Value('open_test_key'),
            value: const Value('ok'),
            updatedAt: Value(DateTime.utc(2026, 12, 15)),
          ),
        );
    await db.close();

    final reopened = await AppDatabase.openConnected(path: dbPath);
    final row = await (reopened.select(reopened.settingsEntries)
          ..where((t) => t.key.equals('open_test_key')))
        .getSingleOrNull();
    expect(row?.value, 'ok');
    await reopened.close();
  });
}
