# 阶段 U 修复报告（U1–U11）

- 基线：`6176d56`（阶段 T）
- 范围：`C:\Users\Wang Xin\Downloads\AI-Wrong-Notebook-U阶段修复提交包-11项单文件版.md`
- 纪律：单阶段提交后停下汇报；禁止静默失败；真机结果由 saito 填写，不冒充真机通过；O2 真实样本继续挂起；未验证项明确标注。

## 验证结果

| 检查 | 结果 | 证据 |
|---|---|---|
| `flutter analyze --no-pub` | 0 error / 0 warning / 174 info（原有 info 规则，exit 1 因 info） | `R:\.toolchain\u_analyze_final3.log` |
| `flutter test` 全量 | **860 passed / 5 skipped** | `R:\.toolchain\u_full_final2.log` |
| 针对性 U 测试 | 全部通过 | `stage_u_regression_test.dart`、`ai_json_client_test.dart`、`mastery_service_test.dart`、`image_orientation_migration_service_test.dart`、`paper_attempt_service_test.dart`、`variant_wrong_question_service_test.dart` 等 |

## 逐项落地

| 项 | 代码/测试证据 | 状态与边界 |
|---|---|---|
| U1 前置任务真因与参数毒化 | `analysis_job_queue_executor.dart` 依赖失败透传原始错误；`ai_analysis_service.dart` 提取失败保留服务端/HTTP 真因，DeepSeek 提取请求恒带 `thinking: disabled`；`ai_json_client.dart` 参数限制只接受明确点名且非关键的参数，不再记忆 `thinking`/`max_tokens`，新增 `clearParameterRestrictions`；`provider_config_screen.dart` 增加清除限制入口与切换预设未保存提示；`analysis_loading_screen.dart` 重试走整条分析链。测试：`test/domain/services/analysis_job_queue_executor_test.dart`、`test/data/remote/ai_json_client_test.dart`、`test/features/settings/provider_config_screen_test.dart` | 自动化已覆盖；真机 400/404/断网界面恢复待 saito |
| U2 拍题方向 | 新增 `capture_orientation.dart` 公共方向锁；`image_crop_screen.dart`、`question_save_confirmation_screen.dart`、`question_split_confirmation_screen.dart`、`analysis_loading_screen.dart` 接入；离开拍题流程恢复方向。测试：`test/stage_u_regression_test.dart` 的 U2 用例 | 自动化覆盖锁/恢复逻辑；横拍整链路真机待 saito |
| U3 框选安全区 | `crop_geometry.dart` 初始四角内缩/重置安全框；`image_crop_screen.dart` 上下控件占位、左右 36dp 安全边距、手柄触控区布局；`test/stage_u_regression_test.dart` U3 + 既有 crop_geometry 测试 | 代码/单测已覆盖；真机四角可拖、左手势返回待 saito |
| U4 Kimi URL | `ai_provider_preset.dart` 预设逐字 `https://api.kimi.com/coding/v1`；`ai_provider_config.dart` `fromConfig`/`effectiveBaseUrl` 兼容旧 `api.moonshot.com/coding/v1` 并迁移；`drift_settings_repository.dart`/`shared_prefs_settings_repository.dart` 保存时自动改写。测试：`test/domain/models/ai_provider_config_test.dart`、`test/domain/ai_provider_config_test.dart`、`test/features/settings/provider_config_screen_test.dart` | 自动化已覆盖；真实 Kimi Key 拉模型待 saito |
| U5 拆分证据 | 新增 `split_handwriting_slicer.dart`；`ai_analysis_service.dart` 按子题切分手写，无法确认归属留空并由下游按 `inferred`；复发概念集收窄；`test/stage_u_regression_test.dart`、`test/stage_r_regression_test.dart` | 自动化已覆盖；真实多题手写切分样本待验证 |
| U6 迁移安全 | `image_storage_service.dart`/`image_orientation_migration_service.dart` 临时文件+rename 原子覆写、失败保留原图、清 EXIF、临时文件清理；`app_root.dart` 首启后台分批、不阻塞；`app_analysis_job_runner.dart` 迁移调度；解析页图片等比显示。测试：`test/data/services/image_orientation_migration_service_test.dart` | 自动化已覆盖；大批量首启与真机中断恢复待 saito |
| U7 修复上限与掌握 | `ai_analysis_service.dart` 代码门已修复题跳过语义二次修复；每题修复合并计数；`mastery_service.dart` 试卷低置信回查。测试：`test/stage_t_regression_test.dart`、`test/data/services/mastery_service_test.dart` | 自动化已覆盖；真实双重失败链路待验证 |
| U8 Kimi 参数补全 | `ai_json_client.dart` 流式 400 去参降级并记忆；`ai_provider_config.dart`/`ai_analysis_service.dart` 冲突时 Kimi 地址优先判非 DeepSeek，DeepSeek 地址优先判 DeepSeek；Kimi 不发 temperature/thinking，`max_tokens` 保留；预设注明 Kimi 订阅模型不保证支持图片识题。测试：`test/data/remote/ai_streaming_test.dart`、`test/data/remote/ai_json_client_test.dart`、`test/data/remote/deepseek_provider_test.dart` | 流式模拟已覆盖；`response_format` 以 Kimi Code 文档核对为工程结论，真实端点与视觉能力待 saito |
| U9 试卷管理 | `paper_preview_screen.dart`/`paper_generation_service.dart`：删卷不回滚掌握、已完成卷禁止改卷面、再组排除上次已选；`paper_flow_widget_test.dart`、`paper_generation_service_test.dart` 覆盖分段/删卷/换题 | 自动化已覆盖；真机界面观感待 saito |
| U10 变式错题 | `variant_wrong_question_service.dart` 选项落库并可重做；`paper_attempt_service.dart` 判题改判入口、改判同步撤销/恢复变式错题且不整删错次；普通答对不删已有错题；`paper_result_screen.dart`/`paper_preview_screen.dart` 改判交互。测试：`test/data/services/variant_wrong_question_service_test.dart`、`test/data/services/paper_attempt_service_test.dart`、`test/features/papers/paper_flow_widget_test.dart` | 自动化已覆盖；真机试卷改判流程待 saito |
| U11 残留与报告 | 清除 AI 异常日志中的原始响应体（保留类型/长度）；补 T4 generic 粗检、T5 求证误判、T8 `45;77/3` 字面回归、T10 对象缺少题目字段、T11 待整理组垫底/首页收件箱入口、T12 样本级汇总；本报告按证据填写 | T11 解析页/详情页标题同源为代码核查项，无单独自动化断言；文档已修正 |

