import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/common_views.dart';
import '../data/author_work_models.dart';
import '../data/author_work_providers.dart';
import '../data/chapter_meta_models.dart';
import '../pages/chapter_page_widgets.dart';

/// 工作台 Tab1：章节目录（写作范式，默认选中）。
///
/// 数据源为工作台详情的章节列表（随 A 套作品详情一次下发，含正文与 isFree/status）；
/// 点击章节进入全屏写作编辑器；可编辑状态下支持滑动删除（删除走 B 套章节接口）。
/// 章节行展示中文审核状态和试读标记，便于作者核对章节审核结果。
/// 顶部提供「一键试读」批量勾选入口（与写作页共用 [BulkTrialSheet]）。
///
/// 新建章节入口由工作台底部按钮统一提供（本组件不再挂 FAB，避免重复入口）。
class WorkChapterTab extends ConsumerStatefulWidget {
  const WorkChapterTab({
    super.key,
    required this.workId,
    required this.chapters,
    required this.editable,
    this.metas = ChapterMetaTable.empty,
  });

  final int workId;
  final List<AuthorChapterItem> chapters;

  /// 是否可编辑（草稿 / 待修改 / 已驳回）；审核中为只读。
  final bool editable;

  /// 作品全部章节资料（本章概要与关系由它派生，列表只读展示状态）。
  final ChapterMetaTable metas;

  @override
  ConsumerState<WorkChapterTab> createState() => _WorkChapterTabState();
}

class _WorkChapterTabState extends ConsumerState<WorkChapterTab> {
  bool _bulkBusy = false;

  List<AuthorChapterItem> get _trialCandidates =>
      widget.chapters.where((c) => c.chapterId > 0 && c.isApproved).toList()
        ..sort((a, b) => a.chapterNo.compareTo(b.chapterNo));

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 一键试读：多选章节后按差异逐章保存，最后刷新作品详情。
  Future<void> _openBulkTrial() async {
    if (_bulkBusy) return;
    final eligible = _trialCandidates;
    if (eligible.isEmpty) {
      _toast('暂无审核通过的章节');
      return;
    }
    final selected = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => BulkTrialSheet(
        chapters: eligible,
        initialSelected: {
          for (final chapter in eligible)
            if (chapter.isFree) chapter.chapterId,
        },
      ),
    );
    if (selected == null || !mounted) return;
    final changes = eligible
        .where((chapter) =>
            chapter.isFree != selected.contains(chapter.chapterId))
        .toList();
    if (changes.isEmpty) {
      _toast('试读设置没有变化');
      return;
    }
    setState(() => _bulkBusy = true);
    var changed = 0;
    try {
      final repository = ref.read(authorWorkRepositoryProvider);
      for (final chapter in changes) {
        await repository.updateChapter(
          chapter.chapterId,
          workId: widget.workId,
          isFree: selected.contains(chapter.chapterId),
        );
        changed += 1;
      }
      if (!mounted) return;
      _toast('已更新 $changed 个章节的试读设置');
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } catch (_) {
      if (mounted) _toast('试读设置失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() => _bulkBusy = false);
        ref.invalidate(authorWorkDetailProvider(widget.workId));
        ref.invalidate(authorWorkCatalogProvider(widget.workId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.chapters.isEmpty) {
      return const EmptyView(
        message: '还没有章节，点底部「新建章节」开始写第一章',
        icon: Icons.edit_note_outlined,
      );
    }
    return Column(
      children: [
        if (widget.editable)
          Container(
            color: AppColors.card,
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              children: [
                const Icon(Icons.lock_open_outlined,
                    size: 15, color: AppColors.text3),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '试读章节可在写作页单独开启，也可在这里批量勾选',
                    style: TextStyle(fontSize: 12, color: AppColors.text2),
                  ),
                ),
                TextButton(
                  onPressed: _bulkBusy ? null : _openBulkTrial,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  child: Text(_bulkBusy ? '保存中…' : '一键试读',
                      style: const TextStyle(
                        decoration: TextDecoration.underline,
                      )),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: widget.chapters.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 0.5, color: AppColors.divider),
            itemBuilder: (context, index) {
              final chapter = widget.chapters[index];
              return _ChapterTile(
                chapter: chapter,
                meta: widget.metas.of(chapter.chapterNo),
                editable: widget.editable,
                onTap: () => _openEditor(context, chapter),
                onDelete: () => _confirmDelete(context, ref, chapter),
                onRename: widget.editable
                    ? () => _renameChapter(context, chapter)
                    : null,
              );
            },
          ),
        ),
      ],
    );
  }

  /// 打开全屏写作编辑器（新建 chapterId=0 / 编辑 chapterId 非 0）。
  void _openEditor(BuildContext context, AuthorChapterItem? chapter) {
    context.push(RoutePath.chapterWriteUrl(
      workId: widget.workId,
      chapterId: chapter?.chapterId,
    ));
  }

