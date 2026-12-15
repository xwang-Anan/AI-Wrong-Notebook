/// 数据库打开/校验失败（P0-2）。
///
/// 用于向应用启动层报告“数据库不可用”，此时绝不能降级到可写内存数据库。
class DatabaseOpenException implements Exception {
  const DatabaseOpenException(this.userMessage, {this.cause});

  /// 可展示给用户的脱敏原因（不包含 API Key、题目内容或 SQL 原文）。
  final String userMessage;

  /// 原始异常，仅用于诊断类型，不应直接展示原始 message。
  final Object? cause;

  @override
  String toString() => 'DatabaseOpenException: $userMessage';
}
