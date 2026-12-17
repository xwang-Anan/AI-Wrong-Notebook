import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 一份阅读材料及其有序页面。
class MaterialWithPages {
  const MaterialWithPages(this.material, this.pages);

  final StimulusMaterialRow material;
  final List<MaterialPageRow> pages;
}

/// 阅读材料仓库：跨页原文存储、题目关联与材料库检索（3.11 / 4.9）。
///
/// 同一材料只保存一份页面；多个小问/错题通过 question_records.material_id
/// 指向它，删除题目时不会连带删除材料。
class MaterialService {
  MaterialService(
    this.db, {
    DateTime Function()? clock,
    Uuid? uuid,
  })  : _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  final AppDatabase db;
  final DateTime Function() _clock;
  final Uuid _uuid;

  static String _hashText(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  /// 4.9：页面指纹优先按图片内容哈希计算；读取失败（如图片尚未落盘）时
  /// 回退到路径哈希，兼容既有数据。
  static Future<String> pageHash(String imagePath) async {
    try {
      final file = File(imagePath);
      if (await file.exists()) {
        return _hashText(base64Encode(await file.readAsBytes()));
      }
    } catch (_) {
      // 回退到路径哈希。
    }
    return _hashText(imagePath);
  }

  /// 4.9：按图片哈希读取已缓存的 OCR 文本（跨材料复用，避免重复识别）。
  Future<String?> cachedOcrForImageHash(String imageHash) async {
    final rows = await (db.select(db.materialPages)
          ..where((t) =>
              t.imageHash.equals(imageHash) &
              t.recognitionStatus.equals('done'))
          ..limit(1))
        .get();
    if (rows.isEmpty) return null;
    final text = rows.first.ocrText.trim();
    return text.isEmpty ? null : text;
  }

  /// 计算材料指纹，用于材料库去重提示：页面顺序参与指纹，换序后不得误判重复。
  static String fingerprintFor({
    required String subjectId,
    required List<String> imageHashes,
  }) {
    return _hashText('$subjectId|${imageHashes.join('|')}');
  }

  Future<String> createMaterial({
    required String subjectId,
    String title = '',
    String materialType = 'reading',
    String language = 'zh',
    String source = 'capture',
    String ocrText = '',
    int? grade,
    String? semester,
    String? schoolYear,
    String? stage,
    List<String> pageImagePaths = const <String>[],
  }) async {
    final now = _clock();
    final id = _uuid.v4();
    final hashes = <String>[
      for (final p in pageImagePaths) await pageHash(p),
    ];
    final fingerprint = fingerprintFor(subjectId: subjectId, imageHashes: hashes);
    await db.transaction(() async {
      await db.into(db.stimulusMaterials).insert(
            StimulusMaterialsCompanion.insert(
              id: id,
              subjectId: subjectId,
              materialType: Value(materialType),
              title: Value(title),
              language: Value(language),
              ocrText: Value(ocrText),
              ocrStatus: Value(ocrText.trim().isEmpty ? 'pending' : 'done'),
              source: Value(source),
              stage: Value(stage),
              grade: Value(grade),
              semester: Value(semester),
              schoolYear: Value(schoolYear),
              fingerprint: fingerprint,
              createdAt: now,
              updatedAt: now,
            ),
          );
      for (var i = 0; i < pageImagePaths.length; i++) {
        await db.into(db.materialPages).insert(
              MaterialPagesCompanion.insert(
                id: _uuid.v4(),
                materialId: id,
                pageOrder: i,
                imagePath: Value(pageImagePaths[i]),
                imageHash: Value(hashes[i]),
                ocrText: const Value(''),
                recognitionStatus: const Value('pending'),
              ),
            );
      }
      if (pageImagePaths.isNotEmpty) {
        await _refreshMaterialOcr(id);
      }
    });
    return id;
  }

  Future<String> addPage(
    String materialId,
    String imagePath, {
    int? pageOrder,
    String ocrText = '',
  }) async {
    final hash = await pageHash(imagePath);
    return db.transaction(() async {
      final pages = await pagesOf(materialId);
      final order = pageOrder ?? (pages.isEmpty ? 0 : pages.last.pageOrder + 1);
      final id = _uuid.v4();
      await db.into(db.materialPages).insert(
            MaterialPagesCompanion.insert(
              id: id,
              materialId: materialId,
              pageOrder: order,
              imagePath: Value(imagePath),
              imageHash: Value(hash),
              ocrText: Value(ocrText),
              recognitionStatus: Value(ocrText.trim().isEmpty ? 'pending' : 'done'),
            ),
          );
      await _refreshMaterialOcr(materialId);
      return id;
    });
  }

  Future<List<MaterialPageRow>> pagesOf(String materialId) {
    return (db.select(db.materialPages)
          ..where((t) => t.materialId.equals(materialId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageOrder)]))
        .get();
  }