  /// 修改章节名称：只提交标题字段（正文不动），成功后刷新工作台。
  Future<void> _renameChapter(
    BuildContext context,
    AuthorChapterItem chapter,
  ) async {
    final controller = TextEditingController(text: chapter.chapterTitle);
    String? errorText;
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('修改章节名称 · 第 ${chapter.chapterNo} 章'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 100,
            decoration: InputDecoration(
              hintText: '章节名称（100 字以内）',
              errorText: errorText,
              counterText: '',
            ),
            onSubmitted: (_) {
              final value = controller.text.trim();
              if (value.isEmpty) {
                setDialogState(() => errorText = '名称不能为空');
                return;
              }
              Navigator.pop(ctx, value);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                final value = controller.text.trim();
                if (value.isEmpty) {
                  setDialogState(() => errorText = '名称不能为空');
                  return;
                }
                Navigator.pop(ctx, value);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (saved == null || saved == chapter.chapterTitle || !mounted) return;
    try {
      await ref.read(authorWorkRepositoryProvider).updateChapter(
            chapter.chapterId,
            workId: widget.workId,
            chapterTitle: saved,
          );
      ref.invalidate(authorWorkDetailProvider(widget.workId));
      ref.invalidate(authorWorkCatalogProvider(widget.workId));
      _toast('章节名称已修改');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('章节名称修改失败，请稍后重试');
    }
  }

  /// 滑动删除确认 → 调接口 → 刷新工作台。
  Future<bool> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    AuthorChapterItem chapter,
  ) async {
    final title = chapter.chapterTitle.isEmpty
        ? '第 ${chapter.chapterNo} 章'
        : '《${chapter.chapterTitle}》';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除章节'),
        content: Text('确定删除 $title 吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    try {
      await ref
          .read(authorWorkRepositoryProvider)
          .deleteChapter(chapter.chapterId);
      ref.invalidate(authorWorkDetailProvider(widget.workId));
      ref.invalidate(authorWorkCatalogProvider(widget.workId));
      return true;
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
      return false;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('删除失败，请稍后重试')),
        );
      }
      return false;
    }
  }
}

/// 章节行：滑动删除 + 点击进入编辑。
class _ChapterTile extends StatelessWidget {
  const _ChapterTile({
    required this.chapter,
    required this.meta,
    required this.editable,
    required this.onTap,
    required this.onDelete,
    this.onRename,
  });

  final AuthorChapterItem chapter;
  final ChapterMeta meta;
  final bool editable;
  final VoidCallback onTap;

  /// 返回 true=删除成功（Dismissible 会移除），false=取消或失败（回弹）。
  final Future<bool> Function() onDelete;

  /// 修改章节名称入口（不可编辑时为 null，不显示按钮）。
  final VoidCallback? onRename;

  @override
  Widget build(BuildContext context) {
    final title = chapter.chapterTitle.isEmpty
        ? '第 ${chapter.chapterNo} 章'
        : '第 ${chapter.chapterNo} 章 · ${chapter.chapterTitle}';
    return Dismissible(
      key: ValueKey(chapter.chapterId),
      direction: editable ? DismissDirection.endToStart : DismissDirection.none,
      background: Container(
        color: AppColors.danger,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(Icons.delete_outline, color: Colors.white),
      ),
      confirmDismiss: (_) => onDelete(),
      child: InkWell(
        onTap: onTap,
        child: Container(
          color: AppColors.card,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _statusLine(chapter, meta),
                      style:
                          const TextStyle(fontSize: 12, color: AppColors.text3),
                    ),
                  ],
                ),
              ),
              _ChapterBadge(
                text: chapter.statusLabel,
                color: chapter.isApproved
                    ? AppColors.success
                    : chapter.status == '2'
                        ? AppColors.danger
                        : AppColors.text3,
              ),
              if (chapter.isFree && chapter.isApproved)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: _ChapterBadge(
                    text: '试读',
                    color: AppColors.primary,
                  ),
                ),
              if (onRename != null)
                IconButton(
                  icon: const Icon(Icons.edit_outlined,
                      size: 18, color: AppColors.text3),
                  tooltip: '修改章节名称',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: onRename,
                ),
              const Icon(Icons.chevron_right, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 章节进度一句话：已写正文 / 概要已定待写正文 / 待定概要。
String _statusLine(AuthorChapterItem chapter, ChapterMeta meta) {
  final words = chapter.wordCount > 0
      ? chapter.wordCount
      : chapter.content.replaceAll(RegExp(r'\s'), '').length;
  if (words > 0) {
    final hasSummary = chapter.summary.trim().isNotEmpty || meta.isAiDrafted;
    return hasSummary ? '已写 $words 字 · 概要已定' : '已写 $words 字';
  }
  if (chapter.summary.trim().isNotEmpty) return '概要已定 · 待写正文';
  if (meta.isAiDrafted) return 'AI 已起草概要 · 待写正文';
  return '待定概要';
}

/// 章节状态徽标。
class _ChapterBadge extends StatelessWidget {
  const _ChapterBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(text, style: TextStyle(fontSize: 10, color: color)),
    );
  }
}
