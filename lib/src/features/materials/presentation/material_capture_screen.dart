import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

const Map<String, String> _kMaterialSubjectOptions = <String, String>{
  'chinese': '语文',
  'math': '数学',
  'english': '英语',
  'physics': '物理',
  'chemistry': '化学',
  'biology': '生物',
  'history': '历史',
  'geography': '地理',
  'politics': '政治',
  'science': '科学',
};

/// 4.9：阅读材料题录入页。
///
/// 支持多页拍照/相册多选、页排序、重拍、删除、旋转、逐页 AI OCR 与人工校对、
/// 点击放大；保存为材料后可直接拍摄小问并关联到本材料。
class MaterialCaptureScreen extends ConsumerStatefulWidget {
  const MaterialCaptureScreen({super.key, this.materialId});

  /// 传入已有材料 ID 时进入编辑/补材料草稿模式。
  final String? materialId;

  @override
  ConsumerState<MaterialCaptureScreen> createState() =>
      _MaterialCaptureScreenState();
}

class _MaterialPageDraft {
  _MaterialPageDraft({
    this.pageId,
    required this.imagePath,
    this.ocrText = '',
    this.status = 'pending',
    this.contentHash,
  });

  final Key key = UniqueKey();
  String? pageId;
  String imagePath;
  String ocrText;
  String status;
  int rotation = 0;

  /// 4.9：图片内容哈希，用于 OCR 缓存与漏页/重复页检测。
  String? contentHash;
}

class _MaterialCaptureScreenState extends ConsumerState<MaterialCaptureScreen> {
  final TextEditingController _titleController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  String _subjectId = 'chinese';
  String? _materialId;
  List<_MaterialPageDraft> _pages = <_MaterialPageDraft>[];
  String? _errorMessage;
  bool _busy = false;
  bool _loading = false;
  bool _saved = false;
  int _linkedCount = 0;

