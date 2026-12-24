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

### V6 U 残留收尾

- 提交：本阶段 V6 单阶段提交（本报告随该提交提交）。
- U1：`ai_json_client.dart` 的 400 去参匹配收紧为消息中明确出现“不支持/无效参数”语义时才删除；`provider_config_screen.dart` 清除参数限制改读已保存配置；补提取 payload、非流式/流式/截断双倍重传整链断言，DeepSeek 提取保持 `thinking: disabled`。
- U4：`ai_provider_config.dart` 迁移覆盖无 `v1` 后缀与尾斜杠的旧 Kimi 地址到 `https://api.kimi.com/coding/v1`，保留 API Key 与模型；加载时把迁移结果写回存储。
- U9：再组/替换候选统一读取 `paper_blueprint.dart` 的 `PaperCandidate.identity`（含 snapshot `exerciseId`），变式题可被排除；删除试卷统一连同作答记录删除且保留已写入掌握度不回滚，报告与测试明确该口径。
- U6：`analysis_result_screen.dart`、`question_text_correction_screen.dart` 原图去固定高按比例展示；`image_storage_service.dart` 原子替换保留 `.bak` 并在启动/迁移链扫描恢复遗留 `.bak/.tmp`，EXIF 解码/编码移入 Isolate；`image_orientation_migration_service.dart` 接入恢复链（后台迁移保留）。
- U7：`exercise_generation_p_test.dart` 补单题失败只重试失败题、代码门+语义双重失败仅修一次且跨档计数不重置断言；`ai_analysis_service.dart` 修复计数累加与“已有一次修复记录”跳过语义修复保持。
- U5：`split_handwriting_slicer.dart` 支持仅编号行并让后续行归属最近编号、未知编号重置归属；`mistake_reason_validator.dart` 增 `forceInferredWhenEmptyHandwriting`，`question_analysis_pipeline.dart`/`providers.dart`/`ai_analysis_service.dart` 多候选切空时强制 inferred；`mistake_reason.dart` 复发提示收窄为概念/方法/记忆/表达四类。
- U8：Kimi `response_format: {"type":"json_object"}` 已按官方文档核对（https://platform.kimi.com/docs/guide/response_format 、https://platform.kimi.ai/docs/guide/response_format ）；DeepSeek 冲突判定改为解析 host，不靠 URL 子串（保留 provider id 兜底）。
- U11：`app_page_titles.dart` 统一详情页/分析结果页标题来源；`stage_v_regression_test.dart` 锁 generic/unknown 形态门与标题同源；`docs/stage-s-acceptance.md` 的 T12 矩阵改为真实测试路径与“曾/已拦截”口径。
- 旧测试同步/新增点名：`test/data/remote/ai_json_client_test.dart`（Kimi JSON Mode 与 400 语义）、`deepseek_provider_test.dart`（host 冲突，保留 DeepSeek 断言）、`ai_analysis_service_test.dart`（提取 payload/整链降级）、`exercise_generation_p_test.dart`（U7 两例）、`paper_generation_service_test.dart`（再组排除变式）、`paper_repository_test.dart`（删卷口径，补 `package:drift/drift.dart` 的 `Value` 导入）、`image_orientation_migration_service_test.dart`（后台迁移/恢复）、`subject_analysis_service_test.dart`（U5 复发收窄）、`stage_u_regression_test.dart`（U5 三例）、`ai_provider_config_test.dart` 与 `provider_config_screen_test.dart`（U4 迁移与清除已保存限制），新增 `test/stage_v_regression_test.dart`。
- 验证：定向 23 pass（`R:\.toolchain\v6_test2.log`；此前 9 文件 86 pass 见 `R:\.toolchain\v6_test.log`）；`flutter analyze --no-pub`：0 error / 0 warning / 177 info（`R:\.toolchain\v6_analyze.log`）；全量 `flutter test --no-pub`：**914 passed / 5 skipped**（`R:\.toolchain\v6_full_test.log`）。
- 未验证/边界：未做 V6 专项真机实测；U6 isolate 解码、Kimi 线上 JSON Mode、DeepSeek 真实 400 降级仅由本地模拟测试覆盖；真机结果由 saito 填写，不宣称已真机通过；日志未含 Key 或学生原文。

