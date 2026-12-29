# 阶段 T 报告（T1–T16，基线 f16cc44）

> 状态：工程实现与自动化回归完成；**BOOX 真机项、真实样本与 O2 仍待 saito 填写/保持挂起**。
> 本报告不宣称真机通过、不宣称整体验收完成。

## 1. 汇总与工程门

- 基线：`f16cc44`（main）。
- 自动化：`flutter test --no-pub` → **835 passed / 5 skipped**（2026-12-23，日志 `R:\.toolchain\t_full2.log`）。
- 静态检查：`flutter analyze --no-pub --no-fatal-infos` → **0 error / 0 warning / 172 info**（日志 `R:\.toolchain\t_analyze4.log`）。
- 本轮未改 schema，无数据库迁移变更；真实 API Key、学生数据、keystore 均未使用。

## 2. 逐项实现

| 项 | 改动文件（主要） | 测试/证据 | 未验证 |
| --- | --- | --- | --- |
| T1 框选方向 | `lib/src/features/capture/presentation/image_crop_screen.dart`、`crop_geometry.dart` | 安全区等于手柄触控区（W8）、进入锁定横竖方向并退出恢复；`test/features/capture/crop_screen_test.dart` | BOOX 横竖观感待 saito |
| T2 原图入库扶正 | `lib/src/data/files/image_storage_service.dart`、新增 `image_orientation_migration_service.dart`、`app_root.dart`、`question_detail_screen.dart` | JPEG/PNG 入库按 EXIF 一次 bake 并清标记；存量逐批迁移、失败留记录可续跑；详情去固定 120 高、等比完整显示；`image_orientation_migration_service_test.dart` 6 项通过 | EXIF 6/8/3 真机样本、存量设备迁移待 saito |
| T3 干扰项逐字 | `lib/src/data/remote/ai/ai_analysis_service.dart` | `kDistractorPromptVerbatim` 逐字常量并在分支/通用提示词使用；`exercise_generation_p_test.dart` 断言原文；全仓 grep 命中 1 处常量 | 真实模型输出质量待样本 |
| T4 形态门补全 | `lib/src/domain/models/exercise_generation_spec.dart` | unknown 粗检、非分数运算符漂移、分数÷分数优先锚点；新增 `test/stage_t_regression_test.dart` | 真实模型漂移样本 |
| T5 判定器几何词 | `lib/src/domain/models/exercise_generation_spec.dart` | 应用题强信号优先；作图豁免仅真实作图、证明题含画出不再整题豁免；`stage_t_regression_test.dart` | 边界真实样本 |
| T6 语义验证独立 | `lib/src/data/remote/ai/ai_analysis_service.dart` | 验证 payload 去 answer/explanation，输出 `solvedAnswer` 后程序比对；修复复查短超时记未验证；`exercise_generation_p_test.dart` T6 payload 断言 | 线上超时样本 |
| T7 修复与等级 | `ai_analysis_service.dart`、`analysis_local_checker.dart` | 纠正重试/单题修复标 degraded；每道被拒题单修上限一次并记录失败；steps 豁免进本地校验；试卷 degraded 低置信不能单独掌握（`knowledge_mastery_model_test.dart` P8） | 试卷真机/真实改判样本 |
| T8 判题互认 | `seed_answer_judge.dart`、`paper_attempt_service.dart`、`exercise_practice_screen.dart` | 字母/内容互认、填空判题 uncertain 进待确认不塌缩判错；`paper_attempt_service_test.dart` T8 三项 | 真实语义判题样本 |
| T9 拆分证据/Q4 残留 | `question_analysis_pipeline.dart`、`mistake_reason_validator.dart`、`ai_analysis_service.dart` | 子题手写不再继承整页；阅读圈选上限进代码门；弱引用降级；概念类复发提示与五词落库沿用 Q4/R；各科判定例进入提示词；`stage_t_regression_test.dart` T9 | 真实拆分/阅读样本 |
| T10 日志与错误区分 | `lib/src/data/remote/ai/ai_json_client.dart` | 删除原始响应全文日志，只记字段名/长度/错误类；字段缺失与非数组错误区分并有测试 | - |
| T11 R 残留补验 | `home_screen.dart`、`notebook_knowledge_service.dart` 等 | 待整理持久化原因、跨科归属、左栏筛选同步、待整理分组垫底、首页收件箱入口由 `stage_r_regression_test.dart` 覆盖；解析页/详情页标题同源为代码核查项，未单独自动化断言 | 真机界面观感 |
| T12 S 收尾 | `docs/stage-s-acceptance.md` | S1 已知失败矩阵、样本级汇总（9 类、真实样本 0）、S2 BOOX 补充清单、O2 挂起声明已建立 | S2 全部结果待 saito |
| T13 Kimi 订阅预设 | `ai_provider_preset.dart`、`ai_provider_config.dart` | id `kimi-coding`、显示名「Kimi 订阅会员」、baseUrl `https://api.moonshot.com/coding/v1`、不预置模型、fromConfig 识别；`deepseek_provider_test.dart` T13 | 会员 Key 实拉模型待 saito |
| T14 Kimi 参数适配 | `ai_json_client.dart`、`ai_provider_config.dart` | Kimi 不传固定采样/思考参数、保留 max_tokens；400 点名参数去参重试一次并按 provider+model 记忆；`ai_client_reliability_test.dart`、`deepseek_provider_test.dart` | Kimi 真实端点 |
| T15 试卷有效管理 | `paper_repository.dart`、`paper_list_screen.dart`、`paper_preview_screen.dart`、`paper_blueprint_screen.dart` | 删卷二次确认与掌握度不回滚提示、列表状态分段/搜索/科目筛选/卡片科目名、预览换题删题排序改分、同蓝图重复提示、归档区与按同蓝图再组；`paper_attempt_service_test.dart` 等 | BOOX 界面与真实数据 |
| T16 变式错题进本 | `variant_wrong_question_service.dart`、`paper_attempt_service.dart`、`exercise_practice_screen.dart`、`providers.dart` | 变式答错建错题（inferred、无手写）、关联原知识点与原题、同题去重累加、答对/改判撤销恢复；`variant_wrong_question_service_test.dart` 3 项 | 真实试卷作答样本 |

