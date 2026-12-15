import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/app_root.dart';
import 'package:smart_wrong_notebook/src/app/database_error_screen.dart';
import 'package:smart_wrong_notebook/src/data/local/database_open_exception.dart';

void main() {
  testWidgets('数据库无法打开时进入错误页，不进入正常可写界面', (tester) async {
    var openAttempts = 0;
    await tester.pumpWidget(
      AppRoot(
        databaseOpener: () async {
          openAttempts++;
          throw const DatabaseOpenException('数据库文件损坏或存储不可用');
        },
        diagnosticsExporter: (_) async => '/tmp/diagnostics.txt',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('database-error-screen')), findsOneWidget);
    expect(find.text('数据库无法打开'), findsOneWidget);
    expect(find.textContaining('数据库文件损坏或存储不可用'), findsOneWidget);
    // 正常应用主导航与保存入口不应出现。
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('错题本'), findsNothing);
    expect(openAttempts, 1);

    await tester
        .tap(find.byKey(const ValueKey('database-retry-button')));
    await tester.pumpAndSettle();
    expect(openAttempts, 2);
    expect(find.byKey(const ValueKey('database-error-screen')), findsOneWidget);

    await tester.tap(
        find.byKey(const ValueKey('database-export-diagnostics-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('/tmp/diagnostics.txt'), findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey('database-restore-backup-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('从备份恢复'), findsWidgets);
  });

  test('诊断信息不包含原始异常内容（防止泄露 API Key / 题目内容）', () {
    final content = buildDatabaseDiagnostics(
      DatabaseOpenException(
        '数据库文件损坏或存储不可用',
        cause: StateError('sk-secret-key 学生题目原文'),
      ),
      DateTime.utc(2026, 12, 15),
    );
    expect(content, contains('数据库文件损坏或存储不可用'));
    expect(content, isNot(contains('sk-secret-key')));
    expect(content, isNot(contains('学生题目原文')));
  });
}