  /// 4.9：写入某页的 OCR 文本并标记该页识别完成，同时刷新材料总文本。
  Future<void> updatePageOcr(String pageId, String ocrText) async {
    final page = await (db.select(db.materialPages)
          ..where((t) => t.id.equals(pageId)))
        .getSingleOrNull();
    if (page == null) return;
    await db.transaction(() async {
      await (db.update(db.materialPages)..where((t) => t.id.equals(pageId)))
          .write(
        MaterialPagesCompanion(
          ocrText: Value(ocrText),
          recognitionStatus: const Value('done'),
        ),
      );
      await _refreshMaterialOcr(page.materialId);
    });
  }

  /// 4.9：重拍某页：替换图片路径并重置该页识别状态。
  Future<void> updatePageImage(String pageId, String imagePath) async {
    final page = await (db.select(db.materialPages)
          ..where((t) => t.id.equals(pageId)))
        .getSingleOrNull();
    if (page == null) return;
    final hash = await pageHash(imagePath);
    await db.transaction(() async {
      await (db.update(db.materialPages)..where((t) => t.id.equals(pageId)))
          .write(
        MaterialPagesCompanion(
          imagePath: Value(imagePath),
          imageHash: Value(hash),
          ocrText: const Value(''),
          recognitionStatus: const Value('pending'),
        ),
      );
      // 手动校对保存的是整份材料正文；重拍该页后正文已与实际页面不一致，
      // 清除手动覆盖并由剩余页面的 OCR 重新汇总，避免保留已失效的正文。
      await _clearManualOverride(page.materialId);
      await _refreshMaterialOcr(page.materialId);
    });
  }

  /// 4.9：某页识别失败时记录状态，便于用户重试该页。
  Future<void> markPageOcrFailed(String pageId) async {
    final page = await (db.select(db.materialPages)
          ..where((t) => t.id.equals(pageId)))
        .getSingleOrNull();
    if (page == null) return;
    await db.transaction(() async {
      await (db.update(db.materialPages)..where((t) => t.id.equals(pageId)))
          .write(const MaterialPagesCompanion(recognitionStatus: Value('failed')));
      await _refreshMaterialOcr(page.materialId);
    });
  }

  static const _manualOcrKeyPrefix = 'material_manual_ocr:';

  Future<void> _clearManualOverride(String materialId) async {
    await (db.delete(db.settingsEntries)
          ..where((t) => t.key.equals('$_manualOcrKeyPrefix$materialId')))
        .go();
  }

