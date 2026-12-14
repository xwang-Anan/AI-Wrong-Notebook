import 'package:flutter/material.dart';

import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

/// 7.15：材料题阅读材料卡片 —— 同一材料的多个小问共用一张原文卡片。
class PaperMaterialCard extends StatelessWidget {
  const PaperMaterialCard({
    super.key,
    required this.snapshot,
    required this.count,
  });

  final Map<String, dynamic> snapshot;

  /// 该材料下的小问数量。
  final int count;

  @override
  Widget build(BuildContext context) {
    final title = PaperSnapshot.materialTitle(snapshot);
    final text = PaperSnapshot.materialText(snapshot);
    final pages = PaperSnapshot.materialPages(snapshot);
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.standard,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text(
                '阅读材料',
                style: TextStyle(
                  fontSize: AppFontSizes.label,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                '共 $count 小问',
                style: const TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: AppColors.inkSecondary,
                ),
              ),
            ],
          ),
          if (title.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(
              title,
              style: AppTextStyles.bodyStrong(color: AppColors.ink),
            ),
          ],
          if (text.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(text, style: AppTextStyles.body(color: AppColors.ink)),
          ],
          if (pages.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '材料共 ${pages.length} 页（原页已随材料保存）',
              style: AppTextStyles.caption(color: AppColors.inkSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
