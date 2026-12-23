import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_split_result.dart';
import 'package:smart_wrong_notebook/src/domain/services/split_handwriting_slicer.dart';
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
        isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/analysis/loading'), isTrue);
    expect(
        CaptureOrientationSession.isFlowLocation('/settings/inbox'), isFalse);

    await CaptureOrientationSession.lockForImageSize(
      const Size(1600, 900),
    );
    expect(CaptureOrientationSession.isActive, isTrue);
    expect(CaptureOrientationSession.isLandscape, isTrue);
    expect(calls, isNotEmpty);
    expect(calls.last.arguments, contains('DeviceOrientation.landscapeLeft'));

    await CaptureOrientationSession.onRouteChanged(
        '/capture/split-confirmation');
    expect(CaptureOrientationSession.isActive, isTrue);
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
}
