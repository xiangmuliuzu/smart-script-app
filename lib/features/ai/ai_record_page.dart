import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../create/ai_create_page.dart' show AiCreateDraft;
import '../create/data/ai_create_session.dart';
import '../create/data/blueprint_models.dart';
import 'data/ai_models.dart';
import 'data/ai_providers.dart';

/// AI 记录页（E 模块）：大纲 / 写作 / 润色记录查询，支持类型筛选、展开详情与批量删除。
///
/// 数据源：GET /api/v1/content/ai/write-records（sys_ai_write_record）
/// 首屏仅加载前 20 条，下滑到底部按页追加，避免一次性拉取全部记录造成卡顿。
///
/// AI 创作页生成的大纲与它之后生成的章节正文（output_content 带 [AI创作] 标记）
/// 在这里合并成一条「AI 创作」：展开显示设定、大纲与已生成章节；
/// 「全部」页签还会把同一作品（work_id 相同）的多次调用合并成一条创作记录；
/// 「记录管理」下按整组勾选，删除时整组一次提交给后端。
class AiRecordPage extends ConsumerStatefulWidget {
  const AiRecordPage({super.key});

  @override
  ConsumerState<AiRecordPage> createState() => _AiRecordPageState();
}

/// 统一记录条目（包装一条写作/润色/大纲记录，便于排序筛选）。
class _Entry {
  const _Entry({required this.time, required this.kind, required this.write});

  final String time;
  final String kind; // outline / write / polish
  final AiWriteRecord write;
}

/// 作品维度的合并条目：同一 work_id 的多次 AI 调用算一条创作记录。
///
/// 起稿记录在「确认作品资料」时回填 work_id，此后这部作品的大纲、正文、摘要、
/// 审阅、分镜调用都带同一个 work_id，因此天然属于同一次创作。
class _WorkGroup {
  _WorkGroup({required this.workId, required this.title, required this.records});

  final int workId;
  final String title;

  /// 组内记录，按时间倒序（第一条即最近一次调用）。
  final List<AiWriteRecord> records;

  String get id => 'work-$workId';

  String get time => records.first.createdAt;

  AiWriteRecord? get blueprint {
    for (final record in records) {
      if (record.writeType == 'blueprint') return record;
    }
    return null;
  }

  int get tokens => records.fold(0, (sum, r) => sum + r.tokensUsed);

  /// 类型分布摘要，如「正文 6 次 · 章节摘要 4 次」。
  String get typeSummary {
    final counts = <String, int>{};
    for (final record in records) {
      final label = record.writeTypeLabel;
      counts[label] = (counts[label] ?? 0) + 1;
    }
    return counts.entries.map((e) => '${e.key} ${e.value} 次').join(' · ');
  }
}

/// 标题兜底：从「《作品名》第 N 章」这类记录标题里取作品名。
String _workTitleFromRecords(List<AiWriteRecord> records) {
  for (final record in records) {
    if (record.writeType == 'blueprint') {
      final title = record.title.replaceAll(RegExp(r'^\[起稿\]《|》$'), '');
      if (title.isNotEmpty) return title;
    }
  }
  for (final record in records) {
    final match = RegExp(r'《(.+?)》').firstMatch(record.title);
    if (match != null) return match.group(1)!.trim();
  }
  return records.first.title;
}

class _AiRecordPageState extends ConsumerState<AiRecordPage> {
  static const _pageSize = 20;
  static const _loadMoreTriggerExtent = 160.0;

  final _scrollController = ScrollController();

  List<AiWriteRecord> _write = [];
  List<AiCreateSession> _sessions = const [];
  List<AiWriteRecord> _standalone = const [];

  /// 「全部」页签的作品合并条目与其未合并记录。
  List<_WorkGroup> _workGroups = const [];
  List<AiWriteRecord> _ungrouped = const [];
  String _filter = 'all';

  int _page = 0;
  int _generation = 0;
  bool _hasMore = true;
  bool _loading = true;
  bool _loadingMore = false;
  bool _error = false;
  bool _loadMoreError = false;

