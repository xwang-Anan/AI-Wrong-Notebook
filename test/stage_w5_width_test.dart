import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/layout/app_layout.dart';

void main() {
  // W5/W9：静态宽度与旋转断点验收（真实页面矩阵见 docs/w5-width-matrix.md，
  // 页面级 widget test 需 Provider 注入，真机/CI 补跑）。
  for (final width in <double>[360, 390, 430]) {
    testWidgets('宽度 $width 竖屏 compact 无溢出', (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: PageContent(child: Text('错题本'))),
      ));
      expect(tester.takeException(), isNull);
      final layout = AppLayout.fromSize(Size(width, 844));
      expect(layout.isCompact, isTrue);
      expect(layout.useNavigationRail, isFalse);
    });
  }
  test('横800→竖390 断点切换，BOOX 840+ 保持 rail', () {
    expect(AppLayout.fromSize(const Size(800, 360)).useNavigationRail, isFalse);
    expect(AppLayout.fromSize(const Size(390, 844)).isCompact, isTrue);
    expect(AppLayout.fromSize(const Size(1280, 800)).useNavigationRail, isTrue);
  });
}
