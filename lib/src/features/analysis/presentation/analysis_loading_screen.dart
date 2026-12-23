import 'dart:async';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/analysis_stream_hub.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_coordinator.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_job.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/capture_orientation.dart';
import '../../../app/theme/design_tokens.dart';

class AnalysisLoadingScreen extends ConsumerStatefulWidget {
  const AnalysisLoadingScreen({super.key});

  @override
  ConsumerState<AnalysisLoadingScreen> createState() =>
      _AnalysisLoadingScreenState();
}

class _AnalysisLoadingScreenState extends ConsumerState<AnalysisLoadingScreen> {
  String? _errorMessage;
  String? _debugInfo;
  String? _lastRecognizedText;
  String? _partialAnalysisText;
  String _pendingPartialText = '';
  Timer? _partialFlushTimer;
  DateTime _lastPartialFlush = DateTime.fromMillisecondsSinceEpoch(0);
  int _step = 0;
  String? _progressText;
  bool _canContinueInBackground = false;
  Timer? _stepTimer;
  StreamSubscription<AnalysisStreamEvent>? _partialSubscription;

  final _steps = const ['正在识别题目...', '正在理解题意...', '正在生成解析...', '即将完成...'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      CaptureOrientationSession.reapply();
    });
    _partialSubscription = AnalysisStreamHub.stream.listen((event) {
      if (!mounted) return;
      final questionId = ref.read(currentQuestionProvider)?.id;
      if (questionId != null &&
          questionId == event.questionId &&
          _errorMessage == null) {
        _onPartialAnalysis(event.text);
      }
    });
    _runAnalysis();
    _animateSteps();
  }

  void _animateSteps() {
    _stepTimer?.cancel();
    _stepTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_step < _steps.length - 1) {
        setState(() => _step++);
      } else {
        timer.cancel();
      }
    });
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _partialFlushTimer?.cancel();
    _partialSubscription?.cancel();
    super.dispose();
  }

  /// 6.7：流式输出按固定间隔/新增字符数节流，避免墨水屏高频局部刷新留下残影。
  static const _partialFlushInterval = Duration(milliseconds: 1200);

  void _onPartialAnalysis(String partial) {
    if (!mounted) return;
    _pendingPartialText = partial;
    final now = DateTime.now();
    final shouldFlushNow =
        now.difference(_lastPartialFlush) >= _partialFlushInterval;
    if (shouldFlushNow) {
      _flushPartialAnalysis();
    } else {
      _partialFlushTimer ??=
          Timer(_partialFlushInterval, _flushPartialAnalysis);
    }
  }

  void _flushPartialAnalysis() {
    _partialFlushTimer?.cancel();
    _partialFlushTimer = null;
    if (!mounted) return;
    _lastPartialFlush = DateTime.now();
    final readable = _readablePartial(_pendingPartialText);
    if (readable == _partialAnalysisText) return;
    setState(() => _partialAnalysisText = readable);
  }

  void _clearPartialAnalysis() {
    _partialFlushTimer?.cancel();
    _partialFlushTimer = null;
    _pendingPartialText = '';
    _partialAnalysisText = null;
  }

  /// 从半截 JSON 中提取可读片段作为预览；完整结果只会由解析成功后的记录保存。
  String? _readablePartial(String raw) {
    final matches = RegExp(
      r'"(?:finalAnswer|answer|reconstructedQuestionText|explanation|reason|steps)"\s*:\s*"((?:[^"\\]|\\.)*)',
    ).allMatches(raw).toList();
    var text = matches.isNotEmpty
        ? matches.map((m) => m.group(1) ?? '').join('\n')
        : raw;
    text = text
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\t', ' ');
    if (matches.isEmpty) {
      text = text
          .replaceAll(RegExp(r'[{}\[\]"\\]'), ' ')
          .replaceAll(RegExp(r'[A-Za-z_][A-Za-z0-9_]*\s*:'), ' ');
    }
    text = text
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n{2,}'), '\n')
        .trim();
    if (text.isEmpty) return null;
    return text.length > 360 ? '…${text.substring(text.length - 360)}' : text;
  }

  /// 6.7：从后台解析任务实时读取识题进度与已识别文本，避免假进度条。
  QuestionAnalysisTaskSnapshot? _snapshotFor(String? questionId) {
    if (questionId == null || questionId.isEmpty) return null;
    final tasks = ref.read(backgroundAnalysisTasksProvider).valueOrNull ??
        const <QuestionAnalysisTaskSnapshot>[];
    for (final task in tasks) {
      if (task.handle.parentQuestionId == questionId) return task;
    }
    return null;
  }

  int _stepFromSnapshot(QuestionAnalysisTaskSnapshot? snapshot) {
    if (snapshot == null) return _step;
    if (snapshot.job.status == AnalysisJobStatus.completed) return 3;
    final hasText = snapshot.displayQuestionText != '正在识别题目内容…';
    if (snapshot.isRecognizing || !hasText) return 0;
    if (snapshot.job.status == AnalysisJobStatus.running) return 2;
    return 1;
  }

  Future<void> _runAnalysis() async {
    final current = ref.read(currentQuestionProvider);
    if (current == null) {
      if (mounted) context.go('/');
      return;
    }
    _clearPartialAnalysis();
    AnalysisStreamHub.clear(current.id);

    // 检查配置并显示调试信息
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final config = await settingsRepo.getAiProviderConfig();

    String debugInfo = '配置状态:\n';
    debugInfo += '- 配置对象: ${config != null ? "存在" : "为空"}\n';
    if (config != null) {
      debugInfo +=
          '- baseUrl: ${config.baseUrl.isNotEmpty ? config.baseUrl : "(空)"}\n';
      debugInfo +=
          '- model: ${config.model.isNotEmpty ? config.model : "(空)"}\n';
      debugInfo +=
          '- apiKey: ${config.apiKey.isNotEmpty ? "[已设置(${config.apiKey.length}字符)]" : "(空)"}\n';
    } else {
      debugInfo += '\n请到设置中配置 AI 服务';
    }

    if (!mounted) return;
    setState(() => _debugInfo = debugInfo);

    // 4.9：阅读材料题缺少原文（待补材料草稿）时不调用 AI 解析，也不生成举一反三。
    final materialId = current.materialId;
    if (materialId != null && materialId.isNotEmpty) {
      try {
        final material =
            await ref.read(materialServiceProvider).byId(materialId);
        final hasText = material != null &&
            (material.material.ocrText.trim().isNotEmpty ||
                material.pages.any((p) => p.ocrText.trim().isNotEmpty));
        if (!hasText) {
          unawaited(_markTaskFailed(current.id, errorCode: 'material_missing'));
          if (mounted) {
            setState(() {
              _errorMessage = '阅读材料原文尚未录入，请先补齐材料页文字后再解析。';
              _debugInfo = debugInfo;
            });
          }
          return;
        }
      } catch (_) {
        // 材料服务读取失败时继续走解析流程。
      }
    }

    try {
      final coordinator = ref.read(questionAnalysisCoordinatorProvider);
      final QuestionRecord updated;
      if (coordinator is BackgroundQuestionAnalysisCoordinator) {
        final handle = await coordinator.enqueue(current);
        if (mounted) {
          setState(() => _canContinueInBackground = true);
        }
        updated = await coordinator.waitForResult(handle);
      } else {
        updated = await coordinator.analyze(
          current,
          onTextExtracted: (extracted) async {
            if (!mounted) return;
            final text = extracted.normalizedQuestionText.trim().isNotEmpty
                ? extracted.normalizedQuestionText
                : extracted.extractedQuestionText;
            if (text.trim().isEmpty) return;
            setState(() => _lastRecognizedText = text);
          },
          onPartialAnalysis: _onPartialAnalysis,
          onProgress: (completed, total, {int failed = 0}) {
            if (!mounted) return;
            setState(() {
              _stepTimer?.cancel();
              if (completed == 0) {
                _progressText = '正在依次分析 $total 道题...';
                return;
              }
              final suffix = failed > 0 ? '（$failed题失败）' : '';
              _progressText = '已完成 $completed/$total题分析$suffix';
            });
          },
        );
      }
      if (!mounted) return;
      final activeQuestion = ref.read(currentQuestionProvider);
      if (activeQuestion?.id != current.id) return;

      // 4.8：AI 解析完成后写入草稿，任务进入待校对（自动模式直接进入落库）。
      // 任务状态回写不阻塞解析结果展示（后台执行）。
      unawaited(_markTaskReview(current.id, updated));
      if (!mounted) return;
      ref.read(currentQuestionProvider.notifier).state = updated;

      _stepTimer?.cancel();
      context.go('/analysis/result');
    } on AiAnalysisException catch (e) {
      unawaited(_markTaskFailed(current.id));
      if (mounted) {
        final snapshot = _snapshotFor(current.id);
        setState(() {
          final hadPartial =
              _partialAnalysisText != null || _pendingPartialText.isNotEmpty;
          _clearPartialAnalysis();
          _errorMessage = hadPartial
              ? '${e.toString()}\nAI 输出中断，未完成的结果已丢弃，已识别的题目内容已保留。'
              : e.toString();
          _debugInfo = debugInfo;
          _lastRecognizedText = snapshot?.displayQuestionText;
        });
      }
      AnalysisStreamHub.clear(current.id);
    } catch (e) {
      unawaited(_markTaskFailed(current.id));
      if (mounted) {
        final snapshot = _snapshotFor(current.id);
        setState(() {
          final hadPartial =
              _partialAnalysisText != null || _pendingPartialText.isNotEmpty;
          _clearPartialAnalysis();
          _errorMessage =
              hadPartial ? '解析失败：$e\n未完成的流式输出已丢弃，已识别的题目内容已保留。' : '解析失败：$e';
          _debugInfo = debugInfo;
          _lastRecognizedText = snapshot?.displayQuestionText;
        });
      }
      AnalysisStreamHub.clear(current.id);
    }
  }

  /// 4.8：解析成功 → 保存草稿并进入 review（auto 模式直接进入 saving）。
  Future<void> _markTaskReview(String recordId, QuestionRecord updated) async {
    try {
      final service = ref.read(importTaskServiceProvider);
      final task = await service.byClientRequestId(recordId);
      if (task == null) return;
      await service.saveDraft(task.id, jsonEncode(updated.toJson()));
      if (task.mode == 'auto') {
        await service.beginSaving(task.id);
      }
    } catch (_) {
      // 导入任务状态回写失败不影响解析结果展示。
    }
  }

  /// 4.8：解析失败 → 标记任务失败，便于重试。
  Future<void> _markTaskFailed(
    String recordId, {
    String errorCode = 'analyze_failed',
  }) async {
    try {
      final service = ref.read(importTaskServiceProvider);
      final task = await service.byClientRequestId(recordId);
      if (task == null) return;
      await service.fail(task.id, errorCode: errorCode);
    } catch (_) {
      // 忽略任务状态回写异常。
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentQuestion = ref.watch(currentQuestionProvider);
    final snapshot = _snapshotFor(currentQuestion?.id);
    final liveText = snapshot?.displayQuestionText;
    final recognizedText = (liveText != null &&
            liveText.trim().isNotEmpty &&
            liveText != '正在识别题目内容…')
        ? liveText
        : _lastRecognizedText;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 解析'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => context.go('/capture/correction'),
        ),
      ),
      body: _errorMessage != null
          ? _buildErrorView()
          : _LoadingView(
              step: _stepFromSnapshot(snapshot),
              steps: _steps,
              progressText: _progressText,
              recognizedText: recognizedText,
              recognizedSubject: snapshot?.recognizedSubject?.label,
              questionCount: snapshot?.questionCount ?? 1,
              jobStatus: snapshot?.job.status,
              partialAnalysisText: _partialAnalysisText,
              onContinueInBackground:
                  _canContinueInBackground ? () => context.go('/') : null,
            ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFFEA580C).withValues(alpha: 0.16)
                    : const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(32),
              ),
              child: const Icon(
                CupertinoIcons.exclamationmark_circle,
                color: Color(0xFFEA580C),
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: AppFontSizes.caption, color: Color(0xFF9A3412)),
            ),
            if (_lastRecognizedText != null &&
                _lastRecognizedText!.trim().isNotEmpty &&
                _lastRecognizedText != '正在识别题目内容…') ...<Widget>[
              const SizedBox(height: 16),
              _RecognizedQuestionCard(text: _lastRecognizedText!),
            ],
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('调试信息:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: AppFontSizes.caption)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text(_debugInfo ?? '',
                        style: const TextStyle(
                            fontSize: AppFontSizes.caption,
                            fontFamily: 'monospace')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                setState(() {
                  _errorMessage = null;
                  _progressText = null;
                  _step = 0;
                  _canContinueInBackground = false;
                  _clearPartialAnalysis();
                });
                _runAnalysis();
                _animateSteps();
              },
              style: FilledButton.styleFrom(minimumSize: const Size(120, 40)),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadingView extends StatefulWidget {
  const _LoadingView({
    required this.step,
    required this.steps,
    this.progressText,
    this.recognizedText,
    this.recognizedSubject,
    this.questionCount = 1,
    this.jobStatus,
    this.partialAnalysisText,
    this.onContinueInBackground,
  });

  final int step;
  final List<String> steps;
  final String? progressText;
  final String? recognizedText;
  final String? recognizedSubject;
  final int questionCount;
  final AnalysisJobStatus? jobStatus;
  final String? partialAnalysisText;
  final VoidCallback? onContinueInBackground;

  @override
  State<_LoadingView> createState() => _LoadingViewState();
}

