import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';

/// 阶段 F7：语文错字/错词按字词聚合统计。
class WrongWordsStatsScreen extends ConsumerStatefulWidget {
  const WrongWordsStatsScreen({super.key});

  @override
  ConsumerState<WrongWordsStatsScreen> createState() =>
      _WrongWordsStatsScreenState();
}

class _WrongWordsStatsScreenState extends ConsumerState<WrongWordsStatsScreen> {
  String? _subjectId = 'chinese';
  int? _grade;
  Future<List<WrongWordStatistic>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = ref.read(wrongWordsServiceProvider).aggregate(
          subjectId: _subjectId,
          grade: _grade,
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('错字词统计'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(_load),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              children: <Widget>[
                DropdownButton<String?>(
                  value: _subjectId,
                  items: const <DropdownMenuItem<String?>>[
                    DropdownMenuItem<String?>(
                      value: 'chinese',
                      child: Text('语文'),
                    ),
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text('全部科目'),
                    ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _subjectId = value;
                      _load();
                    });
                  },
                ),
                DropdownButton<int?>(
                  value: _grade,
                  items: <DropdownMenuItem<int?>>[
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('全部年级'),
                    ),
                    for (var g = 1; g <= 12; g++)
                      DropdownMenuItem<int?>(
                        value: g,
                        child: Text('$g年级'),
                      ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _grade = value;
                      _load();
                    });
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<WrongWordStatistic>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: Text('正在统计…'));
                }
                if (snapshot.hasError) {
                  return Center(child: Text('统计失败：${snapshot.error}'));
                }
                final stats = snapshot.data ?? const <WrongWordStatistic>[];
                if (stats.isEmpty) {
                  return const Center(child: Text('暂无错字/错词记录'));
                }
                return ListView.separated(
                  itemCount: stats.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = stats[index];
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text('${item.count}'),
                      ),
                      title: Text(
                        item.word,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        item.errorTypes.isEmpty
                            ? '错误类型未记录'
                            : item.errorTypes.join(' / '),
                      ),
                      trailing: Text('${item.count} 题'),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
