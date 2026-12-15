import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/common_views.dart';
import '../data/video_models.dart';
import '../data/video_providers.dart';
import '../widgets/video_widgets.dart';

/// 单个作品的视频合集：作品内全部视频。
class VideoCollectionPage extends ConsumerStatefulWidget {
  const VideoCollectionPage({
    super.key,
    required this.workId,
    this.title,
  });

  final int workId;
  final String? title;

  @override
  ConsumerState<VideoCollectionPage> createState() =>
      _VideoCollectionPageState();
}

class _VideoCollectionPageState extends ConsumerState<VideoCollectionPage> {
  @override
  Widget build(BuildContext context) {
    final async = ref.watch(videoCollectionDetailProvider(widget.workId));
    // 合集接口本身仅作者可读；加载成功前不展示上传/生成入口，
    // 避免非作者或接口失败时仍能进入创作动作。
    final ownerReady = async.hasValue;
    final fallbackTitle =
        widget.title == null || widget.title!.isEmpty ? '作品视频' : widget.title!;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(fallbackTitle),
        actions: [
          if (ownerReady)
            TextButton(
              onPressed: () => _openUpload(),
              child: const Text(
                '上传',
                style: TextStyle(fontSize: 13, color: AppColors.text2),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: async.when(
        skipLoadingOnRefresh: true,
        loading: () => const LoadingView(message: '加载视频合集…'),
        error: (error, _) => ErrorView(
          message: error is ApiException ? error.message : '加载视频合集失败',
          onRetry: () =>
              ref.invalidate(videoCollectionDetailProvider(widget.workId)),
        ),
        data: (detail) => _buildContent(detail),
      ),
      bottomNavigationBar: ownerReady ? _buildBottomBar() : null,
    );
  }

  Widget _buildContent(VideoCollectionDetail detail) {
    final stats = detail.stats;
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail.workTitle.isEmpty
                      ? (widget.title ?? '作品视频')
                      : detail.workTitle,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _Stat(value: stats.videoCount, label: '视频'),
                    _Stat(value: stats.publishedCount, label: '已发布'),
                    _Stat(value: stats.readyCount, label: '可发布'),
                    _Stat(value: stats.reviewingCount, label: '审核中'),
                    const Spacer(),
                    Text(
                      formatVideoDuration(stats.totalDurationSeconds),
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.text2,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (detail.videos.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: EmptyView(
                icon: Icons.movie_outlined,
                message: '这个作品还没有视频',
              ),
            )
          else
            for (final video in detail.videos)
              _CollectionVideoTile(
                video: video,
                onTap: () => _openDetail(video.videoId),
              ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        boxShadow: [
          BoxShadow(
            color: Color(0x14000000),
            offset: Offset(0, -2),
            blurRadius: 12,
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 42,
                child: OutlinedButton.icon(
                  onPressed: _openUpload,
                  icon: const Icon(Icons.upload_outlined, size: 17),
                  label: const Text('上传视频'),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.divider),
                    foregroundColor: AppColors.text1,
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 42,
                child: FilledButton.icon(
                  onPressed: _openGenerate,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                  label: const Text('AI 生成视频'),
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    ref.invalidate(videoCollectionDetailProvider(widget.workId));
    try {
      await ref.read(videoCollectionDetailProvider(widget.workId).future);
    } catch (_) {
      // 错误由页面展示。
    }
  }

  Future<void> _openDetail(int videoId) async {
    await context.push(RoutePath.videoDetailUrl(videoId));
    if (!mounted) return;
    ref.invalidate(videoCollectionDetailProvider(widget.workId));
  }

  Future<void> _openGenerate() async {
    final videoId = await context.push<int>(
      RoutePath.videoGenerateUrl(workId: widget.workId),
    );
    if (!mounted) return;
    ref.invalidate(videoCollectionDetailProvider(widget.workId));
    if (videoId != null && videoId > 0) {
      _openDetail(videoId);
    }
  }

  Future<void> _openUpload() async {
    final videoId = await context.push<int>(
      RoutePath.videoUploadUrl(workId: widget.workId),
    );
    if (!mounted) return;
    ref.invalidate(videoCollectionDetailProvider(widget.workId));
    if (videoId != null && videoId > 0) {
      _openDetail(videoId);
    }
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.text1,
              height: 1.2,
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 10, color: AppColors.text3),
          ),
        ],
      ),
    );
  }
}

class _CollectionVideoTile extends StatelessWidget {
  const _CollectionVideoTile({required this.video, required this.onTap});

  final VideoCollectionVideo video;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            VideoCover(
              url: video.coverUrl,
              width: 96,
              height: 56,
              radius: 8,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title.isEmpty ? '未命名视频' : video.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                  if (video.chapterTitle.isNotEmpty || video.shotNo > 0) ...[
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (video.chapterTitle.isNotEmpty) video.chapterTitle,
                        if (video.shotNo > 0) '镜头 ${video.shotNo}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.text3,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      VideoStatusChip(
                        status: video.status,
                        generationStatus: video.generationStatus,
                        compact: true,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        formatVideoDuration(video.durationSeconds),
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.text3,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: AppColors.text3),
          ],
        ),
      ),
    );
  }
}
