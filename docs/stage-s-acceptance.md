# 阶段 S 验收收尾（T12）：已知失败回归矩阵与 BOOX 补充清单

> 状态：**S1 自动化回归见下表；S2 真机项全部待 saito 在 BOOX Tab10C Pro 上填写**。
> 本文件只汇总已知失败/风险与工程回归证据，样本不代表典型性，不宣称代表性成功率，不替代真实样本或真机结果。
> O2 真实样本未到齐，继续挂起；不得用离线 mock 冒充真实样本。
> 样本级汇总：S1 共 9 类题型/链路，真实样本 0（O2 挂起），真机填写 0 项（S2 全部待 saito）。

## S1 已知失败回归矩阵（按题型汇总）

| 题型/链路 | 已知失败或风险 | 本轮修复与回归证据 | 证据等级 | 真实样本/真机 |
| --- | --- | --- | --- | --- |
| 选择题 | 干扰项提示词多次缺失；选项由字母/内容不互认；试卷改判不同步 | `kDistractorPromptVerbatim` 逐字原文（T3）；`choiceAnswerViolation` 选项等价；`SeedAnswerJudge`/练习页互认；`test/data/services/variant_wrong_question_service_test.dart`、`test/data/remote/exercise_generation_p_test.dart` | 自动化 | 待 saito 样本 |
| 判断题 | 曾被排除在四选项选择题之外 | 默认四选项化与输出型例外门；`test/data/remote/exercise_generation_p_test.dart`、`test/data/remote/exercise_generation_stage_jb_test.dart` | 自动化 | 待 saito 样本 |
| 证明题/作图题 | 几何词误吞应用题；“画出/作图”整题豁免过宽 | 应用题强信号优先；证明题不再整题豁免；`test/data/remote/exercise_generation_stage_i_test.dart`、`test/data/remote/exercise_generation_p_test.dart` | 自动化 | 待 saito 样本 |
| 计算题/填空题 | 曾对 generic/unknown 直接放行；非分数运算符漂移；分数÷分数误锚 | 形态粗检（generic/unknown 也拦截）、运算符漂移拦截、分数锚点优先；`test/data/remote/exercise_generation_p_test.dart`、`test/data/remote/exercise_generation_stage_jb_test.dart`、`test/stage_t_regression_test.dart` | 自动化 | 待 saito 样本 |
| 应用题 | 几何词优先导致“画出长方形求面积”误判 | 应用题强信号优先于几何词；分类器矩阵测试；`test/stage_t_regression_test.dart` | 自动化 | 待 saito 样本 |
| 识题/拆分 | 拆分整页手写继承串题；阅读圈选 evidence 超限；弱引用未降级 | 子题手写隔离、切空强制 inferred、单编号归属、复发集收窄、引用门槛收紧、阅读 evidence 上限进代码门；`test/stage_t_regression_test.dart`、`test/stage_u_regression_test.dart`、`test/stage_k_test.dart` | 自动化 | 待 saito 样本 |
| 框选 | 横拍照片缩小、上下栏挤压、方向固定 | 方向跟随照片并锁定/恢复、安全区等于手柄触控区（W8）；`test/features/capture/crop_screen_test.dart`、`test/stage_u_regression_test.dart` | 自动化｜真机观感待填 | 待 saito |
| 原图入库/展示 | EXIF Orientation 未 bake、详情固定高 120 导致横躺存图 | JPEG/PNG 入库一次性扶正并清零原始方向标记；存量迁移可续跑；详情按宽等比完整显示；`image_orientation_migration_service_test.dart` | 自动化｜真机待填 | 待 saito |
| 试卷管理/变式错题 | 删卷/换题/排序/归档/筛选缺口；变式答错未进错题本 | 仓库与预览页生命周期操作；变式错题建题、去重、改判撤销/恢复；`paper_attempt_service_test.dart`、`variant_wrong_question_service_test.dart` | 自动化 | 待 saito 样本 |

> 说明：上表“证据等级”只描述自动化测试/静态断言级别；它不等于 BOOX 真机通过，也不等于真实样本成功率。
> 当前全量测试与 analyze 结果见最新阶段报告（`docs/stage-u-report.md` / `docs/stage-v-report.md`）与实际提交说明为准；本矩阵只列已知失败回归项，不把旧阶段宣称当成本阶段结果。

## S2 BOOX 真机补充清单（8.6 冒烟 / 显示验收增量）

设备：BOOX Tab10C Pro；系统版本 `<填写>`；候选包版本/哈希 `<填写>`；操作人 `<填写>`；日期 `<填写>`。

| 序号 | 检查点 | 操作与判定 | 结果（通过/失败/待测） | 证据文件 | 备注 |
| --- | --- | --- | --- | --- | --- |
| S2-1 | 选择题作答 | 选择题四选项可读、可点选；字母/内容判题在断网/本地归一场景表现正确 | 待测 | `<填写>` | |
| S2-2 | 判题改判 | 家长改判错题/变式题可撤销或恢复对应记录，掌握度同步重算且有可见反馈 | 待测 | `<填写>` | |
| S2-3 | 框选方向 | 横拍照片进入框选为横屏、竖拍为竖屏；安全区等于手柄触控区、控件占位、整图完整可见不裁切；退出恢复方向策略 | 待测 | `<填写>` | |
| S2-4 | 照片扶正 | EXIF 6/8/3 样本入库/展示/点击放大均正向；存量迁移后不重复旋转、失败可续跑 | 待测 | `<填写>` | |

## 挂起与禁止项

- O2 真实样本：**挂起**，不得用本文件自动化表格填入 O2 模板冒充真实样本。
- 未填写 S2/S1 真实样本前，不得宣称 BOOX 真机验收通过、阶段整体完成或代表性成功率。
