import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../data/author_work_models.dart';

/// 章节页各类小组件（试读开关 / 四段切换 / 悬浮 AI 胶囊 / 空态卡 / 本章资料卡 / 底部状态栏）。
///
/// 拆出本章节页的公共组件，页面只负责状态与数据。

/// 试读开关行：仅「已发布且本章审核通过」时展示，切换即保存。
///
/// [onBulkTrial] 非空时在开关下方给一段「一键试读」文字链，点开可多选章节。
class ChapterTrialRow extends StatelessWidget {
  const ChapterTrialRow({
    super.key,
    required this.value,
    required this.busy,
    required this.onChanged,
    this.onBulkTrial,
  });

  final bool value;
  final bool busy;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onBulkTrial;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.card,
      padding: EdgeInsets.fromLTRB(16, 0, 12, onBulkTrial == null ? 0 : 2),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.lock_open_outlined,
                  size: 15, color: AppColors.text3),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('设为试读章节（免费阅读）',
                    style: TextStyle(fontSize: 12.5, color: AppColors.text2)),
              ),
              Switch(
                value: value,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: busy ? null : onChanged,
              ),
            ],
          ),
          if (onBulkTrial != null)
            Align(
              alignment: Alignment.centerRight,
              child: InkWell(
                onTap: busy ? null : onBulkTrial,
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding:
                      const EdgeInsets.only(right: 4, top: 2, bottom: 4),
                  child: Text(
                    '一键试读',
                    style: TextStyle(
                      fontSize: 12,
                      decoration: TextDecoration.underline,
                      decorationColor:
                          busy ? AppColors.text3 : AppColors.primary,
                      color: busy ? AppColors.text3 : AppColors.primary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一键试读弹层：多选要开放免费阅读的章节。
///
/// 只列出审核通过的章节；返回值是「勾选后仍要开启试读」的章节编号集合，
/// 未出现在集合里的章节会被关闭试读；取消返回 null。
class BulkTrialSheet extends StatefulWidget {
  const BulkTrialSheet({
    super.key,
    required this.chapters,
    required this.initialSelected,
  });

  final List<AuthorChapterItem> chapters;
  final Set<int> initialSelected;

  @override
  State<BulkTrialSheet> createState() => _BulkTrialSheetState();
}

class _BulkTrialSheetState extends State<BulkTrialSheet> {
  late final Set<int> _selected = {...widget.initialSelected};

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.text3.withOpacity(0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '一键试读',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '勾选需要免费试读的章节；取消勾选会关闭该章试读。',
                  style: TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.chapters.length,
                itemBuilder: (context, index) {
                  final chapter = widget.chapters[index];
                  final title = chapter.chapterTitle.isEmpty
                      ? '未命名章节'
                      : chapter.chapterTitle;
                  return CheckboxListTile(
                    value: _selected.contains(chapter.chapterId),
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _selected.add(chapter.chapterId);
                      } else {
                        _selected.remove(chapter.chapterId);
                      }
                    }),
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      '第 ${chapter.chapterNo} 章 · $title',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppColors.text1,
                      ),
                    ),
                    subtitle: Text(
                      chapter.isFree ? '当前已开启试读' : '当前未开启',
                      style:
                          const TextStyle(fontSize: 11, color: AppColors.text3),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(<int>{..._selected}),
                    child: const Text('保存试读设置'),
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

/// 章节页顶部四段切换：概要 / 正文 / 分镜 / 本章资料。
class ChapterTabBar<T> extends StatelessWidget {
  const ChapterTabBar({
    super.key,
    required this.tabs,
    required this.current,
    required this.onChanged,
  });

  /// (值, 文案)。
  final List<(T, String)> tabs;
  final T current;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Row(
        children: [
          for (final (tab, label) in tabs)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(tab),
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          color: current == tab ? AppColors.text1 : AppColors.text2,
                          fontWeight:
                              current == tab ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                      if (current == tab)
                        Positioned(
                          bottom: 5,
                          child: Container(
                            width: 22,
                            height: 2,
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 悬浮「AI 创作」胶囊。
class ChapterAiPill extends StatelessWidget {
  const ChapterAiPill({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(19),
          boxShadow: const [
            BoxShadow(
              color: Color(0x38000000),
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome, size: 15, color: Colors.white),
            SizedBox(width: 6),
            Text('AI 创作', style: TextStyle(fontSize: 13, color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

/// 正文 / 分镜空态卡：主按钮 ✦ AI 创作 + 次按钮「自己写」。
class ChapterEmptyCard extends StatelessWidget {
  const ChapterEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.primaryLabel,
    required this.secondaryLabel,
    this.onPrimary,
    this.onSecondary,
    this.extra,
  });

  final IconData icon;
  final String title;
  final String description;
  final String primaryLabel;
  final String secondaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 36, 22, 24),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        children: [
          Icon(icon, size: 34, color: AppColors.placeholder),
          const SizedBox(height: 12),
          Text(title,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1)),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12.5, height: 1.75, color: AppColors.text3),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton(
                onPressed: onPrimary,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: Text(primaryLabel, style: const TextStyle(fontSize: 13)),
              ),
              OutlinedButton(
                onPressed: onSecondary,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child:
                    Text(secondaryLabel, style: const TextStyle(fontSize: 13)),
              ),
            ],
          ),
          if (extra != null) ...[const SizedBox(height: 8), extra!],
        ],
      ),
    );
  }
}

/// 本章资料卡片：标题 + 可选操作 + 内容。
class ChapterMetaCard extends StatelessWidget {
  const ChapterMetaCard({
    super.key,
    required this.title,
    required this.child,
    this.action,
  });

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1)),
              ),
              if (action != null) action!,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// 本章资料区块的空态提示。
class ChapterMetaEmpty extends StatelessWidget {
  const ChapterMetaEmpty(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text,
        style:
            const TextStyle(fontSize: 12, height: 1.7, color: AppColors.text3));
  }
}

/// 章节页底部状态栏：字数 / 行数 + 保存状态。
class ChapterStatusBar extends StatelessWidget {
  const ChapterStatusBar({
    super.key,
    required this.tabLabel,
    required this.detail,
    required this.saving,
    required this.dirty,
    required this.failed,
    required this.editable,
    required this.isFree,
    this.onRetry,
  });

  final String tabLabel;

  /// 已格式化的字数 / 行数（如「约 120 字」「12 行」）。
  final String detail;
  final bool saving;
  final bool dirty;
  final bool failed;
  final bool editable;
  final bool isFree;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final String status;
    final Color statusColor;
    final bool tappable;
    if (!editable) {
      status = '只读';
      statusColor = AppColors.text3;
      tappable = false;
    } else if (saving) {
      status = '保存中…';
      statusColor = AppColors.warning;
      tappable = false;
    } else if (failed) {
      status = '保存失败，点击重试';
      statusColor = AppColors.danger;
      tappable = onRetry != null;
    } else if (dirty) {
      status = '未保存';
      statusColor = AppColors.warning;
      tappable = false;
    } else {
      status = '已保存';
      statusColor = AppColors.success;
      tappable = false;
    }
    return Container(
      color: AppColors.card,
      padding: EdgeInsets.fromLTRB(
          16, 8, 16, 8 + MediaQuery.of(context).padding.bottom),
      child: Row(
        children: [
          Text('$tabLabel · $detail',
              style: const TextStyle(fontSize: 12, color: AppColors.text3)),
          if (isFree) ...[
            const SizedBox(width: 8),
            const Text('试读',
                style: TextStyle(fontSize: 11, color: AppColors.text1)),
          ],
          const Spacer(),
          GestureDetector(
            onTap: tappable ? onRetry : null,
            child: Text(status,
                style: TextStyle(fontSize: 12, color: statusColor)),
          ),
        ],
      ),
    );
  }
}
