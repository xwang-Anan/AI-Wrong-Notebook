import 'dart:convert';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';

/// 一个候选知识点及其召回得分（用于提示词注入与校验）。
class KnowledgeCandidateScore {
  const KnowledgeCandidateScore({
    required this.point,
    required this.score,
    required this.reason,
  });

  final KnowledgePointRow point;
  final double score;
  final String reason;
}

/// 4.1：本地候选召回。
/// 规则评分 + 中文字符 bigram 相似度（不引入向量数据库）。
/// 优先当前年级与相邻年级，也可以召回明显更低/更高的基础点与超纲点。
class KnowledgeCandidateRecall {
  const KnowledgeCandidateRecall._();

  static const int defaultLimit = 45;
  static const int minCandidates = 30;
  static const int maxCandidates = 60;

  /// 从已加载的知识点中按题干预算候选，纯函数便于单测。
  static List<KnowledgeCandidateScore> scoreCandidates({
    required List<KnowledgePointRow> points,
    required String query,
    int? currentGrade,
    String? currentSemester,
    int limit = defaultLimit,
  }) {
    final target = limit.clamp(minCandidates, maxCandidates);
    final q = _normalize(query);
    final terms = _terms(query);
    final scored = <KnowledgeCandidateScore>[];
    for (final p in points) {
      final nameNorm = _normalize(p.name);
      final aliases = _parseAliases(p.aliasesJson).map(_normalize).toList();
      final descNorm = _normalize(p.description);
      final domainNorm = _normalize(p.domain);
      var score = 0.0;
      final reasons = <String>[];

      if (currentGrade != null) {
        final diff = (p.grade - currentGrade).abs();
        if (diff == 0) {
          score += 5;
          reasons.add('当前年级');
        } else if (diff == 1) {
          score += 3;
          reasons.add('相邻年级');
        } else if (diff == 2) {
          score += 1;
        }
      }
      if (currentSemester != null &&
          currentSemester.isNotEmpty &&
          p.semester == currentSemester) {
        score += 1.5;
        reasons.add('同学期');
      }
      if (p.grade <= 3 && currentGrade != null && currentGrade > 3) {
        // 低年级基础点允许被召回作为先修/基础。
        score += 0.5;
      }

      if (q.isNotEmpty) {
        if (nameNorm.contains(q)) {
          score += 12;
          reasons.add('题干包含知识点名');
        }
        for (final term in terms) {
          if (nameNorm.contains(term)) {
            score += 6;
            reasons.add('名称命中');
            break;
          }
        }
        for (final alias in aliases) {
          if (alias.isEmpty) continue;
          if (alias.contains(q) || (q.length >= 2 && q.contains(alias))) {
            score += 8;
            reasons.add('别名命中');
            break;
          }
          for (final term in terms) {
            if (alias.contains(term)) {
              score += 4;
              reasons.add('别名命中');
              break;
            }
          }
        }
        score += 12 * _bigramDice(q, nameNorm);
        score += 4 * _bigramDice(q, descNorm);
        if (domainNorm.isNotEmpty && (q.contains(domainNorm) || domainNorm.contains(q))) {
          score += 2;
          reasons.add('领域命中');
        }
        for (final term in terms) {
          if (term.length >= 2 && descNorm.contains(term)) {
            score += 1;
          }
        }
      }
      if (score > 0) {
        scored.add(KnowledgeCandidateScore(
          point: p,
          score: score,
          reason: reasons.join('/'),
        ));
      }
    }
    scored.sort((a, b) {
      final c = b.score.compareTo(a.score);
      if (c != 0) return c;
      final ga = (a.point.grade - (currentGrade ?? a.point.grade)).abs();
      final gb = (b.point.grade - (currentGrade ?? b.point.grade)).abs();
      final gc = ga.compareTo(gb);
      return gc != 0 ? gc : a.point.name.compareTo(b.point.name);
    });
    final out = scored.take(target).toList();
    if (out.length < minCandidates) {
      final included = out.map((e) => e.point.id).toSet();
      final padding = points
          .where((p) => !included.contains(p.id))
          .toList()
        ..sort((a, b) {
          final ga = currentGrade == null
              ? 0
              : (a.grade - currentGrade).abs();
          final gb = currentGrade == null
              ? 0
              : (b.grade - currentGrade).abs();
          final c = ga.compareTo(gb);
          return c != 0 ? c : a.name.compareTo(b.name);
        });
      for (final p in padding) {
        if (out.length >= minCandidates) break;
        out.add(KnowledgeCandidateScore(
          point: p,
          score: 0,
          reason: '同科目补充候选',
        ));
      }
    }
    return out;
  }

  /// 结合仓库加载的召回入口。
  static Future<List<KnowledgeCandidateScore>> recall({
    required TaxonomyRepository repo,
    required String subjectId,
    required String query,
    int? grade,
    String? semester,
    String? unitId,
    int limit = defaultLimit,
  }) async {
    final points = await repo.listPoints(
      subjectId: subjectId,
      unitId: unitId,
    );
    return scoreCandidates(
      points: points,
      query: query,
      currentGrade: grade,
      currentSemester: semester,
      limit: limit,
    );
  }

  static List<String> _parseAliases(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return decoded
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  static List<String> _terms(String query) {
    final normalized = query
        .split(RegExp(r"[\s,，。.;；:：()（）【】\[\]{}<>《》“”'、/\\|+-]+"))
        .map((e) => _normalize(e))
        .where((e) => e.length >= 2)
        .toSet()
        .toList();
    normalized.sort((a, b) => b.length.compareTo(a.length));
    return normalized.take(12).toList();
  }

  static String _normalize(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      final isCjk = rune >= 0x4e00 && rune <= 0x9fff;
      final isAlnum = (rune >= 0x30 && rune <= 0x39) ||
          (rune >= 0x61 && rune <= 0x7a) ||
          (rune >= 0x41 && rune <= 0x5a);
      if (isCjk || isAlnum) {
        buffer.write(String.fromCharCode(rune).toLowerCase());
      }
    }
    return buffer.toString();
  }

  static double _bigramDice(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final a2 = a.length < 2 ? <String>{a} : _bigrams(a);
    final b2 = b.length < 2 ? <String>{b} : _bigrams(b);
    if (a2.isEmpty || b2.isEmpty) return 0;
    var overlap = 0;
    for (final g in a2) {
      if (b2.contains(g)) overlap++;
    }
    return 2 * overlap / (a2.length + b2.length);
  }

  static Set<String> _bigrams(String s) {
    final out = <String>{};
    for (var i = 0; i < s.length - 1; i++) {
      out.add(s.substring(i, i + 2));
    }
    return out;
  }
}