### V7 答案栏与步骤一致性

- 提交：本阶段 V7 单阶段提交（本报告随该提交提交）。
- 输出顺序：默认解析提示词、复核提示词中的一致教学格式明确为“先步骤、后答案”；解析结果 JSON 序列化时把 `steps` 放到 `finalAnswer` 之前；一致性复核提示词明确“只改正错误的一方”，步骤错返 `correctedSteps`、答案栏错返 `correctFinalAnswer`、答案栏复述步骤最后一步。
- 自动修复：本地检查仍报告答案与步骤不一致时，自动复核失败或仍不一致直接返回 `needsReview`；复核修正后再次本地复检，仍不一致保留“答案与步骤仍不一致，请人工核对”红字提示；读图猜测不确定仍用橙色提示。
- 回归测试：新增 `test/stage_v7_regression_test.dart` 8 项，覆盖提示词顺序、JSON 字段顺序、页码题 19/20 修复为 9/10、中间结果同形、仍不一致保持人工核对、local loopback 复核请求参数（`max_tokens=4096`、`thinking: disabled`）与 usage 落表；既有 `ai_analysis_service_test.dart`、`analysis_result_screen_test.dart`、`analysis_review_service_test.dart`、`question_detail_q_test.dart`、`ai_token_budget_test.dart` 共 130 项定向通过。
- 验证：`flutter analyze --no-pub` 0 error / 0 warning / 177 info（`R:\.toolchain\v7_analyze.log`）；全量 `flutter test --no-pub`：**922 passed / 5 skipped**（`R:\.toolchain\v7_full_test.log`）。
- 未验证/边界：未做 V7 专项真机与试卷照片实测；页码题/读数同形仅由本地模拟与单元测试覆盖；真机结果由 saito 填写，不宣称已真机通过；日志不含 Key 或学生原文。

### V8 删除 vbcode/dohoya 预设与存量迁移

- 提交：本阶段 V8 单阶段提交（本报告随该提交提交）。
- 预设清理：`ai_provider_preset.dart` 删除 vbcode、dohoya 两个内置预设（含名称、URL、注册地址、默认/示例模型、Key 提示与图标入口）；`AiProviderPreset.supported` 仅保留 DeepSeek 与 Kimi。
- 存量迁移：`AiProviderConfig` 新增 `removedPresetIds`、`isRemovedPreset`、`migrateRemovedPresetToCustom()` 与迁移提示设置键；Drift 与 SharedPreferences 仓库读取到旧预设 id 时自动迁移为 `custom`（显示名“自定义服务”），保留原地址、API Key、模型、思考开关与推理强度，并写入迁移提示标记；设置页加载时兜底迁移并显示“原服务商预设「…」已下线，已迁移为自定义服务，地址、API Key 和模型已保留。”，保存后清除提示。
- 残留清理：删除硬编码旧服务商地址/模型的过时实验脚本（`test/tool/direct_image_experiment.dart`、`direct_image_test.dart`、`single_pass_experiment.dart`）；测试 fixture、路由与质量文档中的旧 provider id/URL 改为 `custom`/DeepSeek 示例；`git grep -i -E 'vbcode|dohoya'` 仅剩迁移识别代码 `lib/src/domain/models/ai_provider_config.dart` 与迁移回归测试中有意保留的识别/断言。
- 测试点名：更新 `test/features/settings/provider_config_screen_test.dart`（旧预设测试改为迁移提示测试并断言保留配置）、`test/data/remote/deepseek_provider_test.dart`（旧预设不再匹配内置预设）、`test/domain/models/ai_provider_config_test.dart`（removedPresetIds 迁移保留字段）；新增 `test/stage_v8_regression_test.dart` 5 项覆盖预设列表无旧条目、字段保留、Drift/SharedPreferences 迁移写回与提示标记、自定义服务不被误迁移。
- 验证：`flutter analyze --no-pub` 0 error / 0 warning / 177 info（`R:\.toolchain\v8_analyze.log`）；定向 V8 相关 10 个测试文件 **96 passed**（`R:\.toolchain\v8_targeted.log`）；全量 `flutter test --no-pub`：**927 passed / 3 skipped**（`R:\.toolchain\v8_full_test.log`；跳过数由 5 降为 3 是因删除两个过时实验脚本中的 skip 用例）。
- 未验证/边界：旧配置迁移由 Drift/SharedPreferences 内存仓库与模拟 SharedPreferences 覆盖，未做真机升级安装实测；真机结果由 saito 填写，不宣称已真机通过；日志不含 Key 或学生原文。

