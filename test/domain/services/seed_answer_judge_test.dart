import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/services/seed_answer_judge.dart';

void main() {
  test('选择题 key 与选项文本都可判对，并归一化全角/大小写', () {
    const choices = <SeedChoice>[
      SeedChoice(key: 'A', text: '4'),
      SeedChoice(key: 'B', text: '2'),
      SeedChoice(key: 'C', text: '一半'),
    ];
    const json = '[{"key":"A","text":"4"},{"key":"B","text":"2"},{"key":"C","text":"一半"}]';
    expect(SeedAnswerJudge.judge(answer: 'A', userAnswer: 'a', choices: choices), isTrue);
    expect(SeedAnswerJudge.judge(answer: 'A', userAnswer: 'Ａ', choices: choices), isTrue);
    expect(SeedAnswerJudge.judge(answer: 'A', userAnswer: 'B', choices: choices), isFalse);
    expect(SeedAnswerJudge.judge(answer: 'A', userAnswer: '4', choices: choices), isTrue);
    expect(SeedAnswerJudge.judge(answer: 'A', userAnswer: 'A. 4', choices: choices), isTrue);
    expect(SeedAnswerJudge.decodeChoices(json).length, 3);
  });

  test('数值题支持整数、小数、分数与百分数等值比较', () {
    expect(SeedAnswerJudge.judge(answer: '4', userAnswer: '4'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '4', userAnswer: '4个'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '4', userAnswer: '4.0'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '0.5', userAnswer: '1/2'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '0.5', userAnswer: '2分之1'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '12.5%', userAnswer: '0.125'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '12.5%', userAnswer: '12.5%'), isTrue);
    expect(SeedAnswerJudge.judge(answer: '0.5', userAnswer: '1/3'), isFalse);
    expect(SeedAnswerJudge.parseNumber('3分之2'), closeTo(2 / 3, 1e-9));
    expect(SeedAnswerJudge.parseNumber('abc'), isNull);
  });

  test('填空题支持多解 accept', () {
    expect(
      SeedAnswerJudge.judge(
        answer: '1/8',
        userAnswer: '8分之1',
        accept: const ['八分之一', '1/8'],
      ),
      isTrue,
    );
    expect(
      SeedAnswerJudge.judge(
        answer: '1/8',
        userAnswer: '八分之一',
        accept: const ['八分之一', '1/8'],
      ),
      isTrue,
    );
    expect(
      SeedAnswerJudge.judge(answer: '1/8', userAnswer: '16分之2'),
      isTrue,
    );
    expect(
      SeedAnswerJudge.judge(answer: '1/8', userAnswer: '16分之3'),
      isFalse,
    );
  });

  test('无序多空按分隔符切分排序后比较', () {
    expect(
      SeedAnswerJudge.judge(
        answer: 'b+a=a+b',
        userAnswer: 'a+b=b+a',
        unordered: true,
        accept: const ['a+b=b+a'],
      ),
      isTrue,
    );
    expect(
      SeedAnswerJudge.judge(
        answer: '3,4',
        userAnswer: '4，3',
        unordered: true,
      ),
      isTrue,
    );
    expect(
      SeedAnswerJudge.judge(answer: '3,4', userAnswer: '3,5', unordered: true),
      isFalse,
    );
  });

  test('空作答或仅空白视为错误', () {
    expect(SeedAnswerJudge.judge(answer: '4', userAnswer: '   '), isFalse);
    expect(SeedAnswerJudge.judge(answer: '4', userAnswer: ''), isFalse);
  });
}
