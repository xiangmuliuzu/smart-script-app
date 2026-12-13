import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../data/author_work_models.dart';
import '../data/author_work_providers.dart';

/// 工作台 Tab3：发布与审核。
///
/// 展示作品状态/章节数/总字数 + 上架/提交审核操作 + 审核历史列表（版本管理位于顶栏右上角）。
/// 提交审核调 A 套 POST /users/me/works/{workId}/submit；
/// 审核记录调 A 套 GET /users/me/works/{workId}/review-records。
/// 审核通过作品改动后可再次提交审核（提交按钮常驻，文案改为「提交更新审核」）。
class WorkPublishTab extends ConsumerStatefulWidget {
  const WorkPublishTab({super.key, required this.workId, required this.detail});

  final int workId;
  final AuthorWorkDetail detail;

  @override
  ConsumerState<WorkPublishTab> createState() => _WorkPublishTabState();
}

class _WorkPublishTabState extends ConsumerState<WorkPublishTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  bool _submitting = false;
  bool _shelfing = false;

  Future<void> _submitReview() async {
    final work = widget.detail.work;
    if (widget.detail.chapters.isEmpty) {
      _toast('请先添加至少一章再提交审核');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('提交审核'),
        content: Text('提交后《${work.title}》将进入审核流程，'
            '审核期间无法编辑章节。确定提交吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('提交'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _submitting = true);
    try {
      await ref.read(authorWorkRepositoryProvider).submitReview(widget.workId);
      ref.invalidate(authorWorkDetailProvider(widget.workId));
      ref.invalidate(authorWorkCatalogProvider(widget.workId));
      ref.invalidate(authorReviewRecordsProvider(widget.workId));
      // 失效整个 family，覆盖 all/draft/reviewing/revision/rejected/published（审核通过）。
      ref.invalidate(myWorksPageProvider);
      if (!mounted) return;
      _toast('已提交审核');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('提交失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _toggleShelf() async {
    final work = widget.detail.work;
    if (work.status != 'published' || _shelfing) return;
    final onShelf = widget.detail.shelfStatus == 'on_shelf' ||
        work.shelfStatus == 'on_shelf';
    if (!onShelf) {
      // 后端同样会拦，这里先给作者可读的原因，省一次失败请求。
      final blockReason = work.publishPricingBlockReason;
      if (blockReason != null) {
        _toast(blockReason);
        return;
      }
    }
    final nextStatus = onShelf ? 'off_shelf' : 'on_shelf';
    final action = onShelf ? '下架作品' : '上架到书城';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(action),
        content: Text(onShelf
            ? '下架后读者将暂时无法在书城看到《${work.title}》，是否继续？'
            : '审核已通过。确认后《${work.title}》才会展示在书城，是否继续？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _shelfing = true);
    try {
      await ref
          .read(authorWorkRepositoryProvider)
          .changeShelfStatus(widget.workId, nextStatus);
      ref.invalidate(authorWorkDetailProvider(widget.workId));
      ref.invalidate(authorWorkCatalogProvider(widget.workId));
      ref.invalidate(myWorksPageProvider);
      if (!mounted) return;
      _toast(onShelf ? '作品已下架' : '作品已上架到书城');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('$action失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _shelfing = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Widget _sectionCard({required Widget child, EdgeInsetsGeometry? padding}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: AppColors.divider.withOpacity(0.55), width: 0.5),
        boxShadow: AppColors.cardShadow,
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: AppColors.text3,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final work = widget.detail.work;
    final editable = work.editable;
    final isApproved = work.status == 'published';
    final isOnShelf = widget.detail.shelfStatus == 'on_shelf' ||
        work.shelfStatus == 'on_shelf';
    // 未上架且定价不完整时，把后端的上架前置原因直接显示出来。
    final pricingBlock =
        isApproved && !isOnShelf ? work.publishPricingBlockReason : null;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final infoRows = <({String label, String value, Color? valueColor})>[
      (label: '作品状态', value: work.statusLabel, valueColor: null),
      if (work.copyrightRegistrationLabel != null)
        (
          label: '版权登记状态',
          value: work.copyrightRegistrationLabel!,
          valueColor: null,
        ),
      (
        label: '书城状态',
        value: isOnShelf
            ? '已上架'
            : isApproved
                ? '待手动上架'
                : '未上架',
        valueColor: isOnShelf
            ? AppColors.success
            : isApproved
                ? AppColors.warning
                : AppColors.text3,
      ),
      (label: '章节数', value: '${widget.detail.chapters.length} 章', valueColor: null),
      (label: '总字数', value: '${work.wordCount} 字', valueColor: null),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + bottomInset),
      children: [
        // 审核通过后的上架提示
        if (isApproved && !isOnShelf) ...[
          const _Notice(
            icon: Icons.check_circle_outline,
            text: '作品已通过审核，但不会自动上架。请确认作品信息后，手动上架到书城。',
          ),
          const SizedBox(height: 14),
          if (pricingBlock != null) ...[
            _Notice(icon: Icons.price_change_outlined, text: pricingBlock),
            const SizedBox(height: 14),
          ],
        ],
        _sectionLabel('发布概览'),
        _sectionCard(
          child: Column(
            children: [
              for (int i = 0; i < infoRows.length; i++) ...[
                _InfoRow(
                  label: infoRows[i].label,
                  value: infoRows[i].value,
                  valueColor: infoRows[i].valueColor,
                ),
                if (i < infoRows.length - 1)
                  Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: AppColors.divider.withOpacity(0.6),
                  ),
              ],
            ],
          ),
        ),
        if (isApproved || editable) ...[
          const SizedBox(height: 18),
          _sectionLabel('上架与审核'),
          _sectionCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isApproved) ...[
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: isOnShelf
                              ? AppColors.success
                              : AppColors.warning,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isOnShelf ? '作品已上架到书城' : '审核已通过，等待上架',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text1,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    isOnShelf
                        ? '读者现在可以在书城浏览作品；改动内容后可再次提交更新审核。'
                        : '点击上架后作品才会对读者展示；也可继续修改后提交更新审核。',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: AppColors.text3,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (isApproved && editable)
                  Row(
                    children: [
                      Expanded(
                        child: isOnShelf
                            ? OutlinedButton(
                                onPressed: _shelfing ? null : _toggleShelf,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  foregroundColor: AppColors.text1,
                                  side: BorderSide(
                                      color: AppColors.divider
                                          .withOpacity(0.95)),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                child: _shelfing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Text('下架作品'),
                              )
                            : FilledButton(
                                onPressed: _shelfing ? null : _toggleShelf,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                child: _shelfing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('上架到书城'),
                              ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: isOnShelf
                            ? FilledButton(
                                onPressed:
                                    _submitting ? null : _submitReview,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                child: _submitting
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('提交更新审核'),
                              )
                            : OutlinedButton(
                                onPressed:
                                    _submitting ? null : _submitReview,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  foregroundColor: AppColors.text1,
                                  side: BorderSide(
                                      color: AppColors.divider
                                          .withOpacity(0.95)),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                child: _submitting
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Text('提交更新审核'),
                              ),
                      ),
                    ],
                  )
                else if (isApproved)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _shelfing ? null : _toggleShelf,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: _shelfing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(isOnShelf ? '下架作品' : '上架到书城'),
                    ),
                  )
                else if (editable)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _submitting ? null : _submitReview,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('提交审核'),
                    ),
                  ),
              ],
            ),
          ),
        ],
        // 审核历史
        const SizedBox(height: 18),
        _sectionLabel('审核历史'),
        _ReviewHistorySection(workId: widget.workId),
      ],
    );
  }
}