class _LoadingViewState extends State<_LoadingView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eink = isEinkMode(context);
    final total = widget.steps.length;
    final progress = total == 0
        ? null
        : ((widget.step + 1) / total).clamp(0.0, 1.0).toDouble();

    return SingleChildScrollView(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: eink
                      ? colorScheme.surface
                      : Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF6366F1).withValues(alpha: 0.18)
                          : const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(44),
                  border: eink
                      ? Border.all(color: colorScheme.outline, width: 1.5)
                      : null,
                ),
                // 墨水屏上不再旋转：整块区域每帧刷新会留下明显的圆形残影。
                child: Icon(
                  CupertinoIcons.smiley,
                  size: 44,
                  color: eink ? colorScheme.primary : const Color(0xFF6366F1),
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: 220,
                child: LinearProgressIndicator(
                  // 墨水屏使用确定进度条：只在步骤变化时重绘。
                  value: eink ? progress : null,
                  minHeight: eink ? 6 : 4,
                  color: colorScheme.primary,
                  backgroundColor: colorScheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '第 ${widget.step + 1} / $total 步',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Text(
                widget.progressText ?? widget.steps[widget.step],
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              if (widget.questionCount > 1 ||
                  (widget.recognizedSubject != null &&
                      widget.recognizedSubject!.isNotEmpty) ||
                  (widget.jobStatus != null &&
                      widget.jobStatus !=
                          AnalysisJobStatus.queued)) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  [
                    if (widget.recognizedSubject != null &&
                        widget.recognizedSubject!.isNotEmpty)
                      widget.recognizedSubject!,
                    if (widget.questionCount > 1)
                      '共 ${widget.questionCount} 道题',
                    if (widget.jobStatus == AnalysisJobStatus.running) '正在解析',
                    if (widget.jobStatus == AnalysisJobStatus.completed) '解析完成',
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (widget.recognizedText != null &&
                  widget.recognizedText!.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                _RecognizedQuestionCard(text: widget.recognizedText!),
              ],
              if (widget.partialAnalysisText != null &&
                  widget.partialAnalysisText!.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                _PartialAnalysisCard(text: widget.partialAnalysisText!),
              ],
              if (widget.onContinueInBackground != null) ...<Widget>[
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: widget.onContinueInBackground,
                  icon: const Icon(CupertinoIcons.camera, size: 18),
                  label: const Text('继续录题'),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                widget.progressText != null
                    ? '多题依次分析中，请稍候...'
                    : 'AI 正在生成学习分析，请稍候...',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 6.7：流式解析预览卡片（静态边框、无动画），明确标注未完成输出不会保存。
class _PartialAnalysisCard extends StatelessWidget {
  const _PartialAnalysisCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eink = isEinkMode(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 640, maxHeight: 200),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: eink ? colorScheme.outline : colorScheme.outlineVariant,
          width: eink ? 1.2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                CupertinoIcons.text_bubble,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'AI 正在生成（实时预览，未完成不会保存）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: Text(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.5,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 6.7：墨水屏友好的已识别题目预览卡片（静态边框，无动画与重阴影）。
class _RecognizedQuestionCard extends StatelessWidget {
  const _RecognizedQuestionCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eink = isEinkMode(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 640, maxHeight: 260),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: eink ? colorScheme.outline : colorScheme.outlineVariant,
          width: eink ? 1.2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                CupertinoIcons.doc_text,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                '已识别题目',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: Text(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.5,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