### V9 手机主流程适配（竖屏折叠无溢出、BOOX 不回退）

- 提交：本阶段 V9 单阶段提交（本报告随该提交提交）。
- 布局策略保持既有断点：`lib/src/app/layout/app_layout.dart` 宽 >=840 使用侧边 `NavigationRail`，<840 使用底部 `NavigationBar`；BOOX 平板（1024×768 / 1280×900）仍走宽屏布局，不把手机改动做成全局缩小。
- 手机竖屏修复：
  - `lib/src/features/home/presentation/home_screen.dart` 最近新增卡片副标题由横向 `Row` 改为 `Wrap`，科目与知识点/自定义标签在 360dp 窄屏换行不溢出。
  - `lib/src/features/notebook/presentation/question_detail_screen.dart` 详情标签行改为 `Wrap`；错字/错词编辑对话框宽度由固定 380 改为 `ConstrainedBox(maxWidth: 380)`。
  - `lib/src/features/materials/presentation/material_capture_screen.dart` 材料文字编辑对话框宽度由固定 520 改为 `ConstrainedBox(maxWidth: 520)`。
- 覆盖屏幕与断言（`test/stage_v9_responsive_test.dart` 9 项，另在 `test/features/ocr/question_split_confirmation_screen_test.dart` 增加 1 项）：
  - AppLayout 断点：360×800 / 430×932 compact + 底部导航；840×1264 expanded（竖屏内容 maxWidth 760）；1024×768 横屏内容 maxWidth 900。
  - App 壳：360/430 显示 `NavigationBar` 且无 `NavigationRail`；1024×768 显示 `NavigationRail` 且无 `NavigationBar`（BOOX 宽屏不回退）。
  - 首页 360×800：统计区与最近错题（含超长标题）无 RenderFlex 溢出，找到“学习统计”。
  - 详情页 360×800：批次标签“拍照批次 · 第 2 题”与多枚超长自定义标签换行无溢出；1024×768：左右双栏并出现 `VerticalDivider`，解析答案可见。
  - 复习页 360×800：摘要卡片与队列无溢出，找到“整体进度”。
  - 试卷预览页与做卷页 360×800：预览页显示试卷标题；做卷页点选 `A. 2` 后显示“已选”且无溢出。
  - 拆分确认页 360×800：题目列表正常显示且无溢出。
- 截图路径：本项未生成截图（无手机/BOOX 真机截图）；不宣称真机通过。截图与真机结果由 saito 填写。
- 验证：`test/stage_v9_responsive_test.dart` 9 passed；`test/features/ocr/question_split_confirmation_screen_test.dart` 6 passed；受影响定向 6 个测试文件 33 passed（`R:\.toolchain\v9_targeted.log`）；`flutter analyze --no-pub` 0 error / 0 warning / 177 info（`R:\.toolchain\v9_analyze.log`）；全量 `flutter test --no-pub`：**937 passed / 3 skipped**（`R:\.toolchain\v9_full_test.log`）。
- 未覆盖/边界：拍照页、框选页、题干核对页的材料编辑对话框未新增手机尺寸 widget 测试；框选几何/手柄已有既有测试（`test/features/capture/crop_screen_test.dart`）但非本次手机全流程截图；非手机端真机验证。无 Key/学生原文进入日志。

## 待办项

- 全阶段真机结果与手机尺寸截图由 saito 填写；日志不得含 Key/学生原文。
