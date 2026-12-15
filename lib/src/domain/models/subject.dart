import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

enum Subject {
  unknown('学科待确认', CupertinoIcons.question, Colors.grey),
  chinese('语文', CupertinoIcons.doc_text, Color(0xFF16A34A)),
  math('数学', CupertinoIcons.function, Color(0xFF6366F1)),
  english('英语', CupertinoIcons.textformat_abc, Color(0xFFD97706)),
  physics('物理', CupertinoIcons.bolt, Color(0xFFEA580C)),
  chemistry('化学', CupertinoIcons.flame, Color(0xFF7C3AED)),
  biology('生物', CupertinoIcons.leaf_arrow_circlepath, Color(0xFF16A34A)),
  history('历史', CupertinoIcons.book, Color(0xFFD97706)),
  geography('地理', CupertinoIcons.globe, Color(0xFF6366F1)),
  politics('政治', CupertinoIcons.building_2_fill, Color(0xFF7C3AED)),
  science('科学', CupertinoIcons.lightbulb, Color(0xFFEA580C)),
  morality('道德与法治', CupertinoIcons.heart, Color(0xFF0E7490)),
  custom('自定义', CupertinoIcons.question, Colors.grey);

  const Subject(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;

  static List<Subject> get selectableValues =>
      values.where((subject) => subject != Subject.unknown).toList();
}

/// 把界面科目枚举映射为 taxonomy 的 `subjects.subject_id`（保存/分类兜底用）。
///
/// 政治按学段拆分：小学（1–6 年级）属于道德与法治（morality），
/// 初中及以上属于思想政治（politics）。年级未知时保留旧的 politics 映射。
String? taxonomySubjectIdFor(Subject subject, {int? grade}) {
  switch (subject) {
    case Subject.chinese:
      return 'chinese';
    case Subject.math:
      return 'math';
    case Subject.english:
      return 'english';
    case Subject.physics:
      return 'physics';
    case Subject.chemistry:
      return 'chemistry';
    case Subject.biology:
      return 'biology';
    case Subject.history:
      return 'history';
    case Subject.geography:
      return 'geography';
    case Subject.science:
      return 'science';
    case Subject.morality:
      return 'morality';
    case Subject.politics:
      if (grade == null) return 'politics';
      return grade >= 10 ? 'politics' : 'morality';
    case Subject.unknown:
    case Subject.custom:
      return null;
  }
}

/// 从数据库里保存的科目文本（中文名、枚举名、历史旧名）解析 taxonomy subject_id。
String? taxonomySubjectIdFromName(String? value, {int? grade}) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return null;
  switch (text) {
    case 'chinese':
    case '语文':
      return 'chinese';
    case 'math':
    case '数学':
      return 'math';
    case 'english':
    case '英语':
      return 'english';
    case 'physics':
    case '物理':
      return 'physics';
    case 'chemistry':
    case '化学':
      return 'chemistry';
    case 'biology':
    case '生物':
      return 'biology';
    case 'history':
    case '历史':
      return 'history';
    case 'geography':
    case '地理':
      return 'geography';
    case 'science':
    case '科学':
      return 'science';
    case 'morality':
    case '道德与法治':
      return 'morality';
    case 'politics':
    case '思想政治':
      return grade == null ? null : (grade >= 10 ? 'politics' : 'morality');
    case '政治':
      return grade == null ? null : (grade >= 10 ? 'politics' : 'morality');
  }
  for (final subject in Subject.values) {
    if (subject.name == text || subject.label == text) {
      return taxonomySubjectIdFor(subject, grade: grade);
    }
  }
  return null;
}

/// 仅按文本（年级未知）把科目名/枚举名归一化为 taxonomy subject_id。
String? normalizeTaxonomySubjectIdText(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return null;
  switch (text) {
    case 'chinese':
    case '语文':
      return 'chinese';
    case 'math':
    case '数学':
      return 'math';
    case 'english':
    case '英语':
      return 'english';
    case 'physics':
    case '物理':
      return 'physics';
    case 'chemistry':
    case '化学':
      return 'chemistry';
    case 'biology':
    case '生物':
      return 'biology';
    case 'history':
    case '历史':
      return 'history';
    case 'geography':
    case '地理':
      return 'geography';
    case 'science':
    case '科学':
      return 'science';
    case 'morality':
    case '道德与法治':
      return 'morality';
    case 'politics':
    case '思想政治':
    case '政治':
      return 'politics';
  }
  for (final subject in Subject.values) {
    if (subject.name == text || subject.label == text) {
      return taxonomySubjectIdFor(subject, grade: 12);
    }
  }
  return null;
}
