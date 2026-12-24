# 阶段 V 报告（逐项提交）

基线：`e457dfd`（阶段 U 收尾）。本文件随 V 阶段逐项更新；仅在对应代码和测试提交后记录该项证据。

## 已完成项

### V4 选项格式毒化与迁移（P0，先行）

- 提交：`6431027`
- 结果：选项统一为可解析字符串并由 codec 编解码；数据库 schema 升至 v20，迁移将对象数组选项归一化；旧数据可打开、可重做。
- 证据：相关迁移与变式选择题回归测试已随提交通过；详见提交内容。

### V1 API 预算下限与截断自动重试

- 提交：`8061acf`
- 结果：Kimi 下限 8192；识图探测保持大预算并避免发送禁用思考参数；DeepSeek 关闭思考的环节抬升预算；截断（finish_reason=length）自动双倍预算重试一次；Kimi 温度参数按实测限制处理。
- 证据：`test/data/remote/ai_token_budget_test.dart`、`ai_json_client_test.dart`、`deepseek_provider_test.dart` 随提交通过。

### V2 AI usage 记录与统计数据层

- 提交：`241cf2f`

#### 要求与实现

- 新增表 `ai_usage_logs`（schema v21，`app_database_migration_test.dart` 覆盖 v20→v21 与旧数据保留）：记录时间、服务商 id/名称、模型、任务类型（识图/分析/分类/出题/判题/追问/其他）、输入/输出/总 token、是否为截断重试。
- 新增领域模型与记录器：`lib/src/domain/models/ai_usage_record.dart`、`lib/src/domain/services/ai_usage_recorder.dart`、`lib/src/data/repositories/ai_usage_repository.dart`、`lib/src/data/local/tables/ai_usage_logs.dart`。
- usage 解析：`AiUsageParser` 支持 `prompt_tokens/completion_tokens/total_tokens` 及其 camelCase、`input_tokens/output_tokens/max_completion_tokens` 等别名；缺失/空对象/畸形 usage 返回 `null`，不伪造 0；流式 SSE 取最后一次 usage。
- 所有客户端入口统一记录：`AiJsonClient` 非流式/流式、400 参数降级、截断双倍重试；每次实际请求分别记一条（降级失败请求记未知），记录失败仅打印日志不阻塞业务。
- 流式请求带 `stream_options.include_usage`，不支持时由既有 400 参数降级路径去掉该参数重试并分别记录。
- `AiAnalysisService` 的 `_retryPost`（连接测试等）与 Gemini 直连成功/失败路径均接入记录；用量统计不包含 prompt、学生原文或 Key，仅数字与元数据。
- 记录器接入：`app_root.dart`、`providers.dart` 启动时装配，`question_classification_service.dart` 标注分类任务类型；`ai_token_budget.dart` 标注流式使用场景。

#### 验证（2026-12-24）

- `flutter test --no-pub test/data/remote/ai_usage_test.dart --reporter expanded`：14 tests 全部通过。
- `flutter test --no-pub test/data/local/app_database_migration_test.dart`、`test/data/services/backup_stage3_test.dart`：通过（schema v21 迁移及备份清单断言已同步）。
- `flutter analyze --no-pub`：0 error / 0 warning / 174 info。
- 全量 `flutter test --no-pub --reporter expanded`：**890 passed / 5 skipped**。
- 说明：V2 为数据层与测试验证，未进行真实设备/真机验证；V 阶段尚未实现的 UI 项（V3 展示）未包含在本项。

#### 未包含 / 诚实边界

- 本项只落“用量记录与查询数据层”，V3 的数据管理展示页面在后续项实现。
- 真实服务商线上响应未在本项自动化测试中调用；使用本地模拟服务验证解析、降级、流式与落表路径。

### V3 数据管理 Token 展示

- 提交：`4194d22`

- 数据管理新增 `Token 消耗` 卡片：显示今日/本月/累计总量；无记录时显示“从本版本起开始记录，历史无数据”。
- 新增详情页 `lib/src/features/settings/presentation/token_usage_screen.dart`：今日/本月/累计输入输出拆分、按服务商/模型汇总、按任务类型汇总、最近 30 天静态条形趋势（无动画）。
- `lib/src/domain/models/ai_usage_stats.dart` 汇总模型与 `AiUsageRepository.allRecords()` 接通真实表数据；未知用量单独计数不伪造 0。
- 测试 `test/features/settings/token_usage_test.dart`：汇总数字与落表数据一致、空状态、明细与趋势展示；定向测试 6 项通过（含既有数据管理页测试）。
- 说明：BOOX 真机查看由 saito 填写；本项未把未验证真机行为写成已验证。

### V5 方向链路与手柄边缘

- 方向链：`CaptureOrientationSession.flowPrefixes` 覆盖 `capture/correction`、`analysis/loading`、`analysis/result`、`analysis/text-correction`、`capture/split-confirmation`；题目预览页、题干核对页、分析结果页均在进入时重新应用 `CaptureOrientationSession.reapply()`，离开拍题流程后恢复系统方向。
- 废弃明示：`/capture/save-confirmation` 已从 `app_root.dart` / `router.dart` 路由与方向流程中移除；`QuestionSaveConfirmationScreen` 文件注释标明已废弃，保留仅作历史冒烟测试/对照，保存链路统一为 `/analysis/result` → `/capture/split-confirmation`。
- 手柄边缘：`CropStage.handleEdgeInset = 64dp`，`fitImageRect` 内缩 64dp；手柄触控半宽 28dp，极限拖拽时整块触控区仍距舞台边缘 ≥36dp；移除舞台额外 48dp/4dp Padding，上下内边距随舞台边界裁切保护。
- 测试：`test/stage_u_regression_test.dart` 的 U2 用例扩展为校验结果页/题干核对页/拆分确认全链保持横拍并重新下发 `DeviceOrientation.landscapeLeft`；新增结果页 widget 断言；`test/features/capture/crop_screen_test.dart` 新增极限拖拽触控区 ≥36dp 断言。
- 验证：定向测试 21 passed；`flutter analyze --no-pub`：0 error / 0 warning / 174 info（`R:\.toolchain\v5_analyze.log`）；全量 `flutter test --no-pub`：896 passed / 5 skipped（`R:\.toolchain\v5_full_test.log`）。真机效果由 saito 填写，未宣称真机通过。

## 待办项

- V6 U 残留收尾
- V7 答案栏与步骤一致性
- V8 删除 vbcode/dohoya 预设（存量转自定义）
- V9 手机主流程适配（竖屏折叠无溢出、BOOX 不回退）
- 全阶段真机结果由 saito 填写；日志不得含 Key/学生原文。
