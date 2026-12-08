import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../data/video_models.dart';
import '../data/video_providers.dart';
import '../widgets/video_widgets.dart';

/// 视频详情：播放、审核 / 发布 / 下架、版本与审核记录。
class VideoDetailPage extends ConsumerStatefulWidget {
  const VideoDetailPage({super.key, required this.videoId});

  final int videoId;

  @override
  ConsumerState<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends ConsumerState<VideoDetailPage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(videoDetailProvider(widget.videoId));
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('视频详情'),
        actions: [
          async.maybeWhen(
            data: (detail) => _buildMenu(detail.video),
            orElse: () => const SizedBox.shrink(),
          ),
        ],
      ),
      body: async.when(
        skipLoadingOnRefresh: true,
        loading: () => const LoadingView(message: '加载视频详情…'),
        error: (error, _) => ErrorView(
          message: error is ApiException ? error.message : '加载视频详情失败',
          onRetry: () => ref.invalidate(videoDetailProvider(widget.videoId)),
        ),
        data: (detail) => _buildContent(detail),
      ),
    );
  }

  Widget _buildMenu(WorkVideoItem video) {
    final canEdit = video.status != 'reviewing';
    final canDelete =
        video.status != 'reviewing' && video.status != 'published';
    if (!canEdit && !canDelete) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_horiz, size: 20),
      onSelected: (value) {
        if (value == 'edit') {
          _openEdit(video);
        } else if (value == 'delete') {
          _confirmDelete();
        }
      },
      itemBuilder: (_) => [
        if (canEdit)
          const PopupMenuItem(
            value: 'edit',
            child: Text('编辑信息', style: TextStyle(fontSize: 13)),
          ),
        if (canDelete)
          const PopupMenuItem(
            value: 'delete',
            child: Text(
              '删除视频',
              style: TextStyle(fontSize: 13, color: AppColors.danger),
            ),
          ),
      ],
    );
  }

  Widget _buildContent(VideoDetailData detail) {
    final video = detail.video;
    final generating = video.generationStatus == 'submitting' ||
        video.generationStatus == 'queued' ||
        video.generationStatus == 'running';
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Container(
            color: Colors.black,
            child: video.playable
                ? InlineVideoPlayer(url: video.videoUrl)
                : AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        VideoCover(
                          url: video.coverUrl,
                          radius: 0,
                          showPlayIcon: false,
                        ),
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (generating)
                                const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              else
                                const Icon(
                                  Icons.movie_outlined,
                                  size: 34,
                                  color: Colors.white70,
                                ),
                              const SizedBox(height: 8),
                              Text(
                                generating
                                    ? video.generationText
                                    : video.generationStatus == 'failed'
                                        ? '生成失败'
                                        : '暂无视频文件',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          if (video.generationError.isNotEmpty &&
              video.generationStatus == 'failed')
            Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.danger.withOpacity(0.07),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                video.generationError,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.danger,
                ),
              ),
            ),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.title.isEmpty ? '未命名视频' : video.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    VideoStatusChip(
                      status: video.status,
                      generationStatus: video.generationStatus,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatVideoDuration(video.durationSeconds),
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.text3,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (video.workTitle.isNotEmpty)
                  _MetaRow(icon: Icons.menu_book_outlined, text: video.workTitle),
                if (video.chapterTitle.isNotEmpty)
                  _MetaRow(
                    icon: Icons.format_list_bulleted,
                    text: video.chapterTitle,
                  ),
                if (video.createTime.isNotEmpty)
                  _MetaRow(
                    icon: Icons.schedule,
                    text: '创建于 ${video.createTime}',
                  ),
                if (video.publishedAt.isNotEmpty)
                  _MetaRow(
                    icon: Icons.check_circle_outline,
                    text: '发布于 ${video.publishedAt}',
                  ),
                if (video.summary.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    video.summary,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.6,
                      color: AppColors.text2,
                    ),
                  ),
                ],
              ],
            ),
          ),
          _buildActionCard(detail),
          if (detail.reviewRecords.isNotEmpty) _buildReviews(detail),
          if (detail.versions.isNotEmpty) _buildVersions(detail),
        ],
      ),
    );
  }

  Widget _buildActionCard(VideoDetailData detail) {
    final video = detail.video;
    final canSubmitReview = video.playable &&
        const {'draft', 'revision', 'rejected'}.contains(video.status);
    final canPublish =
        video.playable && const {'approved', 'offline'}.contains(video.status);
    final canOffline = video.status == 'published';
    final canSync = video.sourceStoryboardId != null &&
        const {'draft', 'revision', 'rejected', 'offline'}
            .contains(video.status);
    if (!canSubmitReview && !canPublish && !canOffline && !canSync) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '操作',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (canSubmitReview)
                _ActionButton(
                  label: '提交审核',
                  filled: true,
                  onTap: _busy ? null : () => _run(() => _submitReview()),
                ),
              if (canPublish)
                _ActionButton(
                  label: '发布',
                  filled: true,
                  onTap: _busy ? null : () => _run(() => _publish()),
                ),
              if (canOffline)
                _ActionButton(
                  label: '下架',
                  filled: false,
                  onTap: _busy ? null : () => _run(() => _offline()),
                ),
              if (canSync)
                _ActionButton(
                  label: '按分镜重新生成',
                  filled: false,
                  onTap: _busy ? null : () => _run(() => _sync()),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReviews(VideoDetailData detail) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '审核记录',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 8),
          for (final record in detail.reviewRecords)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(top: 6, right: 8),
                    decoration: BoxDecoration(
                      color: record.status == 'approved'
                          ? AppColors.success
                          : record.status == 'rejected'
                              ? AppColors.danger
                              : AppColors.warning,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_reviewStatusText(record.status)}'
                          '${record.reviewOpinion.isEmpty ? '' : ' · ${record.reviewOpinion}'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.text2,
                            height: 1.5,
                          ),
                        ),
                        if (record.createdAt.isNotEmpty)
                          Text(
                            record.createdAt,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AppColors.text3,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVersions(VideoDetailData detail) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '版本记录',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 8),
          for (final version in detail.versions)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.fill,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      'V${version.versionNo}',
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.text2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      version.note.isEmpty ? '更新视频文件' : version.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.text2,
                      ),
                    ),
                  ),
                  Text(
                    version.createdAt,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.text3,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _reviewStatusText(String status) {
    switch (status) {
      case 'pending':
        return '待审核';
      case 'approved':
        return '审核通过';
      case 'rejected':
        return '审核未通过';
      default:
        return '审核中';
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(videoDetailProvider(widget.videoId));
    try {
      await ref.read(videoDetailProvider(widget.videoId).future);
    } catch (_) {
      // 错误由页面展示。
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ref.invalidate(videoDetailProvider(widget.videoId));
      ref.invalidate(videoCollectionDetailProvider);
      ref.invalidate(videoCollectionsProvider);
      ref.invalidate(videoStatsProvider);
      ref.invalidate(videoListProvider);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '操作失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitReview() async {
    await ref.read(videoRepositoryProvider).submitReview(widget.videoId);
    if (mounted) showAppToast(context, '已提交审核');
  }

  Future<void> _publish() async {
    await ref.read(videoRepositoryProvider).publish(widget.videoId);
    if (mounted) showAppToast(context, '视频已发布');
  }

  Future<void> _offline() async {
    await ref.read(videoRepositoryProvider).offline(widget.videoId);
    if (mounted) showAppToast(context, '视频已下架');
  }

  Future<void> _sync() async {
    await ref.read(videoRepositoryProvider).sync(widget.videoId);
    if (mounted) showAppToast(context, '已按分镜重新生成');
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除视频'),
        content: const Text(
          '删除后视频文件与记录不可恢复，确定删除？',
          style: TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              '删除',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await ref.read(videoRepositoryProvider).remove(widget.videoId);
      if (mounted) {
        showAppToast(context, '视频已删除');
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _openEdit(WorkVideoItem video) async {
    final titleController = TextEditingController(text: video.title);
    final summaryController = TextEditingController(text: video.summary);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑信息'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleController,
              decoration: const InputDecoration(labelText: '标题'),
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: summaryController,
              decoration: const InputDecoration(labelText: '简介'),
              maxLines: 3,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              final title = titleController.text.trim();
              if (title.isEmpty) {
                showAppToast(dialogContext, '标题不能为空');
                return;
              }
              await ref.read(videoRepositoryProvider).update(
                    videoId: video.videoId,
                    title: title,
                    summary: summaryController.text.trim(),
                  );
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    titleController.dispose();
    summaryController.dispose();
    if (saved == true && mounted) {
      ref.invalidate(videoDetailProvider(widget.videoId));
      ref.invalidate(videoListProvider);
      ref.invalidate(videoCollectionDetailProvider);
      ref.invalidate(videoCollectionsProvider);
      showAppToast(context, '已保存');
    }
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 13, color: AppColors.text3),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.text3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.filled,
    required this.onTap,
  });

  final String label;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: filled
          ? FilledButton(
              onPressed: onTap,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(label),
            )
          : OutlinedButton(
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.text1,
                side: const BorderSide(color: AppColors.divider),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(label),
            ),
    );
  }
}