/// 审核历史列表（A 套 GET /review-records）。
class _ReviewHistorySection extends ConsumerWidget {
  const _ReviewHistorySection({required this.workId});

  final int workId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordsAsync = ref.watch(authorReviewRecordsProvider(workId));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: AppColors.divider.withOpacity(0.55), width: 0.5),
        boxShadow: AppColors.cardShadow,
      ),
      child: recordsAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        error: (_, __) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              const Text('审核记录加载失败',
                  style: TextStyle(color: AppColors.text3, fontSize: 13)),
              // 失败态提供重试入口：失效对应 provider 触发重新拉取。
              TextButton(
                onPressed: () =>
                    ref.invalidate(authorReviewRecordsProvider(workId)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
        data: (records) {
          if (records.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '尚未提交审核',
                style: TextStyle(color: AppColors.text3, fontSize: 13),
              ),
            );
          }
          return Column(
            children: [
              for (int i = 0; i < records.length; i++) ...[
                _ReviewRecordTile(record: records[i]),
                if (i < records.length - 1)
                  Divider(
                      height: 1,
                      color: AppColors.divider.withOpacity(0.6)),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ReviewRecordTile extends StatelessWidget {
  const _ReviewRecordTile({required this.record});

  final ReviewRecordItem record;

  @override
  Widget build(BuildContext context) {
    final hasOpinion =
        record.reviewOpinion != null && record.reviewOpinion!.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ReviewStatusBadge(status: record.status),
              const Spacer(),
              if (record.createdAt != null)
                Text(
                  record.createdAt!,
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hasOpinion ? record.reviewOpinion! : '暂无审核意见',
            style: TextStyle(
              color: hasOpinion ? AppColors.text1 : AppColors.text3,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewStatusBadge extends StatelessWidget {
  const _ReviewStatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'pending' || 'ai_reviewing' => AppColors.warning,
      'approved' => AppColors.success,
      'revision' || 'rejected' => AppColors.danger,
      _ => AppColors.text3,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        reviewStatusLabel(status),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 14, color: AppColors.text2),
          ),
          const Spacer(),
          Text(
            value.isEmpty ? '-' : value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: valueColor != null ? FontWeight.w600 : FontWeight.w500,
              color: valueColor ?? AppColors.text1,
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部提示条（用于审核通过作品的手动上架说明）。
class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.warning.withOpacity(0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warning.withOpacity(0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: AppColors.text2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
