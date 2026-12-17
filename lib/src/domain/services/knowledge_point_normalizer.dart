import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 阶段 F：知识点名称的展示规范化与匹配规范化。
///
/// 种子包及其原始 [KnowledgePoints] 行保持原样，规范化结果保存在用户层
/// [KnowledgePointNormalizations] 表，种子升级后可增量重算而不会破坏用户数据。
class KnowledgePointNormalizer {
  const KnowledgePointNormalizer._();

  static const _positionPrefix = r'^(?:语文园地|数学园地|英语园地|第[一二三四五六七八九十百零〇0-9]+(?:单元|课|节)|单元|课时|专题)[·\s:：\-—]*';

  /// 用于展示的规范化名称：去位置前缀、去书名号、统一标点与空白。
  static String displayName(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return value;
    value = value.replaceAll('《', '').replaceAll('》', '');
    value = value.replaceFirst(RegExp(_positionPrefix), '');
    value = value.replaceAll(RegExp(r'[ \t\u3000]+'), '');
    value = value
        .replaceAll('(', '（')
        .replaceAll(')', '）')
        .replaceAll(',', '，')
        .replaceAll(';', '；')
        .replaceAll(':', '：')
        .replaceAll('?', '？')
        .replaceAll('!', '！');
    return value.isEmpty ? raw.trim() : value;
  }

  /// 用于查重/搜索匹配的键：去所有空白与标点并小写。
  static String matchKey(String raw) {
    final value = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r"""[\s\u3000·•,，.。;；:：、（）()《》〈〉「」【】\[\]\-—_/\\|+*"']"""), '');
    return value;
  }

  /// 判断知识点名称的粒度：position（单元/课/节/园地）、lesson（课文）、topic。
  static String granularityOf(String raw) {
    final value = raw.trim();
    if (RegExp(r'^(?:语文园地|数学园地|英语园地)|第[一二三四五六七八九十百零〇0-9]+(?:单元|课|节)|^(?:单元|课时|专题)')
        .hasMatch(value)) {
      return 'position';
    }
    if (value.contains('课文')) return 'lesson';
    return 'topic';
  }

  /// 是否是可复用的通用知识点名称：拒绝题号、数字表达式、答案式短句和过长名称。
  static bool isReusableSuggestion(String raw) {
    final value = displayName(raw);
    if (value.isEmpty || value.length > 24) return false;
    if (RegExp(r'第\s*\d+\s*题|^\d+[.、]|[A-D][.、]').hasMatch(value)) return false;
    if (RegExp(r'[+*/=×÷]').hasMatch(value)) return false;
    if (RegExp(r'[。？！]').hasMatch(value)) return false;
    if (RegExp(r'^(?:正确|错误|答案|本题|该题)').hasMatch(value)) return false;
    return matchKey(value).isNotEmpty;
  }

  static List<String> parseAliases(String? json) {
    if (json == null || json.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is! List) return const [];
      return decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  static String encodeAliases(Iterable<String> aliases) {
    final seen = <String>{};
    final result = <String>[];
    for (final alias in aliases) {
      final clean = displayName(alias);
      if (clean.isEmpty) continue;
      if (seen.add(matchKey(clean))) result.add(clean);
    }
    return jsonEncode(result);
  }

  /// 某个知识点当前的全部匹配键（展示名、原名、字段别名、规范化别名）。
  static Set<String> keysFor({
    required String name,
    String? normalizedName,
    String? aliasesJson,
    String? normAliasesJson,
  }) {
    final keys = <String>{};
    void add(String? value) {
      if (value == null) return;
      final key = matchKey(value);
      if (key.isNotEmpty) keys.add(key);
      final normalizedKey = matchKey(displayName(value));
      if (normalizedKey.isNotEmpty) keys.add(normalizedKey);
    }

    add(name);
    add(normalizedName);
    for (final alias in parseAliases(aliasesJson)) {
      add(alias);
    }
    for (final alias in parseAliases(normAliasesJson)) {
      add(alias);
    }
    return keys;
  }

  /// 增量同步所有知识点的用户层规范化映射（手动改名的映射默认保留）。
  static Future<void> syncAll(
    AppDatabase db, {
    bool overwriteManual = false,
  }) async {
    final points = await db.select(db.knowledgePoints).get();
    final existing = await db.select(db.knowledgePointNormalizations).get();
    final byId = {for (final row in existing) row.knowledgePointId: row};
    final now = DateTime.now();
    await db.batch((batch) {
      for (final point in points) {
        final old = byId[point.id];
        if (old != null && old.updateStatus == 'manual' && !overwriteManual) {
          continue;
        }
        final normalized = displayName(point.name);
        final aliases = <String>[
          point.name,
          ...parseAliases(point.aliasesJson),
          ...parseAliases(old?.aliasesJson),
        ];
        batch.insert(
          db.knowledgePointNormalizations,
          KnowledgePointNormalizationsCompanion(
            knowledgePointId: Value(point.id),
            originalName: Value(point.name),
            normalizedName: Value(normalized),
            aliasesJson: Value(encodeAliases(aliases)),
            granularity: Value(granularityOf(point.name)),
            source: Value(point.source),
            updateStatus: const Value('auto'),
            updatedAt: Value(now),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  /// 同步单个知识点（自动建点后调用）。
  static Future<KnowledgePointNormalizationRow> upsertForPoint(
    AppDatabase db,
    KnowledgePointRow point, {
    Iterable<String> extraAliases = const [],
  }) async {
    final existing = await (db.select(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(point.id)))
        .getSingleOrNull();
    final aliases = <String>[
      point.name,
      ...parseAliases(point.aliasesJson),
      ...parseAliases(existing?.aliasesJson),
      ...extraAliases,
    ];
    final row = KnowledgePointNormalizationsCompanion(
      knowledgePointId: Value(point.id),
      originalName: Value(point.name),
      normalizedName: Value(displayName(point.name)),
      aliasesJson: Value(encodeAliases(aliases)),
      granularity: Value(granularityOf(point.name)),
      source: Value(point.source),
      updateStatus: Value(existing?.updateStatus ?? 'auto'),
      updatedAt: Value(DateTime.now()),
    );
    await db.into(db.knowledgePointNormalizations).insertOnConflictUpdate(row);
    return (await (db.select(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(point.id)))
        .getSingle());
  }
}