  @override
  void initState() {
    super.initState();
    _materialId = widget.materialId;
    if (_materialId != null) {
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadExisting(_materialId!);
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _loadExisting(String id) async {
    final service = ref.read(materialServiceProvider);
    final data = await service.byId(id);
    final linked = await service.linkedQuestionCount(id);
    if (data == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = '未找到该阅读材料';
      });
      return;
    }
    final drafts = <_MaterialPageDraft>[];
    for (final p in data.pages) {
      drafts.add(_MaterialPageDraft(
        pageId: p.id,
        imagePath: p.imagePath,
        ocrText: p.ocrText,
        contentHash:
            p.imageHash.isNotEmpty ? p.imageHash : await _fileHash(p.imagePath),
        status: p.recognitionStatus == 'done'
            ? 'done'
            : p.recognitionStatus == 'failed'
                ? 'failed'
                : 'pending',
      ));
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _linkedCount = linked;
      _titleController.text = data.material.title;
      _subjectId = _kMaterialSubjectOptions.containsKey(data.material.subjectId)
          ? data.material.subjectId
          : 'chinese';
      _pages = drafts;
      _saved = true;
    });
  }

  /// 4.9：图片内容哈希（sha256）。读取失败时回退到路径。
  Future<String> _fileHash(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      return crypto.sha256.convert(bytes).toString();
    } catch (_) {
      return path;
    }
  }

  Future<void> _refreshLinkedCount() async {
    final id = _materialId;
    if (id == null) return;
    final count =
        await ref.read(materialServiceProvider).linkedQuestionCount(id);
    if (!mounted) return;
    setState(() => _linkedCount = count);
  }

  Future<void> _addFromCamera() async {
    if (_busy) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (picked == null) return;
      await _appendImageFiles(<File>[File(picked.path)]);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '拍照失败：$e');
    }
  }

  Future<void> _addFromGallery() async {
    if (_busy) return;
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 85);
      if (picked.isEmpty) return;
      await _appendImageFiles(
        <File>[for (final x in picked) File(x.path)],
      );
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '选择图片失败：$e');
    }
  }

  Future<void> _appendImageFiles(List<File> files) async {
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    final storage = ref.read(imageStorageServiceProvider);
    final added = <_MaterialPageDraft>[];
    try {
      for (final file in files) {
        final savedPath = await storage.saveImage(file);
        added.add(_MaterialPageDraft(
          imagePath: savedPath,
          contentHash: await _fileHash(savedPath),
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '保存图片失败：$e');
    }
    if (!mounted) return;
    setState(() {
      _pages.addAll(added);
      _busy = false;
    });
  }

  void _movePage(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _pages.length) return;
    setState(() {
      final page = _pages.removeAt(index);
      _pages.insert(target, page);
    });
    _persistOrderIfSaved();
  }

  Future<void> _persistOrderIfSaved() async {
    final id = _materialId;
    if (id == null) return;
    final ids =
        _pages.map((p) => p.pageId).whereType<String>().toList(growable: false);
    if (ids.length != _pages.length) return;
    await ref.read(materialServiceProvider).reorderPages(id, ids);
  }

  Future<void> _removePage(int index) async {
    final page = _pages[index];
    final id = _materialId;
    if (id != null && page.pageId != null) {
      await ref.read(materialServiceProvider).removePage(page.pageId!);
      await _refreshLinkedCount();
    }
    if (!mounted) return;
    setState(() {
      _pages.removeAt(index);
    });
    await _persistOrderIfSaved();
  }

  Future<void> _rotatePage(int index) async {
    final page = _pages[index];
    final file = File(page.imagePath);
    if (!await file.exists()) return;
    try {
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return;
      final rotated = img.copyRotate(decoded, angle: 90);
      await file.writeAsBytes(img.encodeJpg(rotated, quality: 88), flush: true);
      final rotatedHash = await _fileHash(page.imagePath);
      if (!mounted) return;
      setState(() {
        page.rotation = (page.rotation + 1) % 4;
        page.status = 'pending';
        page.contentHash = rotatedHash;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '旋转失败：$e');
    }
  }

  Future<void> _replacePage(int index) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('重拍这一页'),
              onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择替换'),
              onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 85);
      if (picked == null) return;
      final savedPath = await ref
          .read(imageStorageServiceProvider)
          .saveImage(File(picked.path));
      final page = _pages[index];
      final id = _materialId;
      if (id != null && page.pageId != null) {
        await ref
            .read(materialServiceProvider)
            .updatePageImage(page.pageId!, savedPath);
      }
      final newHash = await _fileHash(savedPath);
      if (!mounted) return;
      setState(() {
        page.imagePath = savedPath;
        page.ocrText = '';
        page.status = 'pending';
        page.rotation = 0;
        page.contentHash = newHash;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '替换页面失败：$e');
    }
  }

  Future<void> _editPageText(int index) async {
    final page = _pages[index];
    final controller = TextEditingController(text: page.ocrText);
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('第 ${index + 1} 页文字'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: TextField(
            key: const Key('material-edit-text-field'),
            controller: controller,
            maxLines: 12,
            minLines: 4,
            decoration: const InputDecoration(
              hintText: '可手工填写或校对识别出的材料文字',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('material-edit-text-save'),
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null) return;
    final trimmed = text.trim();
    if (!mounted) return;
    setState(() {
      page.ocrText = trimmed;
      page.status = trimmed.isEmpty ? 'pending' : 'done';
    });
    final id = _materialId;
    if (id != null && page.pageId != null) {
      if (trimmed.isEmpty) {
        await ref.read(materialServiceProvider).markPageOcrFailed(page.pageId!);
      } else {
        await ref
            .read(materialServiceProvider)
            .updatePageOcr(page.pageId!, trimmed);
      }
    }
  }

  Future<void> _recognizePage(int index) async {
    final page = _pages[index];
    setState(() {
      page.status = 'processing';
      _errorMessage = null;
      _busy = true;
    });
    try {
      // 4.9：同一图片内容哈希已有 OCR 结果时直接复用，不重复调用 AI。
      final hash = page.contentHash ?? await _fileHash(page.imagePath);
      page.contentHash = hash;
      final cached =
          await ref.read(materialServiceProvider).cachedOcrForImageHash(hash);
      final text = (cached != null && cached.trim().isNotEmpty)
          ? cached
          : await ref
              .read(aiAnalysisServiceProvider)
              .recognizeMaterialPage(page.imagePath);
      if (!mounted) return;
      setState(() {
        page.ocrText = text;
        page.status = 'done';
      });
      final id = _materialId;
      if (id != null && page.pageId != null) {
        await ref
            .read(materialServiceProvider)
            .updatePageOcr(page.pageId!, text);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        page.status = 'failed';
        _errorMessage = '第 ${index + 1} 页识别失败：$e';
      });
      final id = _materialId;
      if (id != null && page.pageId != null) {
        await ref.read(materialServiceProvider).markPageOcrFailed(page.pageId!);
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = _pages.any((p) => p.status == 'processing');
        });
      }
    }
  }

  Future<void> _recognizeAll() async {
    for (var i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      if (page.status == 'processing') continue;
      if (page.status == 'done' && page.ocrText.trim().isNotEmpty) continue;
      await _recognizePage(i);
      if (!mounted) return;
    }
  }

  Future<bool> _saveMaterial() async {
    // 4.9：允许先保存为“待补材料草稿”（无原文页），补齐原文后再解析小问。
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    final service = ref.read(materialServiceProvider);
    final title = _titleController.text.trim().isEmpty
        ? '未命名阅读材料'
        : _titleController.text.trim();
    final combined = _pages
        .map((p) => p.ocrText.trim())
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    try {
      var id = _materialId;
      if (id == null) {
        id = await service.createMaterial(
          subjectId: _subjectId,
          title: title,
          materialType: 'reading',
          source: 'material_capture',
          ocrText: combined,
          pageImagePaths: _pages.map((p) => p.imagePath).toList(),
        );
        _materialId = id;
        final stored = await service.pagesOf(id);
        for (var i = 0; i < _pages.length && i < stored.length; i++) {
          _pages[i].pageId = stored[i].id;
        }
      } else {
        await service.updateMaterial(id, title: title, subjectId: _subjectId);
        for (final page in _pages) {
          page.pageId ??= await service.addPage(
            id,
            page.imagePath,
            ocrText: page.ocrText,
          );
        }
      }
      final orderedIds = _pages
          .map((p) => p.pageId)
          .whereType<String>()
          .toList(growable: false);
      if (orderedIds.length == _pages.length) {
        await service.reorderPages(id, orderedIds);
      }
      for (final page in _pages) {
        final pageId = page.pageId;
        if (pageId == null) continue;
        if (page.status == 'failed') {
          await service.markPageOcrFailed(pageId);
        } else if (page.ocrText.trim().isNotEmpty || page.status == 'done') {
          await service.updatePageOcr(pageId, page.ocrText.trim());
        }
      }
      if (!mounted) return false;
      setState(() {
        _saved = true;
        _busy = false;
      });
      await _refreshLinkedCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('材料已保存（${_pages.length} 页）')),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _errorMessage = '保存材料失败：$e';
        });
      }
      return false;
    }
  }

  Future<void> _captureSubQuestion() async {
    if (_materialId == null || !_saved) {
      final ok = await _saveMaterial();
      if (!ok) return;
    }
    final id = _materialId;
    if (id == null) return;
    final result = await ref.read(captureServiceProvider).pickFromCamera();
    if (!mounted || result.isCancelled) return;
    final record = result.record;
    if (record == null) {
      setState(() => _errorMessage = result.errorMessage ?? '拍照失败');
      return;
    }
    final subject = Subject.values.firstWhere(
      (s) => s.name == _subjectId,
      orElse: () => Subject.unknown,
    );
    final linked = record.copyWith(materialId: id, subject: subject);
    await ref.read(questionRepositoryProvider).saveDraft(linked);
    // 材料小问保存后与单题保存走同一分类触发逻辑；失败会进入待整理并显示原因。
    final classify = ref.read(questionClassificationRunnerProvider);
    unawaited(() async {
      try {
        await ref.read(wrongWordsServiceProvider).saveForQuestion(linked);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('错字记录保存失败：$error')),
          );
        }
      }
      try {
        await classify([linked]);
        if (mounted) invalidateQuestionList(ref);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('知识点分类待处理：$error')),
          );
        }
      }
    }());
    try {
      final taskService = ref.read(importTaskServiceProvider);
      final mode = await taskService.defaultMode();
      await taskService.enqueue(
        clientRequestId: linked.id,
        mode: mode,
        inputJson: jsonEncode(<String, dynamic>{
          'source': 'material_capture',
          'imagePath': linked.imagePath,
          'materialId': id,
        }),
      );
    } catch (_) {
      // 任务登记失败不阻塞录题主流程。
    }
    if (!mounted) return;
    ref.read(currentQuestionProvider.notifier).state = linked;
    context.go('/capture/correction');
  }

  void _showImage(int index) {
    final page = _pages[index];
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Expanded(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: Image.file(
                  File(page.imagePath),
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text('第 ${index + 1} 页 · 双指缩放查看'),
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _statusLabel(String status) {
    return switch (status) {
      'done' => '已识别',
      'processing' => '识别中…',
      'failed' => '识别失败',
      _ => '待识别',
    };
  }

  /// 4.9：重复页、漏页与页序错误提示。
  List<String> _pageHints() {
    final hints = <String>[];
    // 重复页：图片内容哈希相同。
    final seen = <String, int>{};
    for (var i = 0; i < _pages.length; i++) {
      final hash = _pages[i].contentHash;
      if (hash == null || hash.isEmpty) continue;
      final first = seen[hash];
      if (first != null) {
        hints.add('第 ${first + 1} 页与第 ${i + 1} 页图片相同，疑似重复页，请确认是否重复拍摄。');
      } else {
        seen[hash] = i;
      }
    }
    // 页码检测：识别“第 X 页”或“- X -”样式页码。
    final digits = <int>[];
    for (final page in _pages) {
      final text = page.ocrText;
      final zh = RegExp(r'第\s*(\d+)\s*页').firstMatch(text);
      final dash = zh == null
          ? RegExp(r'^\s*[-—–]\s*(\d+)\s*[-—–]\s*$', multiLine: true)
              .firstMatch(text)
          : null;
      final value = int.tryParse(zh?.group(1) ?? dash?.group(1) ?? '');
      if (value != null) digits.add(value);
    }
    if (digits.length >= 2) {
      for (var i = 1; i < digits.length; i++) {
        if (digits[i] == digits[i - 1]) {
          hints.add('第 $i 页与第 ${i + 1} 页页码相同（第 ${digits[i]} 页），疑似重复页。');
        } else if (digits[i] < digits[i - 1]) {
          hints.add(
              '第 ${i + 1} 页页码为 ${digits[i]}，小于上一页 ${digits[i - 1]}，疑似页序错误，请调整页面顺序。');
        }
      }
      final min = digits.reduce((a, b) => a < b ? a : b);
      final max = digits.reduce((a, b) => a > b ? a : b);
      if (min > 1) {
        hints.add('起始页码为 $min，疑似漏拍前面的页面。');
      }
      final present = digits.toSet();
      final missing = <int>[
        for (var n = min; n <= max; n++)
          if (!present.contains(n)) n,
      ];
      if (missing.isNotEmpty) {
        hints.add('页码缺少 ${missing.join('、')}，疑似漏页，请补拍。');
      }
    }
    return hints;
  }

  Widget _buildPendingHints() {
    final missingText = _pages
        .where((p) => p.ocrText.trim().isEmpty && p.status != 'done')
        .length;
    final hints = <String>[
      if (_pages.isEmpty) '材料草稿缺少材料页，请添加拍照或相册页面。',
      if (missingText > 0) '还有 $missingText 页缺少识别文字，请补识别或手动填写。',
      if (_materialId != null && _linkedCount == 0) '材料尚未关联小问，请点击“拍摄小问”补充。',
      ..._pageHints(),
    ];
    if (hints.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('material-pending-hints'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _materialId == null ? '材料校对提示' : '待补材料草稿',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          for (final hint in hints)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('· $hint'),
            ),
        ],
      ),
    );
  }

  Widget _buildPageCard(int index) {
    final page = _pages[index];
    final theme = Theme.of(context);
    return Container(
      key: page.key,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Column(
            children: <Widget>[
              IconButton(
                key: ValueKey('material-page-up-$index'),
                tooltip: '上移',
                onPressed: index == 0 ? null : () => _movePage(index, -1),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                key: ValueKey('material-page-down-$index'),
                tooltip: '下移',
                onPressed: index == _pages.length - 1
                    ? null
                    : () => _movePage(index, 1),
                icon: const Icon(Icons.arrow_downward),
              ),
            ],
          ),
          GestureDetector(
            key: ValueKey('material-page-image-$index'),
            onTap: () => _showImage(index),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(
                File(page.imagePath),
                key: ValueKey(
                    '${page.imagePath}-${page.rotation}-${page.ocrText.hashCode}'),
                height: 132,
                width: 100,
                fit: BoxFit.cover,
                cacheWidth: 360,
                errorBuilder: (_, __, ___) => const SizedBox(
                  width: 100,
                  height: 132,
                  child: Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      '第 ${index + 1} 页',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _statusLabel(page.status),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  page.ocrText.trim().isEmpty
                      ? '（尚无识别文字）'
                      : page.ocrText.trim(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 0,
                  children: <Widget>[
                    TextButton(
                      key: ValueKey('material-ocr-page-$index'),
                      onPressed: _busy ? null : () => _recognizePage(index),
                      child: const Text('识别文字'),
                    ),
                    TextButton(
                      key: ValueKey('material-edit-page-$index'),
                      onPressed: () => _editPageText(index),
                      child: const Text('编辑文字'),
                    ),
                    TextButton(
                      key: ValueKey('material-page-rotate-$index'),
                      onPressed: () => _rotatePage(index),
                      child: const Text('旋转'),
                    ),
                    TextButton(
                      key: ValueKey('material-page-replace-$index'),
                      onPressed: () => _replacePage(index),
                      child: const Text('重拍'),
                    ),
                    TextButton(
                      key: ValueKey('material-page-delete-$index'),
                      onPressed: () => _removePage(index),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 4.9：选择材料库中已有材料，避免重复拍摄原文。
  Future<void> _pickExistingMaterial() async {
    final materials = await ref.read(materialServiceProvider).listMaterials();
    if (!mounted) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '选择已有材料',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: materials.isEmpty
                    ? const Center(child: Text('还没有已保存的阅读材料'))
                    : ListView.builder(
                        itemCount: materials.length,
                        itemBuilder: (context, index) {
                          final m = materials[index];
                          return ListTile(
                            key: ValueKey('material-pick-${m.id}'),
                            title: Text(
                              m.title.isEmpty ? '未命名阅读材料' : m.title,
                            ),
                            subtitle: Text(
                              '${_kMaterialSubjectOptions[m.subjectId] ?? m.subjectId}'
                              ' · ${m.ocrText.trim().isEmpty ? '待补原文' : '已录入原文'}',
                            ),
                            onTap: () => Navigator.of(sheetContext).pop(m.id),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _loading = true;
      _materialId = selected;
      _linkedCount = 0;
      _errorMessage = null;
    });
    await _loadExisting(selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_materialId == null ? '录入阅读材料题' : '阅读材料草稿'),
      ),
      body: _loading
          ? const Center(child: Text('加载中…'))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (_errorMessage != null)
                    Container(
                      key: const Key('material-error-banner'),
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.colorScheme.error),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  _buildPendingHints(),
                  Row(
                    children: <Widget>[
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: const Key('material-title-field'),
                          controller: _titleController,
                          decoration: const InputDecoration(
                            labelText: '材料标题（可选）',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('material-subject-dropdown'),
                          initialValue: _subjectId,
                          decoration: const InputDecoration(
                            labelText: '科目',
                            border: OutlineInputBorder(),
                          ),
                          items: <DropdownMenuItem<String>>[
                            for (final entry
                                in _kMaterialSubjectOptions.entries)
                              DropdownMenuItem<String>(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _subjectId = value);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: const Key('material-add-camera-button'),
                        onPressed: _busy ? null : _addFromCamera,
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('拍照添加'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('material-add-gallery-button'),
                        onPressed: _busy ? null : _addFromGallery,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('相册多选'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('material-ocr-all-button'),
                        onPressed:
                            (_busy || _pages.isEmpty) ? null : _recognizeAll,
                        icon: const Icon(Icons.text_snippet_outlined),
                        label: const Text('识别全部页文字'),
                      ),
                      if (_materialId == null)
                        OutlinedButton.icon(
                          key: const Key('material-pick-existing-button'),
                          onPressed: _busy ? null : _pickExistingMaterial,
                          icon: const Icon(Icons.library_books_outlined),
                          label: const Text('选择已有材料'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_pages.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        '请添加至少一页材料：可以连续拍照，也可以从相册一次选择多页。\n'
                        '页顺序可调整，删除误拍页，旋转方向，识别后点击图片放大校对。',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    for (var i = 0; i < _pages.length; i++) _buildPageCard(i),
                ],
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('material-save-button'),
                      onPressed: _busy ? null : _saveMaterial,
                      child: Text(_materialId == null ? '保存材料' : '保存修改'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('material-capture-question-button'),
                      onPressed: _busy ? null : _captureSubQuestion,
                      child: const Text('拍摄小问（关联本材料）'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _materialId == null
                    ? '保存材料后再拍摄小问即可将小问关联到本材料。'
                    : '当前已关联 $_linkedCount 道小问。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
