import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';

/// 阅读材料查看页：按页展示原文图片，可切换重排文本（OCR 文本）。
class MaterialViewScreen extends ConsumerStatefulWidget {
  const MaterialViewScreen({super.key, required this.materialId});

  final String materialId;

  @override
  ConsumerState<MaterialViewScreen> createState() => _MaterialViewScreenState();
}

class _MaterialViewScreenState extends ConsumerState<MaterialViewScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final materialAsync = ref.watch(materialDetailProvider(widget.materialId));
    return Scaffold(
      appBar: AppBar(
        title: const Text('阅读材料'),
        actions: <Widget>[
          IconButton(
            key: const Key('material-edit-draft-button'),
            tooltip: '补材料 / 编辑',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push(
              '/capture/material?id=${widget.materialId}',
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tab,
          tabs: const <Tab>[Tab(text: '重排文本'), Tab(text: '原页图片')],
        ),
      ),
      body: materialAsync.when(
        loading: () => const Center(child: Text('加载中…')),
        error: (e, _) => Center(child: Text('加载失败：$e')),
        data: (data) {
          if (data == null) return const Center(child: Text('材料不存在'));
          final material = data.material;
          final pages = data.pages;
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  material.title.isEmpty ? '未命名材料' : material.title,
                  style: AppTextStyles.sectionTitle(),
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tab,
                  children: <Widget>[
                    pages.isEmpty
                        ? const Center(child: Text('暂无页面'))
                        : ListView.separated(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            itemCount: pages.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: AppSpacing.md),
                            itemBuilder: (context, index) {
                              final page = pages[index];
                              final text = page.ocrText.trim().isEmpty
                                  ? material.ocrText.trim()
                                  : page.ocrText.trim();
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text('第 ${index + 1} 页',
                                      style: AppTextStyles.label(
                                          color: AppColors.inkMuted)),
                                  const SizedBox(height: AppSpacing.xs),
                                  text.isEmpty
                                      ? const Text('本页尚未识别文本，可查看原页图片。')
                                      : Text(
                                          text,
                                          style: AppTextStyles.body().copyWith(
                                            fontSize: 19,
                                            height: 1.7,
                                          ),
                                        ),
                                ],
                              );
                            },
                          ),
                    pages.isEmpty
                        ? const Center(child: Text('暂无页面'))
                        : ListView.builder(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            itemCount: pages.length,
                            itemBuilder: (context, index) {
                              final page = pages[index];
                              if (page.imagePath.isEmpty) {
                                return const Text('本页无图片');
                              }
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: AppSpacing.md),
                                child: EinkFriendlyImageFilter(
                                  child: Image.file(
                                    File(page.imagePath),
                                    cacheWidth: 1200,
                                    filterQuality: FilterQuality.medium,
                                    errorBuilder: (_, __, ___) =>
                                        const Text('图片加载失败'),
                                  ),
                                ),
                              );
                            },
                          ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

final materialDetailProvider = FutureProvider.autoDispose
    .family<MaterialWithPages?, String>((ref, materialId) {
  return ref.watch(materialServiceProvider).byId(materialId);
});

/// 材料库面板：可搜索选择已有材料，或从相册新建一份多页材料。
Future<void> showMaterialLibrarySheet(
  BuildContext context,
  WidgetRef ref, {
  String? subjectId,
  String? attachQuestionId,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _MaterialLibrarySheet(
      subjectId: subjectId,
      attachQuestionId: attachQuestionId,
    ),
  );
}

class _MaterialLibrarySheet extends ConsumerStatefulWidget {
  const _MaterialLibrarySheet({this.subjectId, this.attachQuestionId});

  final String? subjectId;
  final String? attachQuestionId;

  @override
  ConsumerState<_MaterialLibrarySheet> createState() =>
      _MaterialLibrarySheetState();
}

class _MaterialLibrarySheetState extends ConsumerState<_MaterialLibrarySheet> {
  String _query = '';
  bool _busy = false;
  late Future<List<StimulusMaterialRow>> _materials;

  @override
  void initState() {
    super.initState();
    _materials = ref.read(materialServiceProvider).listMaterials();
  }

  void _reload() {
    setState(() {
      _materials = ref
          .read(materialServiceProvider)
          .listMaterials(query: _query, subjectId: widget.subjectId);
    });
  }

  Future<void> _createFromGallery() async {
    setState(() => _busy = true);
    try {
      final files = await ImagePicker().pickMultiImage(imageQuality: 85);
      if (files.isEmpty) {
        setState(() => _busy = false);
        return;
      }
      final storage = ImageStorageService();
      final paths = <String>[];
      for (final f in files) {
        paths.add(await storage.saveImage(File(f.path)));
      }
      final id = await ref.read(materialServiceProvider).createMaterial(
            subjectId: widget.subjectId ?? 'chinese',
            title: '阅读材料 ${DateTime.now().month}/${DateTime.now().day}',
            pageImagePaths: paths,
          );
      if (widget.attachQuestionId != null) {
        await ref
            .read(materialServiceProvider)
            .attachQuestion(widget.attachQuestionId!, id);
      }
      if (!mounted) return;
      setState(() => _busy = false);
      Navigator.of(context).pop();
      if (context.mounted) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => MaterialViewScreen(materialId: id),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('创建材料失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      onChanged: (v) {
                        _query = v;
                        _reload();
                      },
                      decoration: const InputDecoration(
                        hintText: '按标题或原文搜索材料',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton(
                    key: const Key('material-create-button'),
                    onPressed: _busy ? null : _createFromGallery,
                    child: Text(_busy ? '处理中…' : '新建材料'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<StimulusMaterialRow>>(
                future: _materials,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: Text('加载中…'));
                  }
                  final rows = snap.data ?? const <StimulusMaterialRow>[];
                  if (rows.isEmpty) {
                    return const Center(
                        child: Text('暂无材料，可点击「新建材料」从相册选择多页原文'));
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    itemCount: rows.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, i) {
                      final m = rows[i];
                      return ListTile(
                        key: ValueKey('material-item-${m.id}'),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          side: BorderSide(
                              color: Theme.of(context).colorScheme.outlineVariant),
                        ),
                        title: Text(m.title.isEmpty ? '未命名材料' : m.title),
                        subtitle: Text(
                          '${m.subjectId} · ${m.materialType} · ${m.createdAt.toString().substring(0, 10)}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          if (widget.attachQuestionId != null) {
                            await ref
                                .read(materialServiceProvider)
                                .attachQuestion(widget.attachQuestionId!, m.id);
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                            return;
                          }
                          if (!context.mounted) return;
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => MaterialViewScreen(materialId: m.id),
                            ),
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
