import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/services/question_split_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_split_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/split_handwriting_slicer.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/analysis_result_screen.dart';
import 'package:smart_wrong_notebook/src/features/capture/application/crop_geometry.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/capture_orientation.dart';

void main() {
  test('U5 按子题编号切分手写，无法对应时返回空串不继承整页', () {
    const candidates = <QuestionSplitCandidate>[
      QuestionSplitCandidate(
        id: 'c1',
        order: 1,
        text: '第一题',
        strategy: QuestionSplitStrategy.numbered,
      ),
      QuestionSplitCandidate(
        id: 'c2',
        order: 2,
        text: '第二题',
        strategy: QuestionSplitStrategy.numbered,
      ),
    ];
    final chunks = SplitHandwritingSlicer.slice(
      handwriting: '(1) 3×4=12\n（2）6+5=11',
      candidates: candidates,
    );
    expect(chunks, <String>['3×4=12', '6+5=11']);
    expect(
      SplitHandwritingSlicer.slice(
        handwriting: '整页乱写，没有编号',
        candidates: candidates,
      ),
      <String>['', ''],
    );
  });

  test('V6/U5 单编号行后各行归属该题，未知编号作为边界不串题', () {
    const candidates = <QuestionSplitCandidate>[
      QuestionSplitCandidate(
        id: 'c1',
        order: 1,
        text: '第一题',
        strategy: QuestionSplitStrategy.numbered,
      ),
      QuestionSplitCandidate(
        id: 'c2',
        order: 2,
        text: '第二题',
        strategy: QuestionSplitStrategy.numbered,
      ),
    ];
    expect(
      SplitHandwritingSlicer.slice(
        handwriting: '2\n3×4=12\n6+5=11',
        candidates: candidates,
      ),
      <String>['', '3×4=12\n6+5=11'],
    );
    expect(
      SplitHandwritingSlicer.slice(
        handwriting: '1. 3×4=12\n3) 别的题\n不应归属上一题',
        candidates: candidates,
      ),
      <String>['3×4=12', ''],
    );
  });

  test('V6/U5 切空时错因 evidence 强制 inferred/low', () {
    const reason = MistakeReason(
      category: '概念不懂',
      detail: '没有理解两位数乘法的进位规则，把十位当成个位计算',
      evidence: MistakeReasonEvidence.answerOnly,
      confidence: MistakeReasonConfidence.medium,
      divergencePoint: '竖式计算',
    );
    final result = MistakeReasonValidator.validate(
      reason,
      questionText: '28×6=?',
      studentHandwriting: '',
      forceInferredWhenEmptyHandwriting: true,
    );
    expect(result.reason.evidence, MistakeReasonEvidence.inferred);
    expect(result.reason.confidence, MistakeReasonConfidence.low);
    expect(result.violations.join(), contains('强制降级为 inferred'));
  });

  test('V6/U5 复发提示类别收窄为概念/方法类', () {
    expect(MistakeReason.conceptRecurrenceCategories, <String>{
      '概念不懂',
      '方法不会',
      '记忆不牢',
      '表达不规范',
    });
    expect(MistakeReason.conceptRecurrenceCategories.contains('计算失误'), isFalse);
    expect(MistakeReason.conceptRecurrenceCategories.contains('审题漏看'), isFalse);
  });

  test('U2 方向锁覆盖拍题到分析流程，离开流程恢复', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        calls.add(call);
      }
      return null;
    });
    addTearDown(() async {
      await CaptureOrientationSession.release();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    expect(
        CaptureOrientationSession.isFlowLocation('/capture/crop?x=1'), isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/capture/save-confirmation'),
        isFalse);
    expect(
        CaptureOrientationSession.isFlowLocation('/analysis/loading'), isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/analysis/result'), isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/analysis/text-correction'),
        isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/settings/inbox'), isFalse);

    await CaptureOrientationSession.lockForImageSize(
      const Size(1600, 900),
    );
    expect(CaptureOrientationSession.isActive, isTrue);
    expect(CaptureOrientationSession.isLandscape, isTrue);
    expect(calls, isNotEmpty);
    expect(calls.last.arguments, contains('DeviceOrientation.landscapeLeft'));

    // V5：等待→结果→拆分确认（含预览/题干核对）全程保持横拍方向锁。
    for (final route in <String>[
      '/capture/correction',
      '/analysis/loading',
      '/analysis/result',
      '/analysis/text-correction',
      '/capture/split-confirmation',
    ]) {
      calls.clear();
      await CaptureOrientationSession.onRouteChanged(route);
      expect(CaptureOrientationSession.isActive, isTrue, reason: route);
      expect(CaptureOrientationSession.isLandscape, isTrue, reason: route);
      await CaptureOrientationSession.reapply();
      expect(calls, isNotEmpty, reason: route);
      expect(calls.last.arguments, contains('DeviceOrientation.landscapeLeft'),
          reason: route);
    }
    await CaptureOrientationSession.onRouteChanged('/settings/inbox');
    expect(CaptureOrientationSession.isActive, isFalse);
  });

  test('U3 重置选框回到安全选框而非笼统全图', () {
    final controller = CropSelectionController(
      initialSelection: const Rect.fromLTWH(0.1, 0.1, 0.5, 0.5),
      resetSelection: const Rect.fromLTRB(0.05, 0.05, 0.95, 0.95),
    );
    controller.setLayout(
      imageRect: const Rect.fromLTWH(0, 0, 100, 100),
      imagePixelSize: const Size(100, 100),
    );
    controller.resetToFull();
    expect(controller.selection, const Rect.fromLTRB(0.05, 0.05, 0.95, 0.95));
  });

  testWidgets('V5/U2 分析结果页加载后重新应用横拍方向锁', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        calls.add(call);
      }
      return null;
    });
    addTearDown(() async {
      await CaptureOrientationSession.release();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await CaptureOrientationSession.lockForImageSize(const Size(1600, 900));
    calls.clear();

    final container = ProviderContainer(overrides: <Override>[
      questionSplitServiceProvider
          .overrideWithValue(const QuestionSplitService()),
    ]);
    addTearDown(container.dispose);
    container.read(currentQuestionProvider.notifier).state =
        QuestionRecord.draft(
      id: 'q-result-orientation',
      imagePath: '',
      subject: Subject.math,
      recognizedText: '求阴影面积',
    ).copyWith(
      analysisResult: const AnalysisResult(
        finalAnswer: 'A',
        steps: <String>['步骤'],
        aiTags: <String>[],
        knowledgePoints: <String>[],
        mistakeReason: '',
        studyAdvice: '',
      ),
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AnalysisResultScreen()),
    ));
    await tester.pumpAndSettle();

    expect(calls, isNotEmpty);
    expect(calls.last.arguments, contains('DeviceOrientation.landscapeLeft'));
  });
}
