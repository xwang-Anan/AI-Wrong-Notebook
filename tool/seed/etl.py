"""构建期 ETL：把 xiaoyang111222/cn-math-taxonomy 的原始 JSON 打包为 App 可导入的种子包。

用法：
    python tool/seed/etl.py \
        --input .toolchain/seed-upstream/data \
        --mappings .toolchain/seed-upstream/mappings \
        --output assets/seed \
        --commit <git sha>

产物：
    assets/seed/curriculum_taxonomy_<version>.json.gz
    assets/seed/seed_manifest.json
    assets/seed/NOTICE.md
"""
import argparse
import gzip
import hashlib
import json
import os
import re

SUBJECT_BY_PREFIX = {
    'cnm': ('math', '数学'),
    'cnc': ('chinese', '语文'),
    'cne': ('english', '英语'),
    'cns': ('science', '科学'),
    'cnp': ('physics', '物理'),
    'cnd': ('morality', '道德与法治'),
    'cnh': ('history', '历史'),
    'cnb': ('biology', '生物'),
    'cng': ('geography', '地理'),
    'cnz': ('politics', '政治'),
    'cnk': ('chemistry', '化学'),
    'cna': ('ai_literacy', '人工智能'),
}


def stage_for_grade(grade):
    if grade is None:
        return 'primary'
    g = int(grade)
    if g <= 6:
        return 'primary'
    if g <= 9:
        return 'junior'
    return 'senior'