  /// 记录管理：按组勾选（一次 AI 创作 = 大纲 + 它的章节记录）。
  bool _managing = false;
  final Set<String> _pickedGroups = <String>{};
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _rebuildGroups() {
    final sessions = groupAiCreateRecords(_write);
    final sessionRecordIds = {
      for (final s in sessions)
        for (final r in s.records) r.recordId,
    };
    _sessions = sessions;
    final standalone =
        _write.where((r) => !sessionRecordIds.contains(r.recordId)).toList();
    _standalone = standalone;

    final byWork = <int, List<AiWriteRecord>>{};
    for (final record in standalone) {
      if (record.workId > 0) {
        byWork.putIfAbsent(record.workId, () => []).add(record);
      }
    }
    final groups = <_WorkGroup>[];
    final groupedIds = <int>{};
    for (final entry in byWork.entries) {
      if (entry.value.length < 2) continue;
      final records = [...entry.value]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      groups.add(_WorkGroup(
        workId: entry.key,
        title: _workTitleFromRecords(records),
        records: records,
      ));
      groupedIds.addAll(records.map((r) => r.recordId));
    }
    groups.sort((a, b) => b.time.compareTo(a.time));
    _workGroups = groups;
    _ungrouped =
        standalone.where((r) => !groupedIds.contains(r.recordId)).toList();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - _loadMoreTriggerExtent) {
      _loadMore();
    }
  }

  Future<void> _load() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = false;
      _loadMoreError = false;
      _loadingMore = false;
    });
    try {
      final repo = ref.read(aiRepositoryProvider);
      final result = await repo.writeRecords(page: 1, pageSize: _pageSize);
      if (!mounted || gen != _generation) return;
      setState(() {
        _write = List<AiWriteRecord>.of(result.list);
        _page = 1;
        _hasMore = result.list.isNotEmpty &&
            result.list.length >= _pageSize &&
            _write.length < result.total;
        _pickedGroups.clear();
        if (_write.isEmpty) _managing = false;
        _rebuildGroups();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _loadMoreError) return;
    final gen = _generation;
    setState(() {
      _loadingMore = true;
      _loadMoreError = false;
    });
    try {
      final repo = ref.read(aiRepositoryProvider);
      final nextPage = _page + 1;
      final result =
          await repo.writeRecords(page: nextPage, pageSize: _pageSize);
      if (!mounted || gen != _generation) return;
      final existingIds =
          _write.map((r) => r.recordId).where((id) => id > 0).toSet();
      final incoming = result.list
          .where((r) => r.recordId <= 0 || !existingIds.contains(r.recordId))
          .toList();
      setState(() {
        _write = [..._write, ...incoming];
        _page = nextPage;
        _hasMore = result.list.isNotEmpty &&
            result.list.length >= _pageSize &&
            _write.length < result.total;
        _rebuildGroups();
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = true;
      });
    }
  }

  Future<void> _retryLoadMore() async {
    if (_loading || _loadingMore) return;
    setState(() => _loadMoreError = false);
    await _loadMore();
  }

  /// 列表条目：一次 AI 创作合并成一条，其余记录各自一条。
  ///
  /// 合并条目按大纲记录参与类型筛选（大纲生成 = AI 剧本）；
  /// 作品维度的合并只在「全部」页签生效，按类型筛选时仍逐条展示。
  List<Object> get _visible {
    if (_filter == 'all') {
      final all = <Object>[
        ..._sessions,
        ..._workGroups,
        for (final r in _ungrouped)
          _Entry(
            time: r.createdAt,
            kind: r.writeType.isEmpty ? 'write' : r.writeType,
            write: r,
          ),
      ];
      all.sort((a, b) => _timeOf(b).compareTo(_timeOf(a)));
      return all;
    }
    final sessions = _sessions.where((s) => _filter == 'outline');
    final standalone = _standalone
        .where((r) => r.writeType == _filter)
        .map((r) => _Entry(
              time: r.createdAt,
              kind: r.writeType.isEmpty ? 'write' : r.writeType,
              write: r,
            ));
    final all = <Object>[...sessions, ...standalone];
    all.sort((a, b) => _timeOf(b).compareTo(_timeOf(a)));
    return all;
  }

  String _timeOf(Object item) => item is AiCreateSession
      ? item.createdAt
      : item is _WorkGroup
          ? item.time
          : (item as _Entry).time;

  /// 记录管理：按组勾选。单条记录是一个只有自己的「组」。
  String _groupIdOf(Object item) => item is AiCreateSession
      ? item.id
      : item is _WorkGroup
          ? item.id
          : 'record-${(item as _Entry).write.recordId}';

  List<int> _recordIdsOf(Object item) => item is AiCreateSession
      ? item.records.map((r) => r.recordId).toList()
      : item is _WorkGroup
          ? item.records.map((r) => r.recordId).toList()
          : [(item as _Entry).write.recordId];

  bool _isAllPicked(List<Object> visible) =>
      visible.isNotEmpty &&
      visible.every((item) => _pickedGroups.contains(_groupIdOf(item)));

  void _toggleGroup(Object item) {
    final id = _groupIdOf(item);
    setState(() {
      _pickedGroups.contains(id)
          ? _pickedGroups.remove(id)
          : _pickedGroups.add(id);
    });
  }

  void _toggleAll(List<Object> visible) {
    final allPicked = _isAllPicked(visible);
    setState(() {
      _pickedGroups.clear();
      if (!allPicked) {
        _pickedGroups.addAll(visible.map(_groupIdOf));
      }
    });
  }

  Future<void> _deletePicked() async {
    if (_deleting || _pickedGroups.isEmpty) return;
    final visible = _visible;
    final ids = <int>{
      for (final item in visible)
        if (_pickedGroups.contains(_groupIdOf(item))) ..._recordIdsOf(item),
    }.toList();
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除记录'),
        content: Text('删除选中的 ${_pickedGroups.length} 项记录（共 ${ids.length} 条）？'
            '删除后无法恢复，已生成的作品和章节不受影响。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await ref.read(aiRepositoryProvider).deleteWriteRecords(ids);
      final removed = ids.toSet();
      setState(() {
        _write = _write.where((r) => !removed.contains(r.recordId)).toList();
        _pickedGroups.clear();
        _rebuildGroups();
        if (_write.isEmpty && !_hasMore) _managing = false;
      });
      if (mounted) showAppToast(context, '已删除 ${ids.length} 条记录');
    } catch (_) {
      if (mounted) showAppToast(context, '删除失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  /// 「继续这次创作」：按旧版记录的设定重新打开 AI 创作页（预填设定，重新生成资料）。
  ///
  /// v3 取消了资料阶段的分集大纲：旧记录里的章节只作历史，不再恢复成可生成列表。
  Future<void> _continueSession(AiCreateSession session) async {
    final setup = session.setup;
    await context.push(
      RoutePath.aiCreate,
      extra: AiCreateDraft(
        title: setup.title,
        idea: setup.idea,
        genre: setup.genre,
        episodes: setup.episodes,
      ),
    );
  }

  /// 「查看作品资料」：按 blueprint 记录打开资料确认 / 查看页。
  ///
  /// 记录输出里带 status=confirmed + workId 时视为已确认作品（已创建作品后不再变更）；
  /// 否则按会话编号打开待确认页。
  Future<void> _openBlueprintRecord(AiWriteRecord record) async {
    final parsed = parseBlueprintRecord(record);
    if (parsed == null) {
      showAppToast(context, '这条作品资料记录无法解析，请稍后重试');
      return;
    }
    if (parsed.isConfirmed && parsed.workId > 0) {
      final title = record.title.replaceAll(RegExp(r'^\[起稿\]《|》$'), '');
      await context.push(RoutePath.aiBlueprintUrl(
        workId: parsed.workId,
        title: title == '未命名作品' ? null : title,
      ));
      return;
    }
    await context.push(RoutePath.aiBlueprintUrl(sessionId: record.recordId));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('AI 记录'),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('记录加载失败',
                style: TextStyle(color: AppColors.text3, fontSize: 14)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final visible = _visible;
    final allPicked = _isAllPicked(visible);

    return Column(
      children: [
        _FilterBar(
          current: _filter,
          onChanged: (v) => setState(() {
            _filter = v;
            _pickedGroups.clear();
          }),
        ),
        if (_write.isNotEmpty)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 0, 8, 8),
            child: Row(
              children: [
                const Spacer(),
                if (!_managing)
                  TextButton(
                    onPressed: () => setState(() {
                      _managing = true;
                      _pickedGroups.clear();
                    }),
                    child: const Text('记录管理'),
                  )
                else ...[
                  TextButton(
                    onPressed: _deleting ? null : () => _toggleAll(visible),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    child: Text(allPicked ? '全不选' : '全选'),
                  ),
                  TextButton(
                    onPressed: _deleting
                        ? null
                        : () => setState(() {
                              _managing = false;
                              _pickedGroups.clear();
                            }),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _deleting || _pickedGroups.isEmpty
                        ? null
                        : _deletePicked,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: Text(
                        _deleting ? '正在删除…' : '删除所选 ${_pickedGroups.length}'),
                  ),
                ],
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: visible.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Text(
                          _hasMore ? '已加载记录中暂无该类型' : '暂无记录',
                          style: const TextStyle(
                              color: AppColors.text3, fontSize: 14),
                        ),
                      ),
                      if (_hasMore) ...[
                        const SizedBox(height: 12),
                        Center(
                          child: _loadingMore
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : OutlinedButton(
                                  onPressed: _loadMore,
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(120, 36),
                                  ),
                                  child: const Text('加载更多记录'),
                                ),
                        ),
                      ],
                    ],
                  )
                : ListView.builder(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    itemCount: visible.length + 1,
                    itemBuilder: (_, i) {
                      if (i == visible.length) {
                        return _buildFooter();
                      }
                      final item = visible[i];
                      final picked = _pickedGroups.contains(_groupIdOf(item));
                      final content = item is AiCreateSession
                          ? _SessionCard(
                              session: item,
                              onContinue: _continueSession,
                            )
                          : item is _WorkGroup
                              ? _WorkGroupCard(
                                  group: item,
                                  onOpenBlueprint: _openBlueprintRecord,
                                )
                              : (item as _Entry).write.writeType == 'blueprint'
                                  ? _BlueprintRecordCard(
                                      record: item.write,
                                      onConfirm: _openBlueprintRecord,
                                    )
                                  : _RecordCard(record: item.write);
                      if (!_managing) return content;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _deleting ? null : () => _toggleGroup(item),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.only(right: 6, bottom: 10),
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Checkbox(
                                  value: picked,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: _deleting
                                      ? null
                                      : (_) => _toggleGroup(item),
                                ),
                              ),
                            ),
                            Expanded(child: AbsorbPointer(child: content)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.primary,
              ),
            ),
            SizedBox(width: 8),
            Text(
              '正在加载更多…',
              style: TextStyle(fontSize: 12, color: AppColors.text3),
            ),
          ],
        ),
      );
    }
    if (_loadMoreError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton(
            onPressed: _retryLoadMore,
            child: const Text(
              '加载更多失败，点击重试',
              style: TextStyle(fontSize: 12.5, color: AppColors.text2),
            ),
          ),
        ),
      );
    }
    if (_hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton(
            onPressed: _loadMore,
            child: const Text(
              '上滑或点击加载更多',
              style: TextStyle(fontSize: 12, color: AppColors.text3),
            ),
          ),
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          '已加载全部记录',
          style: TextStyle(fontSize: 12, color: AppColors.text3),
        ),
      ),
    );
  }
}

