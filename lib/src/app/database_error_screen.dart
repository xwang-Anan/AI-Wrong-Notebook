import 'package:flutter/material.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/database_open_exception.dart';

/// P0-2：数据库无法打开时的阻断错误页。
///
/// 不依赖 Provider 或数据库，保证数据库不可用时也能渲染，并且不进入正常
/// 可写界面。
class DatabaseErrorScreen extends StatelessWidget {
  const DatabaseErrorScreen({
    super.key,
    required this.error,
    required this.onRetry,
    required this.onExportDiagnostics,
    required this.onRestoreFromBackup,
    this.notice,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onExportDiagnostics;
  final VoidCallback onRestoreFromBackup;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final message = databaseErrorMessage(error);
    return Scaffold(
      key: const ValueKey('database-error-screen'),
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: <Widget>[
                const Icon(
                  Icons.storage,
                  size: 48,
                  color: AppColors.inkSecondary,
                ),
                const SizedBox(height: 16),
                const Text(
                  '数据库无法打开',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppFontSizes.pageTitle,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '错题本无法读取或写入本地数据库。为避免“保存成功后重启丢失”，\n'
                  '已停止进入应用，不会用内存模式继续运行。\n\n'
                  '原因：$message',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: AppFontSizes.body,
                    height: 1.6,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  key: const ValueKey('database-retry-button'),
                  onPressed: onRetry,
                  child: const Text('重试'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const ValueKey('database-export-diagnostics-button'),
                  onPressed: onExportDiagnostics,
                  child: const Text('导出诊断信息'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const ValueKey('database-restore-backup-button'),
                  onPressed: onRestoreFromBackup,
                  child: const Text('从备份恢复'),
                ),
                if (notice != null) ...<Widget>[
                  const SizedBox(height: 16),
                  Text(
                    notice!,
                    key: const ValueKey('database-error-notice'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: AppFontSizes.secondary,
                      color: AppColors.ink,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  '诊断信息只包含错误类型、脱敏原因与时间，不包含 API Key 或题目内容。\n'
                  '请检查设备存储空间与权限后点“重试”；若曾导出备份，可在此从备份恢复。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    height: 1.5,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 取脱敏后的错误说明；非 DatabaseOpenException 时只暴露类型名。
String databaseErrorMessage(Object error) {
  if (error is DatabaseOpenException) return error.userMessage;
  return '未知错误（${error.runtimeType}）';
}

/// 导出到文件的诊断内容：只写时间、异常类型和脱敏 message。
/// 刻意不写入原始 cause（可能含路径、SQL 或输入内容）。
String buildDatabaseDiagnostics(Object error, DateTime time) {
  return <String>[
    'time: ${time.toIso8601String()}',
    'errorType: ${error.runtimeType}',
    'message: ${databaseErrorMessage(error)}',
  ].join('\n');
}