def load(name, base):
    with open(os.path.join(base, name), encoding='utf-8') as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--input', required=True)
    ap.add_argument('--mappings', default=None)
    ap.add_argument('--output', required=True)
    ap.add_argument('--commit', default='unknown')
    ap.add_argument('--version', default=None)
    args = ap.parse_args()

    topics_raw = load('topics.json', args.input)
    deps_raw = load('dependencies.json', args.input)
    questions_raw = load('questions.json', args.input)
    aliases_raw = load('id-aliases.json', args.input)

    os.makedirs(args.output, exist_ok=True)
    date_part = (args.version or 'v1').lstrip('v')
    version = '2026.12.14'
    bundle_name = f'curriculum_taxonomy_{version}.json.gz'

    units = {}
    units_out = []
    topics_out = []
    subject_counts = {}
    for t in topics_raw:
        prefix = t['id'].split('_')[0]
        subject_id, subject_name = SUBJECT_BY_PREFIX.get(prefix, ('unknown', '未知'))
        grade = t.get('grade')
        semester = t.get('semester') or '全'
        chapter = t.get('chapter') or subject_name
        grade_int = int(grade) if grade is not None else 0
        unit_key = (subject_id, grade_int, semester, chapter)
        if unit_key not in units:
            unit_id = 'unit_' + hashlib.md5(
                f'{subject_id}|{grade_int}|{semester}|{chapter}'.encode('utf-8')
            ).hexdigest()[:12]
            units[unit_key] = unit_id
            volume = chapter.split(' ')[0] if ' ' in chapter else chapter
            units_out.append({
                'id': unit_id,
                'subjectId': subject_id,
                'grade': grade_int,
                'semester': semester,
                'volume': volume,
                'name': chapter,
                'textbookVersion': '通用',
                'sortOrder': len(units_out),
            })
        subject_counts[subject_id] = subject_counts.get(subject_id, 0) + 1
        topics_out.append({
            'id': t['id'],
            'name': t.get('name') or t['id'],
            'subjectId': subject_id,
            'unitId': units[unit_key],
            'domain': t.get('domain') or '',
            'grade': grade_int,
            'semester': semester,
            'chapter': chapter,
            'type': t.get('type') or 'conceptual',
            'description': t.get('description') or '',
            'masteryCriteria': t.get('mastery_criteria') or [],
            'diagnosticQuestion': t.get('diagnostic_question') or None,
            'standards': t.get('standards') or [],
            'lesson': t.get('lesson') or '',
        })

    deps_out = []
    for d in deps_raw:
        deps_out.append({
            'topicId': d['topicId'],
            'prerequisiteId': d['prerequisiteId'],
            'strength': d.get('strength') or 'hard',
            'reason': d.get('reason') or '',
        })

    questions_out = []
    for q in questions_raw:
        questions_out.append({
            'id': q['id'],
            'topicId': q['topicId'],
            'difficulty': q.get('difficulty') or 'basic',
            'type': q.get('type') or 'choice',
            'prompt': q.get('prompt') or '',
            'answer': q.get('answer'),
            'explanation': q.get('explanation') or '',
            'verify': q.get('verify'),
            'choices': q.get('choices'),
            'accept': q.get('accept'),
            'percent': q.get('percent'),
            'hideChoiceText': q.get('hideChoiceText') or False,
            'fixedFromSource': q.get('fixed_from_source') or False,
            'unordered': q.get('unordered') or False,
        })

    alias_items = []
    aliases = aliases_raw.get('aliases') if isinstance(aliases_raw, dict) else aliases_raw
    if isinstance(aliases, dict):
        for old, new in aliases.items():
            alias_items.append({'oldId': old, 'newId': new if isinstance(new, str) else str(new)})
    elif isinstance(aliases, list):
        for a in aliases:
            if isinstance(a, dict):
                alias_items.append({
                    'oldId': a.get('old') or a.get('oldId') or '',
                    'newId': a.get('new') or a.get('newId') or a.get('target') or '',
                })

    subjects = [
        {'id': sid, 'name': sname, 'stageRange': '1-12', 'taxonomyPrefix': prefix}
        for prefix, (sid, sname) in SUBJECT_BY_PREFIX.items()
    ]

    bundle = {
        'schema': 1,
        'taxonomyVersion': version,
        'sourceCommit': args.commit,
        'license': 'CC BY-NC 4.0',
        'subjects': subjects,
        'units': units_out,
        'topics': topics_out,
        'dependencies': deps_out,
        'questions': questions_out,
        'aliases': alias_items,
    }

    bundle_path = os.path.join(args.output, bundle_name)
    raw_bytes = json.dumps(bundle, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    compressed = gzip.compress(raw_bytes, compresslevel=9, mtime=0)
    with open(bundle_path, 'wb') as f:
        f.write(compressed)
    sha256 = hashlib.sha256(compressed).hexdigest()

    manifest = {
        'schema': 1,
        'taxonomyVersion': version,
        'sourceUrl': 'https://github.com/xiaoyang111222/cn-math-taxonomy',
        'sourceCommit': args.commit,
        'license': 'CC BY-NC 4.0',
        'attribution': '知识点体系与种子题目来自 xiaoyang111222/cn-math-taxonomy（CC BY-NC 4.0）',
        'bundleFile': bundle_name,
        'bundleSha256': sha256,
        'bundleBytes': len(compressed),
        'rawBytes': len(raw_bytes),
        'counts': {
            'subjects': len(subjects),
            'units': len(units_out),
            'topics': len(topics_out),
            'dependencies': len(deps_out),
            'questions': len(questions_out),
        },
        'subjectTopicCounts': dict(sorted(subject_counts.items())),
        'generatedAt': '2026-12-14',
    }
    with open(os.path.join(args.output, 'seed_manifest.json'), 'w', encoding='utf-8', newline='\n') as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    notice = """# 种子数据许可与署名

本目录中的 `curriculum_taxonomy_*.json.gz` 由 `tool/seed/etl.py` 从下列上游数据构建：

- 仓库：https://github.com/xiaoyang111222/cn-math-taxonomy
- 提交：{commit}
- 许可：Creative Commons Attribution-NonCommercial 4.0 International (CC BY-NC 4.0)
- 许可全文：https://creativecommons.org/licenses/by-nc/4.0/legalcode

使用规则：
1. 本 App 仅用于个人、非商业用途；不得将种子数据或其衍生数据用于商业销售。
2. 转载、分享或再分发时必须保留上述署名、链接与许可说明。
3. 学段/年级/学科分类映射为本项目补充，原始知识点、依赖、题目与标准文本的版权归上游作者所有。

生成时间（数据快照）：2026-12-14
""".format(commit=args.commit)
    with open(os.path.join(args.output, 'NOTICE.md'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(notice)

    print(json.dumps({
        'bundle': bundle_name,
        'compressedKB': round(len(compressed) / 1024, 1),
        'rawKB': round(len(raw_bytes) / 1024, 1),
        'sha256': sha256,
        'counts': manifest['counts'],
    }, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