/// 类型筛选条。
class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.current, required this.onChanged});

  final String current;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const options = [
      ('all', '全部'),
      ('blueprint', '作品资料'),
      ('outline', 'AI 剧本'),
      ('storyboard', 'AI 分镜'),
      ('write', 'AI 续写'),
      ('polish', 'AI 润色'),
    ];
    return Container(
      color: Colors.white,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final (value, label) in options)
            _FilterChip(
              label: label,
              selected: current == value,
              onTap: () => onChanged(value),
            ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.fill,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? Colors.white : AppColors.text2,
          ),
        ),
      ),
    );
  }
}

/// 记录卡（写作 / 润色 / 大纲统一样式，可展开显示输入/输出）。
class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.record});

  final AiWriteRecord record;

  /// 一键复制输出内容到剪贴板。
  Future<void> _copyOutput(BuildContext context) async {
    final text = record.outputContent.isEmpty ? '' : record.outputContent;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text.isEmpty ? '输出为空，无法复制' : '已复制输出'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          title: Text(
            record.title.isEmpty ? '未命名内容' : record.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppColors.text1),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                _TypeTag(record: record),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    record.createdAt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ),
          children: [
            _Section(label: '输入', value: record.inputPrompt),
            const SizedBox(height: 10),
            _Section(label: '输出', value: record.outputContent),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Text('字数 ${record.wordCount}',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.text3)),
                  const SizedBox(width: 12),
                  if (record.tokensUsed > 0)
                    Text('消耗 ${record.tokensUsed} token',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.text3)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _copyOutput(context),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('复制输出'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.text1,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypeTag extends StatelessWidget {
  const _TypeTag({required this.record});

  final AiWriteRecord record;

  @override
  Widget build(BuildContext context) {
    final Color color = switch (record.writeType) {
      'polish' => AppColors.warning,
      'outline' => AppColors.success,
      _ => AppColors.primary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        record.writeTypeLabel,
        style: TextStyle(fontSize: 11, color: color),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.text3,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 6),
          SelectableText(
            value.isEmpty ? '（无内容）' : value,
            style: const TextStyle(fontSize: 13, color: AppColors.text2),
          ),
        ],
      ),
    );
  }
}

