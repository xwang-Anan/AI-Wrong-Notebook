import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';

void main() {
  late AppDatabase db;
  late MaterialService service;
  final now = DateTime(2026, 3, 2, 10);

  setUp(() {
    db = AppDatabase.memory();
    service = MaterialService(db, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  test('删页后清除手动 OCR 覆盖，正文按剩余页面重建', () async {
    final materialId = await service.createMaterial(
      subjectId: 'chinese',
      title: '阅读材料',
      pageImagePaths: const <String>['/missing/page1.jpg', '/missing/page2.jpg'],
    );
    final pages = await service.pagesOf(materialId);
    await service.updatePageOcr(pages[0].id, '第一页');
    await service.updatePageOcr(pages[1].id, '第二页');
    await service.updateMaterial(materialId, ocrText: '手动正文');
    expect((await service.byId(materialId))!.material.ocrText, '手动正文');

    await service.removePage(pages[1].id);

    final material = (await service.byId(materialId))!.material;
    expect(material.ocrText, '第一页');
    expect(material.ocrStatus, 'done');
    final manual = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('material_manual_ocr:$materialId')))
        .getSingleOrNull();
    expect(manual, isNull);

    await service.removePage(pages[0].id);
    final emptied = (await service.byId(materialId))!.material;
    expect(emptied.ocrText, '');
    expect(emptied.ocrStatus, 'pending');
  });

  test('最后一页删除后手动正文不得残留为 done', () async {
    final materialId = await service.createMaterial(
      subjectId: 'chinese',
      title: '单页材料',
      pageImagePaths: const <String>['/missing/only.jpg'],
    );
    final page = (await service.pagesOf(materialId)).single;
    await service.updatePageOcr(page.id, '唯一一页');
    await service.updateMaterial(materialId, ocrText: '手动正文');

    await service.removePage(page.id);

    final material = (await service.byId(materialId))!.material;
    expect(material.ocrText, '');
    expect(material.ocrStatus, 'pending');
  });

  test('重拍页面后清除手动 OCR 覆盖并重置页面状态', () async {
    final materialId = await service.createMaterial(
      subjectId: 'chinese',
      title: '重拍材料',
      pageImagePaths: const <String>['/missing/a.jpg', '/missing/b.jpg'],
    );
    final pages = await service.pagesOf(materialId);
    await service.updatePageOcr(pages[0].id, '第一页');
    await service.updatePageOcr(pages[1].id, '第二页');
    await service.updateMaterial(materialId, ocrText: '手动正文');

    await service.updatePageImage(pages[0].id, '/missing/a-new.jpg');

    final updated = await service.pagesOf(materialId);
    expect(updated.first.recognitionStatus, 'pending');
    final material = (await service.byId(materialId))!.material;
    expect(material.ocrText, '第二页');
    expect(material.ocrStatus, 'partial');
  });
}