## 旧测试同步点名

- `test/data/services/question_analysis_pipeline_test.dart`：Q3 旧断言“每个候选继承整页手写、无手写也按 answerOnly/medium”；按 U5 改为按编号切分（无编号候选为空、`inferred`/`low`）。
- `test/data/services/variant_wrong_question_service_test.dart`、`test/data/services/paper_attempt_service_test.dart`：T16 旧断言“答对删除变式错题记录”；按 U10 改为普通答对保留、改判按单次错次撤销/恢复。
- `test/domain/models/ai_provider_config_test.dart`、`test/data/remote/deepseek_provider_test.dart`、`test/domain/ai_provider_config_test.dart`：T13 旧 Kimi 地址预期同步为 `https://api.kimi.com/coding/v1`，保留旧地址迁移断言。
- `test/data/remote/ai_json_client_test.dart`：T14 旧限制/参数断言按 U1/U8 的“只记忆明确非关键参数”同步。
- `test/data/services/paper_generation_service_test.dart`、`test/features/papers/paper_flow_widget_test.dart`：T15/U9 旧断言按“已完成卷锁定、再组排除上次已选”同步。
- `test/stage_r_regression_test.dart`：为验证待整理分组垫底，把首条待整理样本 `createdAt` 设为更早时间。

## Open / 未验证

- 所有真机项（U1 断网/400/404 界面恢复、U2 横拍整链路、U3 框选安全区、真机四问题）由 saito 填写，当前未宣称真机通过。
- O2 真实样本未到齐，继续挂起；当前没有真实样本代表性成功率。
- 阶段 U APK 在代码提交后重新构建并交付。