  Future<String?> _manualOverride(String materialId) async {
    final key = '$_manualOcrKeyPrefix$materialId';
    final row = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    final value = row?.value.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  Future<void> _refreshMaterialOcr(String materialId) async {
    final material = await (db.select(db.stimulusMaterials)
          ..where((t) => t.id.equals(materialId)))
        .getSingleOrNull();
    if (material == null) return;
    final pages = await pagesOf(materialId);
    final manual = await _manualOverride(materialId);
    final combined = [
      for (final p in pages)
        if (p.ocrText.trim().isNotEmpty) p.ocrText.trim(),
    ].join('\n\n');
    final anyPending = pages.any((p) => p.recognitionStatus == 'pending');
    final anyFailed = pages.any((p) => p.recognitionStatus == 'failed');
    final String text;
    final String status;
    if (manual != null) {
      // 手动校对后的材料正文优先，后续增删页/换序/重拍刷新不得静默覆盖。
      text = manual;
      status = 'done';
    } else if (combined.isNotEmpty) {
      text = combined;
      status = anyPending || anyFailed ? 'partial' : 'done';
    } else if (pages.isEmpty && material.ocrText.trim().isNotEmpty) {
      // 兼容既有仅保存材料级 OCR 文本、页面尚无文本的数据。
      text = material.ocrText.trim();
      status = 'done';
    } else {
      text = '';
      status = 'pending';
    }
    await (db.update(db.stimulusMaterials)
          ..where((t) => t.id.equals(materialId)))
        .write(
      StimulusMaterialsCompanion(
        ocrText: Value(text),
        ocrStatus: Value(status),
        updatedAt: Value(_clock()),
      ),
    );
  }

  /// 4.9：按给定顺序重排材料页（只调整本材料的页）。
  Future<void> reorderPages(String materialId, List<String> pageIdsInOrder) async {
    await db.transaction(() async {
      for (var i = 0; i < pageIdsInOrder.length; i++) {
        await (db.update(db.materialPages)
              ..where((t) =>
                  t.id.equals(pageIdsInOrder[i]) &
                  t.materialId.equals(materialId)))
            .write(MaterialPagesCompanion(pageOrder: Value(i)));
      }
      await _refreshMaterialOcr(materialId);
    });
  }

  /// 4.9：更新材料的标题、科目或人工校对后的正文。
  Future<void> updateMaterial(
    String materialId, {
    String? title,
    String? subjectId,
    String? ocrText,
  }) async {
    await db.transaction(() async {
      await (db.update(db.stimulusMaterials)
            ..where((t) => t.id.equals(materialId)))
          .write(
        StimulusMaterialsCompanion(
          title: title == null ? const Value.absent() : Value(title),
          subjectId: subjectId == null ? const Value.absent() : Value(subjectId),
          ocrText: ocrText == null ? const Value.absent() : Value(ocrText),
          ocrStatus: ocrText == null
              ? const Value.absent()
              : Value(ocrText.trim().isEmpty ? 'pending' : 'done'),
          updatedAt: Value(_clock()),
        ),
      );
      if (ocrText != null) {
        final key = '$_manualOcrKeyPrefix$materialId';
        final trimmed = ocrText.trim();
        if (trimmed.isEmpty) {
          await (db.delete(db.settingsEntries)
                ..where((t) => t.key.equals(key)))
              .go();
        } else {
          await db.into(db.settingsEntries).insertOnConflictUpdate(
                SettingsEntriesCompanion.insert(
                  key: key,
                  value: trimmed,
                  updatedAt: _clock(),
                ),
              );
        }
      }
    });
  }

  Future<void> removePage(String pageId) async {
    final page = await (db.select(db.materialPages)
          ..where((t) => t.id.equals(pageId)))
        .getSingleOrNull();
    if (page == null) return;
    await db.transaction(() async {
      await (db.delete(db.materialPages)..where((t) => t.id.equals(pageId))).go();
      // 手动校对正文覆盖整份材料；删页后旧正文可能包含已删除页内容，
      // 必须丢弃旧覆盖再按剩余页重建，避免“材料手写正文”与页面脱节。
      await _clearManualOverride(page.materialId);
      final remaining = await pagesOf(page.materialId);
      if (remaining.isEmpty) {
        // 删到 0 页时不能继续显示 done 和旧正文，清空材料文本并置为待识别。
        await (db.update(db.stimulusMaterials)
              ..where((t) => t.id.equals(page.materialId)))
            .write(
          StimulusMaterialsCompanion(
            ocrText: const Value(''),
            ocrStatus: const Value('pending'),
            updatedAt: Value(_clock()),
          ),
        );
        return;
      }
      await _refreshMaterialOcr(page.materialId);
    });
  }

  /// 7.15：把材料整理为纯文本上下文，供举一反三 / 变式生成引用原文。
  static String formatContext(MaterialWithPages data) {
    final m = data.material;
    final buffer = StringBuffer();
    final title = m.title.trim();
    if (title.isNotEmpty) buffer.writeln('材料标题：$title');
    final pageTexts = <String>[];
    for (var i = 0; i < data.pages.length; i++) {
      final pageText = data.pages[i].ocrText.trim();
      if (pageText.isEmpty) continue;
      pageTexts.add('第${i + 1}页：$pageText');
    }
    if (pageTexts.isNotEmpty) {
      // 只输出一份完整原文（按页编号），避免“合并全文 + 逐页文本”重复。
      buffer.writeln('材料正文：\n${pageTexts.join('\n')}');
    } else {
      final text = m.ocrText.trim();
      if (text.isNotEmpty) buffer.writeln('材料正文：\n$text');
    }
    return buffer.toString().trim();
  }

  Future<String> contextText(String materialId) async {
    final data = await byId(materialId);
    if (data == null) return '';
    return formatContext(data);
  }

  Future<MaterialWithPages?> byId(String materialId) async {
    final row = await (db.select(db.stimulusMaterials)
          ..where((t) => t.id.equals(materialId)))
        .getSingleOrNull();
    if (row == null) return null;
    return MaterialWithPages(row, await pagesOf(materialId));
  }

  Future<List<StimulusMaterialRow>> listMaterials({
    String? subjectId,
    String? query,
    int limit = 100,
  }) async {
    final q = db.select(db.stimulusMaterials)
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
      ..limit(limit);
    if (subjectId != null && subjectId.isNotEmpty) {
      q.where((t) => t.subjectId.equals(subjectId));
    }
    final keyword = (query ?? '').trim().toLowerCase();
    if (keyword.isNotEmpty) {
      q.where((t) =>
          t.title.lower().contains(keyword) |
          t.ocrText.lower().contains(keyword));
    }
    return q.get();
  }

  Future<void> attachQuestion(String questionId, String materialId) async {
    await (db.update(db.questionRecords)
          ..where((t) => t.id.equals(questionId)))
        .write(QuestionRecordsCompanion(materialId: Value(materialId)));
  }

  Future<void> detachQuestion(String questionId) async {
    await (db.update(db.questionRecords)
          ..where((t) => t.id.equals(questionId)))
        .write(const QuestionRecordsCompanion(materialId: Value(null)));
  }

  Future<int> linkedQuestionCount(String materialId) async {
    final rows = await (db.select(db.questionRecords)
          ..where(
            (t) => t.materialId.equals(materialId) & t.deletedAt.isNull(),
          ))
        .get();
    return rows.length;
  }
}
