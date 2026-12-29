# W3 自动复核入队路径清单

| 产生待复核解析的路径 | 入队点 |
|---|---|
| 拆题确认保存 | question_split_confirmation_screen enqueueAutomaticAll |
| 单题保存确认 | question_save_confirmation_screen enqueueAutomatic |
| 待整理箱保存 | inbox_screen enqueueAutomatic |
| 其他持久化路径（追问修订/导入/试卷变式入库） | 豁免本会话入队理由：解析经各自管线已做一致性检查；若落库后仍为 reviewing/needsReview，analysisReviewServiceProvider 创建时 resumePending 全量扫描入队，不等下次启动之外的额外触发 |
| 进程重启恢复 | providers 创建 service 时 resumePending |

双门放行见 ai_analysis_service _applyConsistencyVerification。
