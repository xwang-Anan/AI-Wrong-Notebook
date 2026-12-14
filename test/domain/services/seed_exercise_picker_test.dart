import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';
import 'package:smart_wrong_notebook/src/domain/services/seed_exercise_picker.dart';

SeedQuestionRow seed(
  String id,
  String difficulty, {
  bool active = true,
}) {
  return SeedQuestionRow(
    id: id,
    topicId: 'kp-1',
    difficulty: difficulty,
    type: 'choice',
    prompt: '题目 $id',
    explanation: '',
    hideChoiceText: false,
    fixedFromSource: false,
    unordered: false,
    taxonomyVersion: 'test',
    isActive: active,
  );
}

void main() {
  final candidates = <SeedQuestionRow>[
    seed('b1', 'basic'),
    seed('b2', 'basic'),
    seed('s1', 'standard'),
    seed('s2', 'standard'),
    seed('c1', 'challenge'),
    seed('c2', 'challenge'),
    seed('off', 'basic', active: false),
  ];

  test('薄弱优先基础题，已掌握优先挑战题', () {
    final weak = SeedExercisePicker.pick(
      candidates,
      band: MasteryBand.weak,
      count: 2,
      random: Random(1),
    );
    expect(weak.every((q) => q.difficulty == 'basic'), isTrue);

    final mastered = SeedExercisePicker.pick(
      candidates,
      band: MasteryBand.mastered,
      count: 2,
      random: Random(1),
    );
    expect(mastered.every((q) => q.difficulty == 'challenge'), isTrue);
  });

  test('只返回启用题，数量足够时不重复，最近做过的题最后才放开', () {
    final picked = SeedExercisePicker.pick(
      candidates,
      band: MasteryBand.developing,
      count: 2,
      recentIds: const {'s1', 's2'},
      random: Random(2),
    );
    expect(picked.length, 2);
    expect(picked.every((q) => q.isActive), isTrue);
    // 最近做过的 standard 题被延后，剩下的 fresh 只有 basic 题
    expect(picked.every((q) => q.difficulty == 'basic'), isTrue);
    expect(picked.any((q) => q.id == 'b1' || q.id == 'b2'), isTrue);
    expect(picked.map((q) => q.id).toSet().length, 2);

    final all = SeedExercisePicker.pick(candidates, band: MasteryBand.weak, count: 10);
    expect(all.length, 6); // off 被排除
    expect(all.every((q) => q.id != 'off'), isTrue);
  });

  test('候选不足时放开最近做过的题补齐', () {
    final picked = SeedExercisePicker.pick(
      candidates,
      band: MasteryBand.weak,
      count: 4,
      recentIds: const {'b1', 'b2', 's1', 's2', 'c1'},
      random: Random(3),
    );
    expect(picked.length, 4);
  });

  test('count<=0 或没有候选返回空列表', () {
    expect(SeedExercisePicker.pick(candidates, band: MasteryBand.weak, count: 0), isEmpty);
    expect(SeedExercisePicker.pick(const [], band: MasteryBand.weak), isEmpty);
  });

  test('同一随机种子结果可复现', () {
    final a = SeedExercisePicker.pick(candidates, band: MasteryBand.developing, count: 3, random: Random(42));
    final b = SeedExercisePicker.pick(candidates, band: MasteryBand.developing, count: 3, random: Random(42));
    expect(a.map((q) => q.id).toList(), b.map((q) => q.id).toList());
  });

  test('难度自适应：答对升一档，答错降一档，上下限钳制', () {
    expect(SeedExercisePicker.nextBand(MasteryBand.weak, true), MasteryBand.developing);
    expect(SeedExercisePicker.nextBand(MasteryBand.proficient, false), MasteryBand.developing);
    expect(SeedExercisePicker.nextBand(MasteryBand.weak, false), MasteryBand.weak);
    expect(SeedExercisePicker.nextBand(MasteryBand.mastered, true), MasteryBand.mastered);
  });
}
