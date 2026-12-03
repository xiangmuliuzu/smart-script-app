import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/author_work_models.dart';
import '../data/author_work_providers.dart';

Future<AuthorWorkItem?> showAuthorWorkPicker(
  BuildContext context, {
  String status = 'all',
}) {
  return showModalBottomSheet<AuthorWorkItem>(
    context: context,
    showDragHandle: true,
    builder: (_) => _AuthorWorkPicker(status: status),
  );
}

class _AuthorWorkPicker extends ConsumerStatefulWidget {
  const _AuthorWorkPicker({required this.status});

  final String status;

  @override
  ConsumerState<_AuthorWorkPicker> createState() => _AuthorWorkPickerState();
}

class _AuthorWorkPickerState extends ConsumerState<_AuthorWorkPicker> {
  static const _pageSize = 10;
  int _page = 1;

  @override
  Widget build(BuildContext context) {
    final provider = myWorksPageProvider(
        (status: widget.status, page: _page, pageSize: _pageSize));
    return SafeArea(
      top: false,
      child: Column(children: [
        Text('选择作品', style: Theme.of(context).textTheme.titleMedium),
        Expanded(
          child: ref.watch(provider).when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, __) => Center(
                    child: TextButton(
                  onPressed: () => ref.invalidate(provider),
                  child: const Text('加载失败，点击重试'),
                )),
                data: (result) => Column(children: [
                  Expanded(
                      child: result.list.isEmpty
                          ? const Center(child: Text('暂无可选作品'))
                          : ListView.builder(
                              key: ValueKey(_page),
                              itemCount: result.list.length,
                              itemBuilder: (context, index) {
                                final work = result.list[index];
                                return ListTile(
                                  title: Text(
                                      work.title.isEmpty ? '未命名作品' : work.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  subtitle: Text(
                                      '${work.statusLabel} · ${work.wordCount} 字'),
                                  onTap: () => Navigator.of(context).pop(work),
                                );
                              },
                            )),
                  if (_page > 1 || _page * _pageSize < result.total)
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      TextButton(
                          onPressed:
                              _page > 1 ? () => setState(() => _page--) : null,
                          child: const Text('上一页')),
                      Text('第 $_page 页'),
                      TextButton(
                          onPressed: _page * _pageSize < result.total
                              ? () => setState(() => _page++)
                              : null,
                          child: const Text('下一页')),
                    ]),
                ]),
              ),
        ),
      ]),
    );
  }
}
