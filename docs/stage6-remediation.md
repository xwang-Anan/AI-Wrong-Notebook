# 阶段 6 整改记录（2026-12-15）

本次整改覆盖《待整改清单.md》阶段 6 的 6.1–6.7，改动均限制在 AI 解析稳定性、可靠性与错题图片处理范围内。

> 真机验收（E1 延迟基线、E2 同组样本回归、E3 旧库覆盖安装）的采集步骤与记录表见 [`stage-e-evidence.md`](stage-e-evidence.md)；在真机证据齐全前，阶段 6.7 与阶段 6 均不视为完成验收。

## 6.1 材料识别与材料题

- `MaterialService` 在创建、加页、删页、换序、更新 OCR 后刷新材料级 OCR 汇总与状态（`done/partial/pending/failed`），不覆盖用户手动修正的页文本。
- 材料指纹按页序计算，列表查询在数据库侧过滤后再 `limit`；材料上下文格式化为单份全文并保留页码。
- 被删除题目的引用计数过滤软删除记录；页 OCR 以图片哈希缓存。

## 6.2 做卷与作答草稿

- `PaperAttemptService` 持久化作答草稿（`answersJson`、`currentIndex`、`lastActivityAt`），60 秒宽限内不自动放弃，支持崩溃后恢复。
- 提交使用事务与条件更新，避免并发重复提交；自评不推进复习计划；仅 `context == 'review'` 的作答推进计划。

## 6.3 题目批量操作

- `QuestionBatchService.changeSubject` 在事务中清理非锁定知识关联并触发重新分类。
- 知识点关联校验存在、启用、未隐藏且科目匹配，返回真实处理数量。

## 6.4 / 6.5 掌握度与复习

- 作答、掌握度与复习计划更新事务化。
- 到期题目按 `nextReviewAt` 调度；薄弱点证据支持按题目集合与时间段过滤。
- 自评权重 0.3 且不推进计划；同日重复答对不翻倍加分；掌握度点数与得分率分开统计。
- 学科分析按作答 id 去重，并按学年过滤题目与作答。

## 6.6 AI 调用可靠性

- `AiJsonClient` 仅对可重试错误重试（429、5xx、连接失败；4xx 与仅连接超时不重试），支持 `Retry-After` 与退避抖动。
- `baseUrl` 兼容传入完整 `/chat/completions`；按服务商能力使用 JSON mode，失败可回退。
- 新增 `listModels()` 与 `chatTextStreaming()`（SSE 增量解码，处理多字节 UTF-8 跨块）。
- 默认关闭思考（`thinkingEnabled=false`、`reasoningEffort='low'`），开启思考时才提高输出上限；服务商配置事务化保存，API Key 仅在安全存储中读写。
- 连接测试、模型刷新、保存前校验完善；新增 `ai_client_reliability_test.dart`、`ai_streaming_test.dart` 覆盖。

## 6.7 图片处理、流式体验与墨水屏显示

- 新增 `ImageProcessingService`：上传图压缩（长边 1800、JPEG 80、彩色）、灰度展示图（JPEG 82）、黑白二值 PNG（自适应阈值）；按 SHA-256 缓存上传图，失败回退原图并记录原因与计数。
- AI 分析读取上传版图片；拆题候选与批量分析限制并发（≤3），阶段耗时通过 `AiTiming` 记录（无敏感内容）。
- 识题完成即触发知识点分类，与解析并行；后台队列与直连解析都支持识题文本回调。
- 识别后先展示识题文本卡片，解析结果（`analysisDone`）完成后才显示完整解析；解析流式文本按 1200ms 间隔刷新，适配墨水屏减少刷新；流式中断/取消/重试不落库残缺内容，保留已识别题目文本用于核对。
- 新增 `AnalysisStreamHub` 按题目 id 广播流式文本；新增 `question_image_post_processor.dart`：保存时生成 `display_<id>.jpg` 灰度展示图，默认删除彩色原图并将题目图片指向展示图；材料题、待分类/低可信度、OCR 为空或用户选择保留原图时保留原图；处理结果写入最多 200 条审计记录，提供存量题目可续跑迁移。
- `QuestionRecord` 新增 `displayImagePath`，数据库 schema 升级至 v12（迁移保留旧数据），展示页与全屏查看优先使用展示图。
- 全屏查看默认灰度、记住选择，可切换黑白二值（现场生成并缓存）与增强；设置页新增保留原图与图片显示方式开关。
- 提示词保持稳定前缀（基础提示词在前，动态学生档案追加在后），便于缓存复用。
- 新增测试：`image_processing_service_test.dart`、`question_image_post_processor_test.dart`、`ai_streaming_test.dart`、`analysis_stream_hub_test.dart`，并更新相关既有测试。

## 验证结果

- 静态分析：`flutter analyze` 0 error / 0 warning（144 条 info）。
- 自动化测试：`flutter test` 612 通过 / 4 跳过 / 0 失败。
- 构建：`build_apk.bat` 成功，release APK 34,573,174 字节（约 33.0MB），
  `dist/ai-wrong-notebook-1.0.0-eink-arm64-20261216-0010.apk`，
  SHA-256 `C9443482E24EA68EBC6222F74C60DE08D2B6528267F413D3383D33277454F050`。
- 实机安装修复：`versionCode` 提升至 7（`1.0.0+7`），避免覆盖旧版 1.0.5（versionCode 6）时被系统按版本降级拒绝；
  显式开启 v2/v3 APK 签名（`enableV2Signing`/`enableV3Signing`，v1 因 minSdk 24 未生成）。

## 回滚说明

- 阶段 5–6 改动在本次提交中；如需回滚到阶段 4 之后状态，可 `git revert` 该提交或重置至 `2c57576`（阶段 1–4 + CI 签名修复）。
- 阶段 6 的数据库 schema 变更（v11→v12）只新增列，回滚前需先导出备份。