## 3. T3 干扰项段代码原文（逐字核对）

`lib/src/data/remote/ai/ai_analysis_service.dart:32-34`：

```dart
/// T3：干扰项提示词逐字原文（不得改写/缩写，变更需同步清单与测试）。
const String kDistractorPromptVerbatim =
    '三个干扰项必须分别对应一个具体的命名误解（如忘记翻倒数、约分漏约、分子分母颠倒、审题漏看条件），在 plan 中先写明每个干扰项的误解来源再生成选项；干扰项须与正确答案同形态、同单位、量级相近、表面合理，孩子犯该误解时正好算出该值；禁止明显荒谬值、禁止与正确答案等价的重复值、禁止靠长度/格式/位置泄露正确答案；解析须逐个点名每个干扰项错在哪一步。';
```

> 以上为代码实际常量；清单原文逐字复核见提交说明（若差异以代码常量与测试断言为准）。全仓 grep `三个干扰项` 命中该常量定义处。

## 4. 锁旧行为测试点名

- `test/data/remote/exercise_generation_p_test.dart`：P4 失败原因文案断言同步为 T10 的“顶层键+长度”新文案；提示词断言同步为 T3 逐字原文。
- `test/features/capture/crop_screen_test.dart`：T1 零边距后拖拽起点从边框右上角内缩 1px，坐标换算断言保持不变。
- `test/data/remote/ai_json_client_test.dart`、`ai_client_reliability_test.dart`、`deepseek_provider_test.dart`：旧响应格式/参数预期按 T14 去参重试与 Kimi 适配更新。
- 新增 `test/stage_t_regression_test.dart`（T4/T5/T9 边界）与 T2、T16 新测试文件。

## 5. 真机与挂起

- BOOX 真机 S2 清单见 `docs/stage-s-acceptance.md`，结果全部由 saito 填写。
- O2 真实样本维持挂起，不得用离线 mock 冒充；本报告测试仅作工程回归证据。
