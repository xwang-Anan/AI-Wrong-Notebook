# 阶段 O 汇总：真实证据门、提交记录、测试与未验证项（O4）

> **状态：O1 / O2 / O3 真机与真实样本证据未齐，阶段 6 / 6.7 与本轮整体验收保持“未完成”。** 本文是 O4 汇总与证据索引入口，不替 saito 填写任何实测数值，不把自动化测试当作真机样本结果。本阶段只准备采集清单与记录模板，并登记最新候选构建。

## 1. 逐阶段提交记录（本轮整改）

| 范围 | 提交 | 说明 |
| --- | --- | --- |
| A–I | `351a12b` | 完成 A-I 阶段整改与 BOOX 墨水屏适配，更新项目说明 |
| J1–J9 | `8cb207b` | 分类 400 降级、知识点结构化与提示词温度、字段 JSON 兼容、mistakeRelated 与提示词保护 |
| J-b（J10–J11） | `39165de` | 计算题分支与形态约束、题型判定/锚点/分支提示、语义验证与生成等级、掌握度/组卷/试卷同步 |
| K（K1–K8） | `9f26c14` | 手写/批改三部分提取、结构化错因与门槛、本地步骤校验、统计与自动复核 |
| L（L1–L7） | `4aaf9a8` | 知识点上位与左栏两级、卡片/详情展示分层 |
| M（M1–M4） | `988cb1b` | 自研固定框选与图像裁剪，移除 image_cropper |
| N（N1–N4） | `6a52e88` | 今日复习队列、可行动统计、收件箱聚合、学段归档与范围组卷 |
| O（本提交） | 本次提交（`git log -1` 可查） | O1–O3 证据采集模板、O4 汇总、候选构建版本号 1.0.0+10 |

说明：上一阶段的提交与测试均单独提交、单独汇报；历史基线、阶段边界见上表。未执行 `git push`、未打 tag、未发布 Release。

## 2. 测试与构建结果

- 阶段 N 基线（也是当前 O 文档提交前的最新完整复验基线）：
  - `flutter test --reporter compact`：**757 通过 / 5 跳过 / 0 失败**（exit 0）。
  - `flutter analyze --no-pub --no-fatal-infos`：**0 error / 0 warning**，158 条既有 info。
- 各阶段新增/相关回归测试文件：
  - J-b：`test/data/remote/exercise_generation_stage_jb_test.dart`、`test/stage_j_regression_test.dart`（含 J10 分数计算回归）。
  - K：`test/stage_k_test.dart`、`test/data/services/analysis_review_service_test.dart`（含 K6 统计/K8 自动复核）。
  - L：`test/stage_l_regression_test.dart`（左栏两级、卡片截断、详情三态、联动筛选）。
  - M：`test/features/capture/crop_screen_test.dart`（坐标换算、EXIF 方向、触控命中、拖拽/最小框选、一行题尺寸）。
  - N：`test/stage_n_regression_test.dart`、更新后的 `test/features/home/home_stats_navigation_test.dart`。
- 当前候选 APK（O1/O3 安装用）：`dist/ai-wrong-notebook-1.0.0-eink-arm64-20261222-0033.apk`，版本 **1.0.0+10**，35,181,931 bytes，SHA-256 `BEEE219D9D63DE5D922E2D38C276D1F6B8EF604B5789580DA4EACE7122411974`；由 `build_apk.bat` 以 arm64 release 构建成功（Gradle 57.2s）。
- 构建与自动化结果仅证明代码/引擎可构建与回归通过，**不等于 BOOX 真机验收**。

## 3. 未验证项清单（必须保留，不得删改方向）

### O1 上轮 E 证据（待 saito 真机）
- BOOX 延迟基线（E1：旧基线 +7 vs 当前候选 +10 的同组 ≥10 题 `[AiTiming]` 分段耗时与中位数）——未采集。
- 覆盖安装升级（E3：+7/+8/+9 → +10 覆盖安装、schema 15→18 累进迁移前后题目/练习/图片/知识点关联/先修边/自建记录/设置核对）——未实测。
- 待整理 pending 原因原文（收件箱“分类待确认”的 `reasons` 原文）——未采集。
- 采集模板与口径：`docs/stage-e-evidence.md`（含 O1 专项 3.1 节）。

### O2 真实样本 A/B 与出题统计（待 saito 样本，挂起）
- 六类（计算/应用/几何/字词/拼写/阅读）各 3–5 个真实样本的同题两次解析 A/B 对比、错误证据级别标注（confirmed/inferred/disagreement_notes_empty）——未提供。
- 每类样本的出题统计（一次生成成功率、修复一次后成功率、空数组率、形态漂移率、生成等级分布）——未统计。
- 采集模板：`docs/stage-o2-sample-evidence.md`。离线/自动化测试不能冒充真实样本成功率。
- 该项按计划挂起，不阻塞 J–N 阶段实施；但会阻止 O 阶段与整体验收完成。

### O3 BOOX 真机验收（待 saito 真机）
- M 框选：照片不被拖走、单行题可框选、手写笔跟手、横竖屏适配、取消/确认——未真机验证。
- L 左栏两级折叠/计数、卡片截断、详情页三态——未真机验证。
- N 归档开关与复习队列/统计联动——未真机验证。
- 采集清单：`docs/stage-o3-boox-evidence.md`；8.6/8.7 总体验收仍见 `docs/boox-tab10c-pro-acceptance.md`。

### 其他未验证/限制
- 阶段 O 未完成，不得宣称阶段 6 / 6.7 或本轮完成。
- `dist/` 中 20261214–20261217 的 APK 为历史版本，不包含 M/N 最新改动；O1/O3 请使用 20261222-0033 的 +10 候选。
- 新候选未在 BOOX 上安装过；无法确认设备端实际延迟、刷新残影、手写笔坐标手感或真实分类回归结果。

## 4. 证据提交与回填方式

1. 按 `docs/stage-e-evidence.md`、`docs/stage-o2-sample-evidence.md`、`docs/stage-o3-boox-evidence.md` 填写真实记录（只填文本/表格，照片/数据库/密钥放本地，不提交 git）。
2. 回填时在对应文档中保留原始原因/原文与分母口径；无法判定写“无法判定”，不得代填。
3. 证据齐全后更新本报告“未验证项清单”和 E4 勾选；在得到用户明确确认前，阶段 6/6.7 与本轮整体验收保持未完成。