/// 一次 AI 创作的合并卡片：设定 + 大纲 + 已生成章节，可「继续这次创作」。
class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.session, required this.onContinue});

  final AiCreateSession session;
  final ValueChanged<AiCreateSession> onContinue;

  @override
  Widget build(BuildContext context) {
    final setup = session.setup;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          title: Text(
            setup.title.isEmpty ? '未命名作品' : setup.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppColors.text1),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                _SessionTypeTag(),
                const SizedBox(width: 8),
                Text(
                  '${session.chapters.length} 章',
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    session.createdAt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ),
          children: [
            _Section(label: '本次设定', value: _setupText(setup)),
            const SizedBox(height: 10),
            _Section(label: '剧本大纲', value: session.outline),
            if (session.chapters.isNotEmpty) ...[
              const SizedBox(height: 10),
              _Section(
                label: '已生成章节',
                value: session.chapters
                    .map((c) => chapterTitleFromPrompt(c.inputPrompt))
                    .where((t) => t.isNotEmpty)
                    .join(kAiCreateBreak),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                if (session.tokens > 0)
                  Text('消耗 ${session.tokens} token',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.text3)),
                const Spacer(),
                TextButton(
                  onPressed: () => onContinue(session),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.text1,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('继续这次创作'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _setupText(AiCreateSetup setup) {
    final genre = setup.genre.isEmpty ? '不限' : setup.genre;
    return '题材：$genre　集数：${setup.episodes} 集$kAiCreateBreak故事灵感：${setup.idea}';
  }
}

/// 合并会话的类型标签（统一显示「AI 创作」）。
class _SessionTypeTag extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
          color: AppColors.primaryTint, borderRadius: BorderRadius.circular(4)),
      child: const Text('AI 创作',
          style: TextStyle(fontSize: 11, color: AppColors.text1)),
    );
  }
}

