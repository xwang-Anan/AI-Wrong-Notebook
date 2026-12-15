import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 8.3：数据库迁移测试。
/// 用旧版本 schema 的 SQLite 文件（PRAGMA user_version 标记版本）打开当前代码，
/// 验证迁移后的结构、默认值与历史数据保留。
void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('aiwn_migration_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('v8 → v10：新表创建、旧题数据映射、标签拆行、新列默认值', () async {
    final file = File(p.join(tempDir.path, 'legacy_v8.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE question_records (
          id TEXT NOT NULL PRIMARY KEY,
          subject TEXT NOT NULL DEFAULT '',
          tags TEXT NOT NULL DEFAULT '',
          ai_tags TEXT NOT NULL DEFAULT '',
          custom_tags TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute('''
        INSERT INTO question_records (id, subject, tags, ai_tags, custom_tags)
        VALUES
          ('q1', '数学', '代数, 函数', '函数', ''),
          ('q2', '政治', '', '', ''),
          ('q3', '物理', '', '', ''),
          ('q4', '未知科目', '', '', ''),
          ('q5', 'math', '', '', ''),
          ('q6', '道德与法治', '', '', ''),
          ('q7', '思想政治', '', '', '')
      ''');
      raw.execute('''
        CREATE TABLE generated_exercises (
          id TEXT NOT NULL PRIMARY KEY,
          question_id TEXT NOT NULL,
          generation_mode TEXT NOT NULL DEFAULT 'practice',
          order_index INTEGER,
          difficulty TEXT NOT NULL,
          question TEXT NOT NULL,
          answer TEXT NOT NULL,
          explanation TEXT,
          options_json TEXT,
          user_answer TEXT,
          is_correct INTEGER,
          created_at INTEGER NOT NULL
        )
      ''');
      raw.execute('''
        INSERT INTO generated_exercises (id, question_id, difficulty, question, answer, created_at)
        VALUES ('ex1', 'q1', 'basic', '题干', '答案', 0)
      ''');
      raw.execute('PRAGMA user_version = 8');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    // 首次查询触发打开与迁移。
    final rows = await db
        .customSelect(
          'SELECT id, subject_id, short_id, seq_no, normalized_hash, '
          'normalized_length, deleted_at, source FROM question_records ORDER BY id',
        )
        .get();
    expect(db.schemaVersion, 12);

    final byId = {for (final r in rows) r.read<String>('id'): r};
    expect(byId['q1']!.read<String>('subject_id'), 'math');
    // 旧版本没有年级列，旧"政治"无法区分道德与法治/思想政治 → 进入待整理。
    expect(byId['q2']!.data['subject_id'], isNull);
    expect(byId['q3']!.read<String>('subject_id'), 'physics');
    expect(byId['q4']!.data['subject_id'], isNull);
    // 2.1/2.4：枚举名（math）与明确科目名的历史数据也要映射。
    expect(byId['q5']!.read<String>('subject_id'), 'math');
    expect(byId['q6']!.read<String>('subject_id'), 'morality');
    expect(byId['q7']!.read<String>('subject_id'), 'politics');
    for (final r in rows) {
      expect(r.read<String>('source'), 'capture');
      expect(r.read<int>('normalized_length'), 0);
      expect(r.data['short_id'], isNull);
      expect(r.data['deleted_at'], isNull);
    }

    // 标签：逗号口径拆行并去重。
    final tagNames = (await db
            .customSelect('SELECT name FROM tags ORDER BY name')
            .get())
        .map((r) => r.read<String>('name'))
        .toList();
    expect(tagNames, ['代数', '函数']);
    final q1Tags = await db
        .customSelect(
          'SELECT t.name FROM question_tags qt '
          'JOIN tags t ON t.id = qt.tag_id WHERE qt.question_id = ? '
          'ORDER BY t.name',
          variables: const [Variable<String>('q1')],
        )
        .get();
    expect(q1Tags.map((r) => r.read<String>('name')), ['代数', '函数']);

    // 旧题科目映射写入 subjects（自定义 is_seed=0）。
    final subjects = await db.select(db.subjects).get();
    expect(subjects.map((s) => s.id).toSet(),
        {'math', 'physics', 'morality', 'politics'});
    expect(subjects.every((s) => s.isSeed), isFalse);
    expect(subjects.firstWhere((s) => s.id == 'math').name, '数学');

    // 新表可用。
    expect(await db.select(db.knowledgePoints).get(), isEmpty);
    expect(await db.select(db.knowledgePrerequisites).get(), isEmpty);
    expect(await db.select(db.attempts).get(), isEmpty);
    expect(await db.select(db.papers).get(), isEmpty);
    expect(await db.select(db.seedQuestions).get(), isEmpty);
    expect(await db.select(db.taxonomyVersions).get(), isEmpty);

    // 旧表补充列可用且旧数据保留。
    final exercises = await db.select(db.generatedExercises).get();
    expect(exercises.single.id, 'ex1');
    expect(exercises.single.source, 'ai');
    expect(exercises.single.knowledgePointId, isNull);
    expect(exercises.single.qualityStatus, isNull);

    // 新 v10 列在两个旧表上都存在。
    final record = await db
        .customSelect(
          "SELECT subject_id, source FROM question_records WHERE id = 'q1'",
        )
        .getSingle();
    expect(record.read<String>('subject_id'), 'math');
    expect(record.read<String>('source'), 'capture');
  });

  test('v9 → v10：组卷蓝图与快照列补齐，已有卷数据保留', () async {
    final file = File(p.join(tempDir.path, 'legacy_v9.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE papers (
          id TEXT NOT NULL PRIMARY KEY,
          title TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT 'ai',
          status TEXT NOT NULL DEFAULT 'ready',
          note TEXT NOT NULL DEFAULT '',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
      raw.execute('''
        INSERT INTO papers (id, title, created_at, updated_at)
        VALUES ('p1', '旧试卷', 100, 200)
      ''');
      raw.execute('''
        CREATE TABLE paper_items (
          id TEXT NOT NULL PRIMARY KEY,
          paper_id TEXT NOT NULL,
          question_id TEXT,
          seed_question_id TEXT,
          sort_order INTEGER NOT NULL DEFAULT 0,
          section TEXT NOT NULL DEFAULT '',
          points REAL
        )
      ''');
      raw.execute('''
        INSERT INTO paper_items (id, paper_id, question_id, sort_order, section, points)
        VALUES ('pi1', 'p1', 'q1', 2, '选择题', 5)
      ''');
      raw.execute('PRAGMA user_version = 9');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    final papers = await db.select(db.papers).get();
    expect(papers.single.id, 'p1');
    expect(papers.single.title, '旧试卷');
    expect(papers.single.subjectId, '');
    expect(papers.single.blueprintJson, '{}');
    expect(papers.single.totalScore, isNull);
    expect(papers.single.durationMin, isNull);

    final items = await db.select(db.paperItems).get();
    expect(items.single.id, 'pi1');
    expect(items.single.sortOrder, 2);
    expect(items.single.section, '选择题');
    expect(items.single.points, 5);
    expect(items.single.source, 'original');
    expect(items.single.questionSnapshotJson, '{}');
    expect(items.single.answerSnapshot, '');
    expect(items.single.knowledgePointId, isNull);
    expect(items.single.unitId, isNull);
    expect(db.schemaVersion, 12);
  });
}
