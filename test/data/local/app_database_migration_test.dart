import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 8.3：数据库迁移测试。
/// 用旧版本 schema 的 SQLite 文件（PRAGMA user_version 标记版本）打开当前代码，
/// 验证迁移后的结构、默认值与历史数据保留。
Future<Set<String>> _columns(AppDatabase db, String table) async {
  final rows = await db.customSelect("PRAGMA table_info('$table')").get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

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
    expect(db.schemaVersion, 21);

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
    final tagNames =
        (await db.customSelect('SELECT name FROM tags ORDER BY name').get())
            .map((r) => r.read<String>('name'))
            .toList();
    expect(tagNames, ['代数', '函数']);
    final q1Tags = await db.customSelect(
      'SELECT t.name FROM question_tags qt '
      'JOIN tags t ON t.id = qt.tag_id WHERE qt.question_id = ? '
      'ORDER BY t.name',
      variables: const [Variable<String>('q1')],
    ).get();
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

  test('v10 → v12：v11/v12 列累进补齐，已有数据保留', () async {
    final file = File(p.join(tempDir.path, 'legacy_v10.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE papers (
          id TEXT NOT NULL PRIMARY KEY,
          title TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT 'ai',
          status TEXT NOT NULL DEFAULT 'ready',
          note TEXT NOT NULL DEFAULT '',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          subject_id TEXT NOT NULL DEFAULT '',
          blueprint_json TEXT NOT NULL DEFAULT '{}',
          total_score REAL,
          duration_min INTEGER
        )
      ''');
      raw.execute('''
        INSERT INTO papers (id, title, created_at, updated_at)
        VALUES ('p1', 'v10 试卷', 100, 200)
      ''');
      raw.execute('''
        CREATE TABLE paper_items (
          id TEXT NOT NULL PRIMARY KEY,
          paper_id TEXT NOT NULL,
          question_id TEXT,
          seed_question_id TEXT,
          sort_order INTEGER NOT NULL DEFAULT 0,
          section TEXT NOT NULL DEFAULT '',
          points REAL,
          source TEXT NOT NULL DEFAULT 'original',
          question_snapshot_json TEXT NOT NULL DEFAULT '{}',
          answer_snapshot TEXT NOT NULL DEFAULT '',
          knowledge_point_id TEXT,
          unit_id TEXT
        )
      ''');
      raw.execute('''
        INSERT INTO paper_items (id, paper_id, question_id, sort_order, section, points)
        VALUES ('pi1', 'p1', 'q1', 2, '选择题', 5)
      ''');
      raw.execute('''
        CREATE TABLE attempts (
          id TEXT NOT NULL PRIMARY KEY,
          question_id TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute("INSERT INTO attempts (id, question_id) VALUES ('a1', 'q1')");
      raw.execute('''
        CREATE TABLE paper_attempts (
          id TEXT NOT NULL PRIMARY KEY,
          paper_id TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute(
          "INSERT INTO paper_attempts (id, paper_id) VALUES ('pa1', 'p1')");
      raw.execute('''
        CREATE TABLE question_records (
          id TEXT NOT NULL PRIMARY KEY,
          subject TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute(
          "INSERT INTO question_records (id, subject) VALUES ('q1', '数学')");
      raw.execute('PRAGMA user_version = 10');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    final attempts = await db
        .customSelect('SELECT id, points, score_rate FROM attempts')
        .get();
    expect(attempts.single.data['id'], 'a1');
    expect(attempts.single.data['points'], isNull);
    expect(attempts.single.data['score_rate'], isNull);
    final paperAttempts = await db
        .customSelect(
            'SELECT id, answers_json, current_index, last_activity_at FROM paper_attempts')
        .get();
    expect(paperAttempts.single.data['id'], 'pa1');
    expect(paperAttempts.single.data['answers_json'], '{}');
    expect(paperAttempts.single.data['current_index'], 0);
    expect(paperAttempts.single.data['last_activity_at'], isNull);
    final questions = await db
        .customSelect('SELECT id, display_image_path FROM question_records')
        .get();
    expect(questions.single.data['id'], 'q1');
    expect(questions.single.data['display_image_path'], isNull);

    expect(await _columns(db, 'attempts'),
        containsAll(<String>{'points', 'score_rate'}));
    expect(
        await _columns(db, 'paper_attempts'),
        containsAll(<String>{
          'answers_json',
          'current_index',
          'last_activity_at',
        }));
    expect(
        await _columns(db, 'question_records'), contains('display_image_path'));

    // v10 已有数据与 v10 列不应被后续迁移破坏。
    final papers = await db.select(db.papers).get();
    expect(papers.single.id, 'p1');
    expect(papers.single.subjectId, '');
    final items = await db.select(db.paperItems).get();
    expect(items.single.id, 'pi1');
    expect(items.single.sortOrder, 2);
    expect(db.schemaVersion, 21);
  });

  test('v9 → v12：组卷、作答、展示图列累进补齐，已有数据保留', () async {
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
      raw.execute('''
        CREATE TABLE attempts (
          id TEXT NOT NULL PRIMARY KEY,
          question_id TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute("INSERT INTO attempts (id, question_id) VALUES ('a1', 'q1')");
      raw.execute('''
        CREATE TABLE paper_attempts (
          id TEXT NOT NULL PRIMARY KEY,
          paper_id TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute(
          "INSERT INTO paper_attempts (id, paper_id) VALUES ('pa1', 'p1')");
      raw.execute('''
        CREATE TABLE question_records (
          id TEXT NOT NULL PRIMARY KEY,
          subject TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute(
          "INSERT INTO question_records (id, subject) VALUES ('q1', '数学')");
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

    expect(
        await _columns(db, 'papers'),
        containsAll(<String>{
          'subject_id',
          'blueprint_json',
          'total_score',
          'duration_min',
        }));
    expect(
        await _columns(db, 'paper_items'),
        containsAll(<String>{
          'source',
          'question_snapshot_json',
          'answer_snapshot',
          'knowledge_point_id',
          'unit_id',
        }));
    expect(await _columns(db, 'attempts'),
        containsAll(<String>{'points', 'score_rate'}));
    expect(
        await _columns(db, 'paper_attempts'),
        containsAll(<String>{
          'answers_json',
          'current_index',
          'last_activity_at',
        }));
    expect(
        await _columns(db, 'question_records'), contains('display_image_path'));
    final attempt = await db
        .customSelect('SELECT id, points, score_rate FROM attempts')
        .getSingle();
    expect(attempt.data['id'], 'a1');
    expect(attempt.data['points'], isNull);
    expect(attempt.data['score_rate'], isNull);
    final paperAttempt = await db
        .customSelect(
            'SELECT id, answers_json, current_index, last_activity_at FROM paper_attempts')
        .getSingle();
    expect(paperAttempt.data['id'], 'pa1');
    expect(paperAttempt.data['answers_json'], '{}');
    expect(paperAttempt.data['current_index'], 0);
    expect(paperAttempt.data['last_activity_at'], isNull);
    final question = await db
        .customSelect('SELECT id, display_image_path FROM question_records')
        .getSingle();
    expect(question.data['id'], 'q1');
    expect(question.data['display_image_path'], isNull);
    expect(db.schemaVersion, 21);
  });

  test('v12 → v13：import_tasks 按 client_request_id 去重并建立唯一索引', () async {
    final file = File(p.join(tempDir.path, 'legacy_v12.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE import_tasks (
          id TEXT NOT NULL PRIMARY KEY,
          client_request_id TEXT NOT NULL
        )
      ''');
      raw.execute('''
        INSERT INTO import_tasks (id, client_request_id) VALUES
          ('t1', 'req-1'),
          ('t2', 'req-1'),
          ('t3', 'req-2')
      ''');
      raw.execute('PRAGMA user_version = 12');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    final rows = await db
        .customSelect(
            'SELECT id, client_request_id FROM import_tasks ORDER BY id')
        .get();
    expect(rows.map((r) => r.read<String>('id')).toList(), ['t1', 't3']);
    expect(db.schemaVersion, 21);
    final indexes =
        await db.customSelect("PRAGMA index_list('import_tasks')").get();
    final uniqueIndexes = indexes
        .where((row) => row.read<int>('unique') == 1)
        .map((row) => row.read<String>('name'))
        .toList();
    expect(uniqueIndexes, contains('import_tasks_client_request_id_unique'));
    await expectLater(
      db.customStatement(
          "INSERT INTO import_tasks (id, client_request_id) VALUES ('t4', 'req-1')"),
      throwsA(anything),
    );
  });

  test('v13 → v14：新增规范化、合并日志与错字表', () async {
    final file = File(p.join(tempDir.path, 'legacy_v13.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE settings_entries (
          key TEXT NOT NULL PRIMARY KEY,
          value TEXT NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
      raw.execute(
          "INSERT INTO settings_entries (key, value, updated_at) VALUES ('seed_version', '1.0.0', 0)");
      raw.execute('PRAGMA user_version = 13');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    final tables = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        .get();
    final names = tables.map((r) => r.read<String>('name')).toSet();
    expect(db.schemaVersion, 21);
    expect(
      names,
      containsAll(<String>[
        'knowledge_point_normalizations',
        'taxonomy_merge_logs',
        'wrong_words',
      ]),
    );
    final seed = await db
        .customSelect(
            "SELECT value FROM settings_entries WHERE key = 'seed_version'")
        .getSingle();
    expect(seed.read<String>('value'), '1.0.0');
  });

  test('v14 → v15：先修边新增 source，旧数据默认属于 seed', () async {
    final file = File(p.join(tempDir.path, 'legacy_v14.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE knowledge_prerequisites (
          knowledge_point_id TEXT NOT NULL,
          prerequisite_id TEXT NOT NULL,
          strength TEXT NOT NULL DEFAULT 'hard',
          reason TEXT NOT NULL DEFAULT '',
          taxonomy_version TEXT NOT NULL DEFAULT '',
          depth INTEGER NOT NULL DEFAULT 1,
          PRIMARY KEY (knowledge_point_id, prerequisite_id)
        )
      ''');
      raw.execute('''
        INSERT INTO knowledge_prerequisites
          (knowledge_point_id, prerequisite_id, strength, reason, taxonomy_version, depth)
        VALUES ('kp-child', 'kp-base', 'hard', '旧版先修边', 'seed-1', 1)
      ''');
      raw.execute('PRAGMA user_version = 14');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(db.schemaVersion, 21);
    final columns = await db
        .customSelect("PRAGMA table_info('knowledge_prerequisites')")
        .get();
    expect(
      columns.map((r) => r.read<String>('name')),
      contains('source'),
    );
    final rows = await db
        .customSelect(
            'SELECT knowledge_point_id, prerequisite_id, reason, source '
            'FROM knowledge_prerequisites')
        .get();
    expect(rows, hasLength(1));
    expect(rows.single.read<String>('knowledge_point_id'), 'kp-child');
    expect(rows.single.read<String>('prerequisite_id'), 'kp-base');
    expect(rows.single.read<String>('reason'), '旧版先修边');
    expect(rows.single.read<String>('source'), 'seed');
  });

  test('v15 → v16：错因关联标记补列，旧关联默认与错因相关', () async {
    final file = File(p.join(tempDir.path, 'legacy_v15.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE question_knowledge_points (
          question_id TEXT NOT NULL,
          knowledge_point_id TEXT NOT NULL,
          role TEXT NOT NULL DEFAULT 'primary',
          created_at INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (question_id, knowledge_point_id)
        )
      ''');
      raw.execute('''
        INSERT INTO question_knowledge_points
          (question_id, knowledge_point_id, role)
        VALUES ('q-old', 'kp-old', 'primary')
      ''');
      raw.execute('PRAGMA user_version = 15');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(db.schemaVersion, 21);
    expect(
      await _columns(db, 'question_knowledge_points'),
      contains('mistake_related'),
    );
    final rows = await db
        .customSelect(
            'SELECT question_id, knowledge_point_id, role, mistake_related '
            'FROM question_knowledge_points')
        .get();
    expect(rows, hasLength(1));
    expect(rows.single.read<String>('question_id'), 'q-old');
    expect(rows.single.read<String>('knowledge_point_id'), 'kp-old');
    expect(rows.single.read<String>('role'), 'primary');
    expect(rows.single.read<int>('mistake_related'), 1);
  });

  test('user_version 已是 15 但缺少 display_image_path 时，打开连接会自动补齐', () async {
    final file = File(p.join(tempDir.path, 'missing_display_column.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE question_records (
          id TEXT NOT NULL PRIMARY KEY,
          subject TEXT NOT NULL DEFAULT ''
        )
      ''');
      raw.execute('''
        INSERT INTO question_records (id, subject) VALUES ('q1', '数学')
      ''');
      raw.execute('''
        CREATE TABLE knowledge_prerequisites (
          knowledge_point_id TEXT NOT NULL,
          prerequisite_id TEXT NOT NULL,
          strength TEXT NOT NULL DEFAULT 'hard',
          reason TEXT NOT NULL DEFAULT '',
          taxonomy_version TEXT NOT NULL DEFAULT '',
          depth INTEGER NOT NULL DEFAULT 1,
          PRIMARY KEY (knowledge_point_id, prerequisite_id)
        )
      ''');
      raw.execute('''
        CREATE TABLE question_knowledge_points (
          question_id TEXT NOT NULL,
          knowledge_point_id TEXT NOT NULL,
          role TEXT NOT NULL DEFAULT 'primary',
          PRIMARY KEY (question_id, knowledge_point_id)
        )
      ''');
      raw.execute('PRAGMA user_version = 15');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    final rows = await db
        .customSelect('SELECT id, display_image_path FROM question_records')
        .get();
    expect(rows.single.read<String>('id'), 'q1');
    expect(rows.single.data['display_image_path'], isNull);
    expect(
      await _columns(db, 'question_records'),
      contains('display_image_path'),
    );
    expect(
      await _columns(db, 'knowledge_prerequisites'),
      contains('source'),
    );
    expect(
      await _columns(db, 'question_knowledge_points'),
      contains('mistake_related'),
    );
  });

  test('v18 → v19：掌握度补 mastered_at/reopened_at 并按旧数据回填掌握时间', () async {
    final file = File(p.join(tempDir.path, 'legacy_v18.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE knowledge_mastery (
          knowledge_point_id TEXT NOT NULL PRIMARY KEY,
          score REAL NOT NULL DEFAULT 0,
          evidence_count INTEGER NOT NULL DEFAULT 0,
          cause TEXT NOT NULL DEFAULT '',
          source TEXT NOT NULL DEFAULT 'auto',
          evaluated_at INTEGER NOT NULL
        )
      ''');
      raw.execute('''
        INSERT INTO knowledge_mastery
          (knowledge_point_id, score, evidence_count, cause, source, evaluated_at)
        VALUES
          ('kp-mastered', 0.9, 2, '', 'auto', 1700000000),
          ('kp-weak', 0.5, 1, '', 'auto', 1700000000)
      ''');
      raw.execute('PRAGMA user_version = 18');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(db.schemaVersion, 21);
    final columns = await _columns(db, 'knowledge_mastery');
    expect(columns, contains('mastered_at'));
    expect(columns, contains('reopened_at'));
    final rows = await db
        .customSelect(
          'SELECT knowledge_point_id, score, evidence_count, mastered_at '
          'FROM knowledge_mastery ORDER BY knowledge_point_id',
        )
        .get();
    expect(rows, hasLength(2));
    expect(rows[0].read<String>('knowledge_point_id'), 'kp-mastered');
    expect(rows[0].read<double>('score'), 0.9);
    expect(rows[0].data['mastered_at'], isNotNull);
    expect(rows[1].data['mastered_at'], isNull);
  });

  test('v19 → v20：对象数组选项迁移为字符串数组且保留原始数据', () async {
    final file = File(p.join(tempDir.path, 'legacy_v19.db'));
    final executor = NativeDatabase(file, setup: (raw) {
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
        INSERT INTO generated_exercises
          (id, question_id, difficulty, question, answer, options_json, created_at)
        VALUES
          ('redo', 'q1', 'standard', '变式题', 'A',
           '[{"key":"A","text":"3"},{"key":"B","text":"4"}]', 0),
          ('legacy', 'q1', 'standard', '旧题', 'B',
           '["A. 1","B. 2"]', 0)
      ''');
      raw.execute('PRAGMA user_version = 19');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(db.schemaVersion, 21);
    final rows = await db
        .customSelect(
          'SELECT id, question, answer, options_json FROM generated_exercises '
          'ORDER BY id',
        )
        .get();
    expect(rows, hasLength(2));
    final redo = rows.firstWhere((r) => r.read<String>('id') == 'redo');
    expect(redo.read<String>('options_json'), '["A. 3","B. 4"]');
    expect(redo.read<String>('question'), '变式题');
    expect(redo.read<String>('answer'), 'A');
    final legacy = rows.firstWhere((r) => r.read<String>('id') == 'legacy');
    expect(legacy.read<String>('options_json'), '["A. 1","B. 2"]');
  });

  test('v20 → v21：创建 ai_usage_logs 表且保留旧数据', () async {
    final file = File(p.join(tempDir.path, 'legacy_v20.db'));
    final executor = NativeDatabase(file, setup: (raw) {
      raw.execute(
          'CREATE TABLE legacy_marker (id INTEGER PRIMARY KEY, note TEXT)');
      raw.execute("INSERT INTO legacy_marker (id, note) VALUES (1, 'kept')");
      raw.execute('PRAGMA user_version = 20');
    });

    final db = AppDatabase.forTesting(executor);
    addTearDown(db.close);

    expect(db.schemaVersion, 21);
    final columns = await _columns(db, 'ai_usage_logs');
    expect(
      columns,
      containsAll(<String>[
        'id',
        'created_at',
        'provider_id',
        'provider_name',
        'model',
        'task_type',
        'input_tokens',
        'output_tokens',
        'total_tokens',
        'is_truncation_retry',
      ]),
    );
    final legacy = await db
        .customSelect('SELECT note FROM legacy_marker WHERE id = 1')
        .getSingle();
    expect(legacy.read<String>('note'), 'kept');
  });
}