/// 作品合并卡片：一次创作的 N 次 AI 调用，展开看每次调用的输入输出。
class _WorkGroupCard extends StatelessWidget {
  const _WorkGroupCard({required this.group, required this.onOpenBlueprint});

  final _WorkGroup group;
  final ValueChanged<AiWriteRecord> onOpenBlueprint;

  @override
  Widget build(BuildContext context) {
    final blueprint = group.blueprint;
    final parsed = blueprint == null ? null : parseBlueprintRecord(blueprint);
    final confirmed =
        parsed != null && parsed.isConfirmed && parsed.workId > 0;
    final title = group.title.isEmpty ? '未命名作品' : group.title;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('work-group-${group.workId}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
          childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.text1),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.primaryTint,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('一次创作',
                      style: TextStyle(fontSize: 11, color: AppColors.text1)),
                ),
                const SizedBox(width: 8),
                Text('${group.records.length} 次调用',
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.text3)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.time,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Section(label: '调用构成', value: group.typeSummary),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            for (final record in group.records) _RecordCard(record: record),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  if (group.tokens > 0)
                    Text('消耗 ${group.tokens} token',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.text3)),
                  const Spacer(),
                  if (blueprint != null)
                    TextButton(
                      onPressed: () => onOpenBlueprint(blueprint),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.text1,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(confirmed ? '查看作品资料' : '去确认作品资料'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 解析记录 output 里的作品资料（数据层实现，便于测试）。
BlueprintRecordData? parseBlueprintRecord(AiWriteRecord record) =>
    parseBlueprintRecordContent(record.outputContent);

/// 作品资料记录卡：概要 + 关键要素计数 + 查看资料入口。
class _BlueprintRecordCard extends StatelessWidget {
  const _BlueprintRecordCard({required this.record, required this.onConfirm});

  final AiWriteRecord record;
  final ValueChanged<AiWriteRecord> onConfirm;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBlueprintRecord(record);
    final blueprint = parsed?.blueprint;
    final title = record.title.isEmpty
        ? '未命名作品'
        : record.title.replaceAll(RegExp(r'^\[起稿\]《|》$'), '');
    final summary = blueprint?.storySummary ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          title: Text(
            title == '未命名作品' ? title : '《$title》',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppColors.text1),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.primaryTint,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('作品资料',
                      style:
                          TextStyle(fontSize: 11, color: AppColors.text1)),
                ),
                const SizedBox(width: 8),
                if (blueprint != null)
                  Text(
                    '${blueprint.characters.length} 人 · '
                    '${blueprint.items.length} 件 · '
                    '${blueprint.relations.length} 条关系',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.text3),
                  ),
                const Spacer(),
                Text(
                  record.createdAt,
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ],
            ),
          ),
          children: [
            _Section(label: '故事简介', value: summary),
            const SizedBox(height: 10),
            Row(
              children: [
                if (record.tokensUsed > 0)
                  Text('消耗 ${record.tokensUsed} token',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.text3)),
                const Spacer(),
                TextButton(
                  onPressed: () => onConfirm(record),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.text1,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    parsed?.isConfirmed == true && parsed!.workId > 0
                        ? '继续这次创作'
                        : '去确认作品资料',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
