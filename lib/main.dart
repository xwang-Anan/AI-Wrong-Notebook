import 'package:flutter/material.dart';
import 'package:smart_wrong_notebook/src/app/app_root.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/katex_math_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  KatexMathView.preload();
  runApp(const AppRoot());
}
